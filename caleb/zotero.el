;;; zotero.el --- Search the Zotero library with helm-bibtex -*- lexical-binding: t; -*-

;; `caleb/zotero' (SPC a z) lists the whole library in Helm; TAB on a paper shows what can be done with it.  The
;; list comes from a BibTeX export by Zotero's Better BibTeX plugin, kept in the cache directory and exported again
;; whenever Zotero's database has changed.  With Zotero closed, the last export is used.

(require 'cl-lib)
(require 'subr-x)
(require 'helm-bibtex)

(declare-function reftex-get-bibfile-list "reftex-cite")

(defvar caleb/zotero-url "http://127.0.0.1:23119/better-bibtex/export/library?/1/library.bibtex"
  "Where Better BibTeX exports the library, while Zotero is running.")

(defvar caleb/zotero-data-directory "~/Zotero" "Zotero's data directory.")

(defvar caleb/zotero-bib
  (expand-file-name "zotero-library.bib" (if (boundp 'spacemacs-cache-directory)
                                             spacemacs-cache-directory
                                           user-emacs-directory))
  "The last export of the library.")

(defvar caleb/zotero-omit-fields '("file" "abstract")
  "Fields left out of the entries copied to a paper: file holds paths on this machine.")

(defvar caleb/zotero-max-bib-size (* 5 1024 1024)
  "Entries are never copied to a .bib larger than this (the ACL Anthology).")

(setq bibtex-completion-bibliography (list caleb/zotero-bib)
      bibtex-completion-pdf-field "file"
      bibtex-completion-notes-path (expand-file-name "~/org/papers")
      bibtex-completion-watch-bibliography nil ; `caleb/zotero' refreshes it
      bibtex-completion-additional-search-fields '("keywords" "journal" "booktitle")
      bibtex-completion-cite-default-command "citep"
      bibtex-completion-cite-prompt-for-optional-arguments nil)

;;;; The export

(defun caleb/zotero--changed-p ()
  "Non-nil if Zotero's database changed since the last export."
  (cl-some (lambda (f)
             (file-newer-than-file-p (expand-file-name f caleb/zotero-data-directory) caleb/zotero-bib))
           '("zotero.sqlite" "zotero.sqlite-wal")))

(defun caleb/zotero-refresh (&optional force)
  "Export the library again if it has changed, or if FORCE is non-nil."
  (when (or force (caleb/zotero--changed-p))
    (let* ((default-directory (expand-file-name "~/"))
           (start (current-time))
           (new (concat caleb/zotero-bib ".new"))
           (ok (and (eql 0 (call-process "curl" nil nil nil "-sf" "--connect-timeout" "2" "--max-time" "30"
                                         "-o" new caleb/zotero-url))
                    (with-temp-buffer
                      (insert-file-contents new)
                      (re-search-forward "^@" nil t)))))
      (cond (ok (rename-file new caleb/zotero-bib t)
                ;; as of the start, so that a change made during the export is not missed
                (set-file-times caleb/zotero-bib start))
            (t (ignore-errors (delete-file new))
               (if (file-exists-p caleb/zotero-bib)
                   (message "Zotero isn't answering; using its library as of %s"
                            (format-time-string "%-d %b %H:%M" (file-attribute-modification-time
                                                                (file-attributes caleb/zotero-bib))))
                 (user-error "Start Zotero (with Better BibTeX) so that its library can be exported")))))))

;;;; Attachments and links

(defun caleb/zotero--files (entry)
  "The files attached to ENTRY that exist."
  (when-let* ((value (bibtex-completion-get-value "file" entry)))
    (if (file-exists-p value)
        (list value)
      (cl-loop for f in (split-string (replace-regexp-in-string "\\([^\\]\\);" "\\1\0" value) "\0" t)
               for f = (replace-regexp-in-string "\\\\\\(.\\)" "\\1" f)
               when (file-exists-p f) collect f))))

(defun caleb/zotero--pdfs (key-or-entry)
  "The PDFs of KEY-OR-ENTRY.
helm-bibtex's own version splits file names at commas, and offers web
page snapshots along with the PDF."
  (cl-remove-if-not (lambda (f) (string-suffix-p ".pdf" f t))
                    (caleb/zotero--files (if (stringp key-or-entry)
                                             (bibtex-completion-get-entry1 key-or-entry t)
                                           key-or-entry))))

(advice-add 'bibtex-completion-find-pdf-in-field :override #'caleb/zotero--pdfs)

(defun caleb/zotero--link (entry)
  "ENTRY's web address, or nil."
  (let ((get (lambda (field) (bibtex-completion-get-value field entry))))
    (cond ((funcall get "url"))
          ((funcall get "doi") (concat "https://doi.org/" (funcall get "doi")))
          ((and (funcall get "eprint")
                (string-equal-ignore-case
                 "arxiv" (or (funcall get "archiveprefix") (funcall get "eprinttype") "")))
           (concat "https://arxiv.org/abs/" (funcall get "eprint")))
          ((string-match "https?://[^ }]+" (or (funcall get "howpublished") ""))
           (replace-regexp-in-string "\\\\\\(.\\)" "\\1" (match-string 0 (funcall get "howpublished")))))))

(defun caleb/zotero-open-link (keys)
  "Open the web pages of KEYS in the browser."
  (dolist (key keys)
    (if-let* ((link (caleb/zotero--link (bibtex-completion-get-entry key))))
        (browse-url link)
      (message "No web address for %s" key))))

(defun caleb/zotero-open (keys)
  "Open the PDFs of KEYS in Emacs; without one, a saved web page or the link."
  (bibtex-completion-open-pdf
   keys
   (lambda (keys)
     (dolist (key keys)
       (if-let* ((file (car (caleb/zotero--files (bibtex-completion-get-entry key)))))
           (browse-url-xdg-open file)
         (caleb/zotero-open-link (list key)))))))

(defun caleb/zotero-show-in-zotero (keys)
  "Select the first of KEYS in Zotero."
  (let ((default-directory (expand-file-name "~/")))
    (call-process "xdg-open" nil 0 nil (concat "zotero://select/items/@" (car keys)))))

(defun caleb/zotero-edit-notes (keys)
  "Edit the notes on KEYS, one Org file each."
  (make-directory bibtex-completion-notes-path t)
  (bibtex-completion-edit-notes keys))

;;;; Copying entries to a paper's .bib

(defun caleb/zotero-entry (key)
  "KEY's BibTeX as Zotero exported it, without `caleb/zotero-omit-fields'."
  (with-temp-buffer
    (insert-file-contents caleb/zotero-bib)
    (let ((case-fold-search t))
      (unless (re-search-forward (format "^@[a-z]+{%s,$" (regexp-quote key)) nil t)
        (user-error "%s is not in the Zotero library" key))
      (narrow-to-region (line-beginning-position)
                        (progn (re-search-forward "^}") (point)))
      (dolist (field caleb/zotero-omit-fields)
        (goto-char (point-min))
        (when (re-search-forward (format "^  %s = " field) nil t)
          (delete-region (line-beginning-position)
                         (progn (forward-line)
                                (re-search-forward "^  [a-z]+ = \\|^}")
                                (line-beginning-position)))))
      (buffer-string))))

(defun caleb/zotero--paper-bibs ()
  "The .bib files of the paper in this buffer, else those in its directory."
  (cl-remove-if-not
   #'file-exists-p
   (mapcar #'expand-file-name
           (or (bibtex-completion-find-local-bibliography)
               (directory-files default-directory t "\\`[^.].*\\.bib\\'")))))

(defun caleb/zotero--has-key-p (bib key)
  "Non-nil if the file BIB, which may be remote, has an entry KEY."
  (if-let* ((buffer (find-buffer-visiting bib)))
      (with-current-buffer buffer
        (save-excursion
          (save-restriction
            (widen)
            (goto-char (point-min))
            (search-forward (format "{%s," key) nil t))))
    (let ((default-directory (file-name-directory bib)))
      (eql 0 (process-file "grep" nil nil nil "-qF" "-e" (format "{%s," key) "--" (file-local-name bib))))))

(defun caleb/zotero--generated-p (bib)
  "Non-nil if BIB's first lines say that a program writes it."
  (with-temp-buffer
    (insert-file-contents bib nil 0 1000)
    (let ((case-fold-search t))
      (re-search-forward "^%.*\\(generated by\\|do not edit\\|don't edit\\)" nil t))))

(defun caleb/zotero-copy-to-paper (keys)
  "Append the entries of KEYS to the .bib of the paper in this buffer.
Keys that one of its .bib files already has are skipped."
  (let* ((bibs (or (caleb/zotero--paper-bibs)
                   (list (expand-file-name (read-file-name "No .bib found; copy to: " nil nil nil "references.bib")))))
         (existing (cl-remove-if-not #'file-exists-p bibs))
         (present (cl-remove-if-not
                   (lambda (key) (cl-some (lambda (bib) (caleb/zotero--has-key-p bib key)) existing))
                   keys))
         (new (cl-set-difference keys present :test #'equal))
         (generated (cl-remove-if-not #'caleb/zotero--generated-p existing))
         (targets (cl-remove-if
                   (lambda (bib)
                     (or (member bib generated)
                         (> (or (file-attribute-size (file-attributes bib)) 0) caleb/zotero-max-bib-size)))
                   bibs)))
    (cond
     ((null new) (message "Already in the paper's bibliography: %s" (string-join present ", ")))
     ((null targets) (user-error "This paper has no .bib file to edit by hand"))
     ((and generated
           (not (y-or-n-p (format "%s is generated, so it may pick up cited papers by itself.  Copy to another .bib anyway? "
                                  (file-name-nondirectory (car generated))))))
      (message "Nothing copied"))
     (t
      (let* ((names (mapcar #'abbreviate-file-name targets))
             (bib (if (cdr targets)
                      (expand-file-name (completing-read "Copy to: " names nil t))
                    (car targets)))
             (entries (mapcar #'caleb/zotero-entry new)))
        (with-current-buffer (find-file-noselect bib)
          (let ((unsaved (buffer-modified-p)))
            (save-excursion
              (save-restriction
                (widen)
                (goto-char (point-max))
                (skip-chars-backward " \t\n")
                (delete-region (point) (point-max))
                (unless (bobp) (insert "\n\n"))
                (insert (string-join entries "\n\n") "\n")))
            (unless unsaved (save-buffer))
            (message "Copied %s to %s%s%s" (string-join new ", ") (abbreviate-file-name bib)
                     (if unsaved " (not saved: it had unsaved changes)" "")
                     (if present (format "; already there: %s" (string-join present ", ")) "")))))))))

;;;; Helm

(helm-bibtex-helmify-action caleb/zotero-open caleb/helm-zotero-open)
(helm-bibtex-helmify-action caleb/zotero-open-link caleb/helm-zotero-open-link)
(helm-bibtex-helmify-action caleb/zotero-copy-to-paper caleb/helm-zotero-copy-to-paper)
(helm-bibtex-helmify-action caleb/zotero-show-in-zotero caleb/helm-zotero-show-in-zotero)
(helm-bibtex-helmify-action caleb/zotero-edit-notes caleb/helm-zotero-edit-notes)

(setf (alist-get 'name helm-source-bibtex) "Zotero"
      (alist-get 'action helm-source-bibtex)
      (helm-make-actions
       "Open PDF (or web page)"         #'caleb/helm-zotero-open
       "Insert citation"                #'helm-bibtex-insert-citation
       "Copy entry to this paper's .bib" #'caleb/helm-zotero-copy-to-paper
       "Open web page or DOI"           #'caleb/helm-zotero-open-link
       "Show in Zotero"                 #'caleb/helm-zotero-show-in-zotero
       "Edit notes"                     #'caleb/helm-zotero-edit-notes
       "Insert reference"               #'helm-bibtex-insert-reference
       "Insert BibTeX key"              #'helm-bibtex-insert-key
       "Show BibTeX entry"              #'helm-bibtex-show-entry))

;;;###autoload
(defun caleb/zotero (&optional force)
  "Search the Zotero library.  With a prefix argument FORCE, export it afresh."
  (interactive "P")
  (caleb/zotero-refresh force)
  (helm-bibtex force))

(provide 'caleb-zotero)
;;; zotero.el ends here
