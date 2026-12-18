;;; claude-links.el --- Clickable URLs and file paths in Claude buffers -*- lexical-binding: t; -*-

;;; Commentary:

;; Claude Code buffers are vterm buffers, which vterm redraws constantly,
;; so `goto-address-mode' and friends can't keep their buttons there.
;; Instead, after each redraw the lines shown in a window are scanned for
;; URLs and file paths, which get underlined and made clickable:
;;
;;   mouse-1 on a link              open it
;;   C-c C-f / SPC a C o            open the selected text, else the link
;;                                   or file name at point
;;
;; URLs go to `browse-url'.  Paths (with an optional :LINE or :LINE:COL)
;; open in another window, resolved against the buffer's directory, so in
;; a cluster session they open on the node over TRAMP.  The scan never
;; touches the filesystem: whether a path exists is only checked when
;; you open it, so redraws never wait on ssh.

;;; Code:

(require 'cl-lib)
(require 'subr-x)

(defvar claude-links-extensions
  '("el" "py" "ipynb" "js" "jsx" "ts" "tsx" "json" "jsonl" "md" "org" "txt"
    "tex" "bib" "sty" "cls" "sh" "bash" "zsh" "r" "R" "Rmd" "qmd" "jl"
    "c" "h" "cc" "cpp" "hpp" "rs" "go" "java" "rb" "lua" "hs" "ml"
    "yaml" "yml" "toml" "cfg" "ini" "conf" "csv" "tsv" "html" "css" "scss"
    "pdf" "png" "jpg" "jpeg" "svg" "log" "out" "err" "lock" "nix" "mk"
    "sbatch" "slurm" "stan" "sql" "xml" "diff" "patch")
  "Extensions that make a bare file name (no slash, no :LINE) a link.")

(defconst claude-links--url-re
  "\\bhttps?://[^][ \t\n\"'<>(){}`│|]+"
  "A URL.  Trailing punctuation is trimmed afterwards.")

(defconst claude-links--path-re
  (rx (or line-start (not (any alnum "_.~/:@+-")))
      (group (or (seq (or "~/" "./" "../" "/")
                      (* (any alnum "_.~+@%=/-")))
                 (seq (+ (any alnum "_.+@-"))
                      (* "/" (* (any alnum "_.+@-"))))))
      (opt (group ":" (+ digit) (opt ":" (+ digit)))))
  "A file-path candidate (group 1) and an optional :LINE[:COL] (group 2).")

(defvar claude-links-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mouse-1] #'claude-links-open-at-mouse)
    (define-key map [mouse-2] #'claude-links-open-at-mouse)
    map)
  "Keymap on link text.")

;;;; Finding links

(defun claude-links--path-p (path line)
  "Non-nil if PATH (LINE is its :LINE suffix or nil) looks like a file."
  (let ((base (file-name-nondirectory (directory-file-name path))))
    (and (not (string-match-p "//" path))
         (cond
          ((string-match-p "\\`\\(~\\|\\.\\.?\\)/." path) t)
          ;; absolute: two components, so /compact or /model aren't links
          ((string-prefix-p "/" path)
           (string-match-p "\\`/[^/]+/." path))
          ((string-match-p "/" path)
           (or line (string-suffix-p "/" path)
               (file-name-extension base)))
          (t (or (and line (file-name-extension base))
                 (member (file-name-extension base) claude-links-extensions)))))))

(defun claude-links--mark (start end target)
  "Make START..END a link to TARGET, unless it already is."
  (unless (and (equal (get-text-property start 'claude-link) target)
               (equal (get-text-property (1- end) 'claude-link) target))
    (add-text-properties start end
                         (list 'claude-link target
                               'mouse-face 'highlight
                               'help-echo (concat "mouse-1: open " target)
                               'keymap claude-links-map))
    (add-face-text-property start end '(:underline t))))

(defun claude-links--scan (beg end)
  "Mark the URLs and file paths between BEG and END."
  (with-silent-modifications
    (save-excursion
      (save-match-data
        (goto-char beg)
        (while (re-search-forward claude-links--url-re end t)
          (let ((s (match-beginning 0)) (e (match-end 0)))
            (while (and (> e s) (memq (char-before e) '(?. ?, ?\; ?: ?! ??)))
              (setq e (1- e)))
            (claude-links--mark s e (buffer-substring-no-properties s e))))
        (goto-char beg)
        (while (re-search-forward claude-links--path-re end t)
          (let* ((s (match-beginning 1))
                 (line (match-string-no-properties 2))
                 (e (if line (match-end 2) (match-end 1))))
            (unless line                ; end of a sentence
              (while (and (> e s) (eq (char-before e) ?.)
                          (not (memq (char-before (1- e)) '(?/ ?.))))
                (setq e (1- e))))
            (let ((path (buffer-substring-no-properties
                         s (if line (match-beginning 2) e))))
              (when (and (> e s)
                         (not (get-text-property s 'claude-link)) ; in a URL
                         (claude-links--path-p path line))
                (claude-links--mark s e (buffer-substring-no-properties s e))))
            ;; the guard char before a path may be the end of this one
            (goto-char (max (1+ s) (1- (match-end 0))))))))))

(defun claude-links--scan-windows (&optional buffer)
  "Mark links in the parts of BUFFER that windows show."
  (let ((buffer (or buffer (current-buffer))))
    (when (and (buffer-live-p buffer)
               (eq (buffer-local-value 'major-mode buffer) 'claude-code-vterm-mode))
      (dolist (w (get-buffer-window-list buffer nil t))
        (with-current-buffer buffer
          (let ((start (window-start w)))
            (claude-links--scan
             start
             (save-excursion (goto-char start)
                             (forward-line (+ 2 (window-body-height w)))
                             (point)))))))))

(defun claude-links--after-redraw (buffer)
  (ignore-errors (claude-links--scan-windows buffer)))

(defun claude-links--after-scroll (win start)
  (ignore-errors
    (with-current-buffer (window-buffer win)
      (claude-links--scan
       start (save-excursion (goto-char start)
                             (forward-line (+ 2 (window-body-height win)))
                             (point))))))

;;;; Opening links

(defun claude-links--resolve (path)
  "PATH as a file name, relative to this buffer's (maybe remote) directory."
  (let ((remote (file-remote-p default-directory)))
    (cond ((string-prefix-p "~" path)
           (if remote (concat remote path) (expand-file-name path)))
          ((string-prefix-p "/" path)
           (if (file-remote-p path) path (concat remote path)))
          (t (expand-file-name path default-directory)))))

(defun claude-links-open-target (target)
  "Open TARGET: a URL, or a file path with an optional :LINE[:COL]."
  (setq target (string-trim target "[ \t\n\"'`(<]+" "[ \t\n\"'`)>,;.]+"))
  (if (string-match-p "\\`https?://" target)
      (browse-url target)
    (let* ((parts (and (string-match
                        "\\`\\(.*?\\)\\(?::\\([0-9]+\\)\\(?::\\([0-9]+\\)\\)?\\)?\\'"
                        target)
                       (list (match-string 1 target)
                             (match-string 2 target)
                             (match-string 3 target))))
           (file (claude-links--resolve (nth 0 parts)))
           (line (nth 1 parts))
           (col (nth 2 parts)))
      (unless (file-exists-p file)
        (user-error "No such file: %s" file))
      (find-file-other-window file)
      (when line
        (goto-char (point-min))
        (forward-line (1- (string-to-number line)))
        (when col (move-to-column (1- (string-to-number col))))))))

(defun claude-links-open-at-mouse (event)
  "Open the link clicked on."
  (interactive "e")
  (let* ((posn (event-start event))
         (pos (posn-point posn)))
    (with-selected-window (posn-window posn)
      (when-let* ((target (and pos (get-text-property pos 'claude-link))))
        (claude-links-open-target target)))))

(defun claude-links-open ()
  "Open the selected text as a URL or file, else the link at point.
Without a link at point, try the file name or URL around point."
  (interactive)
  (let ((target (cond ((use-region-p)
                       (prog1 (buffer-substring-no-properties
                               (region-beginning) (region-end))
                         (deactivate-mark)))
                      ((get-text-property (point) 'claude-link))
                      ((thing-at-point 'url t))
                      ((thing-at-point 'filename t)))))
    (if target
        (claude-links-open-target target)
      (user-error "No link or file name here"))))

;;;; Setup

(defvar vterm-copy-mode-map)
(defvar claude-code-vterm-mode-map)

(defun claude-links--setup ()
  (add-hook 'window-scroll-functions #'claude-links--after-scroll nil t))

(with-eval-after-load 'vterm
  (advice-add 'vterm--delayed-redraw :after #'claude-links--after-redraw)
  (define-key vterm-copy-mode-map (kbd "C-c C-f") #'claude-links-open))

(with-eval-after-load 'claude-code-ui
  (define-key claude-code-vterm-mode-map (kbd "C-c C-f") #'claude-links-open)
  (add-hook 'claude-code-vterm-mode-hook #'claude-links--setup))

(provide 'claude-links)
;;; claude-links.el ends here
