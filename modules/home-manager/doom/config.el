;;; $DOOMDIR/config.el -*- lexical-binding: t; -*-

;; Place your private configuration here! Remember, you do not need to run 'doom
;; sync' after modifying this file!


;; Some functionality uses this to identify you, e.g. GPG configuration, email
;; clients, file templates and snippets. It is optional.
;; (setq user-full-name "John Doe"
;;       user-mail-address "john@doe.com")

;; Doom exposes five (optional) variables for controlling fonts in Doom:
;;
;; - `doom-font' -- the primary font to use
;; - `doom-variable-pitch-font' -- a non-monospace font (where applicable)
;; - `doom-big-font' -- used for `doom-big-font-mode'; use this for
;;   presentations or streaming.
;; - `doom-symbol-font' -- for symbols
;; - `doom-serif-font' -- for the `fixed-pitch-serif' face
;;
;; See 'C-h v doom-font' for documentation and more examples of what they
;; accept. For example:
;;
;;(setq doom-font (font-spec :family "Fira Code" :size 12 :weight 'semi-light)
;;      doom-variable-pitch-font (font-spec :family "Fira Sans" :size 13))
;;
;; If you or Emacs can't find your font, use 'M-x describe-font' to look them
;; up, `M-x eval-region' to execute elisp code, and 'M-x doom/reload-font' to
;; refresh your font settings. If Emacs still can't find your font, it likely
;; wasn't installed correctly. Font issues are rarely Doom issues!


;; There are two ways to load a theme. Both assume the theme is installed and
;; available. You can either set `doom-theme' or manually load a theme with the
;; `load-theme' function. This is the default:
(setq doom-theme 'doom-one)

(let ((pywal-file (expand-file-name "~/.config/emacs/pywal.el")))
  (when (file-exists-p pywal-file)
    (load-file pywal-file)))

;; Render emoji with system Noto Color Emoji glyphs instead of prompting to
;; download an image pack on first launch (which blocks startup and emacsclient).
(setq emojify-download-emojis-p nil
      emojify-display-style 'unicode)

;; This determines the style of line numbers in effect. If set to `nil', line
;; numbers are disabled. For relative line numbers, set this to `relative'.
(setq display-line-numbers-type 'relative)

;; If you use `org' and don't want your org files in the default location below,
;; change `org-directory'. It must be set before org loads!
;; org paths: set frogix.emacs.orgDirectory and frogix exports FROGIX_ORG_DIR;
;; without it doom's default org directory is used.
(setq org-directory (or (getenv "FROGIX_ORG_DIR") "~/org/"))
(setq org-roam-directory org-directory)
(setq org-roam-db-location (expand-file-name "org-roam.db" org-directory))
(setq calendar-date-style 'european) ;; Use a sane timestamp format.

(setq org-roam-database-connector 'sqlite-builtin)

(setq org-roam-capture-templates
      '(("d" "default" plain "%?"
         :target
         (file+head "${slug}.org"
                    "#+title: ${title}\n")
         :unnarrowed t)))

;; Booklet export. Use `#+BOOKLET: t`
(defun my/org-booklet-advice (orig-fn &rest args)
  (let ((outfile (apply orig-fn args)))
    (when (and outfile
               (equal (org-collect-keywords '("BOOKLET"))
                      '(("BOOKLET" "t"))))
      (shell-command
       (format "pdfbook2 --paper=a4paper %s"
               (shell-quote-argument outfile))))
    outfile))

(advice-add 'org-latex-export-to-pdf :around #'my/org-booklet-advice)


(after! company
  (setq company-idle-delay 0))

;; Let Eglot (company-capf) run alongside keywords/snippets in Lua.
(after! lua-mode
  (set-company-backend! '(lua-mode lua-ts-mode)
    '(:separate company-capf company-lua company-yasnippet)))

;; Virtual text: Eglot inlay hints (types, param names) where the server supports them.
(after! eglot
  (add-hook 'eglot-managed-mode-hook #'eglot-inlay-hints-mode))

(after! gcmh
  (setq gcmh-high-cons-threshold (* 32 1024 1024) ; collect at 32MB, not 128MB
        gcmh-idle-delay 5))                       ; GC promptly when idle

;; New frames re-scan fonts; don't throw the cache away to save memory.
(setq inhibit-compacting-font-caches t)

(setq scroll-margin 5)

;; scroll by pixels, and glide on page up/down, like the rest of the desktop
(setq pixel-scroll-precision-use-momentum t
      pixel-scroll-precision-interpolate-page t)
(add-hook 'doom-first-input-hook #'pixel-scroll-precision-mode)

(setq which-key-idle-delay 0.1)

(custom-set-faces!
  '(font-lock-comment-face :slant italic)
  '(font-lock-function-name-face :slant italic)
  '(font-lock-function-call-face :slant italic)
  '(font-lock-string-face :slant italic)
  '(font-lock-doc-face :slant italic)
  )

(after! yasnippet
  (add-to-list 'yas-snippet-dirs (expand-file-name "~/.config/emacs/snippets")))

;; Whenever you reconfigure a package, make sure to wrap your config in an
;; `with-eval-after-load' block, otherwise Doom's defaults may override your
;; settings. E.g.
;;
;;   (with-eval-after-load 'PACKAGE
;;     (setq x y))
;;
;; The exceptions to this rule:
;;
;;   - Setting file/directory variables (like `org-directory')
;;   - Setting variables which explicitly tell you to set them before their
;;     package is loaded (see 'C-h v VARIABLE' to look them up).
;;   - Setting doom variables (which start with 'doom-' or '+').
;;
;; Here are some additional functions/macros that will help you configure Doom.
;;
;; - `load!' for loading external *.el files relative to this one
;; - `add-load-path!' for adding directories to the `load-path', relative to
;;   this file. Emacs searches the `load-path' when you load packages with
;;   `require' or `use-package'.
;; - `map!' for binding new keys
;;
;; To get information about any of these functions/macros, move the cursor over
;; the highlighted symbol at press 'K' (non-evil users must press 'C-c c k').
;; This will open documentation for it, including demos of how they are used.
;; Alternatively, use `C-h o' to look up a symbol (functions, variables, faces,
;; etc).
;;
;; You can also try 'gd' (or 'C-c c d') to jump to their definition and see how
;; they are implemented.

;; idle motion: the cursor keeps breathing (frogix.look.idleMotion)
(when (file-exists-p "~/.config/frogix/idle-motion")
  (setq blink-cursor-blinks 0)
  (blink-cursor-mode 1))
