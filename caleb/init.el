;; -*- mode: emacs-lisp; lexical-binding: t -*-
;; This file is loaded by Spacemacs at startup.
;; It must be stored in your home directory.

(defun dotspacemacs/layers ()
  "Layer configuration:
This function should only modify configuration layer settings."
  (setq-default
   ;; Base distribution to use. This is a layer contained in the directory
   ;; `+distribution'. For now available distributions are `spacemacs-base'
   ;; or `spacemacs'. (default 'spacemacs)
   dotspacemacs-distribution 'spacemacs

   ;; Lazy installation of layers (i.e. layers are installed only when a file
   ;; with a supported type is opened). Possible values are `all', `unused'
   ;; and `nil'. `unused' will lazy install only unused layers (i.e. layers
   ;; not listed in variable `dotspacemacs-configuration-layers'), `all' will
   ;; lazy install any layer that support lazy installation even the layers
   ;; listed in `dotspacemacs-configuration-layers'. `nil' disable the lazy
   ;; installation feature and you have to explicitly list a layer in the
   ;; variable `dotspacemacs-configuration-layers' to install it.
   ;; (default 'unused)
   dotspacemacs-enable-lazy-installation 'unused
   ;; If non-nil then Spacemacs will ask for confirmation before installing
   ;; a layer lazily. (default t)
   dotspacemacs-ask-for-lazy-installation t

   ;; List of additional paths where to look for configuration layers.
   ;; Paths must have a trailing slash (i.e. "~/.mycontribs/")
   dotspacemacs-configuration-layer-path '()

   ;; List of configuration layers to load.
   dotspacemacs-configuration-layers
   '(typescript
     javascript
     csv
     ;; ----------------------------------------------------------------
     ;; Example of useful layers you may want to use right away.
     ;; Uncomment some layer names and press `SPC f e R' (Vim style) or
     ;; `M-m f e R' (Emacs style) to install them.
     ;; ----------------------------------------------------------------
     git
     auto-completion
     better-defaults
     docker
     emacs-lisp
     ess
     helm
     html
     json
     julia
     markdown
     multiple-cursors
     org
     ;; black formats Python on save, at its default 88 columns; M-q wraps comments and
     ;; docstrings to the same width. Flycheck's flake8/pylint read the width from a
     ;; project's setup.cfg.
     (python :variables
             python-formatter 'black
             python-format-on-save t
             python-fill-column 88)
     slack
     spell-checking
     syntax-checking
     treemacs
     version-control
     yaml
     (shell :variables
            shell-default-shell 'vterm
            shell-default-term-shell "/bin/bash"
            shell-default-height 40
            shell-default-position 'bottom)
     )


   ;; List of additional packages that will be installed without being wrapped
   ;; in a layer (generally the packages are installed only and should still be
   ;; loaded using load/require/use-package in the user-config section below in
   ;; this file). If you need some configuration for these packages, then
   ;; consider creating a layer. You can also put the configuration in
   ;; `dotspacemacs/user-config'. To use a local version of a package, use the
   ;; `:location' property: '(your-package :location "~/path/to/your-package/")
   ;; Also include the dependencies as they will not be resolved automatically.
   dotspacemacs-additional-packages
   '(
     vterm
     agent-shell
     claude-code
     chess
     format-all
     go
     helm-bibtex  ;; Zotero search (caleb/zotero.el)
     isend-mode
     markdown-mode
     multi-term
     poly-R
     poly-markdown
     poly-org
     pdf-tools
     python-black
     (polymode :location local)
     quarto-mode
     request
     sqlite3
     slurm-mode
     org-bullets
     mixed-pitch  ;; For variable and fixed pitch fonts
     org-modern   ;; Optional for modern look
     writeroom-mode  ;; distraction-free writing (not a Spacemacs layer)
     )

   ;; A list of packages that cannot be updated.
   dotspacemacs-frozen-packages '()

   ;; A list of packages that will not be installed and loaded.
   dotspacemacs-excluded-packages '()

   ;; Defines the behaviour of Spacemacs when installing packages.
   ;; Possible values are `used-only', `used-but-keep-unused' and `all'.
   ;; `used-only' installs only explicitly used packages and deletes any unused
   ;; packages as well as their unused dependencies. `used-but-keep-unused'
   ;; installs only the used packages but won't delete unused ones. `all'
   ;; installs *all* packages supported by Spacemacs and never uninstalls them.
   ;; (default is `used-only')
   dotspacemacs-install-packages 'used-only))

(defun dotspacemacs/init ()
  "Initialization:
This function is called at the very beginning of Spacemacs startup,
before layer configuration.
It should only modify the values of Spacemacs settings."
  ;; This setq-default sexp is an exhaustive list of all the supported
  ;; spacemacs settings.
  (setq-default
   ;; If non-nil then enable support for the portable dumper. You'll need to
   ;; compile Emacs 27 from source following the instructions in file
   ;; EXPERIMENTAL.org at to root of the git repository.
   ;;
   ;; WARNING: pdumper does not work with Native Compilation, so it's disabled
   ;; regardless of the following setting when native compilation is in effect.
   ;;
   ;; (default nil)
   dotspacemacs-enable-emacs-pdumper nil

   ;; Name of executable file pointing to emacs 27+. This executable must be
   ;; in your PATH.
   ;; (default "emacs")
   dotspacemacs-emacs-pdumper-executable-file "emacs"

   ;; Name of the Spacemacs dump file. This is the file will be created by the
   ;; portable dumper in the cache directory under dumps sub-directory.
   ;; To load it when starting Emacs add the parameter `--dump-file'
   ;; when invoking Emacs 27.1 executable on the command line, for instance:
   ;;   ./emacs --dump-file=$HOME/.emacs.d/.cache/dumps/spacemacs-27.1.pdmp
   ;; (default (format "spacemacs-%s.pdmp" emacs-version))
   dotspacemacs-emacs-dumper-dump-file (format "spacemacs-%s.pdmp" emacs-version)

   ;; If non-nil ELPA repositories are contacted via HTTPS whenever it's
   ;; possible. Set it to nil if you have no way to use HTTPS in your
   ;; environment, otherwise it is strongly recommended to let it set to t.
   ;; This variable has no effect if Emacs is launched with the parameter
   ;; `--insecure' which forces the value of this variable to nil.
   ;; (default t)
   dotspacemacs-elpa-https t

   ;; Maximum allowed time in seconds to contact an ELPA repository.
   ;; (default 5)
   dotspacemacs-elpa-timeout 5

   ;; Set `gc-cons-threshold' and `gc-cons-percentage' when startup finishes.
   ;; This is an advanced option and should not be changed unless you suspect
   ;; performance issues due to garbage collection operations.
   ;; (default '(100000000 0.1))
   dotspacemacs-gc-cons '(100000000 0.1)

   ;; Set `read-process-output-max' when startup finishes.
   ;; This defines how much data is read from a foreign process.
   ;; Setting this >= 1 MB should increase performance for lsp servers
   ;; in emacs 27.
   ;; (default (* 1024 1024))
   dotspacemacs-read-process-output-max (* 1024 1024)

   ;; If non-nil then Spacelpa repository is the primary source to install
   ;; a locked version of packages. If nil then Spacemacs will install the
   ;; latest version of packages from MELPA. Spacelpa is currently in
   ;; experimental state please use only for testing purposes.
   ;; (default nil)
   dotspacemacs-use-spacelpa nil

   ;; If non-nil then verify the signature for downloaded Spacelpa archives.
   ;; (default t)
   dotspacemacs-verify-spacelpa-archives t

   ;; If non-nil then spacemacs will check for updates at startup
   ;; when the current branch is not `develop'. Note that checking for
   ;; new versions works via git commands, thus it calls GitHub services
   ;; whenever you start Emacs. (default nil)
   dotspacemacs-check-for-update nil

   ;; If non-nil, a form that evaluates to a package directory. For example, to
   ;; use different package directories for different Emacs versions, set this
   ;; to `emacs-version'. (default 'emacs-version)
   dotspacemacs-elpa-subdirectory 'emacs-version

   ;; One of `vim', `emacs' or `hybrid'.
   ;; `hybrid' is like `vim' except that `insert state' is replaced by the
   ;; `hybrid state' with `emacs' key bindings. The value can also be a list
   ;; with `:variables' keyword (similar to layers). Check the editing styles
   ;; section of the documentation for details on available variables.
   ;; (default 'vim)
   dotspacemacs-editing-style 'emacs

   ;; If non-nil show the version string in the Spacemacs buffer. It will
   ;; appear as (spacemacs version)@(emacs version)
   ;; (default t)
   dotspacemacs-startup-buffer-show-version t

   ;; Specify the startup banner. Default value is `official', it displays
   ;; the official spacemacs logo. An integer value is the index of text
   ;; banner, `random' chooses a random text banner in `core/banners'
   ;; directory. A string value must be a path to an image format supported
   ;; by your Emacs build.
   ;; If the value is nil then no banner is displayed. (default 'official)
   dotspacemacs-startup-banner 'official

   ;; Scale factor controls the scaling (size) of the startup banner. Default
   ;; value is `auto' for scaling the logo automatically to fit all buffer
   ;; contents, to a maximum of the full image height and a minimum of 3 line
   ;; heights. If set to a number (int or float) it is used as a constant
   ;; scaling factor for the default logo size.
   dotspacemacs-startup-banner-scale 'auto

   ;; List of items to show in startup buffer or an association list of
   ;; the form `(list-type . list-size)`. If nil then it is disabled.
   ;; Possible values for list-type are:
   ;; `recents' `recents-by-project' `bookmarks' `projects' `agenda' `todos'.
   ;; List sizes may be nil, in which case
   ;; `spacemacs-buffer-startup-lists-length' takes effect.
   ;; The exceptional case is `recents-by-project', where list-type must be a
   ;; pair of numbers, e.g. `(recents-by-project . (7 .  5))', where the first
   ;; number is the project limit and the second the limit on the recent files
   ;; within a project.
   dotspacemacs-startup-lists '((recents . 5)
                                (projects . 7))

   ;; True if the home buffer should respond to resize events. (default t)
   dotspacemacs-startup-buffer-responsive t

   ;; Show numbers before the startup list lines. (default t)
   dotspacemacs-show-startup-list-numbers t

   ;; The minimum delay in seconds between number key presses. (default 0.4)
   dotspacemacs-startup-buffer-multi-digit-delay 0.4

   ;; If non-nil, show file icons for entries and headings on Spacemacs home buffer.
   ;; This has no effect in terminal or if "all-the-icons" package or the font
   ;; is not installed. (default nil)
   dotspacemacs-startup-buffer-show-icons nil

   ;; Default major mode for a new empty buffer. Possible values are mode
   ;; names such as `text-mode'; and `nil' to use Fundamental mode.
   ;; (default `text-mode')
   dotspacemacs-new-empty-buffer-major-mode 'text-mode

   ;; Default major mode of the scratch buffer (default `text-mode')
   dotspacemacs-scratch-mode 'text-mode

   ;; If non-nil, *scratch* buffer will be persistent. Things you write down in
   ;; *scratch* buffer will be saved and restored automatically.
   dotspacemacs-scratch-buffer-persistent nil

   ;; If non-nil, `kill-buffer' on *scratch* buffer
   ;; will bury it instead of killing.
   dotspacemacs-scratch-buffer-unkillable nil

   ;; Initial message in the scratch buffer, such as "Welcome to Spacemacs!"
   ;; (default nil)
   dotspacemacs-initial-scratch-message nil

   ;; List of themes, the first of the list is loaded when spacemacs starts.
   ;; Press `SPC T n' to cycle to the next theme in the list (works great
   ;; with 2 themes variants, one dark and one light)
   dotspacemacs-themes '(
                         monokai
                         spacemacs-light
                         spacemacs-dark
                         leuven
                         )

   ;; Set the theme for the Spaceline. Supported themes are `spacemacs',
   ;; `all-the-icons', `custom', `doom', `vim-powerline' and `vanilla'. The
   ;; first three are spaceline themes. `doom' is the doom-emacs mode-line.
   ;; `vanilla' is default Emacs mode-line. `custom' is a user defined themes,
   ;; refer to the DOCUMENTATION.org for more info on how to create your own
   ;; spaceline theme. Value can be a symbol or list with additional properties.
   ;; (default '(spacemacs :separator wave :separator-scale 1.5))
   dotspacemacs-mode-line-theme '(spacemacs :separator wave :separator-scale 1.5)

   ;; If non-nil the cursor color matches the state color in GUI Emacs.
   ;; (default t)
   dotspacemacs-colorize-cursor-according-to-state t

   ;; Default font or prioritized list of fonts. The `:size' can be specified as
   ;; a non-negative integer (pixel size), or a floating-point (point size).
   ;; Point size is recommended, because it's device independent. (default 10.0)
   ;; Source Code Pro installed to ~/.local/share/fonts (from Adobe's GitHub).
   dotspacemacs-default-font '("Source Code Pro"
                               :size 10.0
                               :weight normal
                               :width normal)

   ;; The leader key (default "SPC")
   dotspacemacs-leader-key "SPC"

   ;; The key used for Emacs commands `M-x' (after pressing on the leader key).
   ;; (default "SPC")
   dotspacemacs-emacs-command-key "SPC"

   ;; The key used for Vim Ex commands (default ":")
   dotspacemacs-ex-command-key ":"

   ;; The leader key accessible in `emacs state' and `insert state'
   ;; (default "M-m")
   dotspacemacs-emacs-leader-key "M-m"

   ;; Major mode leader key is a shortcut key which is the equivalent of
   ;; pressing `<leader> m`. Set it to `nil` to disable it. (default ",")
   dotspacemacs-major-mode-leader-key ","

   ;; Major mode leader key accessible in `emacs state' and `insert state'.
   ;; (default "C-M-m" for terminal mode, "<M-return>" for GUI mode).
   ;; Thus M-RET should work as leader key in both GUI and terminal modes.
   ;; C-M-m also should work in terminal mode, but not in GUI mode.
   dotspacemacs-major-mode-emacs-leader-key (if window-system "<M-return>" "C-M-m")

   ;; These variables control whether separate commands are bound in the GUI to
   ;; the key pairs `C-i', `TAB' and `C-m', `RET'.
   ;; Setting it to a non-nil value, allows for separate commands under `C-i'
   ;; and TAB or `C-m' and `RET'.
   ;; In the terminal, these pairs are generally indistinguishable, so this only
   ;; works in the GUI. (default nil)
   dotspacemacs-distinguish-gui-tab nil

   ;; Name of the default layout (default "Default")
   dotspacemacs-default-layout-name "Default"

   ;; If non-nil the default layout name is displayed in the mode-line.
   ;; (default nil)
   dotspacemacs-display-default-layout nil

   ;; If non-nil then the last auto saved layouts are resumed automatically upon
   ;; start. (default nil)
   dotspacemacs-auto-resume-layouts nil

   ;; If non-nil, auto-generate layout name when creating new layouts. Only has
   ;; effect when using the "jump to layout by number" commands. (default nil)
   dotspacemacs-auto-generate-layout-names nil

   ;; Size (in MB) above which spacemacs will prompt to open the large file
   ;; literally to avoid performance issues. Opening a file literally means that
   ;; no major mode or minor modes are active. (default is 1)
   dotspacemacs-large-file-size 1

   ;; Location where to auto-save files. Possible values are `original' to
   ;; auto-save the file in-place, `cache' to auto-save the file to another
   ;; file stored in the cache directory and `nil' to disable auto-saving.
   ;; (default 'cache)
   dotspacemacs-auto-save-file-location 'cache

   ;; Maximum number of rollback slots to keep in the cache. (default 5)
   dotspacemacs-max-rollback-slots 5

   ;; If non-nil, the paste transient-state is enabled. While enabled, after you
   ;; paste something, pressing `C-j' and `C-k' several times cycles through the
   ;; elements in the `kill-ring'. (default nil)
   dotspacemacs-enable-paste-transient-state nil

   ;; Which-key delay in seconds. The which-key buffer is the popup listing
   ;; the commands bound to the current keystroke sequence. (default 0.4)
   dotspacemacs-which-key-delay 0.4

   ;; Which-key frame position. Possible values are `right', `bottom' and
   ;; `right-then-bottom'. right-then-bottom tries to display the frame to the
   ;; right; if there is insufficient space it displays it at the bottom.
   ;; (default 'bottom)
   dotspacemacs-which-key-position 'bottom

   ;; Control where `switch-to-buffer' displays the buffer. If nil,
   ;; `switch-to-buffer' displays the buffer in the current window even if
   ;; another same-purpose window is available. If non-nil, `switch-to-buffer'
   ;; displays the buffer in a same-purpose window even if the buffer can be
   ;; displayed in the current window. (default nil)
   dotspacemacs-switch-to-buffer-prefers-purpose nil

   ;; If non-nil a progress bar is displayed when spacemacs is loading. This
   ;; may increase the boot time on some systems and emacs builds, set it to
   ;; nil to boost the loading time. (default t)
   dotspacemacs-loading-progress-bar t

   ;; If non-nil the frame is fullscreen when Emacs starts up. (default nil)
   ;; (Emacs 24.4+ only)
   dotspacemacs-fullscreen-at-startup nil

   ;; If non-nil `spacemacs/toggle-fullscreen' will not use native fullscreen.
   ;; Use to disable fullscreen animations in OSX. (default nil)
   dotspacemacs-fullscreen-use-non-native nil

   ;; If non-nil the frame is maximized when Emacs starts up.
   ;; Takes effect only if `dotspacemacs-fullscreen-at-startup' is nil.
   ;; (default t) (Emacs 24.4+ only)
   dotspacemacs-maximized-at-startup t

   ;; If non-nil the frame is undecorated when Emacs starts up. Combine this
   ;; variable with `dotspacemacs-maximized-at-startup' to obtain fullscreen
   ;; without external boxes. Also disables the internal border. (default nil)
   dotspacemacs-undecorated-at-startup nil

   ;; A value from the range (0..100), in increasing opacity, which describes
   ;; the transparency level of a frame when it's active or selected.
   ;; Transparency can be toggled through `toggle-transparency'. (default 90)
   dotspacemacs-active-transparency 90

   ;; A value from the range (0..100), in increasing opacity, which describes
   ;; the transparency level of a frame when it's inactive or deselected.
   ;; Transparency can be toggled through `toggle-transparency'. (default 90)
   dotspacemacs-inactive-transparency 90

   ;; A value from the range (0..100), in increasing opacity, which describes the
   ;; transparency level of a frame background when it's active or selected. Transparency
   ;; can be toggled through `toggle-background-transparency'. (default 90)
   dotspacemacs-background-transparency 90

   ;; If non-nil show the titles of transient states. (default t)
   dotspacemacs-show-transient-state-title t

   ;; If non-nil show the color guide hint for transient state keys. (default t)
   dotspacemacs-show-transient-state-color-guide t

   ;; If non-nil unicode symbols are displayed in the mode line.
   ;; If you use Emacs as a daemon and wants unicode characters only in GUI set
   ;; the value to quoted `display-graphic-p'. (default t)
   dotspacemacs-mode-line-unicode-symbols t

   ;; If non-nil smooth scrolling (native-scrolling) is enabled. Smooth
   ;; scrolling overrides the default behavior of Emacs which recenters point
   ;; when it reaches the top or bottom of the screen. (default t)
   dotspacemacs-smooth-scrolling t

   ;; Show the scroll bar while scrolling. The auto hide time can be configured
   ;; by setting this variable to a number. (default t)
   dotspacemacs-scroll-bar-while-scrolling t

   ;; Control line numbers activation.
   ;; If set to `t', `relative' or `visual' then line numbers are enabled in all
   ;; `prog-mode' and `text-mode' derivatives. If set to `relative', line
   ;; numbers are relative. If set to `visual', line numbers are also relative,
   ;; but only visual lines are counted. For example, folded lines will not be
   ;; counted and wrapped lines are counted as multiple lines.
   ;; This variable can also be set to a property list for finer control:
   ;; '(:relative nil
   ;;   :visual nil
   ;;   :disabled-for-modes dired-mode
   ;;                       doc-view-mode
   ;;                       markdown-mode
   ;;                       org-mode
   ;;                       pdf-view-mode
   ;;                       text-mode
   ;;   :size-limit-kb 1000)
   ;; When used in a plist, `visual' takes precedence over `relative'.
   ;; (default nil)
   dotspacemacs-line-numbers nil

   ;; Code folding method. Possible values are `evil', `origami' and `vimish'.
   ;; (default 'evil)
   dotspacemacs-folding-method 'evil

   ;; If non-nil and `dotspacemacs-activate-smartparens-mode' is also non-nil,
   ;; `smartparens-strict-mode' will be enabled in programming modes.
   ;; (default nil)
   dotspacemacs-smartparens-strict-mode nil

   ;; If non-nil smartparens-mode will be enabled in programming modes.
   ;; (default t)
   dotspacemacs-activate-smartparens-mode t

   ;; If non-nil pressing the closing parenthesis `)' key in insert mode passes
   ;; over any automatically added closing parenthesis, bracket, quote, etc...
   ;; This can be temporary disabled by pressing `C-q' before `)'. (default nil)
   dotspacemacs-smart-closing-parenthesis nil

   ;; Select a scope to highlight delimiters. Possible values are `any',
   ;; `current', `all' or `nil'. Default is `all' (highlight any scope and
   ;; emphasis the current one). (default 'all)
   dotspacemacs-highlight-delimiters 'all

   ;; If non-nil, start an Emacs server if one is not already running.
   ;; (default nil)
   dotspacemacs-enable-server nil

   ;; Set the emacs server socket location.
   ;; If nil, uses whatever the Emacs default is, otherwise a directory path
   ;; like \"~/.emacs.d/server\". It has no effect if
   ;; `dotspacemacs-enable-server' is nil.
   ;; (default nil)
   dotspacemacs-server-socket-dir nil

   ;; If non-nil, advise quit functions to keep server open when quitting.
   ;; (default nil)
   dotspacemacs-persistent-server nil

   ;; List of search tool executable names. Spacemacs uses the first installed
   ;; tool of the list. Supported tools are `rg', `ag', `pt', `ack' and `grep'.
   ;; (default '("rg" "ag" "pt" "ack" "grep"))
   dotspacemacs-search-tools '("rg" "ag" "ack" "grep")

   ;; Format specification for setting the frame title.
   ;; %a - the `abbreviated-file-name', or `buffer-name'
   ;; %t - `projectile-project-name'
   ;; %I - `invocation-name'
   ;; %S - `system-name'
   ;; %U - contents of $USER
   ;; %b - buffer name
   ;; %f - visited file name
   ;; %F - frame name
   ;; %s - process status
   ;; %p - percent of buffer above top of window, or Top, Bot or All
   ;; %P - percent of buffer above bottom of window, perhaps plus Top, or Bot or All
   ;; %m - mode name
   ;; %n - Narrow if appropriate
   ;; %z - mnemonics of buffer, terminal, and keyboard coding systems
   ;; %Z - like %z, but including the end-of-line format
   ;; If nil then Spacemacs uses default `frame-title-format' to avoid
   ;; performance issues, instead of calculating the frame title by
   ;; `spacemacs/title-prepare' all the time.
   ;; (default "%I@%S")
   dotspacemacs-frame-title-format "%I@%S"

   ;; Format specification for setting the icon title format
   ;; (default nil - same as frame-title-format)
   dotspacemacs-icon-title-format nil

   ;; Color highlight trailing whitespace in all prog-mode and text-mode derived
   ;; modes such as c++-mode, python-mode, emacs-lisp, html-mode, rst-mode etc.
   ;; (default t)
   dotspacemacs-show-trailing-whitespace t

   ;; Delete whitespace while saving buffer. Possible values are `all'
   ;; to aggressively delete empty line and long sequences of whitespace,
   ;; `trailing' to delete only the whitespace at end of lines, `changed' to
   ;; delete only whitespace for changed lines or `nil' to disable cleanup.
   ;; (default nil)
   dotspacemacs-whitespace-cleanup 'changed

   ;; If non-nil activate `clean-aindent-mode' which tries to correct
   ;; virtual indentation of simple modes. This can interfere with mode specific
   ;; indent handling like has been reported for `go-mode'.
   ;; If it does deactivate it here.
   ;; (default t)
   dotspacemacs-use-clean-aindent-mode t

   ;; Accept SPC as y for prompts if non-nil. (default nil)
   dotspacemacs-use-SPC-as-y nil

   ;; If non-nil shift your number row to match the entered keyboard layout
   ;; (only in insert state). Currently supported keyboard layouts are:
   ;; `qwerty-us', `qwertz-de' and `querty-ca-fr'.
   ;; New layouts can be added in `spacemacs-editing' layer.
   ;; (default nil)
   dotspacemacs-swap-number-row nil

   ;; Either nil or a number of seconds. If non-nil zone out after the specified
   ;; number of seconds. (default nil)
   dotspacemacs-zone-out-when-idle nil

   ;; Run `spacemacs/prettify-org-buffer' when
   ;; visiting README.org files of Spacemacs.
   ;; (default nil)
   dotspacemacs-pretty-docs nil

   ;; If nil the home buffer shows the full path of agenda items
   ;; and todos. If non-nil only the file name is shown.
   dotspacemacs-home-shorten-agenda-source nil

   ;; If non-nil then byte-compile some of Spacemacs files.
   dotspacemacs-byte-compile nil))

(defun dotspacemacs/user-env ()
  "Environment variables setup.
This function defines the environment variables for your Emacs session. By
default it calls `spacemacs/load-spacemacs-env' which loads the environment
variables declared in `~/.spacemacs.env' or `~/.spacemacs.d/.spacemacs.env'.
See the header of this file for more information."
  (spacemacs/load-spacemacs-env)
  )

(defun dotspacemacs/user-init ()
  "Initialization for user code:
This function is called immediately after `dotspacemacs/init', before layer
configuration.
It is mostly for variables that should be set before packages are loaded.
If you are unsure, try setting them in `dotspacemacs/user-config' first."

  ;; ------------------------------------------------------------------
  ;; Never reconnect to remote (TRAMP/cluster) hosts at startup
  ;; ------------------------------------------------------------------
  ;; Ignore --resume-layouts (passed by `SPC q r'), so the old session
  ;; (often on a dead cluster node) is never restored.
  (setq spacemacs-force-resume-layouts nil)

  ;; ------------------------------------------------------------------
  ;; Offer to reopen the last session's buffers
  ;; ------------------------------------------------------------------
  ;; Local files: `desktop' saves the open buffers on exit and we ask at
  ;; startup before restoring them (`desktop-save-mode' itself is left off:
  ;; it would restore without asking).  Remote (TRAMP) files are kept out of
  ;; desktop and listed in their own file; they are offered afterwards, host
  ;; by host, and only when reaching the host can't hang (see
  ;; `my/offer-remote-restore').
  (require 'desktop)
  ;; Same place the spacemacs-visual layer points desktop at, so the two agree.
  (setq desktop-dirname spacemacs-cache-directory
        desktop-path (list desktop-dirname)
        desktop-files-not-to-save "\\`/[^/:]*:"   ; remote files and dirs
        desktop-restore-frames nil                ; buffers only, not windows
        desktop-load-locked-desktop 'check-pid)
  (defun my/desktop-save-on-exit ()
    (make-directory desktop-dirname t)
    ;; Always replace the saved session with this one, without desktop's
    ;; "not loaded from a file, overwrite?" question (asked when you
    ;; declined the restore at startup).
    (let ((file (desktop-full-file-name desktop-dirname)))
      (when (file-exists-p file)
        (setq desktop-file-modtime
              (file-attribute-modification-time (file-attributes file)))))
    (desktop-save desktop-dirname t))
  (add-hook 'kill-emacs-hook #'my/desktop-save-on-exit)

  (defun my/offer-desktop-restore ()
    "Ask whether to reopen the buffers saved when Emacs last exited."
    (let* ((file (expand-file-name desktop-base-file-name desktop-dirname))
           (count (if (file-exists-p file)
                      (with-temp-buffer
                        (insert-file-contents file)
                        (how-many "^(desktop-create-buffer" (point-min) (point-max)))
                    0)))
      (when (and (> count 0)
                 (y-or-n-p (format "Reopen %d buffer%s from your last session? "
                                   count (if (= count 1) "" "s"))))
        (desktop-read desktop-dirname)))
    (my/offer-remote-restore)
    ;; Then the Claude sessions (caleb/claude-cluster.el); loading it pulls
    ;; in vterm, so only when some were saved.
    (when (file-exists-p (expand-file-name "claude-sessions.eld"
                                           spacemacs-cache-directory))
      (claude-cluster-restore-sessions)))

  ;; Remote files of the last session.
  (defvar my/remote-files-file
    (expand-file-name "remote-files.eld" spacemacs-cache-directory))
  (defvar my/remote-files-pending 'unread
    "Remote files from the last session not yet reopened or declined.")
  ;; Compute-node name regexp -> login host, per cluster.  Mirrors
  ;; `claude-cluster-clusters' (caleb/claude-cluster.el), which isn't loaded
  ;; yet at startup.
  (defconst my/cluster-login-hosts
    '(("\\`cn-[a-z][0-9]+\\'" . "mila")
      ("\\`\\(lca[a-z0-9]\\{4\\}\\|lg[a-z0-9]\\{5\\}\\)\\'" . "lynx")))

  (defun my/cluster-login-host (node)
    "Login host of the cluster NODE belongs to, or nil."
    (cdr (seq-find (lambda (c) (string-match-p (car c) node)) my/cluster-login-hosts)))

  (defun my/remote-files-pending ()
    (when (eq my/remote-files-pending 'unread)
      (setq my/remote-files-pending
            (ignore-errors
              (with-temp-buffer
                (insert-file-contents my/remote-files-file)
                (read (current-buffer))))))
    my/remote-files-pending)

  (defun my/remote-files-save-on-exit ()
    "Save the open remote files, plus any from the last session not dealt with."
    (let ((open (delq nil (mapcar (lambda (b)
                                    (let ((f (buffer-file-name b)))
                                      (and f (file-remote-p f) f)))
                                  (buffer-list)))))
      (with-temp-file my/remote-files-file
        (prin1 (delete-dups (append open (my/remote-files-pending)))
               (current-buffer)))))
  (add-hook 'kill-emacs-hook #'my/remote-files-save-on-exit)

  (defun my/ssh-ok (&rest args)
    (let ((default-directory (expand-file-name "~/")))
      (zerop (apply #'call-process "ssh" nil nil nil args))))

  (defun my/cluster-running-nodes (login)
    "Nodes of your running Slurm jobs on LOGIN's cluster (call only while logged in)."
    (let ((default-directory (expand-file-name "~/")))
      (with-temp-buffer
        (when (zerop (call-process "ssh" nil t nil "-T" "-o" "BatchMode=yes"
                                   "-o" "ConnectTimeout=10" login
                                   "squeue --me -h -t R -o %N"))
          (split-string (buffer-string) "[\n,]" t "[ \t]+")))))

  (defun my/open-files-quietly (files)
    "Visit FILES without switching to them; return how many opened."
    (let ((n 0))
      (dolist (f files n)
        (condition-case err
            (progn (find-file-noselect f) (setq n (1+ n)))
          (error (message "Could not reopen %s: %s" f (error-message-string err)))))))

  (defun my/offer-remote-restore ()
    "Offer the last session's remote files, host by host.
A host is contacted only when that can't hang: cluster nodes only while
you're logged in to the cluster, and only if the node still runs one of
your jobs (otherwise the files are offered through the login node, since
home and /network are shared); other hosts only over a live ssh master.
Files that can't be offered now stay listed; run this again later."
    (interactive)
    (let* ((files (my/remote-files-pending))
           (by-host (seq-group-by (lambda (f) (file-remote-p f 'host)) files))
           (logged-in nil) (nodes nil) (waiting nil) (opened 0))   ; per login host
      (dolist (group by-host)
        (let* ((host (car group)) (fs (cdr group))
               (node (car (split-string host "\\.")))
               (n (length fs))
               (what (format "%d file%s on %s" n (if (= n 1) "" "s") node))
               (login (my/cluster-login-host node))
               (open nil) (settled t))
          (if (not login)
              (if (my/ssh-ok "-O" "check" host)
                  (setq open (and (y-or-n-p (format "Also reopen %s? " what)) fs))
                (setq settled nil) (push what waiting))
            (unless (assoc login logged-in)
              (push (cons login (my/ssh-ok "-O" "check" login)) logged-in))
            (if (not (cdr (assoc login logged-in)))
                (progn (setq settled nil) (push what waiting))
              (unless (assoc login nodes)
                (push (cons login (my/cluster-running-nodes login)) nodes))
              (if (member node (cdr (assoc login nodes)))
                  (setq open (and (y-or-n-p (format "Also reopen %s? " what)) fs))
                (let ((shared (seq-filter
                               (lambda (f)
                                 (string-match-p "\\`\\(/home/\\|/network/\\|~\\)"
                                                 (file-remote-p f 'localname)))
                               fs)))
                  (when (and shared
                             (y-or-n-p (format "%s is no longer one of your jobs.  Reopen its %d shared file%s through the login node? "
                                               node (length shared)
                                               (if (= (length shared) 1) "" "s"))))
                    (setq open (mapcar (lambda (f)
                                         (concat "/ssh:" login ":"
                                                 (file-remote-p f 'localname)))
                                       shared)))))))
          (when open (setq opened (+ opened (my/open-files-quietly open))))
          (when settled
            (setq my/remote-files-pending
                  (seq-difference my/remote-files-pending fs)))))
      (cond (waiting
             (message "Not reopened yet: %s (not connected).  Log in, then M-x my/offer-remote-restore"
                      (string-join (nreverse waiting) ", ")))
            ((> opened 0)
             (message "Reopened %d remote file%s (see SPC b b)"
                      opened (if (= opened 1) "" "s"))))))
  ;; After startup has settled, so the prompt isn't lost behind the home buffer.
  ;; Under `emacs --daemon' there is no frame to ask in: a prompt then blocks
  ;; the daemon on its invisible terminal and no client frame ever appears.
  ;; So wait for the first client frame and ask there.
  (defun my/offer-desktop-restore-in-first-frame ()
    (remove-hook 'server-after-make-frame-hook
                 #'my/offer-desktop-restore-in-first-frame)
    (run-with-idle-timer 0.5 nil #'my/offer-desktop-restore))
  (if (daemonp)
      (add-hook 'server-after-make-frame-hook
                #'my/offer-desktop-restore-in-first-frame)
    (run-with-idle-timer 0.5 nil #'my/offer-desktop-restore))

  ;; Spacemacs core's home buffer calls the function `projectile-known-projects'
  ;; (projectile >= 2.9); older projectile only has the variable, and the
  ;; failed autoload makes every new client frame error out.  Supply it.
  (with-eval-after-load 'projectile
    (when (or (not (fboundp 'projectile-known-projects))
              (autoloadp (symbol-function 'projectile-known-projects)))
      (defun projectile-known-projects ()
        "Known projects, loading them from file on first use."
        (unless projectile-known-projects
          (ignore-errors (projectile-load-known-projects)))
        projectile-known-projects)))

  ;; Drop remote files from recent files and remote dirs from known
  ;; projects, so the home buffer never touches a dead host.
  ;; `file-remote-p' only parses the path; it never opens a connection.
  (with-eval-after-load 'recentf
    (add-to-list 'recentf-exclude #'file-remote-p)
    (advice-add 'recentf-load-list :after
                (lambda (&rest _)
                  (setq recentf-list (seq-remove #'file-remote-p recentf-list)))))
  (with-eval-after-load 'projectile
    (setq projectile-ignored-project-function #'file-remote-p)
    ;; Never look for a project root on a remote (TRAMP) directory.  Mode
    ;; lines, process filters and other background code call this on every
    ;; redisplay or chunk of output; in a buffer on a cluster node each call
    ;; is several ssh round trips, and a slow connection froze Emacs at 100%
    ;; CPU until C-g (2026-12-10).  Projectile commands just don't treat
    ;; remote buffers as projects; find-file and dired still browse the node.
    (advice-add 'projectile-project-root :around
                (lambda (orig &optional dir)
                  (unless (file-remote-p (or dir default-directory))
                    (funcall orig dir)))
                '((name . my/projectile-skip-remote)))
    (advice-add 'projectile-load-known-projects :after
                (lambda (&rest _)
                  (setq projectile-known-projects
                        (seq-remove #'file-remote-p projectile-known-projects)))))
  )


(defun dotspacemacs/user-load ()
  "Library to load while dumping.
This function is called only while dumping Spacemacs configuration. You can
`require' or `load' the libraries of your choice that will be included in the
dump."
  )

(defun dotspacemacs/user-config ()
  "Configuration for user code:
This function is called at the very end of Spacemacs startup, after layer
configuration.
Put your configuration code here, except for variables that should be set
before packages are loaded."
  ;; Handle multi-hop TRAMP connections
  (with-eval-after-load 'tramp

    ;; recognize Mila's OTP prompt
    (customize-set-variable 'tramp-password-prompt-regexp
                            (concat "^.*"
                                    (regexp-opt '("passphrase" "Passphrase"
                                                  "password" "Password"
                                                  "please enter otp"
                                                  "Enter the OTP"
                                                  "Verification code"
                                                  "OTP") t)
                                    ".*:\\s-*"))

    ;; increase timeout for slow 2FA
    (setq tramp-connection-timeout 60)

    ;; Disable desktop save for remote files completely
    (setq desktop-files-not-to-save "^/[^/:]*:")

    ;; Don't keep any connection history for remote hosts
    (setq tramp-histfile-override "/dev/null")

    ;; Don't let version control probe remote directories (another source
    ;; of synchronous ssh round trips from background code).
    (setq vc-ignore-dir-regexp
          (format "\\(%s\\)\\|\\(%s\\)"
                  vc-ignore-dir-regexp tramp-file-name-regexp)))

  ;; TRAMP locks a connection while it reads or writes, and unlocks it in an
  ;; `unwind-protect' cleanup.  A quit can interrupt that cleanup too: Helm
  ;; collects candidates in `while-no-input', so typing quickly on a remote
  ;; path could leave the lock on for good, and every later access to the
  ;; host failed with "Forbidden reentrant call of Tramp".  Make sure the
  ;; call that took the lock always releases it.
  (defun my/tramp-always-unlock (fn proc-or-vec &rest args)
    "Call FN on PROC-OR-VEC and ARGS; never leave behind a lock it took."
    (let* ((proc (if (processp proc-or-vec)
                     proc-or-vec
                   (tramp-get-connection-process proc-or-vec)))
           (locked (tramp-get-connection-property proc "locked"))
           (quit inhibit-quit)
           (inhibit-quit t)
           (done nil))
      (unwind-protect
          (prog1 (let ((inhibit-quit quit)) (apply fn proc-or-vec args))
            (setq done t))
        ;; LOCKED means an outer call holds it: that one will release it.
        (unless locked
          (tramp-flush-connection-property proc "locked"))
        ;; Already leaving because of typed input: more input arriving now
        ;; would otherwise turn into a stray C-g once we're out.
        (when (and (not done) throw-on-input (eq quit-flag throw-on-input))
          (setq quit-flag nil)))))
  (with-eval-after-load 'tramp
    (advice-add 'tramp-accept-process-output :around #'my/tramp-always-unlock)
    (advice-add 'tramp-send-string :around #'my/tramp-always-unlock))

  ;; Let TRAMP reuse the ssh connections from ~/.ssh/config (ControlMaster)
  ;; instead of forcing its own ControlPath, which made every TRAMP access
  ;; open a fresh login and ask for 2FA again.
  (with-eval-after-load 'tramp-sh
    (setq tramp-use-ssh-controlmaster-options nil))

  (add-hook 'org-mode-hook 'auto-fill-mode)

  (add-hook 'org-mode-hook
            (lambda ()
              (setq fill-column 100)))  ; Change 80 to your preferred width

  ;; LaTeX: wrap prose and comments while typing (M-q refills a paragraph) and show a guide at the wrap column.
  ;; The width is fill-column: 118 here, unless a project's .dir-locals.el sets its own (applied after it).
  ;; latex-mode is Emacs's own LaTeX mode, LaTeX-mode AUCTeX's (not installed, but harmless).
  (defun caleb/latex-wrap-setup ()
    "Wrap at 118, between words, and use .dir-locals.el over TRAMP too.
Emacs skips .dir-locals.el for remote files by default; enabling it just
here avoids extra ssh round trips for every other remote file."
    (setq-local word-wrap t)
    (setq-local fill-column 118) ; before .dir-locals.el, which may override it
    (when (file-remote-p default-directory)
      (let ((enable-remote-dir-locals t))
        (hack-dir-local-variables-non-file-buffer))))
  (dolist (hook '(latex-mode-hook LaTeX-mode-hook))
    (add-hook hook #'auto-fill-mode)
    (add-hook hook #'display-fill-column-indicator-mode)
    (add-hook hook #'caleb/latex-wrap-setup))
  (defvar caleb/latex-prose-environments
    '("document" "abstract" "itemize" "enumerate" "description" "quote" "quotation")
    "Environments whose text `caleb/latex-fill-buffer' rewraps.")
  (defun caleb/latex-fill-buffer ()
    "Rewrap the prose in this LaTeX buffer at `fill-column'.
Leaves alone the preamble, comments, display math, environments not in
`caleb/latex-prose-environments' (tables, figures, equations, code), and
paragraphs containing a comment, \\\\ or \\verb, where joining lines could
change the output."
    (interactive "*")
    (let ((structural (concat "[ \t]*\\(?:$\\|%\\|\\\\\\(?:begin\\|end\\|part\\|chapter\\|\\(?:sub\\)*section"
                              "\\|\\(?:sub\\)?paragraph\\|label\\|caption\\|input\\|include\\|bibliography"
                              "\\|bibliographystyle\\|maketitle\\|appendix\\|newpage\\|clearpage\\|centering"
                              "\\|vspace\\|hspace\\|newcommand\\|renewcommand\\|def\\|setlength\\)\\*?\\(?:[^a-zA-Z*]\\|$\\)\\)"))
          (risky "\\(?:^\\|[^\\]\\)%\\|\\\\\\\\\\|\\\\verb\\|\\\\lstinline\\|\\\\\\[\\|\\\\\\]\\|\\$\\$")
          (case-fold-search nil)
          (count 0))
      (save-excursion
        (goto-char (point-min))
        (when (re-search-forward "^[ \t]*\\\\begin{document}" nil t)
          (forward-line 1))
        (while (not (or (eobp) (looking-at "[ \t]*\\\\end{document}")))
          (cond
           ;; an environment that isn't prose: skip to its matching \end
           ((and (looking-at "[ \t]*\\\\begin{\\([^}\n]+\\)}")
                 (not (member (match-string 1) caleb/latex-prose-environments)))
            (let ((re (format "\\\\\\(begin\\|end\\){%s}" (regexp-quote (match-string 1))))
                  (depth 0) (done nil))
              (while (not done)
                (if (not (re-search-forward re nil t))
                    (progn (goto-char (point-max)) (setq done t))
                  (setq depth (+ depth (if (equal (match-string 1) "begin") 1 -1))
                        done (<= depth 0))))
              (forward-line 1)))
           ;; display math: skip to the line that closes it
           ((looking-at "[ \t]*\\(\\\\\\[\\|\\$\\$\\)")
            (let ((close (if (equal (match-string 1) "$$") "$$" "\\]")))
              (goto-char (match-end 0))
              (unless (search-forward close nil t) (goto-char (point-max)))
              (forward-line 1)))
           ((looking-at structural) (forward-line 1))
           (t
            (let ((beg (point)) (end (make-marker)))
              (forward-line 1)
              (while (not (or (eobp) (looking-at structural)
                              (looking-at "[ \t]*\\(?:\\\\item\\(?:[^a-zA-Z]\\|$\\)\\|\\\\\\[\\|\\$\\$\\)")))
                (forward-line 1))
              (set-marker end (point))
              (unless (save-excursion (goto-char beg) (re-search-forward risky end t))
                (let ((old (buffer-substring-no-properties beg end)))
                  (fill-region-as-paragraph beg end)
                  (unless (equal old (buffer-substring-no-properties beg end))
                    (setq count (1+ count)))))
              (goto-char end)
              (set-marker end nil))))))
      (message "Rewrapped %d paragraph%s at column %d" count (if (= count 1) "" "s") fill-column)))

  ;; M-= and SPC x c count LaTeX words as printed, not as typed.
  (with-eval-after-load 'tex-mode
    (load (expand-file-name "caleb/latex-word-count" user-emacs-directory) t t))

  ;; First, explicitly set variable-pitch font to Garamond
  (custom-set-faces
   '(variable-pitch ((t (:family "EB Garamond" :height 160))))
   )

  ;; Monokai leaves the ANSI/terminal blues at Emacs's defaults (blue1/blue2),
  ;; which are unreadable on a dark background.  Lighten every face that
  ;; inherits them: vterm, eat, term, shell, compilation, Claude buffers.
  (custom-set-faces
   '(ansi-color-blue ((t (:foreground "#6A9FFF" :background "#6A9FFF"))))
   '(ansi-color-bright-blue ((t (:foreground "#9CC2FF" :background "#9CC2FF"))))
   '(term-color-blue ((t (:foreground "#6A9FFF" :background "#6A9FFF"))))
   '(term-color-bright-blue ((t (:foreground "#9CC2FF" :background "#9CC2FF"))))
   '(vterm-color-blue ((t (:foreground "#6A9FFF" :background "#6A9FFF"))))
   '(vterm-color-bright-blue ((t (:foreground "#9CC2FF" :background "#9CC2FF"))))
   '(eat-term-color-4 ((t (:foreground "#6A9FFF" :background "#6A9FFF"))))
   '(eat-term-color-12 ((t (:foreground "#9CC2FF" :background "#9CC2FF"))))
   '(info-indented-text ((t (:foreground "#9CC2FF"))))
   '(alert-low-face ((t (:foreground "#9CC2FF"))))
   '(custom-set ((t (:foreground "#9CC2FF"))))
   '(persp-face-lighter-buffer-not-in-persp ((t (:foreground "#9CC2FF")))))

  ;; Set the main text content face
  ;; Vibrant org-mode heading colors optimized for dark Monokai theme
  (with-eval-after-load 'org
    (custom-set-faces
     ;; Main heading colors with Monokai-inspired palette - high contrast for dark backgrounds
     '(org-level-1 ((t (:family "EB Garamond" :height 180 :weight bold
                                :foreground "#66D9EF"))))  ;; Bright cyan - Monokai's function color
     '(org-level-2 ((t (:family "EB Garamond" :height 160 :weight semi-bold
                                :foreground "#A6E22E"))))  ;; Bright green - Monokai's identifier color
     '(org-level-3 ((t (:family "EB Garamond" :height 150
                                :foreground "#FD971F"))))  ;; Bright orange - Monokai's constant color
     '(org-level-4 ((t (:family "EB Garamond" :height 140
                                :foreground "#F92672"))))  ;; Magenta/pink - Monokai's keyword color
     '(org-level-5 ((t (:family "EB Garamond" :height 140
                                :foreground "#AE81FF"))))  ;; Purple - Monokai's number color
     '(org-level-6 ((t (:family "EB Garamond" :height 140
                                :foreground "#E6DB74"))))  ;; Yellow - Monokai's string color
     '(org-level-7 ((t (:family "EB Garamond" :height 140
                                :foreground "#A1EFE4"))))  ;; Light teal - Monokai complement
     '(org-level-8 ((t (:family "EB Garamond" :height 140
                                :foreground "#F8F8F2"))))  ;; Bright white - Monokai text color

     ;; Document title in eye-catching color
     '(org-document-title ((t (:family "EB Garamond" :height 200 :weight bold
                                       :foreground "#FD971F"))))  ;; Bright orange for title
     ))

  ;; Crucial - override the variable-pitch defaults for text content
  '(variable-pitch ((t (:family "EB Garamond" :height 160))))

  ;; Keep fixed-pitch for code blocks and tables
  '(org-block ((t (:inherit fixed-pitch))))
  '(org-code ((t (:inherit fixed-pitch))))
  '(org-table ((t (:inherit fixed-pitch))))
  '(org-verbatim ((t (:inherit fixed-pitch))))
  '(org-special-keyword ((t (:inherit fixed-pitch))))
  '(org-meta-line ((t (:inherit fixed-pitch))))

  ;; Create a specific function for Org-mode setup
  (defun my-org-mode-setup ()
    "Custom setup for Org mode with proper Garamond font."
    ;; Force the variable-pitch-mode to use our settings
    (variable-pitch-mode 1)
    ;; Directly apply Garamond to buffer
    (buffer-face-set '(:family "EB Garamond" :height 160)))

  ;; Add this function to org-mode-hook
  (add-hook 'org-mode-hook 'my-org-mode-setup)
  (add-hook 'org-mode-hook 'visual-line-mode)

  ;; Open PDFs in pdf-view-mode without running `pdf-tools-install' by hand.
  ;; pdf-loader-install defers loading until the first PDF; epdfinfo is
  ;; already built, so it won't prompt to compile.
  (pdf-loader-install)

  ;; Remote auto-revert is off (below), so PDFs on the cluster get their own
  ;; non-blocking watcher (caleb/remote-pdf-revert.el): reload on change.
  (autoload 'remote-pdf-revert-maybe
    (expand-file-name "caleb/remote-pdf-revert" user-emacs-directory))
  (autoload 'remote-pdf-revert-login
    (expand-file-name "caleb/remote-pdf-revert" user-emacs-directory) nil t)
  (add-hook 'pdf-view-mode-hook #'remote-pdf-revert-maybe)

  ;; Centre pages shorter than the window (e.g. at fit-width) vertically.
  (with-eval-after-load 'pdf-view
    (load (expand-file-name "caleb/pdf-center" user-emacs-directory) t t))

  ;; SPC a z searches the Zotero library (caleb/zotero.el).
  (autoload 'caleb/zotero (expand-file-name "caleb/zotero" user-emacs-directory) nil t)
  (spacemacs/set-leader-keys "az" 'caleb/zotero)

  ;; Assign fill-region to C-c f
  (global-set-key (kbd "C-c f") 'fill-region)

  ;; Add to dotspacemacs/user-config in your ~/.spacemacs file

  ;; Don't auto-revert remote (TRAMP) files: polling a buffer whose cluster
  ;; node has gone away makes Emacs try to ssh there every few seconds.
  ;; Local files (e.g. ones Claude Code edits) still auto-revert.
  (setq auto-revert-remote-files nil)

  ;; New `emacsclient -c' frames open on the Spacemacs home screen rather
  ;; than whatever buffer was last shown (often a remote file).
  (setq initial-buffer-choice
        (lambda ()
          ;; Redraw the home buffer (banner, recents, projects) before showing it.
          (spacemacs-buffer/goto-buffer t t)
          (get-buffer spacemacs-buffer-name)))

  ;; Optional: adjust the polling interval (default is 5 seconds)
  ;; Lower numbers check more frequently but use more resources
  (setq auto-revert-interval 5)

  ;; Make sure auto-revert-mode is enabled globally
  (global-auto-revert-mode 1)

  ;; `SPC q r' normally restarts *and* restores the last layouts; make it a
  ;; plain restart that lands on the home screen.
  (spacemacs/set-leader-keys "qr" 'spacemacs/restart-emacs)

  ;; ------------------------------------------------------------------
  ;; Claude Code integration (vterm-based `claude-code' package)
  ;; ------------------------------------------------------------------
  ;; Claude Code's TUI redraws heavily; term/multi-term can't keep up and
  ;; glitches. vterm (libvterm) handles it properly.

  ;; Compile vterm's native module automatically if it's missing.
  (setq vterm-always-compile-module t)

  (with-eval-after-load 'vterm
    ;; Flush output immediately-ish instead of batching (smoother redraws).
    (setq vterm-timer-delay 0.01)
    (setq vterm-max-scrollback 10000)
    ;; Don't let Emacs features fight vterm's own rendering.
    (add-hook 'vterm-mode-hook
              (lambda ()
                (setq-local global-hl-line-mode nil)
                (hl-line-mode -1)
                (display-line-numbers-mode -1)
                (setq-local scroll-margin 0)
                (setq-local truncate-lines t)
                (when (fboundp 'golden-ratio-mode)
                  (setq-local golden-ratio-mode nil)))))

  ;; Evil: type straight into Claude (insert state), so keys like
  ;; ESC / C-c / arrows go to Claude rather than Evil.  Use `C-c C-t'
  ;; (vterm-copy-mode) when you want to scroll/copy text with Evil.
  (with-eval-after-load 'evil
    (evil-set-initial-state 'claude-code-vterm-mode 'insert))

  (use-package claude-code
    :commands (claude-code-run claude-code-switch-to-buffer claude-code-close
                               claude-code-quit claude-code-send-region
                               claude-code-open-prompt-file claude-code-transient)
    :init
    (spacemacs/declare-prefix "aC" "claude-code")
    (spacemacs/set-leader-keys
      "aCc" 'claude-code-run                       ; start/attach session for project
      "aCb" 'claude-code-switch-to-buffer
      "aCr" 'claude-code-send-region
      "aCp" 'claude-code-open-prompt-file
      "aCf" 'claude-code-insert-current-file-path-to-session
      "aCq" 'claude-code-quit
      "aCk" 'claude-code-close
      "aCm" 'claude-code-transient                 ; menu of all commands
      "aCo" 'claude-links-open                     ; open URL/file at point or selected
      ;; Cluster sessions (~/.emacs.d/caleb/claude-cluster.el)
      "aCn" 'claude-cluster-new                    ; new/reattach session: here (same dir & machine), PC, ssh host or node
      "aCN" 'claude-cluster-new-session            ; same, but always another session
      "aCl" 'claude-cluster-sessions               ; list all sessions & jump
      "aCK" 'claude-cluster-kill-session           ; stop a cluster session
      "aCx" 'claude-cluster-end-job                ; scancel a holder job
      "aCd" 'claude-cluster-dired                  ; session dir via login node
      "aCj" 'claude-cluster-squeue                 ; your squeue in a buffer
      "aCs" 'claude-cluster-start-node             ; allocate a node (CPU/GPU) + shell
      "aCt" 'claude-cluster-node-shell             ; terminal: here (same dir & machine), PC, ssh host, job node, or new node
      "aCT" 'claude-cluster-node-shell-new)        ; same, but always another terminal
    (dolist (fn '(claude-cluster-new claude-cluster-new-session
                  claude-cluster-sessions
                  claude-cluster-kill-session claude-cluster-end-job
                  claude-cluster-dired claude-cluster-start-node
                  claude-cluster-node-shell claude-cluster-node-shell-new
                  claude-cluster-squeue
                  claude-cluster-restore-sessions))
      (autoload fn (expand-file-name "caleb/claude-cluster" user-emacs-directory)
        nil t))
    (autoload 'claude-links-open
      (expand-file-name "caleb/claude-links" user-emacs-directory) nil t)
    :config
    ;; Tags every Claude (local ones too) so it can be resumed after an
    ;; Emacs restart, and lists the open ones on exit.
    (require 'claude-cluster (expand-file-name "caleb/claude-cluster" user-emacs-directory))
    ;; Clickable URLs and file paths in Claude buffers (mouse-1, C-c C-f).
    (require 'claude-links (expand-file-name "caleb/claude-links" user-emacs-directory))
    ;; Outside a projectile project (no .git etc.), fall back to the current
    ;; directory instead of erroring "not part of a project".
    (advice-add 'claude-code-normalize-project-root :filter-args
                (lambda (args)
                  (list (or (car args)
                            ;; expanding a remote ~ asks the host over ssh
                            (if (file-remote-p default-directory)
                                default-directory
                              (expand-file-name default-directory))))))
    ;; Batch Claude's input-box redraws to avoid flicker.
    (setq claude-code-vterm-buffer-multiline-output t
          claude-code-vterm-multiline-delay 0.016)
    ;; Let Emacs-side editor features (open buffers, diagnostics) reach Claude.
    (when (fboundp 'claude-code-mcp-events-enable)
      (claude-code-mcp-events-enable)))

  ;; Mouse wheel in Claude buffers.  Claude Code's fullscreen mode turns on
  ;; terminal mouse reporting and scrolls itself on wheel events, but vterm
  ;; never forwards mouse events.  So send the SGR wheel report a real
  ;; terminal would (ESC [ < 64/65 ; col ; row M).  Claude's own scroll
  ;; speed then applies (/scroll-speed).  If Claude has turned mouse
  ;; reporting off, fall back to normal Emacs scrolling of the buffer.
  (defvar-local my/claude--mouse-reporting 'unknown
    "Whether the program in this vterm asked for mouse reports: on, off or unknown.")
  (defun my/vterm-track-mouse-mode (process input)
    "Note mouse-reporting mode switches (DECSET 1000/1002/1003) in INPUT."
    (let ((start 0))
      (while (string-match "\e\\[\\?\\([0-9;]+\\)\\([hl]\\)" input start)
        (setq start (match-end 0))
        (when (cl-intersection (split-string (match-string 1 input) ";")
                               '("1000" "1002" "1003") :test #'equal)
          (let ((state (if (equal (match-string 2 input) "h") 'on 'off))
                (buf (process-buffer process)))
            (when (buffer-live-p buf)
              (with-current-buffer buf
                (setq my/claude--mouse-reporting state))))))))
  (with-eval-after-load 'vterm
    (advice-add 'vterm--filter :before #'my/vterm-track-mouse-mode))
  (defun my/claude-wheel-scroll (event up)
    "Forward wheel EVENT to the Claude buffer under the mouse; UP if non-nil."
    (let* ((posn (event-start event))
           (win (posn-window posn)))
      (with-current-buffer (window-buffer win)
        (if (and (eq my/claude--mouse-reporting 'off) (fboundp 'mwheel-scroll))
            (mwheel-scroll event)
          (let* ((cr (or (posn-col-row posn) '(0 . 0)))
                 (col (1+ (min (max 0 (car cr)) (1- (window-body-width win)))))
                 (row (1+ (min (max 0 (cdr cr)) (1- (window-body-height win))))))
            (process-send-string (get-buffer-process (current-buffer))
                                 (format "\e[<%d;%d;%dM" (if up 64 65) col row)))))))
  (defun my/claude-wheel-up (event)
    (interactive "e")
    (my/claude-wheel-scroll event t))
  (defun my/claude-wheel-down (event)
    (interactive "e")
    (my/claude-wheel-scroll event nil))
  ;; C-x C-<letter> in a Claude buffer goes to Claude (its Ctrl+X chord
  ;; shortcuts); plain C-x <key> (C-x b, C-x o, …) stays with Emacs.
  (defvar my/claude-emacs-cx-chords '(?c ?f)
    "Letters whose C-x C-<letter> stay with Emacs in Claude buffers.")
  (defun my/claude-send-cx-chord ()
    "Send C-x then the Ctrl+letter just typed to Claude."
    (interactive)
    (let ((key (event-basic-type last-command-event)))
      (vterm-send-key "x" nil nil t)
      (vterm-send-key (char-to-string key) nil nil t)))
  (with-eval-after-load 'claude-code-ui
    (dolist (c (number-sequence ?a ?z))
      (unless (memq c my/claude-emacs-cx-chords)
        (define-key claude-code-vterm-mode-map
          (kbd (format "C-x C-%c" c)) #'my/claude-send-cx-chord))))
  (with-eval-after-load 'claude-code-ui
    ;; wheel-* on most builds; mouse-4/5 on X without XInput2.
    (dolist (ev '(wheel-up double-wheel-up triple-wheel-up mouse-4))
      (define-key claude-code-vterm-mode-map (vector ev) #'my/claude-wheel-up))
    (dolist (ev '(wheel-down double-wheel-down triple-wheel-down mouse-5))
      (define-key claude-code-vterm-mode-map (vector ev) #'my/claude-wheel-down)))
  ;; Leaving `vterm-copy-mode' does (use-local-map vterm-mode-map), which
  ;; drops the Claude keymap above (wheel, C-x chords) for good.  Put the
  ;; major mode's own map back instead.
  (with-eval-after-load 'vterm
    (advice-add 'vterm--exit-copy-mode :after
                (lambda ()
                  (when (derived-mode-p 'claude-code-vterm-mode)
                    (use-local-map claude-code-vterm-mode-map)))))

  ;; ------------------------------------------------------------------
  ;; slurm-mode: squeue / sinfo / scancel browser, run over TRAMP on the
  ;; login node.  `SPC a C j' opens it; inside, `h' shows the keys.
  ;; ------------------------------------------------------------------
  (use-package slurm-mode
    :defer t
    :commands slurm
    :init
    ;; Filter the job list by the cluster user, not the local $USER.
    (setq slurm-remote-username "caleb.moses")
    ;; Its single-letter keys (j, k, d, g, h…) would be eaten by Evil.
    (with-eval-after-load 'evil
      (evil-set-initial-state 'slurm-mode 'emacs))
    (defun my/slurm-jobs ()
      "Open the slurm-mode job list on a cluster's login node."
      (interactive)
      (require 'claude-cluster
               (expand-file-name "caleb/claude-cluster" user-emacs-directory))
      (let ((cluster (claude-cluster--read-cluster "Slurm jobs on ")))
        ;; Do the 2FA in a vterm first so TRAMP never prompts for it.
        (claude-cluster--ensure-login cluster)
        (let ((default-directory
               (format "/ssh:%s:~/" (claude-cluster--login-host cluster))))
          (slurm))))
    ;; Turn on the #SBATCH helpers in shell scripts that have directives.
    (add-hook 'sh-mode-hook
              (lambda ()
                (when (save-excursion
                        (goto-char (point-min))
                        (re-search-forward "^#SBATCH" nil t))
                  (slurm-script-mode 1)))))

  )


;; Do not write anything past this comment. This is where Emacs will
;; auto-generate custom variable definitions.
(defun dotspacemacs/emacs-custom-settings ()
  "Emacs custom settings.
This is an auto-generated function, do not modify its content directly, use
Emacs customize menu instead.
This function is called at the very end of Spacemacs initialization."
  (custom-set-variables
   ;; custom-set-variables was added by Custom.
   ;; If you edit it by hand, you could mess it up, so be careful.
   ;; Your init file should contain only one such instance.
   ;; If there is more than one, they won't work right.
   '(evil-want-Y-yank-to-eol nil)
   '(package-selected-packages
     '(multi-vterm eat esh-help eshell-prompt-extras eshell-z xref shell-pop terminal-here agent-shell acp shell-maker claude-code vterm cond-let compat org-inline-anim typit powerthesaurus mixed-pitch org-bullets org-beautify-theme org-modern dashboard python-black git magit tern tide ob-typescript import-js grizzl typescript-mode jupyter pdf-tools multiple-cursors julia-mode stan-mode multi-term csv-mode format-all auctex add-node-modules-path company-web web-completion-data counsel-css counsel swiper ivy emmet-mode helm-css-scss impatient-mode simple-httpd pug-mode sass-mode haml-mode scss-mode slim-mode tagedit web-mode go chess polymode poly-org quarto-mode nix-env-install isend-mode poly-R valign vmd-mode monokai-theme ws-butler writeroom-mode winum which-key volatile-highlights vim-powerline vi-tilde-fringe uuidgen use-package undo-tree treemacs-projectile treemacs-persp treemacs-icons-dired toc-org term-cursor symon symbol-overlay string-inflection string-edit-at-point spacemacs-whitespace-cleanup spacemacs-purpose-popwin spaceline space-doc restart-emacs request rainbow-delimiters quickrun popwin pcre2el password-generator paradox overseer org-superstar open-junk-file nameless multi-line macrostep lorem-ipsum link-hint inspector info+ indent-guide hybrid-mode hungry-delete holy-mode hl-todo highlight-parentheses highlight-numbers highlight-indentation hide-comnt help-fns+ helm-xref helm-themes helm-swoop helm-purpose helm-projectile helm-org helm-mode-manager helm-make helm-descbinds helm-ag google-translate golden-ratio flycheck-package flycheck-elsa flx-ido fancy-battery eyebrowse expand-region evil-visualstar evil-visual-mark-mode evil-unimpaired evil-tutor evil-textobj-line evil-surround evil-numbers evil-nerd-commenter evil-mc evil-matchit evil-lisp-state evil-lion evil-indent-plus evil-iedit-state evil-goggles evil-exchange evil-evilified-state evil-escape evil-collection evil-cleverparens evil-args evil-anzu eval-sexp-fu emr elisp-slime-nav elisp-def editorconfig dumb-jump drag-stuff dotenv-mode dired-quick-sort diminish devdocs define-word column-enforce-mode clean-aindent-mode centered-cursor-mode auto-highlight-symbol auto-compile all-the-icons aggressive-indent ace-link ace-jump-helm-line)))
  (custom-set-faces
   ;; custom-set-faces was added by Custom.
   ;; If you edit it by hand, you could mess it up, so be careful.
   ;; Your init file should contain only one such instance.
   ;; If there is more than one, they won't work right.
   '(org-block ((t (:inherit fixed-pitch))))
   '(org-code ((t (:inherit fixed-pitch))))
   '(org-default ((t (:family "Garamond" :height 140))))
   '(org-document-title ((t (:family "Garamond" :height 200 :weight bold))))
   '(org-level-1 ((t (:family "Garamond" :height 160 :weight bold))))
   '(org-level-2 ((t (:family "Garamond" :height 150 :weight semi-bold))))
   '(org-level-3 ((t (:family "Garamond" :height 140 :weight semi-bold))))
   '(org-level-4 ((t (:family "EB Garamond" :height 140 :foreground "#F92672"))))
   '(org-level-5 ((t (:family "EB Garamond" :height 140 :foreground "#AE81FF"))))
   '(org-level-6 ((t (:family "EB Garamond" :height 140 :foreground "#E6DB74"))))
   '(org-level-7 ((t (:family "EB Garamond" :height 140 :foreground "#A1EFE4"))))
   '(org-level-8 ((t (:family "EB Garamond" :height 140 :foreground "#F8F8F2"))))
   '(org-table ((t (:inherit fixed-pitch))))
   '(variable-pitch ((t (:family "EB Garamond" :height 160)))))
  )
