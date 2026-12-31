;;; latex-word-count.el --- Count LaTeX words as printed -*- lexical-binding: t; -*-

;; Emacs counts the words of the source, so \py{wer_no_labels}\% is four words and "pre-training" is two.  In LaTeX
;; buffers, `count-words' and `count-words-region' (M-=, SPC x c) now report the words that would be printed, with
;; the source count after it.  The count is an estimate:
;; - \py{...}, \ref{...} and inline math are one word each; citations are not counted;
;; - comments, the preamble, equations, tables, diagrams, algorithms and code are not counted, but captions are.

(require 'cl-lib)

(defvar caleb/latex-unprinted-environments
  '("equation" "align" "gather" "multline" "displaymath" "tabular" "tabularx" "tikzpicture" "algorithmic"
    "pycode" "pyblock" "verbatim" "lstlisting" "comment")
  "Environments (starred or not) that `caleb/latex-count-words' leaves out.")

(defvar caleb/latex-unprinted-commands
  '("label" "vspace" "hspace" "input" "include" "includegraphics" "bibliography" "bibliographystyle" "setlength"
    "begin" "end" "phantomsection" "usepackage" "pagestyle" "thispagestyle")
  "Commands (starred or not) whose arguments `caleb/latex-count-words' leaves out.")

(defun caleb/latex-count-words (start end)
  "Estimate how many words the LaTeX between START and END prints."
  (let ((text (buffer-substring-no-properties start end))
        (arg "{\\(?:[^{}]\\|{[^{}]*}\\)*}")
        (opt "\\(?:[ \t]*\\[[^]]*\\]\\)*"))
    (with-temp-buffer
      (insert text)
      (let ((case-fold-search nil))
        (cl-flet ((sub (re new)
                    (goto-char (point-min))
                    (while (re-search-forward re nil t) (replace-match new t t))))
          ;; Line breaks and escaped characters first, so that \% does not start a comment.
          (sub "\\\\\\\\" " ")
          (sub "\\\\%" "\1")
          (sub "\\\\\\$" "\2")
          (sub "%.*" "")
          (goto-char (point-min))
          (when (search-forward "\\begin{document}" nil t)
            (delete-region (point-min) (point)))
          (dolist (env caleb/latex-unprinted-environments)
            (goto-char (point-min))
            (while (re-search-forward (format "\\\\begin{%s\\(\\*?\\)}" env) nil t)
              (let ((beg (match-beginning 0))
                    (close (format "\\end{%s%s}" env (match-string 1))))
                (when (search-forward close nil t)
                  (delete-region beg (point))
                  (insert " ")))))
          (sub "\\$\\$[^$]*\\$\\$" " ")
          (sub "\\\\\\[\\(?:.\\|\n\\)*?\\\\\\]" " ")
          (sub "\\$[^$]*\\$" "9")
          (sub (concat "\\\\\\(?:py\\|[a-zA-Z]*ref\\)\\*?" arg) "9")
          (sub (concat "[~ \t\n]*\\\\[cC]ite[a-zA-Z]*\\*?" opt arg) " ")
          (sub (concat "\\\\" (regexp-opt caleb/latex-unprinted-commands) "\\*?" opt "\\(?:" arg "\\)*" opt) " ")
          ;; Other commands go, but their text stays: \emph{word} is one word.
          (sub "\\\\[a-zA-Z]+\\*?" "")
          (sub "\\\\[^a-zA-Z \n]" "")
          (sub "[{}]" "")
          (sub "---\\|[~—]" " ")))
      (let ((words 0))
        (dolist (word (split-string (buffer-string)) words)
          (when (string-match-p "[[:alnum:]]" word)
            (setq words (1+ words))))))))

(defun caleb/latex-count-words-format (format-count str start end)
  "In LaTeX buffers, put the printed words first; else call FORMAT-COUNT.
STR, START and END are as for `count-words--format'."
  (if (derived-mode-p 'latex-mode 'LaTeX-mode)
      (format "%s prints about %d words (%d in the source) on %d lines"
              str (caleb/latex-count-words start end) (count-words start end) (count-lines start end))
    (funcall format-count str start end)))

(advice-add 'count-words--format :around #'caleb/latex-count-words-format)

(provide 'latex-word-count)
;;; latex-word-count.el ends here
