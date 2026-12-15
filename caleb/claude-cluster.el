;;; claude-cluster.el --- Manage Claude Code sessions on a Slurm cluster -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; Run Claude Code on cluster compute nodes, inside tmux, and drive it
;; from Emacs vterm buffers.
;;
;; Model:
;;   - Each session = a tmux session on a compute node, on a dedicated
;;     tmux socket (`claude-cluster-tmux-socket'), running `claude' in a
;;     login shell in the chosen directory.
;;   - The Emacs buffer *claude@NODE:NAME* is just an ssh+tmux attach.
;;     Killing the buffer (or losing the network) only DETACHES; Claude
;;     keeps running until the Slurm job ends.
;;   - Nodes come from your running Slurm jobs, or a new "holder" CPU job
;;     (`sleep infinity') submitted with `claude-cluster-sbatch-args'.
;;   - Conversations live in ~/.claude on the shared home filesystem, so
;;     after a job ends you start a new session in the same directory and
;;     answer "continue" to pick the conversation back up.
;;
;; Commands:
;;   claude-cluster-new           start (or reattach) a session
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

(defcustom claude-cluster-login-host "mila"
  "SSH host alias for the cluster login node (from ~/.ssh/config)."
  :type 'string)

(defcustom claude-cluster-node-domain ".server.mila.quebec"
  "Suffix appended to a node name to get its ssh host."
  :type 'string)

(defcustom claude-cluster-claude-command "claude"
  "Command typed into the tmux session to start Claude Code."
  :type 'string)

(defcustom claude-cluster-tmux-socket "claude"
  "tmux socket name (-L) used for Claude sessions, separate from your own tmux."
  :type 'string)

(defcustom claude-cluster-job-name "claude-holder"
  "Slurm job name for holder jobs submitted by `claude-cluster-new'."
  :type 'string)

(defcustom claude-cluster-sbatch-args
  '("--partition=long-cpu" "--cpus-per-task=4" "--mem=16G" "--time=12:00:00")
  "Extra sbatch arguments for new holder jobs."
  :type '(repeat string))

(defcustom claude-cluster-node-presets
  '(("CPU   4 cores, 16G, 12h"
     "--partition=long-cpu" "--cpus-per-task=4" "--mem=16G" "--time=12:00:00")
    ("GPU   1 GPU, 4 cores, 32G, 12h"
     "--partition=long" "--gres=gpu:1" "--cpus-per-task=4" "--mem=32G" "--time=12:00:00")
    ("GPU   1 GPU, 4 cores, 32G, 2h (unkillable)"
     "--partition=unkillable" "--gres=gpu:1" "--cpus-per-task=4" "--mem=32G" "--time=2:00:00"))
  "Resource presets offered when allocating a node: (LABEL . SBATCH-ARGS).
A \"Custom…\" choice that asks for the sbatch arguments is always added."
  :type '(alist :key-type string :value-type (repeat string)))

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
(defvar tramp-use-ssh-controlmaster-options)

(defvar-local claude-cluster--node nil)
(defvar-local claude-cluster--session nil)
(defvar-local claude-cluster--dir nil)

(with-eval-after-load 'savehist
  (dolist (v '(claude-cluster-dir-history claude-cluster-host-dirs
               claude-cluster-last-target claude-cluster-last-preset
               claude-cluster-custom-sbatch-args))
    (add-to-list 'savehist-additional-variables v)))

;;;; ssh helpers

(defun claude-cluster--node-p (name)
  "Non-nil if NAME is a cluster compute node like cn-h002."
  (string-match-p "\\`cn-[a-z][0-9]+\\'" name))

(defun claude-cluster--host (node)
  "ssh host for NODE: cluster nodes get the domain, others are ssh aliases."
  (if (claude-cluster--node-p node) (concat node claude-cluster-node-domain) node))

(defun claude-cluster--logged-in-p ()
  (let ((default-directory (expand-file-name "~/")))
    (zerop (call-process "ssh" nil nil nil "-O" "check" claude-cluster-login-host))))

(defun claude-cluster--ssh-hosts ()
  "Concrete Host aliases from ~/.ssh/config, minus cluster ones."
  (let ((f (expand-file-name "~/.ssh/config")) hosts)
    (when (file-readable-p f)
      (with-temp-buffer
        (insert-file-contents f)
        (goto-char (point-min))
        (while (re-search-forward "^[ \t]*Host[ \t]+\\(.*\\)$" nil t)
          (dolist (h (split-string (match-string 1)))
            (unless (or (string-match-p "[*?!]" h)
                        (string-prefix-p claude-cluster-login-host h)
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

(defun claude-cluster--login (cmd &optional input)
  (claude-cluster--ssh claude-cluster-login-host cmd input))

(defun claude-cluster--ensure-login ()
  "Make sure an authenticated ssh master to the login node exists.
If not, open a vterm where you can do the 2FA, and abort."
  (unless (claude-cluster--logged-in-p)
    (let ((default-directory (expand-file-name "~/"))
          (vterm-shell (format "ssh -fN %s" claude-cluster-login-host)))
      (vterm "*cluster login*"))
    (user-error "Log in to %s in the *cluster login* buffer, then run this again"
                claude-cluster-login-host)))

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

(defun claude-cluster--running-jobs ()
  "Return running jobs as a list of plists (:node :id :name :left)."
  (pcase-let ((`(,code . ,out)
               (claude-cluster--login "squeue --me -h -t R -o '%N|%i|%j|%L'")))
    (unless (zerop code) (user-error "squeue failed: %s" out))
    (cl-loop for line in (split-string out "\n" t)
             for (node id name left) = (split-string line "|")
             ;; skip stray non-squeue lines (ssh warnings, banners) and
             ;; multi-node allocations like cn-a[001-002]
             unless (or (null left) (string-match-p "[][,]" node))
             collect (list :node node :id id :name name :left left))))

(defun claude-cluster--submit-job (&optional args)
  "Submit a holder job with sbatch ARGS; return its job id.
ARGS defaults to `claude-cluster-sbatch-args'."
  (pcase-let ((`(,code . ,out)
               (claude-cluster--login
                (format "sbatch --parsable --job-name=%s %s --wrap 'sleep infinity'"
                        claude-cluster-job-name
                        (mapconcat #'shell-quote-argument
                                   (or args claude-cluster-sbatch-args) " ")))))
    (unless (zerop code) (user-error "sbatch failed: %s" out))
    (car (split-string out ";"))))

(defun claude-cluster--read-sbatch-args ()
  "Pick a preset from `claude-cluster-node-presets' and return its sbatch args."
  (let* ((custom "Custom…")
         (cands (append (mapcar #'car claude-cluster-node-presets) (list custom)))
         (default (if (member claude-cluster-last-preset cands)
                      claude-cluster-last-preset (car cands)))
         (choice (completing-read (format "Resources (%s): " default)
                                  cands nil t nil nil default)))
    (setq claude-cluster-last-preset choice)
    (if (equal choice custom)
        (let ((str (read-string "sbatch args: "
                                (or claude-cluster-custom-sbatch-args
                                    (string-join claude-cluster-sbatch-args " ")))))
          (setq claude-cluster-custom-sbatch-args str)
          (split-string-and-unquote str))
      (cdr (assoc choice claude-cluster-node-presets)))))

(defcustom claude-cluster-wait-interval 30
  "Seconds between checks while a new holder job waits for a node."
  :type 'integer)

(defun claude-cluster--wait-for-job (jobid callback &optional start)
  "Poll JOBID in the background until it runs, then call CALLBACK with its node.
Each check is an asynchronous ssh to the login node, so Emacs never blocks."
  (let ((start (or start (float-time)))
        (default-directory (expand-file-name "~/")))
    (make-process
     :name (format "squeue-wait-%s" jobid)
     :buffer (generate-new-buffer " *claude-cluster-wait*")
     :command (list "ssh" "-q" "-o" "BatchMode=yes" "-o" "ConnectTimeout=15"
                    claude-cluster-login-host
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
                           #'claude-cluster--wait-for-job jobid callback start))
             (_ (message "Job %s did not start (state: %s)" jobid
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
  (if claude-cluster--node (buffer-name) (funcall orig)))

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
        (d (claude-cluster--rquote dir))
        (c (shell-quote-argument cmd)))
    (concat
     (claude-cluster--install-hook-sh)
     "if command -v tmux >/dev/null 2>&1; then "
     (format "[ -f \"%s\" ] || { mkdir -p \"$HOME/.config/tmux\"; printf '%%s' %s > \"%s\"; }; "
             conf (shell-quote-argument claude-cluster--tmux-conf) conf)
     (format "%s has-session -t %s 2>/dev/null || { %s new-session -d -s %s -c %s && %s send-keys -t %s %s Enter; }; "
             tm s tm s d tm s c)
     (format "exec %s attach -t %s; " tm s)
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

(defun claude-cluster--all-sessions ()
  "Sessions on holder-job nodes and nodes we've used."
  (let* ((jobs (claude-cluster--running-jobs))
         (running (mapcar (lambda (j) (plist-get j :node)) jobs))
         (nodes (cl-remove-duplicates
                 (append
                  (cl-loop for j in jobs
                           when (equal (plist-get j :name) claude-cluster-job-name)
                           collect (plist-get j :node))
                  (cl-remove-if-not (lambda (n) (member n running))
                                    claude-cluster--known-nodes))
                 :test #'string=)))
    (setq claude-cluster--known-nodes
          (cl-remove-if-not (lambda (n) (member n running)) claude-cluster--known-nodes))
    (cl-mapcan #'claude-cluster--node-sessions nodes)))

(defun claude-cluster--read-session (prompt)
  (claude-cluster--ensure-login)
  (let* ((sessions (claude-cluster--all-sessions))
         (cands (mapcar (lambda (s)
                          (cons (format "%-10s %-24s %s"
                                        (plist-get s :node)
                                        (plist-get s :session)
                                        (plist-get s :dir))
                                s))
                        sessions)))
    (unless cands (user-error "No cluster Claude sessions running"))
    (cdr (assoc (completing-read prompt cands nil t) cands))))

(defun claude-cluster--read-dir (&optional host)
  "Pick a directory on HOST with the (Helm) file browser over TRAMP.
HOST defaults to the cluster login node (home is shared, so the path is
valid on every compute node).  Returns the path without the TRAMP prefix."
  (let* ((host (or host claude-cluster-login-host))
         (cluster (equal host claude-cluster-login-host)))
    (when cluster
      (claude-cluster--ensure-login))   ; never let TRAMP prompt for 2FA itself
    (let ((dir (claude-cluster--read-dir-1
                host (if cluster
                         (car claude-cluster-dir-history)
                       (alist-get host claude-cluster-host-dirs nil nil #'equal)))))
      (if cluster
          (setq claude-cluster-dir-history
                (cons dir (delete dir claude-cluster-dir-history)))
        (setf (alist-get host claude-cluster-host-dirs nil nil #'equal) dir))
      dir)))

(defun claude-cluster--read-dir-1 (host last)
  (require 'tramp-sh)
  (setq tramp-use-ssh-controlmaster-options nil)
  (let* ((prefix (format "/ssh:%s:" host))
         (start (concat prefix (file-name-as-directory (or last "~"))))
         (picked (read-directory-name "Run Claude in: " start nil t))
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
(defun claude-cluster-new ()
  "Start a Claude Code session: on this PC, an ssh host, or the cluster.
With a prefix argument, a local session asks for Claude CLI options."
  (interactive)
  (let* ((cluster "Mila cluster (compute node)")
         (pc "This PC")
         (cands (append (list pc) (claude-cluster--ssh-hosts) (list cluster)))
         (default (if (member claude-cluster-last-target cands)
                      claude-cluster-last-target pc))
         (target (completing-read (format "Run Claude on (%s): " default)
                                  cands nil t nil nil default)))
    (setq claude-cluster-last-target target)
    (cond ((equal target pc) (claude-cluster--new-local))
          ((equal target cluster) (claude-cluster--new-cluster))
          (t (claude-cluster--new-on-host target)))))

(defvar claude-cluster-local-dir nil "Last local directory used.")
(with-eval-after-load 'savehist
  (add-to-list 'savehist-additional-variables 'claude-cluster-local-dir))

(defun claude-cluster--new-local ()
  "Pick a local directory with Helm and start the usual claude-code session."
  (let ((dir (read-directory-name "Run Claude in: "
                                  (file-name-as-directory
                                   (or claude-cluster-local-dir "~"))
                                  nil t)))
    (setq claude-cluster-local-dir (directory-file-name (abbreviate-file-name dir)))
    (let ((default-directory (file-name-as-directory (expand-file-name dir))))
      (claude-code-run))))

(defun claude-cluster--read-session-name (dir)
  (let* ((default-name (replace-regexp-in-string
                        "[^A-Za-z0-9_-]" "-"
                        (file-name-nondirectory (directory-file-name dir))))
         (s (replace-regexp-in-string
             "[^A-Za-z0-9_-]" "-"
             (read-string (format "Session name (%s): " default-name)
                          nil nil default-name))))
    (if (string-match-p "[A-Za-z0-9]" s) s "claude")))

(defun claude-cluster--new-on-host (host)
  "Start (or reattach) a tmux Claude session on ssh HOST."
  (let* ((dir (claude-cluster--read-dir host))
         (session (claude-cluster--read-session-name dir))
         (continue (y-or-n-p "Continue the last conversation in this directory? ")))
    (claude-cluster--open host session dir continue)))

(defun claude-cluster--new-cluster ()
  "Start a Claude Code session on a cluster node (or reattach to one)."
  (claude-cluster--ensure-login)
  (let* ((jobs (claude-cluster--running-jobs))
         (new-label "+ New job…")
         (cands (cons (cons new-label nil)
                      (mapcar (lambda (j)
                                (cons (format "%-10s %-8s %-30s %s left"
                                              (plist-get j :node) (plist-get j :id)
                                              (truncate-string-to-width (plist-get j :name) 30)
                                              (plist-get j :left))
                                      (plist-get j :node)))
                              jobs)))
         (node (cdr (assoc (completing-read "Node: " cands nil t) cands)))
         (sbatch-args (unless node (claude-cluster--read-sbatch-args)))
         (dir (claude-cluster--read-dir))
         (session (claude-cluster--read-session-name dir))
         (continue (y-or-n-p "Continue the last conversation in this directory? ")))
    (if node
        (claude-cluster--open node session dir continue)
      (let ((jobid (claude-cluster--submit-job sbatch-args)))
        (message "Submitted job %s; waiting for a node…" jobid)
        (claude-cluster--wait-for-job
         jobid (lambda (n) (claude-cluster--open n session dir continue)))))))

;;;###autoload
(defun claude-cluster-sessions ()
  "Pick any Claude session (cluster, ssh host or local) and switch to it.
Cluster sessions are only listed while you're logged in to the cluster."
  (interactive)
  (let* ((cluster (when (claude-cluster--logged-in-p)
                    (mapcar (lambda (s)
                            (cons (format "cluster  %-10s %-24s %s%s"
                                          (plist-get s :node) (plist-get s :session)
                                          (plist-get s :dir)
                                          (if (get-buffer (claude-cluster--buffer-name
                                                           (plist-get s :node)
                                                           (plist-get s :session)))
                                              "  [open]" ""))
                                  s))
                          (claude-cluster--all-sessions))))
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
                                   (shell-quote-argument (plist-get s :session))))
      (when-let ((b (get-buffer (claude-cluster--buffer-name
                                 (plist-get s :node) (plist-get s :session)))))
        (let ((kill-buffer-query-functions nil)) (kill-buffer b)))
      (message "Killed %s" (plist-get s :session)))))

;;;###autoload
(defun claude-cluster-end-job ()
  "Cancel a holder job (all sessions on that node end)."
  (interactive)
  (claude-cluster--ensure-login)
  (let* ((jobs (cl-remove-if-not
                (lambda (j) (equal (plist-get j :name) claude-cluster-job-name))
                (claude-cluster--running-jobs)))
         (cands (mapcar (lambda (j)
                          (cons (format "%-8s %-10s %s left" (plist-get j :id)
                                        (plist-get j :node) (plist-get j :left))
                                j))
                        jobs)))
    (unless cands (user-error "No %s jobs running" claude-cluster-job-name))
    (let ((j (cdr (assoc (completing-read "End job: " cands nil t) cands))))
      (when (yes-or-no-p (format "scancel %s on %s (ends its Claude sessions)? "
                                 (plist-get j :id) (plist-get j :node)))
        (claude-cluster--login (format "scancel %s" (plist-get j :id)))
        (dolist (b (buffer-list))
          (when (string-prefix-p (format "*claude@%s:" (plist-get j :node)) (buffer-name b))
            (let ((kill-buffer-query-functions nil)) (kill-buffer b))))
        (message "Cancelled job %s" (plist-get j :id))))))

;;;###autoload
(defun claude-cluster-dired ()
  "Open the current cluster session's directory via the login node.
Home is shared, so this keeps working after the compute job ends."
  (interactive)
  (let ((dir (or claude-cluster--dir (claude-cluster--read-dir))))
    (dired (format "/ssh:%s:%s" claude-cluster-login-host dir))))

;;;; Plain nodes (no Claude)

(defvar-local claude-cluster--shell-node nil
  "Node (or ssh host) the vterm in this buffer is logged in to.")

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

(defun claude-cluster--open-shell (node &optional new)
  "Open (or switch to) a vterm ssh'd into NODE.
With NEW, always open another terminal (*shell@NODE*<2>, …)."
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
                             (shell-quote-argument claude-cluster--shell-rc)))
             (vterm-shell (format "ssh -t %s %s" (claude-cluster--host node)
                                  (shell-quote-argument remote)))
             (buf (vterm bufname)))
        ;; find-file / dired from this buffer browse the node, following cd
        (with-current-buffer buf
          (setq claude-cluster--shell-node node
                default-directory (claude-cluster--tramp-dir node "~")))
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
  "Allocate a cluster node with a holder job and open a shell on it.
The job runs `sleep infinity' until its time limit, so the node stays
yours; end it with `claude-cluster-end-job'.  Claude sessions can also be
started on it with `claude-cluster-new'."
  (interactive)
  (claude-cluster--ensure-login)
  (let* ((args (claude-cluster--read-sbatch-args))
         (jobid (claude-cluster--submit-job args)))
    (message "Submitted job %s (%s); waiting for a node…"
             jobid (string-join args " "))
    (claude-cluster--wait-for-job jobid #'claude-cluster--node-ready)))

;;;###autoload
(defvar claude-cluster-last-shell-target nil "Last choice in `claude-cluster-node-shell'.")
(with-eval-after-load 'savehist
  (add-to-list 'savehist-additional-variables 'claude-cluster-last-shell-target))

(defun claude-cluster-node-shell (&optional new)
  "Open a terminal on this PC, an ssh host (e.g. ngahere) or a cluster node.
Cluster nodes are listed only while you're logged in to the cluster; when
you're not, a \"log in\" entry opens the 2FA login instead.  The last
entry allocates a new node, as `claude-cluster-start-node' does.
With a prefix argument NEW, open another terminal even if one is
already open there, instead of switching to it."
  (interactive "P")
  (let* ((pc "This PC")
         (logged-in (claude-cluster--logged-in-p))
         (jobs (when logged-in
                 (ignore-errors (claude-cluster--running-jobs))))
         (cands (append
                 (list (cons pc 'local))
                 (unless logged-in
                   (list (cons (format "cluster  log in to %s to list your nodes"
                                       claude-cluster-login-host)
                               'login)))
                 (mapcar (lambda (h) (cons (format "ssh      %s" h) h))
                         (claude-cluster--ssh-hosts))
                 (mapcar (lambda (j)
                           (cons (format "cluster  %-10s %-8s %-30s %s left"
                                         (plist-get j :node) (plist-get j :id)
                                         (truncate-string-to-width (plist-get j :name) 30)
                                         (plist-get j :left))
                                 (plist-get j :node)))
                         (cl-remove-if-not
                          (lambda (j) (claude-cluster--node-p (plist-get j :node)))
                          jobs))
                 (list (cons "cluster  start a new node (CPU/GPU)…" 'start))))
         (default (if (assoc claude-cluster-last-shell-target cands)
                      claude-cluster-last-shell-target pc))
         (choice (completing-read (format "Terminal on (%s): " default)
                                  cands nil t nil nil default))
         (target (cdr (assoc choice cands))))
    (unless (memq target '(login start))
      (setq claude-cluster-last-shell-target choice))
    (pcase target
      ('local (let ((default-directory (expand-file-name "~/")))
                (vterm (if new (generate-new-buffer-name "*shell@local*")
                         "*shell@local*"))))
      ('login (claude-cluster--ensure-login))
      ('start (claude-cluster-start-node))
      (_ (claude-cluster--open-shell target new)))))

;;;; squeue buffer

(defcustom claude-cluster-squeue-format
  "%.10i %.9P %.30j %.2t %.10M %.10L %.4D %.4C %.8m %.16b %R"
  "Format passed to squeue -o for `claude-cluster-squeue'."
  :type 'string)

(defvar claude-cluster-squeue-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "g") #'claude-cluster-squeue-refresh)
    (define-key map (kbd "d") #'claude-cluster-squeue-cancel)
    (define-key map (kbd "t") #'claude-cluster-squeue-shell)
    map))

(define-derived-mode claude-cluster-squeue-mode special-mode "squeue"
  "Your Slurm jobs.  g refresh, d scancel, t shell on node, q quit."
  (setq truncate-lines t))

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
                              claude-cluster-login-host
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
         (others (string-trim (or (cadr parts) "") "\n+" "[ \t\n]+")))
    (erase-buffer)
    (insert (propertize (format "squeue on %s  %s%s   [g refresh  d scancel  t shell  q quit]"
                                claude-cluster-login-host (format-time-string "%T")
                                (if claude-cluster-squeue-interval
                                    (format " (every %ds)" claude-cluster-squeue-interval) ""))
                        'face 'font-lock-comment-face)
            "\n\n")
    (if (not (and header (string-match-p "JOBID" header)))
        (insert out "\n")             ; ssh/squeue error: show it as is
      (insert (propertize header 'face 'bold) "\n"
              (propertize "Running" 'face 'font-lock-keyword-face) "\n")
      (insert (if (cdr running) (string-join (cdr running) "\n") "  (none)") "\n\n"
              (propertize "Pending / other" 'face 'font-lock-keyword-face) "\n"
              (if (string-empty-p others) "  (none)" others) "\n"))
    (goto-char (point-min))
    (forward-line (max 0 (1- line)))))

(defun claude-cluster--squeue-tick (buf)
  "Timer callback: refresh BUF if it's visible, stop if it's gone.
Only while the ssh master to the login node is up: without it every tick
would be a fresh login attempt (all night, if the buffer is left open)."
  (when (and (buffer-live-p buf) (get-buffer-window buf t))
    (with-current-buffer buf
      (if (claude-cluster--logged-in-p)
          (claude-cluster-squeue-refresh t)
        (claude-cluster--squeue-show-logged-out)))))

(defun claude-cluster--squeue-show-logged-out ()
  "Note in the header that auto-refresh is paused until you log in again."
  (let ((inhibit-read-only t)
        (note (propertize
               (format "Not logged in to %s: auto-refresh paused (log in, e.g. SPC a C t, then g)"
                       claude-cluster-login-host)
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
  (let ((fields (split-string (buffer-substring (line-beginning-position)
                                                (line-end-position)))))
    (when (and fields (string-match-p "\\`[0-9_]+" (car fields)))
      (cons (car fields) (car (last fields))))))

(defun claude-cluster-squeue-cancel ()
  "scancel the job on this line."
  (interactive)
  (let ((job (or (claude-cluster--squeue-job-at-point)
                 (user-error "No job on this line"))))
    (when (yes-or-no-p (format "scancel %s? " (car job)))
      (claude-cluster--login (format "scancel %s" (shell-quote-argument (car job))))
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
(defun claude-cluster-squeue ()
  "Show your Slurm jobs (squeue --me) in a buffer."
  (interactive)
  (claude-cluster--ensure-login)
  (let ((buf (get-buffer-create "*squeue*")))
    (with-current-buffer buf
      (unless (derived-mode-p 'claude-cluster-squeue-mode)
        (claude-cluster-squeue-mode)
        (insert "Loading squeue…\n"))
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
;; for "this session": where it runs (an ssh host, or just "cluster", so a
;; cluster session keeps its tag when it moves to another node), its tmux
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

(defun claude-cluster--where (node)
  (if (claude-cluster--node-p node) "cluster" node))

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
      (format "local %s" (plist-get e :dir))
    (format "%s on %s" (plist-get e :session) (plist-get e :node))))

(defun claude-cluster--entry-buffer (e)
  "E's buffer if it is open with a live process."
  (let ((b (get-buffer (if (equal (plist-get e :where) "local")
                           (format "*claude:%s*" (plist-get e :dir))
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
           else if (and (string-match "\\`\\*claude:\\(.+\\)\\*\\'" name)
                        (process-live-p (get-buffer-process b)))
           collect (list :where "local" :session "" :dir (match-string 1 name))))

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
      (claude-cluster--install-hook-local)
      (let ((default-directory (file-name-as-directory (expand-file-name dir)))
            (vterm-shell (claude-cluster--claude-cmd
                          claude-code-executable (claude-cluster--entry-tag e) (or id t))))
        (with-current-buffer (get-buffer-create (format "*claude:%s*" dir))
          (claude-code-vterm-mode))))))

(defun claude-cluster--restore-moved (e id jobs)
  "E's node no longer runs a job: ask where to resume it.
Return non-nil once E is dealt with (resumed or dismissed)."
  (let* ((session (plist-get e :session)) (dir (plist-get e :dir))
         (cands (append
                 (mapcar (lambda (j)
                           (cons (format "%-10s %-8s %-30s %s left"
                                         (plist-get j :node) (plist-get j :id)
                                         (truncate-string-to-width (plist-get j :name) 30)
                                         (plist-get j :left))
                                 (plist-get j :node)))
                         jobs)
                 (list (cons "+ New job…" 'new)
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
       (let ((jobid (claude-cluster--submit-job (claude-cluster--read-sbatch-args))))
         (message "Submitted job %s for %s; it will open when the job starts" jobid session)
         (claude-cluster--wait-for-job
          jobid (lambda (n) (claude-cluster--open n session dir (or id t) t)))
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
      (let ((logged-in 'unknown) (jobs 'unknown) waiting (n 0))
        (dolist (e entries)
          (let* ((where (plist-get e :where)) (tag (claude-cluster--entry-tag e))
                 (node (plist-get e :node)) (session (plist-get e :session))
                 (dir (plist-get e :dir))
                 (settled
                  (condition-case err
                      (cond
                       ((equal where "local")
                        (claude-cluster--restore-local e) t)
                       ((not (equal where "cluster"))
                        (when (zerop (let ((default-directory (expand-file-name "~/")))
                                       (call-process "ssh" nil nil nil "-O" "check" node)))
                          (claude-cluster--open
                           node session dir (or (claude-cluster--remote-id node tag) t) t)
                          t))
                       (t
                        (when (eq logged-in 'unknown)
                          (setq logged-in (claude-cluster--logged-in-p)))
                        (when logged-in
                          (when (eq jobs 'unknown) (setq jobs (claude-cluster--running-jobs)))
                          ;; home is shared, so the login node has the id file
                          (let ((id (claude-cluster--remote-id claude-cluster-login-host tag)))
                            (if (cl-find node jobs :key (lambda (j) (plist-get j :node))
                                         :test #'equal)
                                (progn (claude-cluster--open node session dir (or id t) t) t)
                              (claude-cluster--restore-moved e id jobs))))))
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
