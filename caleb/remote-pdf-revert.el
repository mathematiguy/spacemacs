;;; remote-pdf-revert.el --- Reload remote PDFs when they change -*- lexical-binding: t; -*-

;;; Commentary:

;; `auto-revert-remote-files' is off in this config: auto-revert checks
;; remote files synchronously through TRAMP, so a buffer whose cluster node
;; has gone away makes Emacs hang trying to ssh there every few seconds.
;;
;; This brings back reverting for PDFs (e.g. ones LaTeX rebuilds on a
;; cluster node) without that risk.  Every second, each remote PDF
;; buffer that's shown in a window gets its mtime checked by a background
;; `ssh HOST stat' that Emacs doesn't wait on.  When the mtime changes and
;; then holds still for one more check (so a half-written PDF isn't
;; loaded), the buffer is reverted, keeping its page.  An unreachable host
;; just means a failed background ssh; Emacs never blocks on it.
;;
;; A check never opens a new login, though: hosts reached through a
;; ProxyJump (the cluster nodes, via the 2FA login node) are only checked
;; while an ssh master to the node or the jump host is up, and failed
;; checks back off (up to `remote-pdf-revert-max-backoff').  Otherwise a
;; PDF left open overnight, after the cluster login lapsed, meant a fresh
;; login attempt to the cluster every few seconds until morning.
;;
;; Files on a filesystem the jump host shares (see
;; `remote-pdf-revert-shared-path-regexp') are checked on the jump host
;; itself.  sshd allows 10 sessions per connection by default, and terminals
;; plus TRAMP can use up all of them on a compute node, so that checks there
;; are refused.
;;
;; A host that wants a password can't be checked in the background unless
;; ssh shares a login you've already made (ControlMaster in ~/.ssh/config).
;; When a check is refused, a message says so once; M-x
;; remote-pdf-revert-login then logs in again, asking for the password.
;;
;; Turned on for remote ssh/scp/rsync files from `pdf-view-mode-hook'.
;; Toggle a buffer with M-x remote-pdf-revert-mode.

;;; Code:

(require 'tramp)

(defgroup remote-pdf-revert nil
  "Reload remote PDF buffers when the file changes."
  :group 'files)

(defcustom remote-pdf-revert-interval 1
  "Seconds between checks of visible remote PDF buffers."
  :type 'number)

(defcustom remote-pdf-revert-methods '("ssh" "scp" "rsync" "sshx" "scpx")
  "TRAMP methods whose host can be reached with plain ssh."
  :type '(repeat string))

(defcustom remote-pdf-revert-max-backoff 600
  "Most seconds to wait between checks after the host stopped answering."
  :type 'number)

(defcustom remote-pdf-revert-shared-path-regexp "\\`\\(?:~/\\|/home/\\)"
  "Remote paths that are the same file on a node and on its jump host.
These are checked on the jump host.  Nil means always ask the node."
  :type '(choice (const :tag "None" nil) regexp))

(defvar remote-pdf-revert--timer nil)

(defvar remote-pdf-revert--jump-cache (make-hash-table :test #'equal)
  "ssh args -> ProxyJump host from ssh's config, or `none'.")

(defvar-local remote-pdf-revert--mtime nil
  "Remote mtime (string) the buffer's contents are from.")
(defvar-local remote-pdf-revert--pending nil
  "A new mtime seen once, waiting one check to make sure it's stable.")
(defvar-local remote-pdf-revert--proc nil)
(defvar-local remote-pdf-revert--failures 0
  "Checks in a row that couldn't reach the host.")
(defvar-local remote-pdf-revert--next-check 0
  "`float-time' before which this buffer isn't checked again.")

(defvar-local remote-pdf-revert--told nil
  "Non-nil once the user was told that this buffer's checks are refused.")

(defun remote-pdf-revert--ssh-ok (&rest args)
  "Run ssh with ARGS locally (e.g. -O check); non-nil if it exits 0."
  (let ((default-directory (expand-file-name "~/")))
    (zerop (apply #'call-process "ssh" nil nil nil args))))

(defun remote-pdf-revert--jump-host (args)
  "The ProxyJump host ssh's config gives for ssh ARGS, or nil."
  (let ((jump (gethash args remote-pdf-revert--jump-cache)))
    (unless jump
      (setq jump
            (or (let ((default-directory (expand-file-name "~/")))
                  (with-temp-buffer
                    (and (zerop (apply #'call-process "ssh" nil t nil "-G" args))
                         (progn (goto-char (point-min))
                                (re-search-forward "^proxyjump \\([^ \n]+\\)$" nil t))
                         (not (equal (match-string 1) "none"))
                         (match-string 1))))
                'none))
      (puthash args jump remote-pdf-revert--jump-cache))
    (unless (eq jump 'none) jump)))

(defun remote-pdf-revert--route (args path)
  "Return the ssh arguments to check PATH on the host in ARGS, or nil.
Nil means a check now could start a new login on a jump host.  Direct
hosts are always fine: BatchMode keeps their check from prompting, and
failures back off.  Behind a ProxyJump, use a running master, to the jump
host if PATH is shared with it and otherwise to the node; failing that,
reach the node through the jump host's master (a single hop only;
anything fancier is never polled)."
  (let* ((jump (remote-pdf-revert--jump-host args))
         (jump-up (and jump
                       (not (string-match-p "," jump))
                       (remote-pdf-revert--ssh-ok "-O" "check" jump)))
         ;; If the master refuses the session, ssh would go on to log in
         ;; afresh; a ProxyCommand that fails stops it.
         (master-only '("-o" "ControlMaster=no" "-o" "ProxyCommand=false")))
    (cond
     ((null jump) args)
     ((and jump-up remote-pdf-revert-shared-path-regexp
           (string-match-p remote-pdf-revert-shared-path-regexp path))
      (append master-only (list jump)))
     ((apply #'remote-pdf-revert--ssh-ok "-O" "check" args)
      (append master-only args))
     (jump-up args))))

(defun remote-pdf-revert--target (file)
  "Return (SSH-ARGS . REMOTE-PATH) for FILE, or nil if plain ssh won't do."
  (when (tramp-tramp-file-p file)
    (let ((v (tramp-dissect-file-name file)))
      (when (and (member (tramp-file-name-method v) remote-pdf-revert-methods)
                 (null (tramp-file-name-hop v)))
        (let ((user (tramp-file-name-user v))
              (port (tramp-file-name-port v)))
          (cons (append (when port (list "-p" port))
                        (list (if user
                                  (format "%s@%s" user (tramp-file-name-host v))
                                (tramp-file-name-host v))))
                (tramp-file-name-localname v)))))))

(defun remote-pdf-revert--shell-path (path)
  "Quote PATH for the remote shell, keeping a leading ~/ working."
  (if (string-match "\\`~/" path)
      (concat "\"$HOME\"/" (shell-quote-argument (substring path 2)))
    (shell-quote-argument path)))

(defun remote-pdf-revert--visited-mtime ()
  "The mtime of the version in this buffer, as `stat -c %Y' prints it, or nil."
  (let ((time (visited-file-modtime)))
    (and (consp time) (format-time-string "%s" time))))

(defun remote-pdf-revert--check (buf)
  "Start a background mtime check for BUF."
  (with-current-buffer buf
    (let* ((target (remote-pdf-revert--target buffer-file-name))
           (route (and target
                       (remote-pdf-revert--route (car target) (cdr target)))))
      (cond
       ;; Emacs hides the file name briefly during some file operations, and
       ;; a check can land in the middle of one.  Skip it, but stay on:
       ;; turning the mode off here would stop reloading for good.
       ((not target))
       ((not route)
        ;; e.g. the cluster login lapsed: wait, without trying to log in
        (setq remote-pdf-revert--next-check
              (+ (float-time) (* 10 remote-pdf-revert-interval))))
       (t
        (let ((default-directory (expand-file-name "~/")))
          (setq remote-pdf-revert--proc
                (make-process
                 :name "remote-pdf-revert"
                 :buffer (generate-new-buffer " *remote-pdf-revert*")
                 :command (append '("ssh" "-T" "-o" "BatchMode=yes" "-o" "ConnectTimeout=10")
                                  route
                                  ;; A PDF ends in %%EOF; without it, it's
                                  ;; still being written: fail this check.
                                  (let ((path (remote-pdf-revert--shell-path (cdr target))))
                                    (list (concat "stat -L -c %Y -- " path
                                                  " && tail -c 1024 -- " path
                                                  " | grep -aq %%EOF"))))
                 :noquery t
                 :connection-type 'pipe
                 :sentinel (lambda (proc _event)
                             (unless (process-live-p proc)
                               (remote-pdf-revert--done proc buf)))))))))))

(defun remote-pdf-revert--done (proc buf)
  "Act on the finished check PROC for BUF."
  (let ((out (with-current-buffer (process-buffer proc) (buffer-string)))
        (ok (zerop (process-exit-status proc))))
    (kill-buffer (process-buffer proc))
    (when (buffer-live-p buf)
      (with-current-buffer buf
        ;; 255 is ssh's own failure (host unreachable, auth refused): back off
        (if (/= (process-exit-status proc) 255)
            (setq remote-pdf-revert--failures 0
                  remote-pdf-revert--told nil)
          (when (and (not remote-pdf-revert--told)
                     (string-match-p "Permission denied" out))
            (setq remote-pdf-revert--told t)
            (message "%s won't auto-reload: ssh needs a password.  M-x remote-pdf-revert-login"
                     (buffer-name)))
          (setq remote-pdf-revert--failures (1+ remote-pdf-revert--failures)
                remote-pdf-revert--next-check
                (+ (float-time)
                   (min remote-pdf-revert-max-backoff
                        (* remote-pdf-revert-interval
                           (expt 2 (min remote-pdf-revert--failures 10)))))))))
    (when (and ok (buffer-live-p buf)
               (string-match "^\\([0-9]+\\)[ \t]*\n?\\'" out))
      (let ((mtime (match-string 1 out)))
        (with-current-buffer buf
          (cond
           ((null remote-pdf-revert--mtime)
            (setq remote-pdf-revert--mtime mtime))
           ((equal mtime remote-pdf-revert--mtime)
            (setq remote-pdf-revert--pending nil))
           ((not (equal mtime remote-pdf-revert--pending))
            (setq remote-pdf-revert--pending mtime)) ; changed; wait one more check
           ((buffer-modified-p))
           ;; This runs from a process sentinel, which can fire while TRAMP
           ;; is waiting on this host's connection for something else;
           ;; reverting then is a reentrant TRAMP call.  Leave the new
           ;; mtime pending so the next check tries again.
           ((remote-pdf-revert--tramp-busy-p buffer-file-name))
           (t
            (condition-case err
                (progn (revert-buffer t t t)
                       (setq remote-pdf-revert--mtime mtime
                             remote-pdf-revert--pending nil)
                       (message "Reloaded %s" (buffer-name)))
              (remote-file-error nil)   ; TRAMP busy after all: retry next check
              ;; e.g. a half-written PDF, or TRAMP interrupted: this version
              ;; isn't loaded, so leave it pending and try again shortly
              (error (setq remote-pdf-revert--next-check
                           (+ (float-time) (* 3 remote-pdf-revert-interval)))
                     (message "Couldn't reload %s, will retry: %s"
                              (buffer-name) (error-message-string err)))))))))))

(defun remote-pdf-revert--tramp-busy-p (file)
  "Non-nil if TRAMP is in the middle of using FILE's connection."
  (when-let* ((proc (ignore-errors
                      (tramp-get-connection-process (tramp-dissect-file-name file)))))
    (tramp-get-connection-property proc "locked")))

(defun remote-pdf-revert--any-p ()
  (seq-some (lambda (b) (buffer-local-value 'remote-pdf-revert-mode b)) (buffer-list)))

(defun remote-pdf-revert--schedule ()
  "Start the next check, unless one is already waiting."
  (unless (memq remote-pdf-revert--timer timer-list)
    (setq remote-pdf-revert--timer
          (run-with-timer remote-pdf-revert-interval nil #'remote-pdf-revert--tick))))

(defun remote-pdf-revert--tick ()
  "Check every visible remote PDF buffer, then schedule the next check.
Each check is a new one-off timer, scheduled even if this one is cut
short.  A repeating timer that's interrupted once (a quit, say) is never
run again by Emacs, which silently stopped every PDF from reloading."
  (unwind-protect
      (dolist (buf (buffer-list))
        (when (and (buffer-local-value 'remote-pdf-revert-mode buf)
                   (get-buffer-window buf t)
                   (>= (float-time)
                       (buffer-local-value 'remote-pdf-revert--next-check buf))
                   (not (process-live-p
                         (buffer-local-value 'remote-pdf-revert--proc buf))))
          (condition-case err
              (remote-pdf-revert--check buf)
            (error (message "remote-pdf-revert: checking %s: %s"
                            (buffer-name buf) (error-message-string err))))))
    (when (remote-pdf-revert--any-p)
      (remote-pdf-revert--schedule))))

;;;###autoload
(define-minor-mode remote-pdf-revert-mode
  "Reload this remote PDF when the file on the remote host changes.
Checks run in the background only while the buffer is visible."
  :lighter nil
  (if remote-pdf-revert-mode
      (progn
        (setq remote-pdf-revert--mtime (remote-pdf-revert--visited-mtime)
              remote-pdf-revert--pending nil
              remote-pdf-revert--failures 0
              remote-pdf-revert--told nil
              remote-pdf-revert--next-check 0)
        (remote-pdf-revert--schedule))
    (message "Auto-reload is off for %s" (buffer-name))
    (when (process-live-p remote-pdf-revert--proc)
      (delete-process remote-pdf-revert--proc))))

;;;###autoload
(defun remote-pdf-revert-login ()
  "Log in to this PDF's host again, reload the PDF and restart its checks.
TRAMP asks for the password if one is needed.  The checks can use that
login only if ~/.ssh/config turns on ControlMaster for the host."
  (interactive)
  (unless (and buffer-file-name (remote-pdf-revert--target buffer-file-name))
    (user-error "Not a remote PDF opened over ssh"))
  (tramp-cleanup-connection (tramp-dissect-file-name buffer-file-name) t t)
  (revert-buffer t t t)
  (remote-pdf-revert-mode 1))

;;;###autoload
(defun remote-pdf-revert-maybe ()
  "Turn on `remote-pdf-revert-mode' if this buffer visits an ssh file."
  (when (and buffer-file-name (remote-pdf-revert--target buffer-file-name))
    (remote-pdf-revert-mode 1)))

;; When this file is loaded again, replace a timer from the old code (it
;; may be the stuck repeating one) and carry on checking open PDFs.
(when (timerp remote-pdf-revert--timer)
  (cancel-timer remote-pdf-revert--timer)
  (setq remote-pdf-revert--timer nil))
;; Turning the mode on again also resets what each PDF is compared with.
(dolist (buf (buffer-list))
  (when (buffer-local-value 'remote-pdf-revert-mode buf)
    (with-current-buffer buf (remote-pdf-revert-mode 1))))

(provide 'remote-pdf-revert)
;;; remote-pdf-revert.el ends here
