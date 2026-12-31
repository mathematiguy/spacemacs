;;; claude-cluster.el --- Manage Claude Code sessions on a Slurm cluster -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; Run Claude Code on cluster compute nodes, inside tmux, and drive it
;; from Emacs vterm buffers.  Several Slurm clusters can be configured in
;; `claude-cluster-clusters' (Mila and Lynx); commands that need one ask
;; which, defaulting to the one you're logged in to.
;;
;; Model:
;;   - Each session = a tmux session on a compute node, on a dedicated
;;     tmux socket (`claude-cluster-tmux-socket'), running `claude' in a
;;     login shell in the chosen directory.
;;   - The Emacs buffer *claude@NODE:NAME* is just an ssh+tmux attach.
;;     Killing the buffer (or losing the network) only DETACHES; Claude
;;     keeps running until the Slurm job ends.
;;   - Nodes come from your running Slurm jobs, or a new "holder" CPU job
;;     (`sleep infinity') submitted with the cluster's :sbatch-args.
;;   - Conversations live in ~/.claude on the shared home filesystem, so
;;     after a job ends you start a new session in the same directory and
;;     answer "continue" to pick the conversation back up.
;;
;; Commands:
;;   claude-cluster-new           start (or reattach) a session
;;   claude-cluster-new-session   same, but always start another one
;;   claude-cluster-sessions      list all sessions (cluster + local) and jump
;;   claude-cluster-kill-session  stop a cluster session
;;   claude-cluster-end-job       scancel a holder job
;;   claude-cluster-dired         open the session's directory via the login node
;;   claude-cluster-start-node    allocate a node (CPU/GPU preset) and open a shell on it
;;   claude-cluster-node-shell    open a shell on a node from any of your running jobs
;;   claude-cluster-restore-sessions  reopen the sessions open when Emacs last exited

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'vterm)
(require 'claude-code)

(defgroup claude-cluster nil
  "Claude Code sessions on a Slurm cluster."
  :group 'tools)

(defcustom claude-cluster-clusters
  '(("mila"
     :label "Mila"
     :login "mila"
     :node-regexp "\\`cn-[a-z][0-9]+\\'"
     :node-domain ".server.mila.quebec"
     ;; Session tag from when Mila was the only cluster: keeping it lets
     ;; sessions saved back then still resume.
     :where "cluster"
     :sbatch-args ("--partition=long-cpu" "--cpus-per-task=4" "--mem=16G" "--time=12:00:00")
     :presets
     (("CPU   4 cores, 16G, 12h"
       "--partition=long-cpu" "--cpus-per-task=4" "--mem=16G" "--time=12:00:00")
      ("GPU   1 GPU, 4 cores, 32G, 12h"
       "--partition=long" "--gres=gpu:1" "--cpus-per-task=4" "--mem=32G" "--time=12:00:00")
      ("GPU   1 GPU, 4 cores, 32G, 2h (unkillable)"
       "--partition=unkillable" "--gres=gpu:1" "--cpus-per-task=4" "--mem=32G" "--time=2:00:00")))
    ("lynx"
     :label "Lynx"
     :login "lynx"
     ;; lca#### (CPU), lg##### (B200) and lgd#### (RTX), as in ~/.ssh/config
     :node-regexp "\\`\\(lca[a-z0-9]\\{4\\}\\|lg[a-z0-9]\\{5\\}\\)\\'"
     :node-domain ".lynx.stacc.site"
     ;; No default partition here: every job must name one.  The bynode
     ;; partitions only give whole nodes, so 1-GPU B200 jobs go to interac.
     :sbatch-args ("--partition=cpubase_bycore_b2" "--cpus-per-task=4" "--mem=16G"
                   "--time=12:00:00")
     :presets
     (("CPU   4 cores, 16G, 12h"
       "--partition=cpubase_bycore_b2" "--cpus-per-task=4" "--mem=16G" "--time=12:00:00")
      ("GPU   1 B200, 4 cores, 32G, 6h (interactive)"
       "--partition=gpubase_interac" "--gpus=b200:1" "--cpus-per-task=4" "--mem=32G"
       "--time=6:00:00")
      ("GPU   1 RTX, 4 cores, 32G, 12h"
       "--partition=gpubase_main_rtx" "--gpus=rtx:1" "--cpus-per-task=4" "--mem=32G"
       "--time=12:00:00"))))
  "Slurm clusters: (NAME . PLIST).
PLIST keys:
  :label        name shown in prompts
  :login        ssh alias of the login node (needs ControlMaster)
  :node-regexp  matches its compute node names (as squeue prints them)
  :node-domain  appended to a node name to get its ssh host
  :where        optional session tag prefix (default \"cluster:NAME\")
  :sbatch-args  sbatch args for holder jobs from `claude-cluster-new'
  :presets      ((LABEL . SBATCH-ARGS) ...) offered when allocating a node;
                a \"Custom…\" choice is always added"
  :type '(alist :key-type string :value-type plist))

(defcustom claude-cluster-claude-command "claude"
  "Command typed into the tmux session to start Claude Code."
  :type 'string)

(defcustom claude-cluster-tmux-socket "claude"
  "tmux socket name (-L) used for Claude sessions, separate from your own tmux."
  :type 'string)

(defcustom claude-cluster-job-name "claude-holder"
  "Slurm job name for holder jobs submitted by `claude-cluster-new'."
  :type 'string)

(defcustom claude-cluster-node-on-start 'shell
  "What `claude-cluster-start-node' does once the node is up.
`shell' opens a vterm ssh'd into the node, `dired' opens your home
directory on it, nil only reports the node name."
  :type '(choice (const shell) (const dired) (const :tag "Nothing" nil)))

(defconst claude-cluster--tmux-conf-path "$HOME/.config/tmux/claude.conf"
  "Remote path of the tmux config used for Claude sessions.")

(defconst claude-cluster--tmux-conf
  "# tmux config for Claude Code sessions (created by claude-cluster.el)
set -sg escape-time 0          # Esc reaches Claude instantly
set -g history-limit 50000
set -g default-terminal \"tmux-256color\"
set -ga terminal-overrides \",xterm-256color:Tc\"
set -g focus-events on
set -g mouse off
set -g status-style \"bg=colour236,fg=colour250\"
set -g status-left \"[#S] \"
set -g status-left-length 40
set -g status-right \"#H\"
"
  "Contents written to `claude-cluster--tmux-conf-path' if it is missing.")

(defvar claude-cluster-dir-history nil "History of remote directories.")
(defvar claude-cluster--known-nodes nil "Nodes we've started sessions on.")
(defvar claude-cluster-host-dirs nil
  "Alist (HOST . LAST-DIR) of directories used on non-cluster hosts.")
(defvar claude-cluster-last-target nil "Last choice of where to run Claude.")
(defvar claude-cluster-last-preset nil "Last node preset chosen.")
(defvar claude-cluster-custom-sbatch-args nil "Last custom sbatch arguments.")
(defvar claude-cluster-last-cluster nil "Last cluster picked in a prompt.")
(defvar tramp-use-ssh-controlmaster-options)

(defvar-local claude-cluster--node nil)
(defvar-local claude-cluster--session nil)
(defvar-local claude-cluster--dir nil)
(defvar-local claude-cluster--local-session nil
  "Local session's number as a string, e.g. \"2\"; \"\" for the first one.
Nil in a plain `claude-code-run' session at a project's root.")
(defvar-local claude-cluster--shell-node nil
  "Node (or ssh host) the vterm in this buffer is logged in to.")
(defvar-local claude-cluster--squeue-cluster nil
  "Cluster shown in this *squeue* buffer.")

(with-eval-after-load 'savehist
  (dolist (v '(claude-cluster-dir-history claude-cluster-host-dirs
               claude-cluster-last-target claude-cluster-last-preset
               claude-cluster-custom-sbatch-args claude-cluster-last-cluster))
    (add-to-list 'savehist-additional-variables v)))

;;;; Clusters

(defun claude-cluster--get (cluster prop)
  "PROP of CLUSTER (a name from `claude-cluster-clusters')."
  (plist-get (cdr (assoc cluster claude-cluster-clusters)) prop))

(defun claude-cluster--names ()
  (mapcar #'car claude-cluster-clusters))

(defun claude-cluster--label (cluster)
  (or (claude-cluster--get cluster :label) cluster))

(defun claude-cluster--login-host (cluster)
  (claude-cluster--get cluster :login))

(defun claude-cluster--login-cluster (host)
  "The cluster whose login node is ssh alias HOST, or nil."
  (car (cl-find host claude-cluster-clusters
                :key (lambda (c) (plist-get (cdr c) :login)) :test #'equal)))

(defun claude-cluster--node-cluster (name)
  "The cluster compute node NAME belongs to, or nil."
  (car (cl-find-if (lambda (c) (string-match-p (plist-get (cdr c) :node-regexp) name))
                   claude-cluster-clusters)))

(defun claude-cluster--buffer-cluster ()
  "The cluster of the node this buffer is attached to, if any."
  (let ((node (or claude-cluster--node claude-cluster--shell-node)))
    (or claude-cluster--squeue-cluster
        (and node (claude-cluster--node-cluster node)))))

(defun claude-cluster--read-cluster (&optional prompt)
  "Pick a cluster; with only one configured, return it without asking.
The default is this buffer's cluster, else the only one logged in, else
the last one picked."
  (let ((names (claude-cluster--names)))
    (if (null (cdr names))
        (car names)
      (let* ((logged (claude-cluster--logged-in-clusters))
             (default (or (claude-cluster--buffer-cluster)
                          (and logged (null (cdr logged)) (car logged))
                          (car (member claude-cluster-last-cluster names))
                          (car names)))
             (cands (mapcar (lambda (c)
                              (cons (format "%-8s %s%s" c (claude-cluster--label c)
                                            (if (member c logged) "  (logged in)" ""))
                                    c))
                            names))
             (choice (completing-read (format "%s(%s): " (or prompt "Cluster ") default)
                                      cands nil t nil nil
                                      (car (rassoc default cands)))))
        (setq claude-cluster-last-cluster (cdr (assoc choice cands)))))))

;;;; ssh helpers

(defun claude-cluster--node-p (name)
  "Non-nil if NAME is a compute node of one of `claude-cluster-clusters'."
  (and (claude-cluster--node-cluster name) t))

(defun claude-cluster--host (node)
  "ssh host for NODE: cluster nodes get their domain, others are ssh aliases."
  (let ((c (claude-cluster--node-cluster node)))
    (if c (concat node (claude-cluster--get c :node-domain)) node)))

(defun claude-cluster--logged-in-p (cluster)
  (let ((default-directory (expand-file-name "~/")))
    (zerop (call-process "ssh" nil nil nil "-O" "check"
                         (claude-cluster--login-host cluster)))))

(defun claude-cluster--logged-in-clusters ()
  (cl-remove-if-not #'claude-cluster--logged-in-p (claude-cluster--names)))

(defun claude-cluster--ssh-hosts ()
  "Concrete Host aliases from ~/.ssh/config, minus cluster ones."
  (let ((f (expand-file-name "~/.ssh/config")) hosts)
    (when (file-readable-p f)
      (with-temp-buffer
        (insert-file-contents f)
        (goto-char (point-min))
        (while (re-search-forward "^[ \t]*Host[ \t]+\\(.*\\)$" nil t)
          ;; drop a trailing "# comment" on the Host line
          (dolist (h (split-string (replace-regexp-in-string "#.*" "" (match-string 1))))
            (unless (or (string-match-p "[*?!]" h)
                        (cl-some (lambda (c) (string-prefix-p (claude-cluster--login-host c) h))
                                 (claude-cluster--names))
                        (claude-cluster--node-p h))
              (push h hosts))))))
    (nreverse hosts)))

(defun claude-cluster--ssh (host cmd &optional input)
  "Run CMD on HOST non-interactively.  Return (EXIT-CODE . OUTPUT).
INPUT, if non-nil, is sent on stdin."
  (let ((default-directory (expand-file-name "~/")))
    (with-temp-buffer
      ;; -T: no tty, overriding a global "RequestTTY yes", whose
      ;; "Pseudo-terminal will not be allocated" warning would otherwise be
      ;; mixed into OUTPUT and parsed as data.
      (let ((args (list "-T" "-o" "BatchMode=yes" "-o" "ConnectTimeout=15" host cmd)))
        (when input (insert input))
        (cons (if input
                  (apply #'call-process-region (point-min) (point-max)
                         "ssh" t t nil args)
                (apply #'call-process "ssh" nil t nil args))
              (string-trim (buffer-string)))))))

(defun claude-cluster--login (cluster cmd &optional input)
  (claude-cluster--ssh (claude-cluster--login-host cluster) cmd input))

(defun claude-cluster--ensure-login (cluster)
  "Make sure an authenticated ssh master to CLUSTER's login node exists.
If not, open a vterm where you can do the 2FA, and abort."
  (unless (claude-cluster--logged-in-p cluster)
    (let* ((host (claude-cluster--login-host cluster))
           (bufname (format "*%s login*" cluster))
           (default-directory (expand-file-name "~/"))
           (vterm-shell (format "ssh -fN %s" host)))
      (vterm bufname)
      (user-error "Log in to %s in the %s buffer, then run this again" host bufname))))

(defun claude-cluster--rquote (path)
  "Double-quote PATH for a remote shell, expanding a leading ~ to $HOME."
  (let ((prefix "") (rest path))
    (cond ((string= path "~") (setq prefix "$HOME" rest ""))
          ((string-prefix-p "~/" path)
           (setq prefix "$HOME/" rest (substring path 2))))
    (concat "\"" prefix
            (replace-regexp-in-string "[\"\\\\$`]" "\\\\\\&" rest)
            "\"")))

(defun claude-cluster--tmux ()
  (format "tmux -L %s -f \"%s\"" claude-cluster-tmux-socket
          claude-cluster--tmux-conf-path))

;;;; Slurm

(defun claude-cluster--running-jobs (cluster)
  "Return CLUSTER's running jobs as plists (:cluster :node :id :name :left)."
  (pcase-let ((`(,code . ,out)
               (claude-cluster--login cluster "squeue --me -h -t R -o '%N|%i|%j|%L'")))
    (unless (zerop code) (user-error "squeue on %s failed: %s" cluster out))
    (cl-loop for line in (split-string out "\n" t)
             for (node id name left) = (split-string line "|")
             ;; skip stray non-squeue lines (ssh warnings, banners) and
             ;; multi-node allocations like cn-a[001-002]
             unless (or (null left) (string-match-p "[][,]" node))
             collect (list :cluster cluster :node node :id id :name name :left left))))

(defun claude-cluster--job-label (j)
  "One line describing running job J for a completion list."
  (format "%-8s %-10s %-8s %-30s %s left"
          (plist-get j :cluster) (plist-get j :node) (plist-get j :id)
          (truncate-string-to-width (plist-get j :name) 30)
          (plist-get j :left)))

(defun claude-cluster--submit-job (cluster &optional args)
  "Submit a holder job on CLUSTER with sbatch ARGS; return its job id.
ARGS defaults to the cluster's :sbatch-args."
  (pcase-let ((`(,code . ,out)
               (claude-cluster--login
                cluster
                (format "sbatch --parsable --job-name=%s %s --wrap 'sleep infinity'"
                        claude-cluster-job-name
                        (mapconcat #'shell-quote-argument
                                   (or args (claude-cluster--get cluster :sbatch-args))
                                   " ")))))
    (unless (zerop code) (user-error "sbatch on %s failed: %s" cluster out))
    (car (split-string out ";"))))

(defun claude-cluster--read-sbatch-args (cluster)
  "Pick one of CLUSTER's :presets and return its sbatch args."
  (let* ((custom "Custom…")
         (presets (claude-cluster--get cluster :presets))
         (cands (append (mapcar #'car presets) (list custom)))
         (default (if (member claude-cluster-last-preset cands)
                      claude-cluster-last-preset (car cands)))
         (choice (completing-read (format "Resources on %s (%s): " cluster default)
                                  cands nil t nil nil default)))
    (setq claude-cluster-last-preset choice)
    (if (equal choice custom)
        (let ((str (read-string "sbatch args: "
                                (or claude-cluster-custom-sbatch-args
                                    (string-join (claude-cluster--get cluster :sbatch-args)
                                                 " ")))))
          (setq claude-cluster-custom-sbatch-args str)
          (split-string-and-unquote str))
      (cdr (assoc choice presets)))))

(defcustom claude-cluster-wait-interval 30
  "Seconds between checks while a new holder job waits for a node."
  :type 'integer)

(defun claude-cluster--wait-for-job (cluster jobid callback &optional start)
  "Poll JOBID on CLUSTER in the background until it runs, then call CALLBACK
with its node.  Each check is an asynchronous ssh to the login node, so
Emacs never blocks."
  (let ((start (or start (float-time)))
        (default-directory (expand-file-name "~/")))
    (make-process
     :name (format "squeue-wait-%s" jobid)
     :buffer (generate-new-buffer " *claude-cluster-wait*")
     :command (list "ssh" "-q" "-o" "BatchMode=yes" "-o" "ConnectTimeout=15"
                    (claude-cluster--login-host cluster)
                    (format "squeue -h -j %s -o '%%T|%%N|%%r|%%S'" jobid))
     :connection-type 'pipe
     :noquery t
     :sentinel
     (lambda (proc _event)
       (unless (process-live-p proc)
         (let* ((out (with-current-buffer (process-buffer proc)
                       (string-trim (buffer-string))))
                (fields (split-string out "|")))
           (kill-buffer (process-buffer proc))
           (pcase (car fields)
             ("RUNNING"
              (message "Job %s running on %s" jobid (nth 1 fields))
              ;; give sshd / pam_slurm_adopt a moment
              (run-at-time 3 nil callback (nth 1 fields)))
             ((or "PENDING" "CONFIGURING")
              (let ((reason (nth 2 fields))
                    (est (nth 3 fields)))
                (message "Job %s still waiting for a node (%s, %s so far%s); checking every %ds, keep working"
                         jobid (if (member reason '(nil "" "None")) (car fields) reason)
                         (format-seconds "%h:%02m:%02s" (- (float-time) start))
                         (if (and est (string-match-p "\\`[0-9]" est))
                             (format ", Slurm estimates %s" (replace-regexp-in-string "T" " " est))
                           "")
                         claude-cluster-wait-interval))
              (run-at-time claude-cluster-wait-interval nil
                           #'claude-cluster--wait-for-job cluster jobid callback start))
             (_ (message "Job %s on %s did not start (state: %s)" jobid cluster
                         (if (string-empty-p out) "gone" out)))))))))
  nil)

;;;; Sessions

(defun claude-cluster--buffer-name (node session)
  (format "*claude@%s:%s*" node session))

(defun claude-cluster--claude-code-buffer-name (orig)
  "In a cluster session buffer, return the buffer's own name.
claude-code's anti-flicker filter calls `claude-code-buffer-name' on every
chunk of terminal output.  In these buffers `default-directory' is a TRAMP
path on the node, so finding the project root meant ssh round trips per
chunk, which pinned Emacs at 100% CPU while Claude streamed.  The name
never matched anyway, so the anti-flicker buffering never ran here."
  (if (or claude-cluster--node claude-cluster--local-session)
      (buffer-name)
    (funcall orig)))

(advice-add 'claude-code-buffer-name :around #'claude-cluster--claude-code-buffer-name)

(defun claude-cluster--open (node session dir &optional continue noselect)
  "Attach to (creating if needed) tmux SESSION on NODE in DIR.
A new Claude gets --continue if CONTINUE is t, or --resume CONTINUE if it
is a session id.  With NOSELECT, don't display the buffer; return it."
  (when (claude-cluster--node-p node)
    (cl-pushnew node claude-cluster--known-nodes :test #'string=))
  (let* ((bufname (claude-cluster--buffer-name node session))
         (existing (get-buffer bufname)))
    (if (and existing (get-buffer-process existing))
        (if noselect existing (pop-to-buffer existing))
      (when existing (kill-buffer existing))
      (let* ((cmd (claude-cluster--claude-cmd
                   claude-cluster-claude-command
                   (claude-cluster--tag (claude-cluster--where node) session dir)
                   continue))
             (cmd (if (claude-cluster--node-p node) (claude-cluster--with-env cmd) cmd))
             (script (claude-cluster--start-script session dir cmd))
             (vterm-shell (format "ssh -t %s %s"
                                  (claude-cluster--host node)
                                  (shell-quote-argument script)))
             (buf (get-buffer-create bufname)))
        (with-current-buffer buf
          ;; Start the ssh process from a local directory...
          (setq default-directory (expand-file-name "~/"))
          (claude-code-vterm-mode)       ; anti-flicker + evil insert state
          (setq claude-cluster--node node
                claude-cluster--session session
                claude-cluster--dir dir)
          ;; ...then point the buffer at the session dir on the node, so
          ;; Helm / find-file / dired from here browse the node.
          (setq default-directory (claude-cluster--tramp-dir node dir)))
        (if noselect buf (pop-to-buffer buf))))))

(defcustom claude-cluster-env-file "cluster/env"
  "Script, relative to the project's git root, sourced before Claude on cluster nodes.
Typically module loads, conda activate and secrets.  nil to never source one."
  :type '(choice (const :tag "None" nil) string))

(defun claude-cluster--with-env (cmd)
  "Wrap shell CMD to source `claude-cluster-env-file' first, if the project has it.
It is sourced in a child interactive bash (so .bashrc's conda setup is there)
which then execs CMD: a script that calls `exit', e.g. on a wrong secrets
password, ends only that bash and leaves the pane's shell at a prompt, where
the command is in history to retry.  CLUSTER_NO_SECRETS=1 is exported
first: the project's env script then skips loading secrets (tokens), so
they never reach Claude's environment."
  (if (not claude-cluster-env-file)
      cmd
    (let ((f (shell-quote-argument claude-cluster-env-file))
          (root "\"$(git rev-parse --show-toplevel 2>/dev/null || pwd)\""))
      (format "if [ -f %s/%s ]; then bash -ic %s; else %s; fi"
              root f
              (shell-quote-argument
               (format "export CLUSTER_NO_SECRETS=1; cd %s && source %s; cd - >/dev/null; exec %s"
                       root f cmd))
              cmd))))

(defun claude-cluster--start-script (session dir cmd)
  "Remote shell script: attach to tmux SESSION in DIR running CMD.
Creates the tmux config if missing; without tmux, just runs CMD."
  (let ((conf claude-cluster--tmux-conf-path)
        (tm (claude-cluster--tmux))
        (s (shell-quote-argument session))
        (target (shell-quote-argument (concat "=" session)))
        (d (claude-cluster--rquote dir))
        (c (shell-quote-argument cmd)))
    (concat
     (claude-cluster--install-hook-sh)
     "if command -v tmux >/dev/null 2>&1; then "
     (format "[ -f \"%s\" ] || { mkdir -p \"$HOME/.config/tmux\"; printf '%%s' %s > \"%s\"; }; "
             conf (shell-quote-argument claude-cluster--tmux-conf) conf)
     ;; "=" matches the name exactly; otherwise "foo" would also find "foo-2"
     (format "%s has-session -t %s 2>/dev/null || { %s new-session -d -s %s -c %s && %s send-keys -t %s %s Enter; }; "
             tm target tm s d tm s c)
     (format "exec %s attach -t %s; " tm target)
     (format "else cd %s && exec bash -lc %s; fi" d c))))

(defun claude-cluster--tramp-dir (node dir)
  "TRAMP directory for DIR on NODE, e.g. /ssh:cn-h002.server.mila.quebec:~/proj/."
  (file-name-as-directory
   (format "/ssh:%s:%s" (claude-cluster--host node) dir)))

(defun claude-cluster--node-sessions (node)
  "Return sessions on NODE as plists (:node :session :dir :attached)."
  (pcase-let ((`(,code . ,out)
               (claude-cluster--ssh
                (claude-cluster--host node)
                (format "tmux -L %s ls -F '#{session_name}|#{session_attached}|#{pane_current_path}' 2>/dev/null"
                        claude-cluster-tmux-socket))))
    (when (zerop code)
      (cl-loop for line in (split-string out "\n" t)
               for (name attached dir) = (split-string line "|")
               collect (list :node node :session name :dir dir
                             :attached (not (equal attached "0")))))))

(defun claude-cluster--all-sessions (cluster)
  "Sessions on CLUSTER's holder-job nodes and nodes we've used there."
  (let* ((jobs (claude-cluster--running-jobs cluster))
         (running (mapcar (lambda (j) (plist-get j :node)) jobs))
         (mine (lambda (n) (equal (claude-cluster--node-cluster n) cluster)))
         (nodes (cl-remove-duplicates
                 (append
                  (cl-loop for j in jobs
                           when (equal (plist-get j :name) claude-cluster-job-name)
                           collect (plist-get j :node))
                  (cl-remove-if-not (lambda (n) (member n running))
                                    claude-cluster--known-nodes))
                 :test #'string=)))
    ;; forget this cluster's nodes whose job has ended
    (setq claude-cluster--known-nodes
          (cl-remove-if (lambda (n) (and (funcall mine n) (not (member n running))))
                        claude-cluster--known-nodes))
    (cl-mapcan #'claude-cluster--node-sessions nodes)))

(defun claude-cluster--logged-in-or-login ()
  "Clusters you're logged in to; if none, start a login and abort."
  (or (claude-cluster--logged-in-clusters)
      (claude-cluster--ensure-login (claude-cluster--read-cluster "Log in to "))))

(defun claude-cluster--read-session (prompt)
  (let* ((sessions (cl-mapcan #'claude-cluster--all-sessions
                              (claude-cluster--logged-in-or-login)))
         (cands (mapcar (lambda (s)
                          (cons (format "%-10s %-24s %s"
                                        (plist-get s :node)
                                        (plist-get s :session)
                                        (plist-get s :dir))
                                s))
                        sessions)))
    (unless cands (user-error "No cluster Claude sessions running"))
    (cdr (assoc (completing-read prompt cands nil t) cands))))

(defun claude-cluster--read-dir (host)
  "Pick a directory on HOST with the (Helm) file browser over TRAMP.
For a cluster, HOST is its login node (home is shared, so the path is
valid on every compute node).  Returns the path without the TRAMP prefix."
  (let ((cluster (claude-cluster--login-cluster host)))
    (when cluster
      (claude-cluster--ensure-login cluster)) ; never let TRAMP prompt for 2FA itself
    (let ((dir (claude-cluster--read-dir-1
                host (or (alist-get host claude-cluster-host-dirs nil nil #'equal)
                         ;; Mila's history from before there were several clusters
                         (and (equal cluster "mila") (car claude-cluster-dir-history))))))
      (setf (alist-get host claude-cluster-host-dirs nil nil #'equal) dir)
      dir)))

(defun claude-cluster--read-new-dir (start)
  "Pick a directory from START; offer to create it if it doesn't exist.
START may be a TRAMP path, in which case the directory is made there."
  (let ((dir (read-directory-name "Run Claude in: " start nil nil)))
    (unless (file-directory-p dir)
      (unless (y-or-n-p (format "%s doesn't exist.  Create it? " dir))
        (user-error "No directory to run Claude in"))
      (make-directory dir t))
    dir))

(defun claude-cluster--read-dir-1 (host last)
  (require 'tramp-sh)
  (setq tramp-use-ssh-controlmaster-options nil)
  (let* ((prefix (format "/ssh:%s:" host))
         (start (concat prefix (file-name-as-directory (or last "~"))))
         (picked (claude-cluster--read-new-dir start))
         (local (or (file-remote-p picked 'localname) picked))
         ;; show ~ instead of /home/mila/... in history and prompts
         (home (file-remote-p (expand-file-name (concat prefix "~/")) 'localname))
         (dir (directory-file-name
               (if (and home (string-prefix-p home local))
                   (concat "~/" (substring local (length home)))
                 local))))
    (if (string= dir "~/") "~" dir)))

;;;; Commands

;;;###autoload
(defun claude-cluster-new (&optional new)
  "Start a Claude Code session: on this PC, an ssh host, or the cluster.
The default, \"here\", runs it on the machine and in the directory of the
current buffer (a file, dired, terminal or Claude session).  The other
entries ask for a directory.
With a prefix argument, a local session asks for Claude CLI options.
From Lisp, NEW non-nil always starts another session, with a fresh
conversation, instead of reattaching (see `claude-cluster-new-session')."
  (interactive)
  (let* ((clusters (mapcar (lambda (c)
                             (cons (format "%s cluster (compute node)"
                                           (claude-cluster--label c))
                                   c))
                           (claude-cluster--names)))
         (pc "This PC")
         (here (claude-cluster--here))
         (here-label (and here (claude-cluster--here-label here)))
         (cands (append (and here (list here-label))
                        (list pc) (claude-cluster--ssh-hosts) (mapcar #'car clusters)))
         (default (cond (here here-label)
                        ((member claude-cluster-last-target cands)
                         claude-cluster-last-target)
                        (t pc)))
         (target (completing-read (format "Run Claude on (%s): " default)
                                  cands nil t nil nil default))
         (cluster (cdr (assoc target clusters))))
    (unless (and here (equal target here-label))
      (setq claude-cluster-last-target target))
    (cond ((and here (equal target here-label)) (claude-cluster--new-here here new))
          ((equal target pc) (claude-cluster--new-local new))
          (cluster (claude-cluster--new-cluster cluster new))
          (t (claude-cluster--new-on-host target new)))))

;;;###autoload
(defun claude-cluster-new-session ()
  "Like `claude-cluster-new', but always start another session."
  (interactive)
  (claude-cluster-new t))

(defvar claude-cluster-local-dir nil "Last local directory used.")
(with-eval-after-load 'savehist
  (add-to-list 'savehist-additional-variables 'claude-cluster-local-dir))

(defun claude-cluster--local-buffer-name (dir session)
  "Buffer name of local SESSION (\"\" for the first, else a number) in DIR."
  (concat (format "*claude:%s*" dir)
          (unless (equal session "") (format "<%s>" session))))

(defun claude-cluster--start-local (dir session &optional resume)
  "Start local Claude SESSION in project root DIR and return its buffer.
RESUME is as for `claude-cluster--claude-cmd'."
  (claude-cluster--install-hook-local)
  (let ((default-directory (file-name-as-directory (expand-file-name dir)))
        (vterm-shell (claude-cluster--claude-cmd
                      claude-code-executable
                      (claude-cluster--tag "local" session dir) resume)))
    (with-current-buffer (get-buffer-create
                          (claude-cluster--local-buffer-name dir session))
      (claude-code-vterm-mode)
      (setq claude-cluster--local-session session)
      (current-buffer))))

(defun claude-cluster--run-another-local ()
  "Start another local session in the current project.
The first one is the usual `claude-code-run' session."
  (let ((dir (claude-code-normalize-project-root (projectile-project-root))))
    (if (not (get-buffer (claude-cluster--local-buffer-name dir "")))
        (claude-code-run)
      (let ((n 2))
        (while (get-buffer (claude-cluster--local-buffer-name dir (number-to-string n)))
          (cl-incf n))
        (switch-to-buffer-other-window
         (claude-cluster--start-local dir (number-to-string n)))))))

(defun claude-cluster--new-local (&optional new)
  "Pick a local directory with Helm and start the usual claude-code session.
With NEW, start another one if it is already running."
  (let ((dir (claude-cluster--read-new-dir
              (file-name-as-directory (or claude-cluster-local-dir "~")))))
    (setq claude-cluster-local-dir (directory-file-name (abbreviate-file-name dir)))
    (let ((default-directory (file-name-as-directory (expand-file-name dir))))
      (if new (claude-cluster--run-another-local) (claude-code-run)))))

(defun claude-cluster--run-local-in (dir &optional new)
  "Run (or switch to) local Claude in exactly DIR, even inside a project.
`claude-code-run' alone would start it in the project's root.  With NEW,
start another one if it is already running."
  (let* ((dir (directory-file-name (expand-file-name dir)))
         (default-directory (file-name-as-directory dir))
         (root (projectile-project-root))
         (run (if new #'claude-cluster--run-another-local #'claude-code-run)))
    (if (or (null root) (file-equal-p root dir))
        (funcall run)
      (cl-letf (((symbol-function 'projectile-project-root) (lambda (&rest _) dir)))
        (funcall run))
      ;; claude-code would look for this buffer under the project root's name
      (with-current-buffer (claude-cluster--local-buffer-name dir "")
        (unless claude-cluster--local-session
          (setq claude-cluster--local-session ""))))))

(defun claude-cluster--new-here (here &optional new)
  "Start Claude at HERE, a (NODE . DIR) from `claude-cluster--here'.
On a login node, or a node whose job has ended, ask for a compute node and
use the same directory there.  NEW is as for `claude-cluster-new'."
  (let* ((node (car here))
         (dir (directory-file-name (cdr here)))
         (login (and node (claude-cluster--login-cluster
                           (replace-regexp-in-string "\\`.*@" "" node))))
         (cluster (and node (or login (claude-cluster--node-cluster node)))))
    (when cluster (claude-cluster--ensure-login cluster))
    (cond ((null node) (claude-cluster--run-local-in dir new))
          ((and cluster
                (or login
                    (not (cl-find node (claude-cluster--running-jobs cluster)
                                  :key (lambda (j) (plist-get j :node)) :test #'equal))))
           (claude-cluster--new-cluster cluster new dir))
          (t (claude-cluster--new-on-host node new dir)))))

(defun claude-cluster--unique-session (name node &optional cluster)
  "Return NAME, or NAME-2, NAME-3, … if it is already in use.
Checks the open buffers and the tmux sessions on NODE, if non-nil.  With
CLUSTER, buffers on any of its nodes count, since they share the saved
conversation ids.  If NODE can't be asked (e.g. it wants a password), the
time is added instead, so a session there is never reattached by mistake."
  (let* ((where (if cluster (claude-cluster--cluster-where cluster) node))
         (open (cl-loop for b in (buffer-list)
                        for n = (buffer-local-value 'claude-cluster--node b)
                        when (and n (equal (claude-cluster--where n) where))
                        collect (buffer-local-value 'claude-cluster--session b)))
         (reply (when node
                  (claude-cluster--ssh
                   (claude-cluster--host node)
                   (format "tmux -L %s ls -F '#{session_name}' 2>/dev/null; true"
                           claude-cluster-tmux-socket))))
         (unknown (and reply (not (eql 0 (car reply)))))
         (used (append open (and reply (not unknown) (split-string (cdr reply) "\n" t))))
         (base (if unknown (concat name (format-time-string "-%H%M%S")) name))
         (result base)
         (n 2))
    (while (member result used)
      (setq result (format "%s-%d" base n))
      (cl-incf n))
    result))

(defun claude-cluster--read-session-name (dir)
  (let* ((default-name (replace-regexp-in-string
                        "[^A-Za-z0-9_-]" "-"
                        (file-name-nondirectory (directory-file-name dir))))
         (s (replace-regexp-in-string
             "[^A-Za-z0-9_-]" "-"
             (read-string (format "Session name (%s): " default-name)
                          nil nil default-name))))
    (if (string-match-p "[A-Za-z0-9]" s) s "claude")))

(defun claude-cluster--new-on-host (host &optional new dir)
  "Start (or reattach) a tmux Claude session on HOST, in DIR or a picked one.
HOST is an ssh host or a compute node.  With NEW, never reattach: make the
name unique and start afresh."
  (let* ((dir (or dir (claude-cluster--read-dir host)))
         (session (claude-cluster--read-session-name dir))
         (session (if new
                      (claude-cluster--unique-session
                       session host (claude-cluster--node-cluster host))
                    session))
         (continue (unless new
                     (y-or-n-p "Continue the last conversation in this directory? "))))
    (claude-cluster--open host session dir continue)))

(defun claude-cluster--new-cluster (cluster &optional new dir)
  "Start a Claude Code session on a CLUSTER node (or reattach to one).
It runs in DIR, or a directory you pick.
With NEW, never reattach: make the name unique and start afresh."
  (claude-cluster--ensure-login cluster)
  (let* ((jobs (claude-cluster--running-jobs cluster))
         (new-label "+ New job…")
         (cands (cons (cons new-label nil)
                      (mapcar (lambda (j)
                                (cons (claude-cluster--job-label j) (plist-get j :node)))
                              jobs)))
         (node (cdr (assoc (completing-read (format "Node on %s: " cluster) cands nil t)
                           cands)))
         (sbatch-args (unless node (claude-cluster--read-sbatch-args cluster)))
         (dir (or dir (claude-cluster--read-dir (claude-cluster--login-host cluster))))
         (session (claude-cluster--read-session-name dir))
         (session (if new (claude-cluster--unique-session session node cluster) session))
         (continue (unless new
                     (y-or-n-p "Continue the last conversation in this directory? "))))
    (if node
        (claude-cluster--open node session dir continue)
      (let ((jobid (claude-cluster--submit-job cluster sbatch-args)))
        (message "Submitted job %s on %s; waiting for a node…" jobid cluster)
        (claude-cluster--wait-for-job
         cluster jobid (lambda (n) (claude-cluster--open n session dir continue)))))))

;;;###autoload
(defun claude-cluster-sessions ()
  "Pick any Claude session (cluster, ssh host or local) and switch to it.
A cluster's sessions are only listed while you're logged in to it."
  (interactive)
  (let* ((cluster (cl-loop
                   for c in (claude-cluster--logged-in-clusters)
                   nconc (mapcar (lambda (s)
                                   (cons (format "%-8s %-10s %-24s %s%s"
                                                 c (plist-get s :node) (plist-get s :session)
                                                 (plist-get s :dir)
                                                 (if (get-buffer (claude-cluster--buffer-name
                                                                  (plist-get s :node)
                                                                  (plist-get s :session)))
                                                     "  [open]" ""))
                                         s))
                                 (claude-cluster--all-sessions c))))
         (hosts (cl-loop for b in (buffer-list)
                         for n = (buffer-name b)
                         for node = (buffer-local-value 'claude-cluster--node b)
                         when (and node (not (claude-cluster--node-p node)))
                         collect (cons (format "ssh      %s" n) b)))
         (local (cl-loop for b in (buffer-list)
                         for n = (buffer-name b)
                         when (string-prefix-p "*claude:" n)
                         collect (cons (format "local    %s" n) b)))
         (cands (append cluster hosts local)))
    (unless cands (user-error "No Claude sessions"))
    (let ((choice (cdr (assoc (completing-read "Claude session: " cands nil t) cands))))
      (if (bufferp choice)
          (pop-to-buffer choice)
        (claude-cluster--open (plist-get choice :node) (plist-get choice :session)
                              (plist-get choice :dir))))))

;;;###autoload
(defun claude-cluster-kill-session ()
  "Kill a cluster Claude tmux session (ends that Claude process)."
  (interactive)
  (let ((s (claude-cluster--read-session "Kill session: ")))
    (when (yes-or-no-p (format "Kill %s on %s? " (plist-get s :session) (plist-get s :node)))
      (claude-cluster--ssh (claude-cluster--host (plist-get s :node))
                           (format "tmux -L %s kill-session -t %s"
                                   claude-cluster-tmux-socket
                                   (shell-quote-argument
                                    (concat "=" (plist-get s :session)))))
      (when-let ((b (get-buffer (claude-cluster--buffer-name
                                 (plist-get s :node) (plist-get s :session)))))
        (let ((kill-buffer-query-functions nil)) (kill-buffer b)))
      (message "Killed %s" (plist-get s :session)))))

;;;###autoload
(defun claude-cluster-end-job ()
  "Cancel a holder job (all sessions on that node end)."
  (interactive)
  (let* ((jobs (cl-remove-if-not
                (lambda (j) (equal (plist-get j :name) claude-cluster-job-name))
                (cl-mapcan #'claude-cluster--running-jobs
                           (claude-cluster--logged-in-or-login))))
         (cands (mapcar (lambda (j)
                          (cons (format "%-8s %-8s %-10s %s left"
                                        (plist-get j :cluster) (plist-get j :id)
                                        (plist-get j :node) (plist-get j :left))
                                j))
                        jobs)))
    (unless cands (user-error "No %s jobs running" claude-cluster-job-name))
    (let ((j (cdr (assoc (completing-read "End job: " cands nil t) cands))))
      (when (yes-or-no-p (format "scancel %s on %s (ends its Claude sessions)? "
                                 (plist-get j :id) (plist-get j :node)))
        (claude-cluster--login (plist-get j :cluster)
                               (format "scancel %s" (plist-get j :id)))
        (dolist (b (buffer-list))
          (when (string-prefix-p (format "*claude@%s:" (plist-get j :node)) (buffer-name b))
            (let ((kill-buffer-query-functions nil)) (kill-buffer b))))
        (message "Cancelled job %s" (plist-get j :id))))))

;;;###autoload
(defun claude-cluster-dired ()
  "Open the current Claude session's directory, cluster ones via the login node.
Home is shared, so this keeps working after the compute job ends."
  (interactive)
  (let* ((node claude-cluster--node)
         (cluster (if node
                      (claude-cluster--node-cluster node)
                    (claude-cluster--read-cluster)))
         (host (if cluster (claude-cluster--login-host cluster) node))
         (dir (or claude-cluster--dir (claude-cluster--read-dir host))))
    (dired (format "/ssh:%s:%s" host dir))))

;;;; Plain nodes (no Claude)

(defun claude-cluster-shell-cd (dir)
  "Point `default-directory' at DIR on this buffer's node.
The remote shell calls this from its prompt (see
`claude-cluster--shell-rc'), so find-file / dired follow its cd's."
  (when claude-cluster--shell-node
    (setq default-directory (claude-cluster--tramp-dir claude-cluster--shell-node dir)
          list-buffers-directory default-directory)))

(with-eval-after-load 'vterm
  (add-to-list 'vterm-eval-cmds '("claude-cluster-shell-cd" claude-cluster-shell-cd)))

(defconst claude-cluster--shell-rc
  "[ -f /etc/profile ] && . /etc/profile
if [ -f ~/.bash_profile ]; then . ~/.bash_profile
elif [ -f ~/.bash_login ]; then . ~/.bash_login
elif [ -f ~/.profile ]; then . ~/.profile
elif [ -f ~/.bashrc ]; then . ~/.bashrc; fi
__claude_cluster_cd() { printf '\\e]51;Eclaude-cluster-shell-cd \"%s\"\\e\\\\' \"$PWD\"; }
PROMPT_COMMAND=\"__claude_cluster_cd${PROMPT_COMMAND:+;$PROMPT_COMMAND}\""
  "Bash startup for node shells: a login shell's files, then report $PWD.
Each prompt sends the directory to Emacs (vterm's OSC 51;E message),
which calls `claude-cluster-shell-cd'.")

(declare-function tramp-dissect-file-name "tramp")
(declare-function tramp-file-name-method "tramp")
(declare-function tramp-file-name-user "tramp")
(declare-function tramp-file-name-host "tramp")
(declare-function tramp-file-name-port "tramp")
(declare-function tramp-file-name-hop "tramp")
(declare-function tramp-file-name-localname "tramp")

(defun claude-cluster--host-node (host)
  "Inverse of `claude-cluster--host': the node name if HOST is a cluster node's."
  (or (cl-loop for (_ . plist) in claude-cluster-clusters
               for node = (string-remove-suffix (plist-get plist :node-domain) host)
               when (string-match-p (plist-get plist :node-regexp) node)
               return node)
      host))

(defun claude-cluster--here ()
  "Where this buffer is, as (NODE . DIR); NODE is nil on this PC.
Return nil if a terminal can't be opened there (e.g. inside a container),
or if the buffer isn't about any directory (*scratch* and the like, in ~)."
  (if (not (file-remote-p default-directory))
      (let ((dir (expand-file-name default-directory)))
        (and (file-directory-p dir)
             (or buffer-file-name
                 (derived-mode-p 'vterm-mode 'dired-mode)
                 (not (equal (file-name-as-directory dir) (expand-file-name "~/"))))
             (cons nil dir)))
    (let* ((v (tramp-dissect-file-name default-directory))
           (method (tramp-file-name-method v))
           (host (tramp-file-name-host v))
           (user (tramp-file-name-user v))
           (dir (tramp-file-name-localname v))
           (dir (if (member dir '(nil "")) "~" dir))
           (sudo (member method '("sudo" "su" "doas" "sudoedit"))))
      (cond
       ;; root's view of a file: open your own shell on the same machine
       ((and sudo (not (tramp-file-name-hop v))) (cons nil dir))
       ((tramp-file-name-port v) nil)
       ((or sudo (member method '("ssh" "sshx" "scp" "scpx" "rsync" "sftp")))
        (let ((node (claude-cluster--host-node host)))
          (cons (if (and user (not sudo) (not (claude-cluster--node-p node)))
                    (concat user "@" node)
                  node)
                dir)))))))

(defun claude-cluster--here-label (here)
  "Prompt entry for HERE, a (NODE . DIR) from `claude-cluster--here'."
  (format "here     %s:%s" (or (car here) "This PC")
          (if (car here) (cdr here) (abbreviate-file-name (cdr here)))))

(defun claude-cluster--open-local-shell (dir &optional new)
  "Open (or switch to) a vterm on this PC in DIR; with NEW, always another."
  (let ((default-directory (file-name-as-directory (expand-file-name dir))))
    (vterm (if new (generate-new-buffer-name "*shell@local*") "*shell@local*"))))

(defun claude-cluster--open-shell (node &optional new dir)
  "Open (or switch to) a vterm ssh'd into NODE.
With NEW, always open another terminal (*shell@NODE*<2>, …).
A newly opened one starts in DIR, by default the home directory."
  (let* ((bufname (format "*shell@%s*" node))
         (existing (get-buffer bufname)))
    (when (and new existing (get-buffer-process existing))
      (setq bufname (generate-new-buffer-name bufname)
            existing nil))
    (if (and existing (get-buffer-process existing))
        (pop-to-buffer existing)
      (when existing (kill-buffer existing))
      (let* ((default-directory (expand-file-name "~/"))
             (remote (format "exec bash --rcfile <(printf '%%s\\n' %s) -i"
                             (shell-quote-argument
                              ;; last, so no startup file can cd away again
                              (concat claude-cluster--shell-rc
                                      (when dir
                                        (concat "\ncd -- " (claude-cluster--rquote dir)))))))
             (vterm-shell (format "ssh -t %s %s" (claude-cluster--host node)
                                  (shell-quote-argument remote)))
             (buf (vterm bufname)))
        ;; find-file / dired from this buffer browse the node, following cd
        (with-current-buffer buf
          (setq claude-cluster--shell-node node
                default-directory (claude-cluster--tramp-dir node (or dir "~"))))
        buf))))

(defun claude-cluster--node-ready (node)
  "Act on NODE per `claude-cluster-node-on-start'."
  (cl-pushnew node claude-cluster--known-nodes :test #'string=)
  (pcase claude-cluster-node-on-start
    ('shell (claude-cluster--open-shell node))
    ('dired (dired (claude-cluster--tramp-dir node "~"))))
  (message "Node %s is ready" node))

;;;###autoload
(defun claude-cluster-start-node ()
  "Allocate a node on a cluster with a holder job and open a shell on it.
The job runs `sleep infinity' until its time limit, so the node stays
yours; end it with `claude-cluster-end-job'.  Claude sessions can also be
started on it with `claude-cluster-new'."
  (interactive)
  (claude-cluster--start-node-on (claude-cluster--read-cluster "Start a node on ")))

(defun claude-cluster--start-node-on (cluster)
  (claude-cluster--ensure-login cluster)
  (let* ((args (claude-cluster--read-sbatch-args cluster))
         (jobid (claude-cluster--submit-job cluster args)))
    (message "Submitted job %s on %s (%s); waiting for a node…"
             jobid cluster (string-join args " "))
    (claude-cluster--wait-for-job cluster jobid #'claude-cluster--node-ready)))

;;;###autoload
(defvar claude-cluster-last-shell-target nil "Last choice in `claude-cluster-node-shell'.")
(with-eval-after-load 'savehist
  (add-to-list 'savehist-additional-variables 'claude-cluster-last-shell-target))

(defun claude-cluster-node-shell (&optional new)
  "Open a terminal on this PC, an ssh host (e.g. ngahere) or a cluster node.
The default, \"here\", opens a new one on the machine and in the directory
of the current buffer (a file, dired, terminal or Claude session).  The
other entries start in the home directory.
A cluster's nodes are listed only while you're logged in to it; when
you're not, a \"log in\" entry opens its 2FA login instead.  The last
entry allocates a new node, as `claude-cluster-start-node' does.
With a prefix argument NEW, open another terminal even if one is
already open there, instead of switching to it."
  (interactive "P")
  (let* ((pc "This PC")
         (here (claude-cluster--here))
         (here-label (and here (claude-cluster--here-label here)))
         (clusters (claude-cluster--names))
         (logged-in (claude-cluster--logged-in-clusters))
         (jobs (cl-loop for c in logged-in
                        nconc (ignore-errors (claude-cluster--running-jobs c))))
         (cands (append
                 (and here (list (cons here-label (cons 'here here))))
                 (list (cons pc 'local))
                 (cl-loop for c in clusters
                          unless (member c logged-in)
                          collect (cons (format "%-8s log in to %s to list your nodes"
                                                c (claude-cluster--login-host c))
                                        (cons 'login c)))
                 (mapcar (lambda (h) (cons (format "ssh      %s" h) h))
                         (claude-cluster--ssh-hosts))
                 (mapcar (lambda (j) (cons (claude-cluster--job-label j) (plist-get j :node)))
                         (cl-remove-if-not
                          (lambda (j) (claude-cluster--node-p (plist-get j :node)))
                          jobs))
                 (mapcar (lambda (c)
                           (cons (format "%-8s start a new node (CPU/GPU)…" c)
                                 (cons 'start c)))
                         clusters)))
         (default (cond (here here-label)
                        ((assoc claude-cluster-last-shell-target cands)
                         claude-cluster-last-shell-target)
                        (t pc)))
         (choice (completing-read (format "Terminal on (%s): " default)
                                  cands nil t nil nil default))
         (target (cdr (assoc choice cands))))
    (unless (consp target)
      (setq claude-cluster-last-shell-target choice))
    (pcase target
      (`(here nil . ,dir) (claude-cluster--open-local-shell dir t))
      (`(here ,node . ,dir) (claude-cluster--open-shell node t dir))
      ('local (claude-cluster--open-local-shell "~" new))
      (`(login . ,c) (claude-cluster--ensure-login c))
      (`(start . ,c) (claude-cluster--start-node-on c))
      (_ (claude-cluster--open-shell target new)))))

;;;###autoload
(defun claude-cluster-node-shell-new ()
  "Like `claude-cluster-node-shell', but always open another terminal."
  (interactive)
  (claude-cluster-node-shell t))

;;;; squeue buffer

(defcustom claude-cluster-squeue-format
  "%.10i %.9P %.30j %.2t %.10M %.10L %.4D %.4C %.8m %.16b %.5y %R"
  "Format passed to squeue -o for `claude-cluster-squeue'.
%y is the job's nice value.  Keep %R (node list or pending reason) last:
the buffer takes a job's node from the last field."
  :type 'string)

(defvar claude-cluster-squeue-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "g") #'claude-cluster-squeue-refresh)
    (define-key map (kbd "d") #'claude-cluster-squeue-cancel)
    (define-key map (kbd "t") #'claude-cluster-squeue-shell)
    (define-key map (kbd "n") #'claude-cluster-squeue-next)
    (define-key map (kbd "p") #'claude-cluster-squeue-prev)
    (define-key map (kbd "j") #'claude-cluster-squeue-next)
    (define-key map (kbd "k") #'claude-cluster-squeue-prev)
    (define-key map (kbd "<down>") #'claude-cluster-squeue-next)
    (define-key map (kbd "<up>") #'claude-cluster-squeue-prev)
    (define-key map (kbd "RET") #'claude-cluster-squeue-details)
    (define-key map (kbd "o") #'claude-cluster-squeue-log)
    (define-key map (kbd "e") #'claude-cluster-squeue-log-err)
    (define-key map (kbd "f") #'claude-cluster-squeue-find-log)
    map))

(define-derived-mode claude-cluster-squeue-mode special-mode "squeue"
  "Your Slurm jobs.
\\<claude-cluster-squeue-mode-map>
n / p (or j / k)  next / previous job
RET  job details (scontrol show job)
o    follow the job's output log      e  its error log
f    open the output log as a file    t  shell on the job's node
d    scancel                          g  refresh      q  quit"
  (setq truncate-lines t)
  (hl-line-mode 1))

(with-eval-after-load 'evil
  (evil-set-initial-state 'claude-cluster-squeue-mode 'emacs))

(defcustom claude-cluster-squeue-interval 2
  "Seconds between automatic refreshes of the *squeue* buffer (nil: never).
Refreshes only happen while the buffer is visible."
  :type '(choice integer (const nil)))

(defvar-local claude-cluster--squeue-timer nil)
(defvar-local claude-cluster--squeue-proc nil)

(defconst claude-cluster--squeue-other-states
  "PENDING,CONFIGURING,COMPLETING,SUSPENDED,REQUEUED,REQUEUE_HOLD,RESIZING,SIGNALING,STAGE_OUT,STOPPED,SPECIAL_EXIT"
  "Every non-running job state, for the second section.")

(defun claude-cluster-squeue-refresh (&optional _auto)
  "Re-run squeue for this buffer in the background: running jobs first."
  (interactive)
  (let ((buf (current-buffer))
        (fmt (shell-quote-argument claude-cluster-squeue-format)))
    (unless (process-live-p claude-cluster--squeue-proc)
      (setq claude-cluster--squeue-proc
            (let ((default-directory (expand-file-name "~/")))
              (make-process
               :name "squeue" :buffer (generate-new-buffer " *squeue-out*")
               :command (list "ssh" "-o" "BatchMode=yes" "-o" "ConnectTimeout=15"
                              (claude-cluster--login-host claude-cluster--squeue-cluster)
                              (format "squeue --me -t RUNNING -o %s; echo @@SPLIT@@; squeue --me -h -t %s -o %s"
                                      fmt claude-cluster--squeue-other-states fmt))
               :noquery t
               :sentinel
               (lambda (proc _event)
                 (unless (process-live-p proc)
                   (let ((out (with-current-buffer (process-buffer proc)
                                (string-trim-right (buffer-string)))))
                     (kill-buffer (process-buffer proc))
                     (when (buffer-live-p buf)
                       (with-current-buffer buf
                         (claude-cluster--squeue-render out))))))))))))

(defun claude-cluster--squeue-render (out)
  "Fill the buffer from squeue OUT (running part, @@SPLIT@@, the rest)."
  (let* ((inhibit-read-only t)
         (line (line-number-at-pos))
         (parts (split-string out "^@@SPLIT@@\n?"))
         (running (split-string (or (car parts) "") "\n" t))
         (header (car running))
         (others (string-trim (or (cadr parts) "") "\n+" "[ \t\n]+"))
         (job (car (claude-cluster--squeue-job-at-point)))
         (wins (get-buffer-window-list (current-buffer) nil t)))
    (erase-buffer)
    (insert (propertize (format "squeue on %s  %s%s   [n/p move  RET details  o/e log  t shell  d scancel  g  q]"
                                (claude-cluster--login-host claude-cluster--squeue-cluster)
                                (format-time-string "%T")
                                (if claude-cluster-squeue-interval
                                    (format " (every %ds)" claude-cluster-squeue-interval) ""))
                        'face 'font-lock-comment-face)
            "\n\n")
    (if (not (and header (string-match-p "JOBID" header)))
        (insert out "\n")             ; ssh/squeue error: show it as is
      (insert (propertize header 'face 'bold) "\n"
              (propertize "Running" 'face 'font-lock-keyword-face) "\n")
      (insert (if (cdr running)
                  (mapconcat #'claude-cluster--squeue-job-line (cdr running) "\n")
                "  (none)")
              "\n\n"
              (propertize "Pending / other" 'face 'font-lock-keyword-face) "\n"
              (if (string-empty-p others)
                  "  (none)"
                (mapconcat #'claude-cluster--squeue-job-line
                           (split-string others "\n" t) "\n"))
              "\n"))
    ;; Stay on the same job as the list reorders; else on the same line.
    (goto-char (point-min))
    (let ((m (and job (text-property-search-forward 'claude-cluster-job job #'equal))))
      (if m
          (goto-char (prop-match-beginning m))
        (goto-char (point-min))
        (forward-line (max 0 (1- line)))))
    ;; erase-buffer sent other windows' points to the top
    (dolist (w wins) (set-window-point w (point)))))

(defun claude-cluster--squeue-job-line (line)
  "LINE of squeue output, tagged with its job id and node (the last field)."
  (let ((fields (split-string line)))
    (if (and fields (string-match-p "\\`[0-9]" (car fields)))
        (propertize line 'claude-cluster-job (car fields)
                    'claude-cluster-node (car (last fields)))
      line)))

(defun claude-cluster--squeue-tick (buf)
  "Timer callback: refresh BUF if it's visible, stop if it's gone.
Only while the ssh master to the login node is up: without it every tick
would be a fresh login attempt (all night, if the buffer is left open)."
  (when (and (buffer-live-p buf) (get-buffer-window buf t))
    (with-current-buffer buf
      (if (claude-cluster--logged-in-p claude-cluster--squeue-cluster)
          (claude-cluster-squeue-refresh t)
        (claude-cluster--squeue-show-logged-out)))))

(defun claude-cluster--squeue-show-logged-out ()
  "Note in the header that auto-refresh is paused until you log in again."
  (let ((inhibit-read-only t)
        (note (propertize
               (format "Not logged in to %s: auto-refresh paused (log in, e.g. SPC a C t, then g)"
                       (claude-cluster--login-host claude-cluster--squeue-cluster))
               'face 'warning)))
    (save-excursion
      (goto-char (point-min))
      (unless (looking-at-p "Not logged in")
        (insert note "\n")))))

(defun claude-cluster--squeue-start-timer ()
  (when (timerp claude-cluster--squeue-timer)
    (cancel-timer claude-cluster--squeue-timer))
  (when claude-cluster-squeue-interval
    (setq claude-cluster--squeue-timer
          (run-at-time claude-cluster-squeue-interval claude-cluster-squeue-interval
                       #'claude-cluster--squeue-tick (current-buffer))))
  (add-hook 'kill-buffer-hook
            (lambda () (when (timerp claude-cluster--squeue-timer)
                         (cancel-timer claude-cluster--squeue-timer)))
            nil t))

(defun claude-cluster--squeue-job-at-point ()
  "Return (JOBID . NODE) for the job on this line, or nil."
  (let ((id (get-text-property (line-beginning-position) 'claude-cluster-job)))
    (when id
      (cons id (get-text-property (line-beginning-position) 'claude-cluster-node)))))

(defun claude-cluster--squeue-job-or-error ()
  (or (claude-cluster--squeue-job-at-point) (user-error "No job on this line")))

(defun claude-cluster-squeue-next (&optional n)
  "Move to the next job line (N times; backwards if N is negative)."
  (interactive "p")
  (let ((n (or n 1)) (start (point)))
    (dotimes (_ (abs n))
      (let ((pos (save-excursion
                   (catch 'found
                     (while (zerop (forward-line (if (> n 0) 1 -1)))
                       (when (claude-cluster--squeue-job-at-point)
                         (throw 'found (point))))
                     nil))))
        (if pos (goto-char pos)
          (goto-char start)
          (user-error (if (> n 0) "No more jobs" "No earlier jobs")))))))

(defun claude-cluster-squeue-prev (&optional n)
  "Move to the previous job line."
  (interactive "p")
  (claude-cluster-squeue-next (- (or n 1))))

;;;;; Job details and logs

(defun claude-cluster--job-info (cluster jobid)
  "scontrol's fields for JOBID on CLUSTER, as an alist of (KEY . VALUE)."
  (pcase-let ((`(,code . ,out)
               (claude-cluster--login
                cluster (format "scontrol show job -o %s"
                                (shell-quote-argument jobid)))))
    (unless (zerop code)
      (user-error "scontrol on %s: %s (finished jobs drop out of Slurm after a few minutes)"
                  cluster out))
    ;; one job per line; for an array, the first task's line
    (cl-loop for f in (split-string (car (split-string out "\n" t)) " " t)
             when (string-match "\\`\\([^=]+\\)=\\(.*\\)\\'" f)
             collect (cons (match-string 1 f) (match-string 2 f)))))

(defun claude-cluster--job-log-path (cluster jobid &optional err)
  "The output log of JOBID (its error log with ERR) on CLUSTER."
  (let* ((info (claude-cluster--job-info cluster jobid))
         (out (cdr (assoc "StdOut" info)))
         (errf (cdr (assoc "StdErr" info)))
         ;; empty StdErr: stderr goes to the output log
         (path (if (and err errf (not (string-empty-p errf))) errf out)))
    (when (or (null path) (string-empty-p path))
      (user-error "Slurm has no log path for job %s" jobid))
    (when (and err (equal path out))
      (message "Job %s writes stderr to its output log" jobid))
    path))

(defvar-local claude-cluster--log-cluster nil)
(defvar-local claude-cluster--log-path nil)
(defvar-local claude-cluster--log-job nil)

(defvar claude-cluster-log-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "g") #'claude-cluster-log-restart)
    (define-key map (kbd "f") #'claude-cluster-log-find-file)
    map))

(define-derived-mode claude-cluster-log-mode special-mode "slurm-log"
  "A job log followed with tail -F on the login node.
g restart the tail, f open the whole file over TRAMP, q quit.
New output scrolls the window while point is at the end."
  (setq truncate-lines nil))

(with-eval-after-load 'evil
  (evil-set-initial-state 'claude-cluster-log-mode 'emacs))

(defcustom claude-cluster-log-lines 2000
  "Lines of a job log shown before following new output."
  :type 'integer)

(defun claude-cluster--log-filter (proc string)
  "Append STRING, keeping windows that were at the end at the end."
  (when (buffer-live-p (process-buffer proc))
    (with-current-buffer (process-buffer proc)
      (let* ((inhibit-read-only t)
             (end (point-max))
             (at-end (cl-remove-if-not (lambda (w) (= (window-point w) end))
                                       (get-buffer-window-list nil nil t)))
             (follow (= (point) end)))
        (save-excursion
          (goto-char end)
          ;; tqdm-style progress bars redraw with \r: keep the last state
          (insert (replace-regexp-in-string "[^\n]*\r\\([^\n]\\)" "\\1" string)))
        (when follow (goto-char (point-max)))
        (dolist (w at-end) (set-window-point w (point-max)))))))

(defun claude-cluster--log-start ()
  "(Re)start following this buffer's log."
  (let ((inhibit-read-only t)
        (default-directory (expand-file-name "~/")))
    (when-let* ((p (get-buffer-process (current-buffer)))) (delete-process p))
    (erase-buffer)
    (make-process
     :name (format "slurm-log-%s" claude-cluster--log-job)
     :buffer (current-buffer)
     :command (list "ssh" "-T" "-o" "BatchMode=yes" "-o" "ConnectTimeout=15"
                    (claude-cluster--login-host claude-cluster--log-cluster)
                    (format "tail -n %d -F %s" claude-cluster-log-lines
                            (shell-quote-argument claude-cluster--log-path)))
     :connection-type 'pipe
     :noquery t
     :filter #'claude-cluster--log-filter
     :sentinel (lambda (proc event)
                 (when (buffer-live-p (process-buffer proc))
                   (with-current-buffer (process-buffer proc)
                     (let ((inhibit-read-only t))
                       (save-excursion
                         (goto-char (point-max))
                         (insert (propertize (format "\n[tail %s; g to restart]\n"
                                                     (string-trim event))
                                             'face 'warning))))))))))

(defun claude-cluster--open-log (cluster jobid path)
  "Follow PATH (JOBID's log on CLUSTER) in a buffer."
  (let ((buf (get-buffer-create
              (format "*slurm-log %s %s %s*" cluster jobid (file-name-nondirectory path)))))
    (with-current-buffer buf
      (unless (derived-mode-p 'claude-cluster-log-mode) (claude-cluster-log-mode))
      (setq default-directory (expand-file-name "~/")
            claude-cluster--log-cluster cluster
            claude-cluster--log-job jobid
            claude-cluster--log-path path)
      (unless (process-live-p (get-buffer-process buf))
        (claude-cluster--log-start))
      (goto-char (point-max)))
    (pop-to-buffer buf)))

(defun claude-cluster-log-restart ()
  "Restart following the log (e.g. after the connection dropped)."
  (interactive)
  (claude-cluster--log-start))

(defun claude-cluster-log-find-file ()
  "Open this log as a file over TRAMP via the login node (searchable, static)."
  (interactive)
  (find-file (format "/ssh:%s:%s"
                     (claude-cluster--login-host claude-cluster--log-cluster)
                     claude-cluster--log-path)))

(defun claude-cluster--squeue-show-log (err)
  (let* ((job (claude-cluster--squeue-job-or-error))
         (cluster claude-cluster--squeue-cluster))
    (claude-cluster--open-log
     cluster (car job) (claude-cluster--job-log-path cluster (car job) err))))

(defun claude-cluster-squeue-log ()
  "Follow the output log of the job on this line."
  (interactive)
  (claude-cluster--squeue-show-log nil))

(defun claude-cluster-squeue-log-err ()
  "Follow the error log of the job on this line."
  (interactive)
  (claude-cluster--squeue-show-log t))

(defun claude-cluster-squeue-find-log ()
  "Open the output log of the job on this line as a file over TRAMP."
  (interactive)
  (let* ((job (claude-cluster--squeue-job-or-error))
         (cluster claude-cluster--squeue-cluster))
    (find-file (format "/ssh:%s:%s" (claude-cluster--login-host cluster)
                       (claude-cluster--job-log-path cluster (car job))))))

(defvar-local claude-cluster--details-job nil)

(defvar claude-cluster-job-details-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "g") #'claude-cluster-job-details-refresh)
    (define-key map (kbd "o") #'claude-cluster-job-details-log)
    (define-key map (kbd "e") #'claude-cluster-job-details-log-err)
    map))

(define-derived-mode claude-cluster-job-details-mode special-mode "slurm-job"
  "scontrol show job.  o output log, e error log, g refresh, q quit."
  (setq truncate-lines nil))

(with-eval-after-load 'evil
  (evil-set-initial-state 'claude-cluster-job-details-mode 'emacs))

(defun claude-cluster-job-details-refresh ()
  "Show the job's scontrol fields again."
  (interactive)
  (pcase-let* ((`(,cluster . ,jobid) claude-cluster--details-job)
               (`(,code . ,out)
                (claude-cluster--login
                 cluster (format "scontrol show job %s" (shell-quote-argument jobid))))
               (inhibit-read-only t))
    (erase-buffer)
    (insert (propertize (format "Job %s on %s  %s   [o output log  e error log  g refresh  q quit]"
                                jobid cluster (format-time-string "%T"))
                        'face 'font-lock-comment-face)
            "\n\n"
            (if (zerop code) out (format "scontrol failed: %s" out))
            "\n")
    ;; field names stand out
    (goto-char (point-min))
    (while (re-search-forward "\\(?:^\\| \\)\\([A-Za-z:]+\\)=" nil t)
      (put-text-property (match-beginning 1) (match-end 1) 'face 'font-lock-variable-name-face))
    (goto-char (point-min))))

(defun claude-cluster-job-details-log ()
  "Follow this job's output log."
  (interactive)
  (pcase-let ((`(,cluster . ,jobid) claude-cluster--details-job))
    (claude-cluster--open-log cluster jobid (claude-cluster--job-log-path cluster jobid))))

(defun claude-cluster-job-details-log-err ()
  "Follow this job's error log."
  (interactive)
  (pcase-let ((`(,cluster . ,jobid) claude-cluster--details-job))
    (claude-cluster--open-log cluster jobid (claude-cluster--job-log-path cluster jobid t))))

(defun claude-cluster-squeue-details ()
  "Show scontrol's details of the job on this line."
  (interactive)
  (let* ((job (claude-cluster--squeue-job-or-error))
         (cluster claude-cluster--squeue-cluster)
         (buf (get-buffer-create (format "*slurm-job %s %s*" cluster (car job)))))
    (with-current-buffer buf
      (claude-cluster-job-details-mode)
      (setq default-directory (expand-file-name "~/")
            claude-cluster--details-job (cons cluster (car job)))
      (claude-cluster-job-details-refresh))
    (pop-to-buffer buf)))

(defun claude-cluster-squeue-cancel ()
  "scancel the job on this line."
  (interactive)
  (let ((job (claude-cluster--squeue-job-or-error)))
    (when (yes-or-no-p (format "scancel %s? " (car job)))
      (claude-cluster--login claude-cluster--squeue-cluster
                             (format "scancel %s" (shell-quote-argument (car job))))
      (claude-cluster-squeue-refresh))))

(defun claude-cluster-squeue-shell (&optional new)
  "Open a shell on the node of the running job on this line.
With a prefix argument NEW, open another one even if a shell there is open."
  (interactive "P")
  (let ((job (claude-cluster--squeue-job-at-point)))
    (unless (and job (claude-cluster--node-p (cdr job)))
      (user-error "No running single-node job on this line"))
    (claude-cluster--open-shell (cdr job) new)))

;;;###autoload
(defun claude-cluster-squeue (cluster)
  "Show your Slurm jobs on CLUSTER (squeue --me) in a buffer."
  (interactive (list (claude-cluster--read-cluster "squeue on ")))
  (claude-cluster--ensure-login cluster)
  (let ((buf (get-buffer-create (format "*squeue %s*" cluster))))
    (with-current-buffer buf
      (unless (derived-mode-p 'claude-cluster-squeue-mode)
        (claude-cluster-squeue-mode)
        (insert "Loading squeue…\n"))
      ;; after the mode, which resets buffer-local variables
      (setq claude-cluster--squeue-cluster cluster)
      ;; A new buffer inherits the current buffer's directory; opened from a
      ;; cluster session that is a TRAMP path, and every 2s redisplay (mode
      ;; line, projectile) then went over ssh to the node, pinning the CPU.
      (setq default-directory (expand-file-name "~/"))
      (claude-cluster--squeue-start-timer)
      (claude-cluster-squeue-refresh))
    (pop-to-buffer buf)))

;;;; Bringing sessions back after an Emacs restart
;;
;; Every Claude started from Emacs gets CLAUDE_EMACS_TAG, a stable name
;; for "this session": where it runs (an ssh host, or the cluster's :where,
;; e.g. "cluster" for Mila or "cluster:lynx", so a cluster session keeps
;; its tag when it moves to another node), its tmux
;; session name and its directory; locally, the project root.  A
;; SessionStart hook, loaded with --settings, writes the conversation id to
;; ~/.claude/emacs-sessions/TAG on the machine running Claude, and rewrites
;; it after /clear or /resume, so it always names the live conversation.
;;
;; When Emacs exits, the open Claude buffers are listed in
;; `claude-cluster-sessions-file' (no ssh at exit: ids are read later).  At
;; startup `claude-cluster-restore-sessions' offers them back: tmux
;; sessions still alive are reattached; the rest start again with
;; --resume ID (--continue if no id was recorded).  Cluster sessions wait
;; until you're logged in, ssh hosts until an ssh master is up; run
;; M-x claude-cluster-restore-sessions again then.

(defconst claude-cluster--hook-script-path "$HOME/.claude/emacs-session-hook.sh")
(defconst claude-cluster--hook-settings-path "$HOME/.claude/emacs-session-settings.json")

(defconst claude-cluster--hook-script
  "#!/bin/sh
# Written by claude-cluster.el: records this Claude session's id for Emacs.
[ -n \"$CLAUDE_EMACS_TAG\" ] || exit 0
d=\"$HOME/.claude/emacs-sessions\"
mkdir -p \"$d\" || exit 0
id=$(tr -d '\\n' | sed -n 's/.*\"session_id\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p')
[ -n \"$id\" ] && printf '%s\\n' \"$id\" > \"$d/$CLAUDE_EMACS_TAG\"
exit 0
")

(defconst claude-cluster--hook-settings
  (concat "{\"hooks\":{\"SessionStart\":[{\"hooks\":[{\"type\":\"command\","
          "\"command\":\"sh \\\"" claude-cluster--hook-script-path "\\\"\"}]}]}}\n"))

(defvar claude-cluster-sessions-file
  (expand-file-name "claude-sessions.eld"
                    (if (boundp 'spacemacs-cache-directory)
                        spacemacs-cache-directory
                      user-emacs-directory))
  "Where the Claude sessions open at exit are listed.")

(defvar claude-cluster--pending 'unread
  "Saved sessions not yet reopened or dismissed.")

(defun claude-cluster--cluster-where (cluster)
  (or (claude-cluster--get cluster :where) (concat "cluster:" cluster)))

(defun claude-cluster--where (node)
  (let ((c (claude-cluster--node-cluster node)))
    (if c (claude-cluster--cluster-where c) node)))

(defun claude-cluster--where-cluster (where)
  "The cluster whose sessions are tagged WHERE, or nil for local / ssh hosts."
  (cl-find where (claude-cluster--names)
           :key #'claude-cluster--cluster-where :test #'equal))

(defun claude-cluster--tag (where session dir)
  "Stable CLAUDE_EMACS_TAG for SESSION in DIR on WHERE."
  (concat "emacs-" (substring (md5 (format "%s|%s|%s" where session dir)) 0 16)))

(defun claude-cluster--claude-cmd (program tag &optional resume)
  "Shell command running PROGRAM (claude) tagged TAG, with the id hook.
RESUME is t for --continue or a session id for --resume."
  (concat "env CLAUDE_EMACS_TAG=" tag " " program
          " --settings \"" claude-cluster--hook-settings-path "\""
          (cond ((stringp resume) (concat " --resume " (shell-quote-argument resume)))
                (resume " --continue"))))

(defun claude-cluster--install-hook-sh ()
  "Remote shell snippet that writes the hook script and its settings file."
  (format "mkdir -p \"$HOME/.claude\" && printf '%%s' %s > \"%s\" && printf '%%s' %s > \"%s\"; "
          (shell-quote-argument claude-cluster--hook-script) claude-cluster--hook-script-path
          (shell-quote-argument claude-cluster--hook-settings) claude-cluster--hook-settings-path))

(defun claude-cluster--install-hook-local ()
  (dolist (f (list (cons claude-cluster--hook-script-path claude-cluster--hook-script)
                   (cons claude-cluster--hook-settings-path claude-cluster--hook-settings)))
    (let ((file (substitute-in-file-name (car f))))
      (unless (and (file-readable-p file)
                   (equal (with-temp-buffer (insert-file-contents file) (buffer-string))
                          (cdr f)))
        (make-directory (file-name-directory file) t)
        (write-region (cdr f) nil file nil 'silent)))))

(defun claude-cluster--tag-local-run (orig &rest args)
  "Around `claude-code-run': tag the local Claude and load the id hook."
  (let* ((root (claude-code-normalize-project-root (projectile-project-root)))
         (claude-code-executable
          (claude-cluster--claude-cmd claude-code-executable
                                      (claude-cluster--tag "local" "" root))))
    (claude-cluster--install-hook-local)
    (apply orig args)))

(advice-add 'claude-code-run :around #'claude-cluster--tag-local-run)

(defun claude-cluster--entry-tag (e)
  (claude-cluster--tag (plist-get e :where) (plist-get e :session) (plist-get e :dir)))

(defun claude-cluster--entry-label (e)
  (if (equal (plist-get e :where) "local")
      (format "local %s%s" (plist-get e :dir)
              (if (equal (plist-get e :session) "") ""
                (format " <%s>" (plist-get e :session))))
    (format "%s on %s" (plist-get e :session) (plist-get e :node))))

(defun claude-cluster--entry-buffer (e)
  "E's buffer if it is open with a live process."
  (let ((b (get-buffer (if (equal (plist-get e :where) "local")
                           (claude-cluster--local-buffer-name
                            (plist-get e :dir) (plist-get e :session))
                         (claude-cluster--buffer-name (plist-get e :node)
                                                      (plist-get e :session))))))
    (and b (process-live-p (get-buffer-process b)) b)))

(defun claude-cluster--open-sessions ()
  "The Claude buffers open now, as saved entries."
  (cl-loop for b in (buffer-list)
           for name = (buffer-name b)
           for node = (buffer-local-value 'claude-cluster--node b)
           if node
           collect (list :where (claude-cluster--where node) :node node
                         :session (buffer-local-value 'claude-cluster--session b)
                         :dir (buffer-local-value 'claude-cluster--dir b))
           else if (and (string-match "\\`\\*claude:\\(.+\\)\\*\\(?:<\\([0-9]+\\)>\\)?\\'" name)
                        (process-live-p (get-buffer-process b)))
           collect (list :where "local" :session (or (match-string 2 name) "")
                         :dir (match-string 1 name))))

(defun claude-cluster--pending-sessions ()
  (when (eq claude-cluster--pending 'unread)
    (setq claude-cluster--pending
          (ignore-errors
            (with-temp-buffer
              (insert-file-contents claude-cluster-sessions-file)
              (read (current-buffer))))))
  claude-cluster--pending)

(defun claude-cluster--save-sessions ()
  "List the open Claude sessions, plus saved ones not dealt with yet."
  (let ((all (cl-remove-duplicates
              (append (claude-cluster--open-sessions) (claude-cluster--pending-sessions))
              :test #'equal :key #'claude-cluster--entry-tag :from-end t)))
    (if (null all)
        (when (file-exists-p claude-cluster-sessions-file)
          (delete-file claude-cluster-sessions-file))
      (with-temp-file claude-cluster-sessions-file
        (let ((print-length nil) (print-level nil))
          (prin1 all (current-buffer)))))))

(add-hook 'kill-emacs-hook #'claude-cluster--save-sessions)

(defun claude-cluster--parse-id (s)
  (and s (string-match "\\([0-9a-f]\\{8\\}\\(?:-[0-9a-f]\\{4\\}\\)\\{3\\}-[0-9a-f]\\{12\\}\\)[ \t\n\r]*\\'" s)
       (match-string 1 s)))

(defun claude-cluster--remote-id (host tag)
  "Conversation id recorded for TAG on HOST, or nil."
  (pcase-let ((`(,code . ,out)
               (claude-cluster--ssh
                host (format "cat \"$HOME/.claude/emacs-sessions/%s\" 2>/dev/null" tag))))
    (and (zerop code) (claude-cluster--parse-id out))))

(defun claude-cluster--restore-local (e)
  (let* ((dir (plist-get e :dir))
         (file (expand-file-name (claude-cluster--entry-tag e)
                                 (substitute-in-file-name "$HOME/.claude/emacs-sessions")))
         (id (and (file-readable-p file)
                  (claude-cluster--parse-id
                   (with-temp-buffer (insert-file-contents file) (buffer-string))))))
    (if (not (file-directory-p (expand-file-name dir)))
        (message "Not reopening Claude in %s: the directory is gone" dir)
      (claude-cluster--start-local dir (plist-get e :session) (or id t)))))

(defun claude-cluster--restore-moved (cluster e id jobs)
  "E's node no longer runs a job: ask where to resume it.
Return non-nil once E is dealt with (resumed or dismissed)."
  (let* ((session (plist-get e :session)) (dir (plist-get e :dir))
         (cands (append
                 (mapcar (lambda (j)
                           (cons (claude-cluster--job-label j) (plist-get j :node)))
                         jobs)
                 (list (cons (format "+ New job on %s…" cluster) 'new)
                       (cons "Later (ask again next time)" 'later)
                       (cons "Forget it" 'forget))))
         (choice (cdr (assoc (completing-read
                              (format "%s's node %s has no job now; resume it on: "
                                      session (plist-get e :node))
                              cands nil t)
                             cands))))
    (pcase choice
      ('later nil)
      ('forget t)
      ('new
       (let ((jobid (claude-cluster--submit-job
                     cluster (claude-cluster--read-sbatch-args cluster))))
         (message "Submitted job %s on %s for %s; it will open when the job starts"
                  jobid cluster session)
         (claude-cluster--wait-for-job
          cluster jobid (lambda (n) (claude-cluster--open n session dir (or id t) t)))
         t))
      (node (claude-cluster--open node session dir (or id t) t) t))))

;;;###autoload
(defun claude-cluster-restore-sessions ()
  "Offer to bring back the Claude sessions that were open when Emacs exited.
Live tmux sessions are reattached; others resume their conversation.
Sessions on hosts that can't be reached yet stay listed for next time."
  (interactive)
  (let ((entries (cl-remove-if #'claude-cluster--entry-buffer
                               (claude-cluster--pending-sessions))))
    (cond
     ((null entries)
      (setq claude-cluster--pending nil)
      (when (called-interactively-p 'any)
        (message "No Claude sessions waiting to be reopened")))
     ((not (y-or-n-p (format "Reopen %d Claude session%s from last time (%s)? "
                             (length entries) (if (cdr entries) "s" "")
                             (mapconcat #'claude-cluster--entry-label entries ", "))))
      (setq claude-cluster--pending nil))
     (t
      ;; per-cluster caches: (CLUSTER . LOGGED-IN) and (CLUSTER . JOBS)
      (let ((logged-in nil) (jobs nil) waiting (n 0))
        (dolist (e entries)
          (let* ((where (plist-get e :where)) (tag (claude-cluster--entry-tag e))
                 (node (plist-get e :node)) (session (plist-get e :session))
                 (dir (plist-get e :dir))
                 (cluster (claude-cluster--where-cluster where))
                 (settled
                  (condition-case err
                      (cond
                       ((equal where "local")
                        (claude-cluster--restore-local e) t)
                       ((null cluster)
                        (when (zerop (let ((default-directory (expand-file-name "~/")))
                                       (call-process "ssh" nil nil nil "-O" "check" node)))
                          (claude-cluster--open
                           node session dir (or (claude-cluster--remote-id node tag) t) t)
                          t))
                       (t
                        (unless (assoc cluster logged-in)
                          (push (cons cluster (claude-cluster--logged-in-p cluster))
                                logged-in))
                        (when (cdr (assoc cluster logged-in))
                          (unless (assoc cluster jobs)
                            (push (cons cluster (claude-cluster--running-jobs cluster)) jobs))
                          ;; home is shared, so the login node has the id file
                          (let ((id (claude-cluster--remote-id
                                     (claude-cluster--login-host cluster) tag))
                                (cjobs (cdr (assoc cluster jobs))))
                            (if (cl-find node cjobs :key (lambda (j) (plist-get j :node))
                                         :test #'equal)
                                (progn (claude-cluster--open node session dir (or id t) t) t)
                              (claude-cluster--restore-moved cluster e id cjobs))))))
                    (error (message "Could not reopen %s: %s"
                                    (claude-cluster--entry-label e)
                                    (error-message-string err))
                           nil))))
            (if settled
                (progn
                  (setq claude-cluster--pending (delete e claude-cluster--pending))
                  (when (claude-cluster--entry-buffer e) (setq n (1+ n))))
              (push (claude-cluster--entry-label e) waiting))))
        (message "%s%s"
                 (if (> n 0) (format "Reopened %d Claude session%s (SPC a C l to pick one).  "
                                     n (if (= n 1) "" "s"))
                   "")
                 (if waiting
                     (format "Not yet: %s (not connected, or Later); M-x claude-cluster-restore-sessions to retry"
                             (string-join (nreverse waiting) ", "))
                   "")))))))

(provide 'claude-cluster)
;;; claude-cluster.el ends here
