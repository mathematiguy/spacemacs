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

(defun remote-pdf-revert--may-connect-p (args)
  "Non-nil if a check with ssh ARGS can't start a new login on a jump host.
Fine if a master to the host itself is up, or, for a host behind a
ProxyJump, if one to the jump host is (a single hop only; anything
fancier is never polled).  Direct hosts are always fine: BatchMode
keeps their check from prompting, and failures back off."
  (let ((jump (remote-pdf-revert--jump-host args)))
    (or (null jump)
        (apply #'remote-pdf-revert--ssh-ok "-O" "check" args)
        (and (not (string-match-p "," jump))
             (remote-pdf-revert--ssh-ok "-O" "check" jump)))))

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

(defun remote-pdf-revert--check (buf)
  "Start a background mtime check for BUF."
  (with-current-buffer buf
    (let ((target (remote-pdf-revert--target buffer-file-name)))
      (cond
       ((not target) (remote-pdf-revert-mode -1))
       ((not (remote-pdf-revert--may-connect-p (car target)))
        ;; e.g. the cluster login lapsed: wait, without trying to log in
        (setq remote-pdf-revert--next-check
              (+ (float-time) (* 10 remote-pdf-revert-interval))))
       (t
        (let ((default-directory (expand-file-name "~/")))
          (setq remote-pdf-revert--proc
                (make-process
                 :name "remote-pdf-revert"
                 :buffer (generate-new-buffer " *remote-pdf-revert*")
                 :command (append '("ssh" "-o" "BatchMode=yes" "-o" "ConnectTimeout=10")
                                  (car target)
                                  (list (concat "stat -c %Y -- "
                                                (remote-pdf-revert--shell-path (cdr target)))))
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
            (setq remote-pdf-revert--failures 0)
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
              (error (setq remote-pdf-revert--mtime mtime
                           remote-pdf-revert--pending nil)
                     (message "Couldn't reload %s: %s"
                              (buffer-name) (error-message-string err)))))))))))

(defun remote-pdf-revert--tramp-busy-p (file)
  "Non-nil if TRAMP is in the middle of using FILE's connection."
  (when-let* ((proc (ignore-errors
                      (tramp-get-connection-process (tramp-dissect-file-name file)))))
    (tramp-get-connection-property proc "locked")))

(defun remote-pdf-revert--tick ()
  "Check every visible remote PDF buffer; stop the timer if there are none."
  (let (any)
    (dolist (buf (buffer-list))
      (when (buffer-local-value 'remote-pdf-revert-mode buf)
        (setq any t)
        (when (and (get-buffer-window buf t)
                   (>= (float-time)
                       (buffer-local-value 'remote-pdf-revert--next-check buf))
                   (not (process-live-p
                         (buffer-local-value 'remote-pdf-revert--proc buf))))
          (remote-pdf-revert--check buf))))
    (unless any
      (cancel-timer remote-pdf-revert--timer)
      (setq remote-pdf-revert--timer nil))))

;;;###autoload
(define-minor-mode remote-pdf-revert-mode
  "Reload this remote PDF when the file on the remote host changes.
Checks run in the background only while the buffer is visible."
  :lighter nil
  (if remote-pdf-revert-mode
      (progn
        (setq remote-pdf-revert--mtime nil
              remote-pdf-revert--pending nil
              remote-pdf-revert--failures 0
              remote-pdf-revert--next-check 0)
        (unless (timerp remote-pdf-revert--timer)
          (setq remote-pdf-revert--timer
                (run-with-timer remote-pdf-revert-interval remote-pdf-revert-interval
                                #'remote-pdf-revert--tick))))
    (when (process-live-p remote-pdf-revert--proc)
      (delete-process remote-pdf-revert--proc))))

;;;###autoload
(defun remote-pdf-revert-maybe ()
  "Turn on `remote-pdf-revert-mode' if this buffer visits an ssh file."
  (when (and buffer-file-name (remote-pdf-revert--target buffer-file-name))
    (remote-pdf-revert-mode 1)))

(provide 'remote-pdf-revert)
;;; remote-pdf-revert.el ends here
