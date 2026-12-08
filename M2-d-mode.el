;;; M2-d-mode.el --- Major mode for the Macaulay2 interpreter's D language -*- lexical-binding: t -*-

;; Copyright (C) 1997-2026 The Macaulay2 Authors

;; Version: 1.26.11
;; Keywords: languages
;; URL: https://github.com/Macaulay2/M2-emacs

;; This file is NOT part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.
;;
;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; `M2-d-mode' is a major mode for the sources of the Macaulay2
;; interpreter, which are written in the D language (files ending in
;; .d and .dd under Macaulay2/d) and translated to C by scc1.
;;
;; Besides highlighting, indentation, imenu and defun navigation, it
;; works with a build tree of Macaulay2:
;;   - `C-c C-o' (`M2-d-find-c-file') shows the C that the build
;;     generated for the current line, and `C-c C-o' in that C goes
;;     back to the D source.
;;   - `C-RET' (`M2-d-translate-to-c') runs scc1 on the buffer, saved
;;     or not, and shows the C for the current line or the region.
;;     Like the send commands of `M2-mode', `C-c C-j', `C-c C-r',
;;     `C-c C-p', `C-c C-b', `C-c C-<up>' and `C-c C-<down>' show the
;;     C for the line, region, paragraph, buffer, or buffer before or
;;     after point, and `C-c C-f' (ESS's key for evaluating a function)
;;     shows it for the current top-level form.  In that C, `C-RET'
;;     or `C-j' (`M2-d-visit-build-c-file') visits the same place in
;;     the C file that the build generated.
;;   - `M2-d-flymake' is a Flymake backend; enable `flymake-mode' to
;;     see scc1's errors as you type.
;;
;; The build tree is found automatically; see `M2-d-build-directory'.

;;; Code:

(defgroup M2-d nil
  "Editing the Macaulay2 interpreter's D sources."
  :group 'M2
  :prefix "M2-d-")

(defcustom M2-d-indent-offset 4
  "Indentation added for each level of parentheses in `M2-d-mode'.
When `M2-d-guess-indent-offset' is non-nil, each buffer guesses its
own value from its contents."
  :type 'integer
  :safe #'integerp
  :group 'M2-d)

(defcustom M2-d-guess-indent-offset t
  "Non-nil means guess `M2-d-indent-offset' from each file's contents.
The older interpreter sources are indented by 5 columns, the newer
ones by 4."
  :type 'boolean
  :safe #'booleanp
  :group 'M2-d)

(defcustom M2-d-build-directory nil
  "Top directory of the Macaulay2 build tree used for D sources.
It must contain Macaulay2/c/scc1.  A relative name is taken relative
to the top of the source tree.  When nil, use $M2BUILDDIR, then
BUILD/build in the source tree, then the most recently built tree
under BUILD.  Set it in .dir-locals.el to choose a build per checkout."
  :type '(choice (const :tag "Find automatically" nil) directory)
  :safe #'string-or-null-p
  :group 'M2-d)

(defcustom M2-d-scc1-flags '("-O")
  "Extra arguments for scc1 in the translate commands and `M2-d-flymake'.
The default matches the flags used by the Macaulay2 build."
  :type '(repeat string)
  :group 'M2-d)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; syntax
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defvar M2-d-mode-syntax-table
  (let ((table (make-syntax-table)))
    (modify-syntax-entry ?-  ". 12" table)
    (modify-syntax-entry ?\n ">"    table)
    (modify-syntax-entry ?\^m ">"   table)
    (modify-syntax-entry ?\" "\""   table)
    (modify-syntax-entry ?\\ "\\"   table)
    (modify-syntax-entry ?_  "_"    table)
    (modify-syntax-entry ?'  "."    table)
    (dolist (c '(?+ ?* ?/ ?< ?> ?= ?! ?~ ?^ ?# ?@ ?| ?& ?. ?% ?: ?, ?\; ?$ ??))
      (modify-syntax-entry c "." table))
    table)
  "Syntax table used in `M2-d-mode' buffers.")

(defconst M2-d--char-literal-re "'\\(?:\\\\.\\|[^\\\\'\n]\\)'"
  "Regexp matching a D character literal, such as a quoted letter.")

(defun M2-d-syntax-propertize (start end)
  "Give character literals between START and END string syntax.
This keeps literals such as '\"' from starting a string."
  (goto-char start)
  (while (re-search-forward M2-d--char-literal-re end t)
    (let ((beg (match-beginning 0))
          (fin (match-end 0)))
      (unless (nth 8 (save-excursion (syntax-ppss beg)))
        (put-text-property beg (1+ beg) 'syntax-table (string-to-syntax "\""))
        (put-text-property (1- fin) fin 'syntax-table
                           (string-to-syntax "\""))))))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; words
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defconst M2-d-keywords
  '("do" "new" "len" "until" "while" "is" "or" "when" "foreach" "function"
    "for" "at" "in" "by" "from" "to" "if" "op" "package" "signature" "use"
    "Pointer" "atomicPointer" "Type" "atomicType" "arithmeticType"
    "integerType" "header" "declarations" "leftOperator" "rightOperator"
    "prefixOperator" "threadLocal" "constant" "export" "import" "then"
    "else" "break" "provide" "return")
  "Keywords of the D language, from scc1's grammar.")

(defconst M2-d-types
  '("int" "bool" "char" "double" "void" "array" "tarray")
  "Built-in types and type constructors of the D language.")

(defconst M2-d-builtins
  '("Ccode" "GCmalloc" "length" "lvalue" "const" "returns" "exits")
  "Built-in functions and attributes of the D language.")

(defconst M2-d-constants
  '("null" "true" "false" "self")
  "Built-in constants of the D language.")

(defconst M2-d--identifier-re "[A-Za-z_][A-Za-z0-9_]*"
  "Regexp matching a D identifier.")

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; top-level definitions
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defconst M2-d--prefix-re
  "\\(?:\\(?:export\\|import\\|threadLocal\\)[ \t]+\\)*"
  "Regexp matching the qualifiers that may precede a definition.")

(defconst M2-d--operator-def-re
  (concat "\\(?:([^()\n]*)[ \t]*\\)?"
          "\\([-+*/<>=!~^#@|&.%]+\\)"
          "[ \t]*([^()\n]*)")
  "Regexp matching the operands and operator of an operator definition.
Group 1 is the operator.")

(defconst M2-d--function-def-re
  (concat "\\(" M2-d--identifier-re "\\)[ \t]*([ \t]*"
          "\\(?:)[ \t]*:\\|" M2-d--identifier-re "[ \t]*:[^=]\\)")
  "Regexp matching the start of a function definition or declaration.
Group 1 is the name.")

(defconst M2-d--type-rhs-re
  (concat "\\(?:{"
          "\\|\\(?:Pointer\\|atomicPointer\\|Type\\|atomicType"
          "\\|arithmeticType\\|integerType\\)\\_>"
          "\\|t?array[ \t]*([^()\n]*)[ \t]*\\(?:;\\|or\\_>\\|--\\|$\\)"
          "\\|function[ \t]*([^():\n]*)[ \t]*:"
          "\\|" M2-d--identifier-re
          "\\(?:[ \t]+or[ \t]+" M2-d--identifier-re "\\)+[ \t]*\\(?:;\\|--\\|$\\)"
          "\\)")
  "Regexp matching the right-hand side of a type definition.")

(defconst M2-d--type-def-re
  (concat "\\(" M2-d--identifier-re "\\)[ \t]*:=[ \t]*" M2-d--type-rhs-re)
  "Regexp matching a type definition.  Group 1 is the name.")

(defconst M2-d--variable-def-re
  (concat "\\(" M2-d--identifier-re "\\)[ \t]*"
          "\\(?:\\(?::[^=\n][^=\n]*\\)?::?=\\|:[^=\n][^=\n]*;\\)")
  "Regexp matching a variable definition or declaration.
Group 1 is the name.")

(defun M2-d--classify-line ()
  "Classify the top-level definition starting at point, if any.
Point must be at the beginning of a line.  Return a list (KIND BEG
END LABEL PARENS), where KIND is `function', `type', `variable' or
`operator', BEG and END delimit the defined name, LABEL names the
definition for imenu and PARENS lists the positions of the
parentheses that open its parameter lists.  Return nil if the line
starts no definition."
  (when (and (not (looking-at "[ \t\n]\\|--"))
             (not (nth 8 (syntax-ppss))))
    (save-excursion
      (when (looking-at M2-d--prefix-re)
        (goto-char (match-end 0)))
      (cond
       ((looking-at M2-d--operator-def-re)
        (let ((def (list 'operator (match-beginning 1) (match-end 1)
                         (replace-regexp-in-string
                          "[ \t]+" " " (match-string-no-properties 0))))
              (end (match-end 0))
              (parens nil))
          (while (search-forward "(" end t)
            (push (1- (point)) parens))
          (append def (list (nreverse parens)))))
       ((and (looking-at M2-d--identifier-re)
             (member (match-string-no-properties 0) M2-d-keywords))
        nil)
       ((looking-at M2-d--function-def-re)
        (list 'function (match-beginning 1) (match-end 1)
              (match-string-no-properties 1)
              (save-excursion
                (goto-char (match-end 1))
                (skip-chars-forward " \t")
                (list (point)))))
       ((looking-at M2-d--type-def-re)
        (list 'type (match-beginning 1) (match-end 1)
              (match-string-no-properties 1)))
       ((looking-at M2-d--variable-def-re)
        (list 'variable (match-beginning 1) (match-end 1)
              (match-string-no-properties 1)))))))

(defun M2-d--match-definition (limit)
  "Font-lock matcher for top-level definitions before LIMIT.
Set group 1, 2, 3 or 4 to the name of a function, type, variable or
operator."
  (let (found)
    (while (and (not found) (re-search-forward "^[^ \t\n]" limit t))
      (let ((def (save-excursion (beginning-of-line) (M2-d--classify-line))))
        (when def
          (let ((group (cdr (assq (car def) '((function . 1) (type . 2)
                                              (variable . 3) (operator . 4)))))
                (data (list (line-beginning-position) (nth 2 def))))
            (dotimes (_ (1- group))
              (setq data (append data (list nil nil))))
            (set-match-data (append data (list (nth 1 def) (nth 2 def))))
            (goto-char (nth 2 def))
            (setq found t)))))
    found))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; font lock
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defconst M2-d--parameter-re
  (concat "\\_<\\(" M2-d--identifier-re "\\)[ \t]*:[^=:]")
  "Regexp matching a declaration such as x:int.  Group 1 is the name.")

(defun M2-d--parameter-list-p (pos)
  "Return non-nil if POS opens the parameters of a top-level definition."
  (save-excursion
    (goto-char pos)
    (beginning-of-line)
    (and (M2-d--top-level-start-p)
         (memq pos (nth 4 (M2-d--classify-line))))))

(defun M2-d--match-parameter (limit)
  "Font-lock matcher for parameter names of definitions before LIMIT.
Set group 1 to the name of a parameter of a top-level function or
operator definition, even on a continuation line of its parameters."
  (let (found)
    (while (and (not found) (re-search-forward M2-d--parameter-re limit t))
      (let ((ppss (save-excursion (syntax-ppss (match-beginning 0)))))
        (when (and (= (car ppss) 1)
                   (not (nth 8 ppss))
                   (save-match-data (M2-d--parameter-list-p (nth 1 ppss))))
          (goto-char (match-end 1))
          (setq found t))))
    found))

(defun M2-d--match-field (limit)
  "Font-lock matcher for field names in record types before LIMIT.
Set group 1 to a name declared directly inside braces, such as v in
{+ v:int }."
  (let (found)
    (while (and (not found) (re-search-forward M2-d--parameter-re limit t))
      (let ((ppss (save-excursion (syntax-ppss (match-beginning 0)))))
        (when (and (nth 1 ppss)
                   (not (nth 8 ppss))
                   (eq (char-after (nth 1 ppss)) ?{))
          (goto-char (match-end 1))
          (setq found t))))
    found))

(defun M2-d--match-escape (limit)
  "Font-lock matcher for backslash escapes in strings before LIMIT."
  (let (found)
    (while (and (not found) (re-search-forward "\\\\." limit t))
      (when (nth 3 (save-excursion (syntax-ppss (match-beginning 0))))
        (setq found t)))
    found))

(defun M2-d--match-type-list (limit)
  "Font-lock matcher for types in a function type before LIMIT.
Set group 1 to each name, such as Expr in function(Expr,int):Expr."
  (let (found)
    (while (and (not found)
                (re-search-forward
                 (concat "\\_<\\(" M2-d--identifier-re "\\)[ \t]*[,)]") limit t))
      (let ((ppss (save-excursion (syntax-ppss (match-beginning 0)))))
        (when (and (nth 1 ppss)
                   (not (nth 8 ppss))
                   (save-excursion
                     (save-match-data
                       (goto-char (nth 1 ppss))
                       (skip-chars-backward " \t")
                       (looking-back "\\_<function" (line-beginning-position)))))
          (goto-char (match-end 1))
          (setq found t))))
    found))

(defconst M2-d--field-face
  (if (facep 'font-lock-property-name-face)
      'font-lock-property-name-face
    'font-lock-variable-name-face)
  "Face for field names in record types.")

(defvar M2-d-font-lock-keywords
  `((,(regexp-opt M2-d-keywords 'symbols) . font-lock-keyword-face)
    (,(regexp-opt M2-d-types 'symbols) . font-lock-type-face)
    (,(regexp-opt M2-d-builtins 'symbols) . font-lock-builtin-face)
    (,(regexp-opt M2-d-constants 'symbols) . font-lock-constant-face)
    (,(concat "\\_<use[ \t]+\\(" M2-d--identifier-re "\\)")
     1 font-lock-preprocessor-face)
    (M2-d--match-definition
     (1 font-lock-function-name-face nil t)
     (2 font-lock-type-face nil t)
     (3 font-lock-variable-name-face nil t)
     (4 font-lock-function-name-face nil t))
    (M2-d--match-parameter 1 font-lock-variable-name-face)
    (M2-d--match-field 1 ',M2-d--field-face)
    ;; Local definitions, and names bound by is, foreach and for.
    (,(concat "\\(?:^[ \t]*\\|[(;{][ \t]*\\|\\_<\\(?:do\\|then\\|else\\)[ \t]+\\)"
              "\\(" M2-d--identifier-re "\\)[ \t]*"
              "\\(?::[ \t]*[^=: \t\n][^=\n]*\\)?:=")
     1 font-lock-variable-name-face)
    (,(concat "\\_<is[ \t]+\\(" M2-d--identifier-re "\\)[ \t]*:")
     1 font-lock-variable-name-face)
    (,(concat "\\_<foreach[ \t]+\\(" M2-d--identifier-re "\\)")
     1 font-lock-variable-name-face)
    (,(concat "\\_<at[ \t]+\\(" M2-d--identifier-re "\\)[ \t]+in\\_>")
     1 font-lock-variable-name-face)
    (,(concat "\\_<for[ \t]+\\(" M2-d--identifier-re "\\)[ \t]+from\\_>")
     1 font-lock-variable-name-face)
    ;; Types: after a colon, in is clauses, after new, and as arguments
    ;; of array, tarray and function.
    (,(concat "\\(?:^\\|[^:]\\):[ \t]*\\(" M2-d--identifier-re "\\)")
     1 font-lock-type-face)
    (,(concat "\\_<is[ \t]+\\(" M2-d--identifier-re "\\)[ \t]+do\\_>")
     1 font-lock-type-face)
    (,(concat "\\_<new[ \t]+\\(" M2-d--identifier-re "\\)")
     1 font-lock-type-face)
    (,(concat "\\_<t?array[ \t]*([ \t]*\\(" M2-d--identifier-re "\\)[ \t]*)")
     1 font-lock-type-face)
    (M2-d--match-type-list 1 font-lock-type-face)
    ,@(when (facep 'font-lock-number-face)
        '(("\\_<\\(?:0x[0-9a-fA-F]+\\|[0-9]+\\(?:\\.[0-9]*\\)?\\)"
           0 'font-lock-number-face)))
    ,@(when (facep 'font-lock-escape-face)
        '((M2-d--match-escape 0 'font-lock-escape-face prepend))))
  "Font lock keywords for `M2-d-mode'.")

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; indentation
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defun M2-d--continuation-line-p ()
  "Return non-nil if the current line continues a top-level statement.
That is, if the previous line of code ends outside parentheses and
without a semicolon."
  (save-excursion
    (let ((found nil) (result nil))
      (while (and (not found) (zerop (forward-line -1)))
        (unless (looking-at "[ \t]*\\(?:--\\|$\\)")
          (setq found t)
          (end-of-line)
          (let ((ppss (syntax-ppss)))
            (when (nth 4 ppss)
              (goto-char (nth 8 ppss))))
          (skip-chars-backward " \t")
          (let ((ppss (syntax-ppss)))
            (setq result (and (zerop (car ppss))
                              (not (nth 8 ppss))
                              (not (eq (char-before) ?\;)))))))
      result)))

(defun M2-d-calculate-indentation ()
  "Return the column the current line should be indented to.
Return nil if the line starts inside a string."
  (save-excursion
    (let ((ppss (syntax-ppss (line-beginning-position))))
      (cond ((nth 3 ppss) nil)
            ((nth 1 ppss)
             (goto-char (nth 1 ppss))
             (+ (current-indentation) M2-d-indent-offset))
            ((M2-d--continuation-line-p) M2-d-indent-offset)
            (t 0)))))

(defun M2-d-indent-line ()
  "Indent the current line as D code.
Each open parenthesis, brace or bracket indents the following lines
by `M2-d-indent-offset' columns more than the line it is on, and a
top-level statement continued past the end of a line is indented
by that much too.  Lines inside a multi-line string are left alone."
  (let ((column (M2-d-calculate-indentation)))
    (if (null column)
        'noindent
      (if (<= (current-column) (current-indentation))
          (indent-line-to column)
        (save-excursion (indent-line-to column))))))

(defun M2-d-guess-indent-offset (&optional quiet)
  "Guess `M2-d-indent-offset' from the buffer and set it buffer-locally.
Look at the lines inside the first parentheses of top-level forms and
take their most common indentation.  Report the result unless QUIET
is non-nil.  Return the guess, or nil if there was nothing to go by."
  (interactive)
  (let ((counts nil) (seen 0) best)
    (save-excursion
      (save-restriction
        (widen)
        (goto-char (point-min))
        (while (and (< seen 30)
                    (re-search-forward "^[ \t]+\\([^ \t\n]\\)" nil t))
          (let ((ppss (save-excursion (syntax-ppss (line-beginning-position))))
                (indent (current-indentation)))
            (when (and (= (car ppss) 1)
                       (not (nth 8 ppss))
                       (not (memq (char-after (match-beginning 1)) '(?\) ?\} ?\])))
                       (not (looking-at "-"))
                       (save-excursion
                         (goto-char (nth 1 ppss))
                         (zerop (current-indentation)))
                       (<= 2 indent 8))
              (setq seen (1+ seen))
              (let ((cell (assq indent counts)))
                (if cell
                    (setcdr cell (1+ (cdr cell)))
                  (push (cons indent 1) counts))))))))
    (dolist (cell counts)
      (when (or (null best) (> (cdr cell) (cdr best)))
        (setq best cell)))
    (when best
      (setq-local M2-d-indent-offset (car best)))
    (unless quiet
      (if best
          (message "M2-d-indent-offset set to %d" (car best))
        (message "No indented lines found; M2-d-indent-offset is %d"
                 M2-d-indent-offset)))
    (car best)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; navigation
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defun M2-d--top-level-start-p ()
  "Return non-nil if a top-level form begins on the line at point."
  (save-excursion
    (beginning-of-line)
    (and (looking-at "[^ \t\n)}]")
         (not (looking-at "--\\|]"))
         (let ((ppss (syntax-ppss)))
           (and (zerop (car ppss)) (not (nth 8 ppss)))))))

(defun M2-d-beginning-of-defun (&optional arg)
  "Move backward to the beginning of a top-level form.
With ARG, do it that many times; a negative ARG moves forward.
Return non-nil if point moved to the start of a form."
  (setq arg (or arg 1))
  (let ((found nil))
    (while (and (> arg 0)
                (setq found (M2-d--search-top-level-start -1)))
      (setq arg (1- arg)))
    (while (and (< arg 0)
                (setq found (M2-d--search-top-level-start 1)))
      (setq arg (1+ arg)))
    found))

(defun M2-d--search-top-level-start (direction)
  "Move to the next top-level form start in DIRECTION (1 or -1).
Return non-nil if one was found; otherwise do not move."
  (let ((start (point)) found)
    (if (< direction 0)
        (while (and (not found) (re-search-backward "^[^ \t\n]" nil t))
          (setq found (M2-d--top-level-start-p)))
      (end-of-line)
      (while (and (not found) (re-search-forward "^[^ \t\n]" nil t))
        (beginning-of-line)
        (setq found (M2-d--top-level-start-p))
        (unless found (end-of-line))))
    (unless found (goto-char start))
    found))

(defun M2-d-end-of-defun ()
  "Move from the start of a top-level form to its end.
The form ends at the first semicolon outside parentheses, strings
and comments; point moves past the rest of that line if it holds
only whitespace or a comment."
  (let (done)
    (while (and (not done) (re-search-forward ";" nil t))
      (let ((ppss (syntax-ppss)))
        (setq done (and (zerop (car ppss)) (not (nth 8 ppss))))))
    (if (not done)
        (goto-char (point-max))
      (skip-chars-forward " \t")
      (when (looking-at "--")
        (end-of-line))
      (when (eolp)
        (forward-line 1)))))

(defun M2-d-imenu-create-index ()
  "Return an imenu index of the top-level definitions in the buffer."
  (let ((groups (list (list 'function) (list 'type)
                      (list 'variable) (list 'operator))))
    (save-excursion
      (save-restriction
        (widen)
        (goto-char (point-min))
        (while (re-search-forward "^[^ \t\n]" nil t)
          (let ((def (save-excursion (beginning-of-line)
                                     (M2-d--classify-line))))
            (when def
              (push (cons (nth 3 def) (nth 1 def))
                    (cdr (assq (car def) groups))))))))
    (let (index)
      (dolist (group '((operator . "Operators") (variable . "Variables")
                       (type . "Types") (function . "Functions")))
        (let ((entries (cdr (assq (car group) groups))))
          (when entries
            (push (cons (cdr group) (nreverse entries)) index))))
      index)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; completion
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defconst M2-d--completion-words
  (sort (append M2-d-keywords M2-d-types M2-d-builtins M2-d-constants nil)
        #'string<)
  "Words offered by `M2-d-completion-at-point'.")

(defun M2-d-completion-at-point ()
  "Complete the D keyword or built-in name at point.
Other completion functions still run when nothing here matches."
  (let ((beg (save-excursion (skip-chars-backward "A-Za-z0-9_") (point)))
        (end (save-excursion (skip-chars-forward "A-Za-z0-9_") (point))))
    (when (< beg end)
      (list beg end M2-d--completion-words :exclusive 'no))))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; build tree
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defvar-local M2-d--build-directory-cache nil
  "The build directory found for this buffer, if any.")

(defun M2-d--source-root-p (dir)
  "Return non-nil if DIR is the top of a Macaulay2 source tree."
  (and (file-directory-p (expand-file-name "Macaulay2/d" dir))
       (file-directory-p (expand-file-name "BUILD" dir))))

(defun M2-d--source-root ()
  "Return the top of the Macaulay2 source tree holding this buffer's file."
  (let ((start (if buffer-file-name
                   (file-name-directory buffer-file-name)
                 default-directory)))
    (let ((root (locate-dominating-file start #'M2-d--source-root-p)))
      (and root (file-name-as-directory (expand-file-name root))))))

(defun M2-d--scc1 (build)
  "Return the file name of scc1 in the build tree BUILD."
  (expand-file-name "Macaulay2/c/scc1" build))

(defun M2-d--build-tree-p (dir)
  "Return non-nil if DIR has a built scc1 and a build-system marker."
  (and (file-executable-p (M2-d--scc1 dir))
       (let ((found nil))
         (dolist (marker '("srcdir" "config.status" "include/config.Makefile"
                           "CMakeCache.txt" "build.ninja"))
           (when (file-exists-p (expand-file-name marker dir))
             (setq found t)))
         found)))

(defun M2-d--same-directory-p (a b)
  "Return non-nil if the directories A and B are the same."
  (string= (file-name-as-directory (file-truename a))
           (file-name-as-directory (file-truename b))))

(defun M2-d--build-source-directory (build)
  "Return the source tree that the build tree BUILD was configured for.
Read the srcdir file that both build systems write, or else the
CMake cache.  Return nil if neither says."
  (let ((srcdir (expand-file-name "srcdir" build))
        (cache (expand-file-name "CMakeCache.txt" build)))
    (cond ((file-readable-p srcdir)
           (with-temp-buffer
             (insert-file-contents srcdir)
             (goto-char (point-min))
             (when (looking-at "[ \t]*\\([^\n]*[^ \t\n]\\)")
               (expand-file-name (match-string 1) build))))
          ((file-readable-p cache)
           (with-temp-buffer
             (insert-file-contents cache)
             (goto-char (point-min))
             (when (re-search-forward
                    "^CMAKE_HOME_DIRECTORY:[A-Z]+=\\(.*\\)$" nil t)
               (match-string 1)))))))

(defun M2-d--build-matches-root-p (build root)
  "Return non-nil unless the build tree BUILD belongs to a tree other than ROOT."
  (let ((source (and root (M2-d--build-source-directory build))))
    (or (null source)
        (not (file-directory-p source))
        (M2-d--same-directory-p source root))))

(defun M2-d--candidate-build-trees (root)
  "Return the build trees under ROOT/BUILD, most recently built first."
  (let ((dir (expand-file-name "BUILD" root))
        (trees nil))
    (when (file-directory-p dir)
      (dolist (sub (directory-files dir t "\\`[^.]"))
        (when (and (file-directory-p sub)
                   (M2-d--build-tree-p sub)
                   (M2-d--build-matches-root-p sub root))
          (push sub trees))))
    (sort trees
          (lambda (a b)
            (time-less-p (nth 5 (file-attributes (M2-d--scc1 b)))
                         (nth 5 (file-attributes (M2-d--scc1 a))))))))

(defun M2-d--find-build-directory ()
  "Find the build tree for the current buffer, or return nil.
See `M2-d-build-directory' for the order of the search."
  (let ((root (M2-d--source-root))
        (env (getenv "M2BUILDDIR"))
        (found nil))
    (if M2-d-build-directory
        (let ((dir (expand-file-name M2-d-build-directory
                                     (or root default-directory))))
          (when (file-executable-p (M2-d--scc1 dir))
            (setq found dir)))
      (dolist (dir (list (and env (not (string= env ""))
                              (expand-file-name env))
                         (and root (expand-file-name "BUILD/build" root))))
        (when (and dir (not found)
                   (file-executable-p (M2-d--scc1 dir))
                   (M2-d--build-matches-root-p dir root))
          (setq found dir)))
      (when (and (not found) root)
        (setq found (car (M2-d--candidate-build-trees root)))))
    (and found (file-name-as-directory found))))

(defun M2-d--build-directory (&optional noerror)
  "Return the build tree for the current buffer.
Signal an error if there is none, unless NOERROR is non-nil."
  (unless (and M2-d--build-directory-cache
               (file-executable-p (M2-d--scc1 M2-d--build-directory-cache)))
    (setq M2-d--build-directory-cache (M2-d--find-build-directory)))
  (or M2-d--build-directory-cache
      (unless noerror
        (user-error "No Macaulay2 build tree with scc1 found; %s"
                    (if M2-d-build-directory
                        (format "no Macaulay2/c/scc1 under %s"
                                M2-d-build-directory)
                      "set `M2-d-build-directory' or $M2BUILDDIR")))))

(defun M2-d--build-system (build)
  "Return `autotools' or `cmake' for the build tree BUILD, or nil."
  (cond ((or (file-exists-p (expand-file-name "config.status" build))
             (file-exists-p (expand-file-name "include/config.Makefile" build)))
         'autotools)
        ((file-exists-p (expand-file-name "CMakeCache.txt" build))
         'cmake)))

(defun M2-d-show-build-directory ()
  "Find the build tree for this buffer again and report it."
  (interactive)
  (setq M2-d--build-directory-cache nil)
  (let ((build (M2-d--build-directory t)))
    (if build
        (message "Build tree: %s (%s)" build
                 (or (M2-d--build-system build) "unknown build system"))
      (message "No build tree with scc1 found; set `M2-d-build-directory' or $M2BUILDDIR"))))

(defun M2-d--build-subdirectory (build)
  "Return the directory in BUILD that corresponds to this buffer's file.
That is where the build puts the generated C and the .sig files."
  (let* ((root (M2-d--source-root))
         (rel (and root buffer-file-name
                   (file-relative-name (file-name-directory buffer-file-name)
                                       root))))
    (file-name-as-directory
     (expand-file-name (if (and rel (string-prefix-p "Macaulay2/" rel))
                           rel
                         "Macaulay2/d/")
                       build))))

(defvar compile-command)

(defun M2-d--default-compile-command ()
  "Return a command that builds this buffer's file, or nil."
  (let ((build (and buffer-file-name (M2-d--build-directory t))))
    (when build
      (let ((system (M2-d--build-system build)))
        (cond
         ((eq system 'autotools)
          (format "make -C %s %s.o"
                  (shell-quote-argument
                   (directory-file-name (M2-d--build-subdirectory build)))
                  (file-name-base buffer-file-name)))
         ((eq system 'cmake)
          (format "cmake --build %s"
                  (shell-quote-argument (directory-file-name build)))))))))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; scc1 errors
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defconst M2-d--scc1-error-re
  (concat "^\\([^ \t\n:][^\n:]*\\.dd?\\):\\([0-9]+\\):\\([0-9]+\\): "
          "error: \\(warning: \\)?\\(.*\\)$")
  "Regexp matching an scc1 error message.
Group 1 is the file, 2 the line, 3 the 0-based column, 4 is present
for warnings and 5 is the message.")

(defun M2-d--scc1-column ()
  "Return the column of the scc1 message just matched, counted from 1."
  (1+ (string-to-number (match-string 3))))

(defvar compilation-error-regexp-alist)
(defvar compilation-error-regexp-alist-alist)

(with-eval-after-load 'compile
  (add-to-list 'compilation-error-regexp-alist-alist
               `(M2-d-scc1 ,M2-d--scc1-error-re 1 2 M2-d--scc1-column (4)))
  (add-to-list 'compilation-error-regexp-alist 'M2-d-scc1))

(defun M2-d--parse-scc1-output (output)
  "Return the messages in scc1's OUTPUT.
Each is a list (FILE LINE COLUMN TYPE MESSAGE), where COLUMN counts
screen columns from 0 and TYPE is `error' or `warning'."
  (let ((messages nil) (start 0))
    (while (string-match M2-d--scc1-error-re output start)
      (push (list (match-string 1 output)
                  (string-to-number (match-string 2 output))
                  (string-to-number (match-string 3 output))
                  (if (match-beginning 4) 'warning 'error)
                  (match-string 5 output))
            messages)
      (setq start (match-end 0)))
    (nreverse messages)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; running scc1
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defun M2-d--source-name ()
  "Return the name of this buffer's D file, without its directory."
  (let ((file buffer-file-name))
    (unless (and file (string-match-p "\\.dd?\\'" file))
      (user-error "Buffer is not visiting a .d or .dd file"))
    (file-name-nondirectory file)))

(defun M2-d--c-file-name (name)
  "Return the name of the C file that scc1 makes from the D file NAME."
  (concat (file-name-sans-extension name)
          (if (string-match-p "\\.dd\\'" name) "-tmp.cc" "-tmp.c")))

(defun M2-d--prepare-scc1 (build)
  "Copy the buffer for scc1 into a new temporary directory.
BUILD is the build tree.  Return a list (DIRECTORY SCC1 ARGS) for
running scc1 there; the caller deletes DIRECTORY."
  (let* ((name (M2-d--source-name))
         (subdir (M2-d--build-subdirectory build))
         (dir (file-name-as-directory (make-temp-file "M2-d-" t)))
         (typecodes (expand-file-name "typecode.db" subdir)))
    (write-region nil nil (expand-file-name name dir) nil 'nomessage)
    ;; Use the build's type codes, so the C matches what the build makes.
    (when (file-readable-p typecodes)
      (copy-file typecodes dir))
    (list dir (M2-d--scc1 build)
          (append M2-d-scc1-flags
                  (list (concat "-I" (directory-file-name subdir)) name)))))

(defun M2-d--run-scc1 (name dir program args callback)
  "Run PROGRAM with ARGS in DIR asynchronously.
NAME names the process.  When it finishes, call CALLBACK with the
process and its combined output.  Return the process."
  (let* ((default-directory dir)
         (process-connection-type nil)
         (buffer (generate-new-buffer (format " *%s*" name)))
         (process (apply #'start-process name buffer program args)))
    (set-process-query-on-exit-flag process nil)
    (set-process-sentinel
     process
     (lambda (proc _event)
       (when (memq (process-status proc) '(exit signal))
         (let ((output (with-current-buffer (process-buffer proc)
                         (buffer-string))))
           (kill-buffer (process-buffer proc))
           (funcall callback proc output)))))
    process))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; generated C
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defconst M2-d--line-directive-re
  "^[ \t]*#[ \t]*line[ \t]+\\([0-9]+\\)[ \t]+\"\\([^\"\n]*\\)\""
  "Regexp matching a line directive in scc1's output.
Group 1 is the line number and group 2 the file.")

(defvar-local M2-d--source-buffer nil
  "In a buffer of scc1 output, the D buffer it was made from.")

(defun M2-d--live-source-buffer ()
  "Return `M2-d--source-buffer', or signal an error if it was killed."
  (unless (buffer-live-p M2-d--source-buffer)
    (user-error "The D buffer for this output no longer exists"))
  M2-d--source-buffer)

(defvar-local M2-d--source-name nil
  "In a buffer of scc1 output, the name of the D file without directory.")

(defvar-local M2-d--c-range nil
  "In a buffer of scc1 output, the source lines (FIRST . LAST) shown.
When nil, all of the output is shown.")

(defvar-local M2-d--c-filtered nil
  "Non-nil if the C for lines outside `M2-d--c-range' is hidden.")

(defun M2-d--c-chunks (name)
  "Return the chunks of the C in the current buffer.
A chunk runs from one line directive to the next.  Return a list of
\(START END LINE), where LINE is the line of the D file NAME that the
chunk comes from, or nil if it comes from elsewhere."
  (let ((chunks nil) (start (point-min)) (line nil))
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward M2-d--line-directive-re nil t)
        (let ((bol (line-beginning-position)))
          (when (< start bol)
            (push (list start bol line) chunks))
          (setq start bol
                line (and (string= (file-name-nondirectory (match-string 2))
                                   name)
                          (string-to-number (match-string 1))))))
      (when (< start (point-max))
        (push (list start (point-max) line) chunks)))
    (nreverse chunks)))

(defun M2-d--goto-c-line (line name &optional form-end)
  "Move to the C generated for line LINE of the D file NAME.
Go to the first chunk for LINE.  If LINE has no code of its own, go
to the first chunk for the next line up to FORM-END that has some,
and failing that, for the closest line before LINE.  FORM-END is
the last line of the top-level form holding LINE, if known.
Return non-nil if there was a chunk to go to."
  (let ((after nil) (after-pos nil) (before nil) (before-pos nil))
    (save-excursion
      (goto-char (point-min))
      (while (and (not (eql before line))
                  (re-search-forward M2-d--line-directive-re nil t))
        (let ((n (string-to-number (match-string 1))))
          (when (string= (file-name-nondirectory (match-string 2)) name)
            (cond ((<= n line)
                   (when (or (null before) (> n before))
                     (setq before n
                           before-pos (line-beginning-position))))
                  ((and form-end (<= n form-end)
                        (or (null after) (< n after)))
                   (setq after n
                         after-pos (line-beginning-position))))))))
    (let ((pos (if (eql before line) before-pos (or after-pos before-pos))))
      (when pos
        (goto-char pos)
        (forward-line 1)
        (back-to-indentation)
        t))))

(defun M2-d--directive-at-match ()
  "Return the line directive just matched as a cons (LINE . FILE).
FILE is without its directory, since scc1 names the D file as it
was given on its command line."
  (cons (string-to-number (match-string 1))
        (file-name-nondirectory (match-string 2))))

(defun M2-d--search-directive (directive &optional bound)
  "Move past the next line directive equal to DIRECTIVE.
DIRECTIVE is a cons (LINE . FILE) as made by `M2-d--directive-at-match'.
BOUND bounds the search.  Return non-nil if there was one."
  (let ((found nil))
    (while (and (not found)
                (re-search-forward M2-d--line-directive-re bound t))
      (setq found (equal (M2-d--directive-at-match) directive)))
    found))

(defun M2-d--c-position ()
  "Return where point is in the C, relative to the line directives.
Return a list (DIRECTIVE N LINES COLUMN).  DIRECTIVE is the last line
directive at or before point, as a cons (LINE . FILE), or nil if there
is none; N is the number of the same directives before it; LINES is
the number of lines from it, or from the start of the buffer, to
point; and COLUMN is the column of point."
  (save-excursion
    (let ((column (current-column))
          (bol (line-beginning-position))
          (eol (line-end-position))
          (directive nil)
          (start (point-min))
          (n 0))
      (goto-char (point-min))
      (while (re-search-forward M2-d--line-directive-re eol t)
        (setq directive (M2-d--directive-at-match)
              start (line-beginning-position)))
      (when directive
        (goto-char (point-min))
        (while (M2-d--search-directive directive start)
          (setq n (1+ n))))
      (list directive n (count-lines start bol) column))))

(defun M2-d--goto-c-position (position)
  "Move to POSITION, as returned by `M2-d--c-position' in other C.
If the C here has fewer of its line directive, go to the C for its
line as `M2-d--goto-c-line' does.  Return non-nil if there was a
place to go to."
  (let ((directive (nth 0 position))
        (found t))
    (goto-char (point-min))
    (when directive
      (dotimes (_ (1+ (nth 1 position)))
        (when found
          (setq found (M2-d--search-directive directive))))
      (when found
        (beginning-of-line)))
    (if found
        (progn (forward-line (nth 2 position))
               (move-to-column (nth 3 position))
               t)
      (M2-d--goto-c-line (car directive) (cdr directive)))))

(defun M2-d--form-end-line (line)
  "Return the last line of the top-level form holding LINE, or nil."
  (save-excursion
    (save-restriction
      (widen)
      (goto-char (point-min))
      (forward-line (1- line))
      (end-of-line)
      (when (M2-d-beginning-of-defun)
        (M2-d-end-of-defun)
        (when (and (bolp) (> (point) (point-min)))
          (backward-char))
        (line-number-at-pos)))))

(defun M2-d--c-range-has-code-p (name first last)
  "Return non-nil if the buffer has C for lines FIRST to LAST of NAME."
  (let ((found nil))
    (dolist (chunk (M2-d--c-chunks name))
      (when (and (nth 2 chunk) (<= first (nth 2 chunk) last))
        (setq found t)))
    found))

(defun M2-d--c-apply-filter ()
  "Hide the C for source lines outside `M2-d--c-range', or show it all."
  (remove-overlays (point-min) (point-max) 'M2-d-filter t)
  (when (and M2-d--c-filtered M2-d--c-range)
    (let ((first (car M2-d--c-range))
          (last (cdr M2-d--c-range))
          (hidden-start nil))
      (dolist (chunk (append (M2-d--c-chunks M2-d--source-name)
                             (list (list (point-max) (point-max) first))))
        (let ((shown (and (nth 2 chunk)
                          (<= first (nth 2 chunk) last))))
          (cond ((and (not shown) (not hidden-start))
                 (setq hidden-start (nth 0 chunk)))
                ((and shown hidden-start)
                 (let ((ov (make-overlay hidden-start (nth 0 chunk))))
                   (overlay-put ov 'M2-d-filter t)
                   (overlay-put ov 'evaporate t)
                   (overlay-put ov 'display
                                (propertize "/* ... */\n" 'face 'shadow)))
                 (setq hidden-start nil))))))))

(defun M2-d-c-toggle-filter ()
  "Show all of scc1's output, or only the C for the chosen source lines."
  (interactive)
  (unless M2-d--c-range
    (user-error "This output was made for the whole buffer"))
  (setq M2-d--c-filtered (not M2-d--c-filtered))
  (M2-d--c-apply-filter)
  (message (if M2-d--c-filtered
               "Showing the C for lines %d-%d"
             "Showing all the C (lines %d-%d were selected)")
           (car M2-d--c-range) (cdr M2-d--c-range)))

;;;###autoload
(defun M2-d-find-source ()
  "Visit the D source line that the C at point was generated from.
This uses the nearest line directive before point."
  (interactive)
  (let (line file)
    (save-excursion
      (end-of-line)
      (unless (re-search-backward M2-d--line-directive-re nil t)
        (user-error "No line directive before point"))
      (setq line (string-to-number (match-string 1))
            file (match-string 2)))
    (let ((buffer (if (and (buffer-live-p M2-d--source-buffer)
                           (string= (file-name-nondirectory file)
                                    M2-d--source-name))
                      M2-d--source-buffer
                    (let ((full (expand-file-name file)))
                      (unless (file-exists-p full)
                        (user-error "Cannot find %s" full))
                      (find-file-noselect full)))))
      (pop-to-buffer buffer)
      (widen)
      (goto-char (point-min))
      (forward-line (1- line))
      (back-to-indentation))))

(defvar M2-d-c-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-o") #'M2-d-find-source)
    map)
  "Keymap for `M2-d-c-mode'.")

(define-minor-mode M2-d-c-mode
  "Minor mode for C generated by scc1 from D sources.

\\{M2-d-c-mode-map}"
  :lighter " from-D"
  :keymap M2-d-c-mode-map
  :group 'M2-d)

(defvar M2-d-c-output-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map "g" #'revert-buffer)
    (define-key map "q" #'quit-window)
    (define-key map "a" #'M2-d-c-toggle-filter)
    (define-key map (kbd "<C-return>") #'M2-d-visit-build-c-file)
    (define-key map (kbd "C-j") #'M2-d-visit-build-c-file)
    map)
  "Keymap for `M2-d-c-output-mode'.")

(define-minor-mode M2-d-c-output-mode
  "Minor mode for the C shown by `M2-d-translate-to-c' and its kin.

\\{M2-d-c-output-mode-map}"
  :keymap M2-d-c-output-mode-map
  :group 'M2-d)

(easy-menu-define M2-d-c-menu M2-d-c-mode-map
  "Menu for C generated from D sources."
  '("from-D"
    ["Go to D Source" M2-d-find-source
     :help "Visit the D line that the C at point comes from"]
    ["Go to the Build's C" M2-d-visit-build-c-file
     :visible M2-d-c-output-mode
     :help "Visit the same place in the C file that the build generated"]
    ["Show Only Selected Lines" M2-d-c-toggle-filter
     :style toggle :selected M2-d--c-filtered
     :visible M2-d-c-output-mode :active M2-d--c-range
     :help "Hide the C for source lines outside the region or form"]
    ["Translate Again" revert-buffer
     :visible M2-d-c-output-mode
     :help "Run scc1 again on the current text of the D buffer"]))

(defun M2-d--visit-build-c-file (source goto &optional other-window)
  "Visit the C file that the build generated from the D buffer SOURCE.
Visit it in another window if OTHER-WINDOW is non-nil.  Call GOTO
with no arguments there to move point, then warn if the file may be
older than the text of SOURCE."
  (let (c-file stale)
    (with-current-buffer source
      (setq c-file (expand-file-name
                    (M2-d--c-file-name (M2-d--source-name))
                    (M2-d--build-subdirectory (M2-d--build-directory)))
            stale (or (buffer-modified-p)
                      (file-newer-than-file-p buffer-file-name c-file))))
    (unless (file-exists-p c-file)
      (user-error "%s does not exist; build it, or use `M2-d-translate-to-c'"
                  c-file))
    (if other-window
        (find-file-other-window c-file)
      (find-file c-file))
    (M2-d-c-mode 1)
    (funcall goto)
    (recenter)
    (when stale
      (message "%s may be out of date; rebuild, or use %s for the current text"
               (file-name-nondirectory c-file)
               (substitute-command-keys
                "\\<M2-d-mode-map>\\[M2-d-translate-to-c]")))))

;;;###autoload
(defun M2-d-find-c-file ()
  "Show the C that the build generated for the current line.
Visit the generated C file of the build tree found by
`M2-d--build-directory' in another window, at the line directive
for the current line, or the closest one before it.  In that buffer,
\\<M2-d-c-mode-map>\\[M2-d-find-source] goes back to the D source."
  (interactive)
  (let* ((name (M2-d--source-name))
         (line (save-restriction (widen) (line-number-at-pos)))
         (form-end (M2-d--form-end-line line)))
    (M2-d--visit-build-c-file
     (current-buffer)
     (lambda ()
       (unless (M2-d--goto-c-line line name form-end)
         (message "No C for line %d of %s" line name)))
     t)))

(defun M2-d-visit-build-c-file (&optional other-window)
  "Visit the place in the build's generated C that matches point.
In the C shown by `M2-d-translate-to-c' and its kin, visit the C file
that the build generated from the same D file, as
`M2-d-find-c-file' does, at the same place: after as many of the
same line directive as here, at the same line and column.  This is
exact when the two agree.  If the build's C has fewer of that
directive, go to the C for its source line instead.  With a prefix
argument OTHER-WINDOW, visit the file in another window."
  (interactive "P")
  (let ((position (M2-d--c-position)))
    (M2-d--visit-build-c-file
     (M2-d--live-source-buffer)
     (lambda ()
       (unless (M2-d--goto-c-position position)
         (message "No C for line %d of %s"
                  (car (nth 0 position)) (cdr (nth 0 position)))))
     other-window)))

(defun M2-d--show-c-output (source name c-file range line form-end)
  "Show the C in C-FILE that scc1 made from the buffer SOURCE.
NAME is the D file name, RANGE the source lines (FIRST . LAST) to
show, or nil for all, LINE the source line to go to and FORM-END
the last line of the top-level form holding it."
  (let ((buffer (get-buffer-create (format "*M2-d C: %s*" name)))
        (directory (with-current-buffer source default-directory)))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert-file-contents c-file))
      (setq default-directory directory)
      (if (string-match-p "\\.cc\\'" c-file) (c++-mode) (c-mode))
      (setq M2-d--source-buffer source
            M2-d--source-name name
            M2-d--c-range range
            M2-d--c-filtered (and range t))
      (setq-local revert-buffer-function #'M2-d--c-revert)
      (setq buffer-read-only t)
      (set-buffer-modified-p nil)
      (M2-d-c-mode 1)
      (M2-d-c-output-mode 1)
      (when (and range
                 (not (M2-d--c-range-has-code-p name (car range) (cdr range))))
        ;; scc1 often tags a line's code with a later line, so a short
        ;; range can have no C of its own: show it all instead.
        (setq M2-d--c-filtered nil)
        (message "scc1 made no C tagged with %s; showing all the C"
                 (if (eql (car range) (cdr range))
                     (format "line %d" (car range))
                   (format "lines %d-%d" (car range) (cdr range)))))
      (M2-d--c-apply-filter)
      (goto-char (point-min))
      (if range
          (M2-d--goto-c-line (min (max line (car range)) (cdr range)) name
                             (if M2-d--c-filtered (cdr range) form-end))
        (M2-d--goto-c-line line name form-end)))
    (let ((window (display-buffer buffer)))
      (when window
        (set-window-point window (with-current-buffer buffer (point)))
        (with-selected-window window (recenter))))
    buffer))

(defun M2-d--c-revert (&rest _)
  "Run scc1 again on the source of this output."
  (let ((range M2-d--c-range))
    (with-current-buffer (M2-d--live-source-buffer)
      (M2-d--compile range (save-restriction (widen) (line-number-at-pos))))))

(defun M2-d--show-scc1-errors (source name output status)
  "Show scc1's OUTPUT for the buffer SOURCE in a compilation buffer.
NAME is the D file name and STATUS scc1's exit status."
  (let ((buffer (get-buffer-create (format "*M2-d scc1: %s*" name)))
        (directory (with-current-buffer source default-directory)))
    (with-current-buffer buffer
      (setq default-directory directory)
      (compilation-mode)
      (setq-local compilation-error-regexp-alist '(M2-d-scc1))
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (format "scc1 failed on %s (exit status %s):\n\n" name status)
                output)
        (goto-char (point-min))))
    (display-buffer buffer)
    buffer))

(defun M2-d--compile (range line)
  "Run scc1 on the buffer and show the C for RANGE, or all of it.
RANGE is a cons (FIRST . LAST) of source lines or nil; LINE is the
source line to go to."
  (require 'compile)
  (require 'cc-mode)
  (let* ((source (current-buffer))
         (name (M2-d--source-name))
         (build (M2-d--build-directory))
         (setup (M2-d--prepare-scc1 build))
         (dir (nth 0 setup))
         (form-end (M2-d--form-end-line line))
         (c-file (expand-file-name (M2-d--c-file-name name) dir)))
    (message "Running scc1 on %s..." name)
    (condition-case err
        (M2-d--run-scc1
         "M2-d-scc1" dir (nth 1 setup) (nth 2 setup)
         (lambda (proc output)
           (unwind-protect
               (cond ((not (buffer-live-p source)))
                     ((and (eq (process-status proc) 'exit)
                           (zerop (process-exit-status proc))
                           (file-exists-p c-file))
                      (M2-d--show-c-output source name c-file range line form-end)
                      (message "Running scc1 on %s...done" name))
                     (t
                      (M2-d--show-scc1-errors source name output
                                              (process-exit-status proc))
                      (message "Running scc1 on %s...failed" name)))
             (delete-directory dir t))))
      (error (delete-directory dir t)
             (signal (car err) (cdr err))))))

(defvar M2-blink-region-flag)
(defvar M2-blink-delay)

(defun M2-d--m2-option (symbol default)
  "Return the value of the `M2-mode' option SYMBOL, or DEFAULT.
M2.el, which defines the option, need not be loaded: use a value
saved with Customize if there is one."
  (cond ((boundp symbol) (symbol-value symbol))
        ((get symbol 'saved-value) (eval (car (get symbol 'saved-value)) t))
        (t default)))

(defvar-local M2-d--blink-overlay nil
  "The overlay that highlights the text just translated.")

(defun M2-d--blink-region (beg end)
  "Highlight the text from BEG to END for a moment, as `M2-mode' does.
Do so only if `M2-blink-region-flag' is non-nil, for `M2-blink-delay'
seconds."
  (when (M2-d--m2-option 'M2-blink-region-flag t)
    (if M2-d--blink-overlay
        (move-overlay M2-d--blink-overlay beg end)
      (setq M2-d--blink-overlay (make-overlay beg end))
      (overlay-put M2-d--blink-overlay 'face 'highlight))
    (let ((overlay M2-d--blink-overlay)
          (token (list 'blink)))
      ;; A later blink replaces the token, so this timer leaves it alone.
      (overlay-put overlay 'M2-d-blink token)
      (run-with-timer (M2-d--m2-option 'M2-blink-delay .3) nil
                      (lambda ()
                        (when (eq (overlay-get overlay 'M2-d-blink) token)
                          (delete-overlay overlay)))))))

(defun M2-d-toggle-blink-region ()
  "Toggle `M2-blink-region-flag': whether to highlight translated text."
  (interactive)
  (setq M2-blink-region-flag
        (not (M2-d--m2-option 'M2-blink-region-flag t))))

(defun M2-d--translate-lines (beg end)
  "Translate the buffer to C and show the C for the lines from BEG to END.
A region that ends at the start of a line does not include that line.
If BEG and END are nil, show all of the C.  Either way, start at the
C for the current line, or for BEG if point is before it."
  (save-restriction
    (widen)
    (let ((line (line-number-at-pos))
          (range nil))
      (M2-d--blink-region (or beg (point-min)) (or end (point-max)))
      (when beg
        (when (and (> end beg) (save-excursion (goto-char end) (bolp)))
          (setq end (1- end)))
        (setq range (cons (line-number-at-pos beg)
                          (line-number-at-pos (max beg end)))))
      (M2-d--compile range line))))

;;;###autoload
(defun M2-d-translate-to-c ()
  "Translate the buffer to C with scc1 and show the C for point.
Show the C for the region if it is active, or else for the current
line.  The buffer is translated as it is, saved or not, with the
build tree's scc1 and the flags in `M2-d-scc1-flags'.  If scc1
fails, its messages are shown in a compilation buffer instead.

In the output, \\<M2-d-c-mode-map>\\[M2-d-find-source] goes back to the source,
\\<M2-d-c-output-mode-map>\\[M2-d-c-toggle-filter] shows or hides the rest of the C, and
\\[revert-buffer] runs scc1 again.

The other translate commands show the C for other parts of the
buffer: `M2-d-translate-line-to-c', `M2-d-translate-region-to-c',
`M2-d-translate-paragraph-to-c', `M2-d-translate-form-to-c',
`M2-d-translate-buffer-to-c', `M2-d-translate-to-here-to-c' and
`M2-d-translate-from-here-to-c'."
  (interactive)
  (if (use-region-p)
      (M2-d-translate-region-to-c (region-beginning) (region-end))
    (M2-d-translate-line-to-c)))

(defun M2-d-translate-line-to-c ()
  "Translate the buffer to C and show the C for the current line.
See `M2-d-translate-to-c' for more."
  (interactive)
  (M2-d--translate-lines (line-beginning-position) (line-end-position)))

(defun M2-d-translate-region-to-c (beg end)
  "Translate the buffer to C and show the C for the region from BEG to END.
See `M2-d-translate-to-c' for more."
  (interactive "r")
  (M2-d--translate-lines beg end))

(defun M2-d-translate-paragraph-to-c ()
  "Translate the buffer to C and show the C for the current paragraph.
See `M2-d-translate-to-c' for more."
  (interactive)
  (let* ((end (save-excursion (forward-paragraph) (point)))
         (beg (save-excursion (goto-char end) (backward-paragraph) (point))))
    (M2-d--translate-lines beg end)))

(defun M2-d-translate-form-to-c ()
  "Translate the buffer to C and show the C for the current top-level form.
See `M2-d-translate-to-c' for more."
  (interactive)
  (save-restriction
    (widen)
    (let* ((beg (save-excursion
                  (end-of-line)
                  (unless (M2-d-beginning-of-defun)
                    (user-error "No top-level form here"))
                  (point)))
           (end (save-excursion
                  (goto-char beg)
                  (M2-d-end-of-defun)
                  (point))))
      (M2-d--translate-lines beg end))))

(defun M2-d-translate-buffer-to-c ()
  "Translate the buffer to C and show all of the C.
See `M2-d-translate-to-c' for more."
  (interactive)
  (M2-d--translate-lines nil nil))

(defun M2-d-translate-to-here-to-c ()
  "Translate the buffer to C and show the C for the lines up to point.
See `M2-d-translate-to-c' for more."
  (interactive)
  (M2-d--translate-lines (point-min) (point)))

(defun M2-d-translate-from-here-to-c ()
  "Translate the buffer to C and show the C for the lines from point on.
See `M2-d-translate-to-c' for more."
  (interactive)
  (M2-d--translate-lines (point) (point-max)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; flymake
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(declare-function flymake-make-diagnostic "flymake")

(defvar-local M2-d--flymake-process nil
  "The scc1 process currently checking this buffer for Flymake.")

(defun M2-d--diagnostic-region (line column)
  "Return the region (BEG . END) for an scc1 message at LINE and COLUMN.
COLUMN counts screen columns from 0, with tabs 8 columns wide."
  (save-excursion
    (save-restriction
      (widen)
      (goto-char (point-min))
      (forward-line (1- line))
      (let ((tab-width 8))
        (move-to-column column))
      (let ((beg (point)))
        (cond ((looking-at "\\(?:\\sw\\|\\s_\\)+")
               (goto-char (match-end 0)))
              ((not (eolp))
               (forward-char 1)))
        (if (< beg (point))
            (cons beg (point))
          (let ((bol (line-beginning-position))
                (eol (line-end-position)))
            (if (< bol eol)
                (cons bol eol)
              (cons bol (min (point-max) (1+ eol))))))))))

(defun M2-d--flymake-diagnostics (source name output status)
  "Return Flymake diagnostics for the buffer SOURCE from scc1's OUTPUT.
NAME is the D file name and STATUS scc1's exit status."
  (with-current-buffer source
    (let ((diagnostics nil))
      (dolist (message (M2-d--parse-scc1-output output))
        (let* ((ours (string= (file-name-nondirectory (nth 0 message)) name))
               (region (if ours
                           (M2-d--diagnostic-region (nth 1 message) (nth 2 message))
                         (M2-d--diagnostic-region 1 0))))
          (push (flymake-make-diagnostic
                 source (car region) (cdr region)
                 (if (eq (nth 3 message) 'warning) :warning :error)
                 (if ours
                     (nth 4 message)
                   (format "%s:%d: %s" (nth 0 message) (nth 1 message)
                           (nth 4 message))))
                diagnostics)))
      (when (and (null diagnostics) (not (equal status 0)))
        (let ((region (M2-d--diagnostic-region 1 0))
              (text (replace-regexp-in-string "\n+\\'" "" output)))
          (push (flymake-make-diagnostic
                 source (car region) (cdr region) :error
                 (if (string= text "")
                     (format "scc1 exited with status %s" status)
                   text))
                diagnostics)))
      (nreverse diagnostics))))

(defun M2-d-flymake (report-fn &rest _args)
  "Check the buffer with scc1 -dep, as a Flymake backend.
Call REPORT-FN with the errors and warnings that scc1 finds.  Report
nothing when no build tree is found."
  (let ((build (and buffer-file-name
                    (string-match-p "\\.dd?\\'" buffer-file-name)
                    (M2-d--build-directory t))))
    (when (process-live-p M2-d--flymake-process)
      (kill-process M2-d--flymake-process))
    (if (not build)
        (funcall report-fn nil)
      (let* ((source (current-buffer))
             (name (M2-d--source-name))
             (setup (let ((M2-d-scc1-flags (cons "-dep" M2-d-scc1-flags)))
                      (M2-d--prepare-scc1 build)))
             (dir (nth 0 setup)))
        (condition-case err
            (setq M2-d--flymake-process
                  (M2-d--run-scc1
                   "M2-d-flymake" dir (nth 1 setup) (nth 2 setup)
                   (lambda (proc output)
                     (unwind-protect
                         ;; Ignore a check that a newer one replaced.
                         (when (and (buffer-live-p source)
                                    (eq proc (buffer-local-value
                                              'M2-d--flymake-process source)))
                           (funcall report-fn
                                    (M2-d--flymake-diagnostics
                                     source name output
                                     (process-exit-status proc))))
                       (delete-directory dir t)))))
          (error (delete-directory dir t)
                 (signal (car err) (cdr err))))))))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; the mode
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defvar M2-d-mode-map
  (let ((map (make-sparse-keymap)))
    ;; The same keys as the send commands of `M2-mode' (and ESS).
    (define-key map (kbd "<C-return>") #'M2-d-translate-to-c)
    (define-key map (kbd "<f11>") #'M2-d-translate-to-c)
    (define-key map (kbd "C-c C-j") #'M2-d-translate-line-to-c)
    (define-key map (kbd "C-c C-r") #'M2-d-translate-region-to-c)
    (define-key map (kbd "C-c C-b") #'M2-d-translate-buffer-to-c)
    (define-key map (kbd "C-c <C-up>") #'M2-d-translate-to-here-to-c)
    (define-key map (kbd "C-c <C-down>") #'M2-d-translate-from-here-to-c)
    (define-key map (kbd "C-c C-p") #'M2-d-translate-paragraph-to-c)
    (define-key map (kbd "C-c C-f") #'M2-d-translate-form-to-c)
    (define-key map (kbd "C-c C-o") #'M2-d-find-c-file)
    (define-key map (kbd "C-c TAB") #'completion-at-point)
    map)
  "Keymap for `M2-d-mode'.")

(easy-menu-define M2-d-menu M2-d-mode-map
  "Menu for `M2-d-mode'."
  '("D"
    ["Translate Line/Region to C" M2-d-translate-to-c
     :help "Run scc1 on the buffer and show the C for the line or region"]
    ["Translate Line to C" M2-d-translate-line-to-c
     :help "Run scc1 on the buffer and show the C for the current line"]
    ["Translate Region to C" M2-d-translate-region-to-c
     :active (use-region-p)
     :help "Run scc1 on the buffer and show the C for the region"]
    ["Translate Paragraph to C" M2-d-translate-paragraph-to-c
     :help "Run scc1 on the buffer and show the C for the current paragraph"]
    ["Translate Form to C" M2-d-translate-form-to-c
     :help "Run scc1 on the buffer and show the C for the current form"]
    ["Translate Buffer to C" M2-d-translate-buffer-to-c
     :help "Run scc1 on the buffer and show all of the C"]
    ["Translate Buffer up to Point to C" M2-d-translate-to-here-to-c
     :help "Run scc1 on the buffer and show the C for the lines up to point"]
    ["Translate Buffer from Point to C" M2-d-translate-from-here-to-c
     :help "Run scc1 on the buffer and show the C for the lines from point"]
    ["Highlight Translated Text" M2-d-toggle-blink-region
     :style toggle :selected (M2-d--m2-option 'M2-blink-region-flag t)
     :help "Highlight the text just translated for a moment"]
    "-"
    ["Find Generated C" M2-d-find-c-file
     :help "Show the C that the build generated for the current line"]
    ["Show Build Tree" M2-d-show-build-directory
     :help "Report which build tree the scc1 commands use"]
    "-"
    ["Flymake" flymake-mode
     :style toggle :selected (bound-and-true-p flymake-mode)
     :active (>= emacs-major-version 26)]
    "-"
    ["Customize" (customize-group 'M2-d)]))

;;;###autoload
(define-derived-mode M2-d-mode prog-mode "D"
  "Major mode for the Macaulay2 interpreter's D sources.

Indentation follows parentheses: see `M2-d-indent-offset' and
`M2-d-guess-indent-offset'.  The commands that use scc1 need a
built Macaulay2 tree; see `M2-d-build-directory'.  `compile-command'
is set to build the file in that tree, unless the file sets its
own.  To see scc1's errors as you type, enable `flymake-mode'.

\\{M2-d-mode-map}"
  :group 'M2-d
  :syntax-table M2-d-mode-syntax-table
  (setq-local comment-start "-- ")
  (setq-local comment-end "")
  (setq-local comment-start-skip "--+[ \t]*")
  (setq-local font-lock-defaults '(M2-d-font-lock-keywords nil nil))
  (setq-local syntax-propertize-function #'M2-d-syntax-propertize)
  (setq-local indent-line-function #'M2-d-indent-line)
  (setq-local electric-indent-chars
              (append '(?\) ?\] ?\}) electric-indent-chars))
  (setq-local beginning-of-defun-function #'M2-d-beginning-of-defun)
  (setq-local end-of-defun-function #'M2-d-end-of-defun)
  (setq-local imenu-create-index-function #'M2-d-imenu-create-index)
  (add-hook 'completion-at-point-functions #'M2-d-completion-at-point nil t)
  (when (>= emacs-major-version 26)
    (add-hook 'flymake-diagnostic-functions #'M2-d-flymake nil t))
  (when M2-d-guess-indent-offset
    (M2-d-guess-indent-offset t))
  ;; File-local variables are applied after this, so a compile-command
  ;; set in the file still wins.
  (let ((command (M2-d--default-compile-command)))
    (when command
      (setq-local compile-command command))))

;;;###autoload
(add-to-list 'auto-mode-alist '("\\.dd\\'" . M2-d-mode))
;;;###autoload
(add-to-list 'auto-mode-alist '("/Macaulay2/[cd]/[^/]*\\.d\\'" . M2-d-mode))

(provide 'M2-d-mode)

;;; M2-d-mode.el ends here
