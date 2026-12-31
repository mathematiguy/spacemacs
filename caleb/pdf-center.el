;;; pdf-center.el --- Centre short PDF pages vertically -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; pdf-view centres a page horizontally when it is narrower than the window,
;; but a page shorter than the window (e.g. fitted to the page width) sticks
;; to the top.  This puts blank space above it so it sits in the middle.
;; Pages taller than the window are left alone, so scrolling is unchanged.

;;; Code:

(require 'pdf-view)
(require 'pdf-util)

(defun pdf-center--padding (window overlay)
  "Pixels of space needed above the page OVERLAY shows in WINDOW."
  (let* ((display (overlay-get overlay 'display))
         (height (if (eq (car-safe (car-safe display)) 'slice)
                     (nth 4 (car display))
                   (cdr (image-size display t)))))
    (max 0 (/ (- (window-body-height window t) (ceiling height)) 2))))

(defun pdf-center--update (overlay)
  "Centre the page OVERLAY shows vertically, if it is shorter than its window."
  (let ((window (and (overlayp overlay) (overlay-get overlay 'window))))
    (when (and (window-live-p window)
               (overlay-get overlay 'display))
      (let* ((old (overlay-get overlay 'before-string))
             ;; pdf-view's own string, which centres horizontally
             (indent (if (and old (get-text-property 0 'pdf-center old))
                         (get-text-property 0 'pdf-center-indent old)
                       old))
             (pad (pdf-center--padding window overlay))
             (new (if (< pad 2)
                      indent
                    (concat (propertize " " 'display `(space :width (1) :height (,pad) :ascent 100)
                                        'pdf-center pad 'pdf-center-indent indent)
                            ;; a tiny newline, so it adds no height of its own
                            (propertize "\n" 'face '(:height 1))
                            indent))))
        (unless (equal-including-properties old new)
          (overlay-put overlay 'before-string new))))))

(defun pdf-center--after-display (_image _page &optional window &rest _)
  (unless pdf-view-roll-minor-mode
    (pdf-center--update (pdf-view-current-overlay window))))

(defun pdf-center--after-resize (&rest _)
  "Recentre after a height change, for which fit-width doesn't redraw."
  ;; Go by overlay, not by window: with the PDF in two windows, pdf-view can
  ;; lose track of which overlay belongs to which.
  (unless pdf-view-roll-minor-mode
    (dolist (overlay (overlays-in (point-min) (point-max)))
      (when (overlay-get overlay 'pdf-view)
        (pdf-center--update overlay)))))

(defun pdf-center--tooltip-args (args)
  "Move a tooltip down with the page (e.g. the SyncTeX arrow).
ARGS are those of `pdf-util-tooltip-in-window': TEXT X Y &optional WINDOW."
  (pcase-let* ((`(,text ,x ,y . ,rest) args)
               (window (or (car rest) (selected-window)))
               (overlay (with-current-buffer (window-buffer window)
                          (and (derived-mode-p 'pdf-view-mode)
                               (not pdf-view-roll-minor-mode)
                               (pdf-view-current-overlay window))))
               (string (and (overlayp overlay) (overlay-get overlay 'before-string)))
               (pad (or (and string (get-text-property 0 'pdf-center string)) 0)))
    `(,text ,x ,(+ y pad) ,@rest)))

(advice-add 'pdf-view-display-image :after #'pdf-center--after-display)
(advice-add 'pdf-view-redisplay-some-windows :after #'pdf-center--after-resize)
(advice-add 'pdf-util-tooltip-in-window :filter-args #'pdf-center--tooltip-args)

(provide 'pdf-center)
;;; pdf-center.el ends here
