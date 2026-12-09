;;; M2-d-mode-tests.el --- Tests for M2-d-mode -*- lexical-binding: t -*-

;; Copyright (C) 2026 The Macaulay2 Authors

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

;; Run with "make check".

;;; Code:

(require 'ert)
(require 'M2-d-mode)
(require 'compile)
(require 'imenu)

(defmacro M2-d-test-with-buffer (text &rest body)
  "Run BODY in an `M2-d-mode' buffer holding TEXT, with point at the start."
  (declare (indent 1) (debug t))
  `(with-temp-buffer
     (insert ,text)
     (let ((M2-d-build-directory "/nonexistent")
           (process-environment (cons "M2BUILDDIR" process-environment)))
       (M2-d-mode))
     (syntax-propertize (point-max))
     (if (fboundp 'font-lock-ensure)
         (font-lock-ensure)
       (with-no-warnings (font-lock-fontify-buffer)))
     (goto-char (point-min))
     ,@body))

(defun M2-d-test-face (string &optional nth)
  "Return the face at the start of the NTH occurrence of STRING (default 1)."
  (save-excursion
    (goto-char (point-min))
    (search-forward string nil nil (or nth 1))
    (get-text-property (match-beginning 0) 'face)))

(defun M2-d-test-reindent (text)
  "Return TEXT reindented by `M2-d-mode'."
  (M2-d-test-with-buffer text
    (indent-region (point-min) (point-max))
    (buffer-string)))

(defun M2-d-test-flatten (text)
  "Return TEXT with every line's indentation removed."
  (replace-regexp-in-string "^[ \t]+" "" text))

;;;; syntax and font lock

(ert-deftest M2-d-test-font-lock ()
  (M2-d-test-with-buffer
      (concat "use evaluate;\n"
              "export Foo := {+ v:int };\n"
              "export Bar := Foo or null;\n"
              "export count := 0;\n"
              "export f(x:int):int := (\n"
              "    when x is y:int do Ccode(int, \"x -- not a comment\")\n"
              "    else length(self));\n"
              "-- a comment with return\n")
    (should (eq (M2-d-test-face "use") 'font-lock-keyword-face))
    (should (eq (M2-d-test-face "evaluate") 'font-lock-preprocessor-face))
    (should (eq (M2-d-test-face "export") 'font-lock-keyword-face))
    (should (eq (M2-d-test-face "Foo") 'font-lock-type-face))
    (should (eq (M2-d-test-face "Bar") 'font-lock-type-face))
    (should (eq (M2-d-test-face "count") 'font-lock-variable-name-face))
    (should (eq (M2-d-test-face "f(") 'font-lock-function-name-face))
    (should (eq (M2-d-test-face "int" 1) 'font-lock-type-face))
    (should (eq (M2-d-test-face "when") 'font-lock-keyword-face))
    (should (eq (M2-d-test-face "Ccode") 'font-lock-builtin-face))
    (should (eq (M2-d-test-face "self") 'font-lock-constant-face))
    (should (eq (M2-d-test-face "-- not") 'font-lock-string-face))
    (should (eq (M2-d-test-face "-- a comment") 'font-lock-comment-delimiter-face))
    (should (memq (M2-d-test-face "return") '(font-lock-comment-face)))))

(ert-deftest M2-d-test-operator-definition ()
  (M2-d-test-with-buffer
      "export (x:ZZ) + (y:ZZ) : ZZ := plus(x,y);\nexport - (x:int) ::= Ccode(int,\"-\",x);\n"
    (should (eq (M2-d-test-face "+") 'font-lock-function-name-face))
    (should (eq (M2-d-test-face "-") 'font-lock-function-name-face))))

(ert-deftest M2-d-test-parameters ()
  (M2-d-test-with-buffer
      (concat "export f(alpha:int, beta:array(string)):int := (\n"
              "     gamma:int := alpha;\n"
              "     when beta is delta:string do gamma else 0);\n"
              "g(epsilon:Pointer \"void *\",\n"
              "  zeta:voidPointer):void := Ccode(void, \"eta:int\");\n"
              "export (iota:ZZ) + (kappa:ZZ) : ZZ := plus(iota,kappa);\n"
              "theta:int := 0;\n")
    (dolist (name '("alpha" "beta" "epsilon" "zeta" "iota" "kappa"))
      (should (eq (M2-d-test-face name) 'font-lock-variable-name-face)))
    ;; Uses of parameters and text in strings are not.
    (should-not (M2-d-test-face "alpha" 2))
    (should-not (M2-d-test-face "gamma" 2))
    (should (eq (M2-d-test-face "\"eta:") 'font-lock-string-face))
    ;; A top-level variable is a definition, not a parameter.
    (should (eq (M2-d-test-face "theta") 'font-lock-variable-name-face))))

(ert-deftest M2-d-test-more-faces ()
  (M2-d-test-with-buffer
      (concat "export Node := {+ value:Expr, next:NodeOrNull };\n"
              "f(e:Expr, g:function(Expr,int):Expr):Expr := (\n"
              "     n := 0x7f + 25 + 2.5;\n"
              "     m:int := 3; (k := 1; j := 2);\n"
              "     foreach item at index in s do n = n + 1;\n"
              "     for counter from 1 to n do n = n + 1;\n"
              "     a := new Sequence len n do provide nullE;\n"
              "     b := new array(Token) len n do provide dummyToken;\n"
              "     when e is x:ZZcell do toExpr(x.v)\n"
              "     is Error do e\n"
              "     is null do e\n"
              "     else WrongArg(\"a \\\"quoted\\\" \\n string\"));\n")
    ;; Types in declarations and type positions.
    (dolist (type '("Expr" "NodeOrNull" "ZZcell" "Error" "Sequence" "Token"))
      (should (eq (M2-d-test-face type) 'font-lock-type-face)))
    (should (eq (M2-d-test-face "Expr" 3) 'font-lock-type-face)) ; function(Expr
    (should (eq (M2-d-test-face "):Expr :=") nil))
    (should (eq (M2-d-test-face "Expr" 5) 'font-lock-type-face)) ; ):Expr :=
    (should (eq (M2-d-test-face "null do") 'font-lock-constant-face))
    ;; Local definitions and bound names.
    (dolist (name '("n :=" "m:int" "k :=" "j :=" "item" "index" "counter"
                    "a :=" "x:ZZcell"))
      (should (eq (M2-d-test-face name) 'font-lock-variable-name-face)))
    ;; Assignments are not definitions.
    (should-not (M2-d-test-face "n = n"))
    ;; Record fields.
    (should (eq (M2-d-test-face "value")
                (if (facep 'font-lock-property-name-face)
                    'font-lock-property-name-face
                  'font-lock-variable-name-face)))
    (should (eq (M2-d-test-face "next") (M2-d-test-face "value")))
    (when (facep 'font-lock-number-face)
      (dolist (number '("0x7f" "25" "2.5"))
        (should (eq (M2-d-test-face number) 'font-lock-number-face))))
    (when (facep 'font-lock-escape-face)
      (dolist (escape '("\\\"q" "\\n"))
        (let ((face (M2-d-test-face escape)))
          (should (memq 'font-lock-escape-face face))
          (should (memq 'font-lock-string-face face)))))))

(ert-deftest M2-d-test-parameters-refontified ()
  ;; Refontifying only the second line of a parameter list keeps the face.
  (M2-d-test-with-buffer "g(a:int,\n  b:int):int := a;\n"
    (forward-line 1)
    (font-lock-fontify-region (point) (line-end-position))
    (should (eq (M2-d-test-face "b:") 'font-lock-variable-name-face))))

(ert-deftest M2-d-test-char-literals ()
  (M2-d-test-with-buffer
      "c := '\"';\nd := 'x';\ne := '\\'';\nf := \"after\";\ng := 1; -- comment\n"
    ;; None of the literals leaves a string open.
    (search-forward "f := ")
    (should-not (nth 3 (syntax-ppss)))
    (should (eq (M2-d-test-face "\"after\"") 'font-lock-string-face))
    (search-forward "g := ")
    (should-not (nth 8 (syntax-ppss)))
    (should (eq (M2-d-test-face "comment") 'font-lock-comment-face))
    ;; The literals are strings themselves.
    (should (eq (M2-d-test-face "'x'") 'font-lock-string-face))))

(ert-deftest M2-d-test-quote-is-not-word ()
  (M2-d-test-with-buffer "x'y"
    (forward-word)
    (should (= (point) 2))))

;;;; indentation

(defconst M2-d-test-indented-5
  "export (lhs:Expr) + (rhs:Expr) : Expr := (
     when lhs
     is x:ZZcell do (
	  when rhs
	  is y:ZZcell do toExpr(x.v + y.v)
	  is Error do rhs
	  else binarymethod(lhs,rhs,PlusS))
     is Error do lhs
     else binarymethod(lhs,rhs,PlusS));
setup(PlusS,plus);

export makeSymbol(token:Token):Symbol := (
     e := token.entries;
     if e.frameID == 0 then (
	  e.frameindex = 1;
	  )
     else (
	  e.frameindex = 2;
	  );
     e);
"
  "Code in the style of binding.d, indented by 5 with tabs.")

(defconst M2-d-test-indented-4
  "export pythonObjectRichCompare(e:Expr):Expr := (
    when e
    is a:Sequence do (
        if length(a) == 3 then (
            when a.0
            is x:pythonObjectCell do toExpr(x.v)
            else WrongArgPythonObject(1))
        else WrongNumArgs(3))
    else WrongNumArgs(3));
export alarm(x:uint) ::=
    Ccode(int, \" alarm(\", x, \") \");
f := Ccode(void, \"
  a multi-line
string, left alone\");
"
  "Code in the style of python.d, indented by 4 with spaces.")

(ert-deftest M2-d-test-indent-round-trip ()
  (let ((indent-tabs-mode t))
    (should (equal (M2-d-test-reindent M2-d-test-indented-5)
                   M2-d-test-indented-5)))
  (let ((indent-tabs-mode nil))
    (should (equal (M2-d-test-reindent M2-d-test-indented-4)
                   M2-d-test-indented-4))))

(ert-deftest M2-d-test-indent-from-scratch ()
  ;; Lines inside strings are left alone, so only flatten the first part.
  (let ((indent-tabs-mode t)
        (flat (M2-d-test-flatten M2-d-test-indented-5)))
    (let ((M2-d-guess-indent-offset nil)
          (M2-d-indent-offset 5))
      (should (equal (M2-d-test-reindent flat) M2-d-test-indented-5)))))

(ert-deftest M2-d-test-guess-indent-offset ()
  (M2-d-test-with-buffer M2-d-test-indented-5
    (should (= M2-d-indent-offset 5)))
  (M2-d-test-with-buffer M2-d-test-indented-4
    (should (= M2-d-indent-offset 4)))
  (let ((M2-d-guess-indent-offset nil))
    (M2-d-test-with-buffer M2-d-test-indented-5
      (should (= M2-d-indent-offset (default-value 'M2-d-indent-offset))))))

;;;; navigation

(defconst M2-d-test-definitions
  "use evaluate;
export Thing := {+ v:int };
export ThingOrNull := Thing or null;
ptr := Pointer \"void *\";
fn := function(int):int;
export threadLocal counter := 0;
import gbTrace:int;
import tostring(s:charstar):string;
export (x:Thing) + (y:Thing) : Thing := x;
export frob(x:int, y:int):int := (
     x + y);
nothing():void := ( );
setupfun(\"frob\", frob);
values := array(int)(1,2,3);
"
  "Top-level definitions of each kind.")

(ert-deftest M2-d-test-imenu ()
  (M2-d-test-with-buffer M2-d-test-definitions
    (let ((index (M2-d-imenu-create-index)))
      (should (equal (mapcar #'car (cdr (assoc "Functions" index)))
                     '("tostring" "frob" "nothing")))
      (should (equal (mapcar #'car (cdr (assoc "Types" index)))
                     '("Thing" "ThingOrNull" "ptr" "fn")))
      (should (equal (mapcar #'car (cdr (assoc "Variables" index)))
                     '("counter" "gbTrace" "values")))
      (should (equal (mapcar #'car (cdr (assoc "Operators" index)))
                     '("(x:Thing) + (y:Thing)"))))))

(ert-deftest M2-d-test-defun-navigation ()
  (M2-d-test-with-buffer M2-d-test-definitions
    (search-forward "x + y")
    (beginning-of-defun)
    (should (looking-at "export frob"))
    (end-of-defun)
    (should (looking-at "nothing"))
    (beginning-of-defun 2)
    (should (looking-at "export (x:Thing)"))
    (beginning-of-defun -1)
    (should (looking-at "export frob"))))

(ert-deftest M2-d-test-completion ()
  (M2-d-test-with-buffer "foreac"
    (goto-char (point-max))
    (let ((result (M2-d-completion-at-point)))
      (should (equal (all-completions (buffer-substring (nth 0 result) (nth 1 result))
                                      (nth 2 result))
                     '("foreach"))))))

;;;; build tree

(defun M2-d-test-make-tree (root build &rest markers)
  "Make a fake source tree ROOT and build tree BUILD with MARKERS.
Each marker is a file name, or a cons (FILE . CONTENTS)."
  (make-directory (expand-file-name "Macaulay2/d" root) t)
  (make-directory (expand-file-name "BUILD" root) t)
  (make-directory (expand-file-name "Macaulay2/c" build) t)
  (make-directory (expand-file-name "Macaulay2/d" build) t)
  (let ((scc1 (expand-file-name "Macaulay2/c/scc1" build)))
    (write-region "" nil scc1 nil 'nomessage)
    (set-file-modes scc1 #o755))
  (dolist (marker markers)
    (let ((file (expand-file-name (if (consp marker) (car marker) marker) build)))
      (make-directory (file-name-directory file) t)
      (write-region (if (consp marker) (cdr marker) "") nil file nil 'nomessage))))

(defmacro M2-d-test-with-tree (root &rest body)
  "Bind ROOT to a new temporary directory, run BODY, then delete it."
  (declare (indent 1) (debug t))
  `(let ((,root (file-name-as-directory (make-temp-file "M2-d-test-" t))))
     (unwind-protect (progn ,@body)
       (delete-directory ,root t))))

(defun M2-d-test-build-for (file &optional custom env)
  "Return the build tree found for FILE.
CUSTOM is the value of `M2-d-build-directory' and ENV of $M2BUILDDIR."
  (with-temp-buffer
    (setq buffer-file-name file)
    (let ((M2-d-build-directory custom)
          (process-environment (cons (if env (concat "M2BUILDDIR=" env)
                                       "M2BUILDDIR")
                                     process-environment)))
      (prog1 (M2-d--build-directory t)
        (setq buffer-file-name nil)))))

(ert-deftest M2-d-test-build-directory-autotools ()
  (M2-d-test-with-tree root
    (let ((build (expand-file-name "BUILD/build/" root))
          (file (expand-file-name "Macaulay2/d/foo.d" root)))
      (M2-d-test-make-tree root build "config.status" '("srcdir" . "../../\n"))
      (should (equal (M2-d-test-build-for file) build))
      (should (eq (M2-d--build-system build) 'autotools))
      (with-temp-buffer
        (setq buffer-file-name file)
        (should (equal (M2-d--default-compile-command)
                       (format "make -C %s foo.o"
                               (shell-quote-argument
                                (expand-file-name "Macaulay2/d" build)))))
        (setq buffer-file-name nil)))))

(ert-deftest M2-d-test-build-directory-cmake ()
  (M2-d-test-with-tree root
    (let ((build (expand-file-name "BUILD/cmake-build/" root))
          (file (expand-file-name "Macaulay2/d/foo.dd" root)))
      (M2-d-test-make-tree root build "Makefile"
                           (cons "CMakeCache.txt"
                                 (concat "CMAKE_HOME_DIRECTORY:INTERNAL="
                                         (directory-file-name root) "\n")))
      (should (equal (M2-d-test-build-for file) build))
      (should (eq (M2-d--build-system build) 'cmake)))))

(ert-deftest M2-d-test-build-directory-order ()
  (M2-d-test-with-tree root
    (let ((default (expand-file-name "BUILD/build/" root))
          (other (expand-file-name "BUILD/other/" root))
          (foreign (expand-file-name "BUILD/foreign/" root))
          (file (expand-file-name "Macaulay2/d/foo.d" root)))
      (M2-d-test-make-tree root other "config.status")
      ;; BUILD/foreign was configured for another source tree.
      (M2-d-test-make-tree root foreign
                           (cons "srcdir" (concat temporary-file-directory "\n")))
      (should (equal (M2-d-test-build-for file) other))
      ;; BUILD/build wins over other trees.
      (M2-d-test-make-tree root default "config.status")
      (should (equal (M2-d-test-build-for file) default))
      ;; $M2BUILDDIR wins over BUILD/build.
      (should (equal (M2-d-test-build-for file nil other) other))
      ;; An explicit setting wins over everything, relative to the root.
      (should (equal (M2-d-test-build-for file "BUILD/foreign" other) foreign))
      ;; An explicit setting without scc1 finds nothing.
      (should-not (M2-d-test-build-for file "BUILD/missing")))))

;;;; generated C

(defconst M2-d-test-c-output
  "#include \"foo-exports.h\"
# line 40 \"../../../../Macaulay2/d/foo.d\"
#include <math.h>
# line 3 \"../../../../Macaulay2/d/foo.d\"
static int f(int x){
  # line 3 \"../../../../Macaulay2/d/foo.d\"
  int y;
  # line 4 \"../../../../Macaulay2/d/foo.d\"
  y = x + 1;
  # line 4 \"../../../../Macaulay2/d/bar.d\"
  bar();
  # line 6 \"../../../../Macaulay2/d/foo.d\"
  return y;
}
# line 9 \"../../../../Macaulay2/d/foo.d\"
int g;
"
  "C as scc1 writes it.")

(ert-deftest M2-d-test-goto-c-line ()
  (with-temp-buffer
    (insert M2-d-test-c-output)
    (should (M2-d--goto-c-line 4 "foo.d"))
    (should (looking-at "y = x"))
    ;; Line 5 has no code, so use line 4's.
    (should (M2-d--goto-c-line 5 "foo.d"))
    (should (looking-at "y = x"))
    (should (M2-d--goto-c-line 3 "foo.d"))
    (should (looking-at "static int f"))
    (should (M2-d--goto-c-line 100 "foo.d"))
    (should (looking-at "#include <math.h>"))
    (should-not (M2-d--goto-c-line 2 "foo.d"))
    ;; Line 5 is inside a form that ends on line 7, so prefer line 6.
    (should (M2-d--goto-c-line 5 "foo.d" 7))
    (should (looking-at "return y"))
    ;; Line 2 starts a form whose code begins on line 3.
    (should (M2-d--goto-c-line 2 "foo.d" 7))
    (should (looking-at "static int f"))
    ;; Without code later in the form, fall back to earlier lines.
    (should (M2-d--goto-c-line 7 "foo.d" 8))
    (should (looking-at "return y"))))

(ert-deftest M2-d-test-c-chunks-and-filter ()
  (with-temp-buffer
    (insert M2-d-test-c-output)
    (should (equal (mapcar (lambda (chunk) (nth 2 chunk)) (M2-d--c-chunks "foo.d"))
                   '(nil 40 3 3 4 nil 6 9)))
    (should (M2-d--c-range-has-code-p "foo.d" 4 4))
    (should (M2-d--c-range-has-code-p "foo.d" 5 7))
    (should-not (M2-d--c-range-has-code-p "foo.d" 5 5))
    (should-not (M2-d--c-range-has-code-p "foo.d" 7 8))
    (setq M2-d--source-name "foo.d"
          M2-d--c-range '(4 . 6)
          M2-d--c-filtered t)
    (M2-d--c-apply-filter)
    (let ((shown (with-output-to-string
                   (let ((pos (point-min)))
                     (while (< pos (point-max))
                       (let ((ov (car (overlays-at pos))))
                         (if ov
                             (progn (princ (overlay-get ov 'display))
                                    (setq pos (overlay-end ov)))
                           (princ (buffer-substring-no-properties pos (1+ pos)))
                           (setq pos (1+ pos)))))))))
      (should (string-match-p "y = x \\+ 1" shown))
      (should (string-match-p "return y" shown))
      (should-not (string-match-p "bar()" shown))
      (should-not (string-match-p "int g" shown))
      (should-not (string-match-p "math.h" shown)))))

(ert-deftest M2-d-test-find-source ()
  (let ((source (generate-new-buffer "foo.d")))
    (unwind-protect
        (with-temp-buffer
          (with-current-buffer source
            (insert "a\nb\nc\nd\ne\nf\n"))
          (insert M2-d-test-c-output)
          (setq M2-d--source-buffer source
                M2-d--source-name "foo.d")
          (goto-char (point-min))
          (search-forward "return y")
          (save-window-excursion
            (M2-d-find-source)
            (should (eq (current-buffer) source))
            (should (= (line-number-at-pos) 6))))
      (kill-buffer source))))

(defconst M2-d-test-c-translation
  (replace-regexp-in-string "\"[^\"\n]*/" "\"" M2-d-test-c-output)
  "C as scc1 writes it for the translate commands, run on the bare file name.")

(ert-deftest M2-d-test-c-position ()
  (let (position)
    (with-temp-buffer
      (insert M2-d-test-c-translation)
      (goto-char (point-min))
      (search-forward "int y")
      (setq position (M2-d--c-position))
      (should (equal position '((3 . "foo.d") 1 1 7)))
      (goto-char (point-min))
      (should (equal (M2-d--c-position) '(nil 0 0 0)))
      (search-forward "# line 4 \"bar")
      (should (equal (M2-d--c-position) '((4 . "bar.d") 0 0 15))))
    (with-temp-buffer
      (insert M2-d-test-c-output)
      (should (M2-d--goto-c-position position))
      (should (looking-at ";"))
      (should (looking-back "int y" (line-beginning-position)))
      (should (M2-d--goto-c-position '(nil 0 2 1)))
      (should (looking-at "include <math.h>"))
      ;; With fewer of the directive, go to the C for its line.
      (should (M2-d--goto-c-position '((3 . "foo.d") 2 1 0)))
      (should (looking-at "static int f"))
      (should-not (M2-d--goto-c-position '((2 . "foo.d") 0 1 0))))))

(ert-deftest M2-d-test-visit-build-c-file ()
  (M2-d-test-with-tree root
    (let* ((build (expand-file-name "BUILD/build/" root))
           (file (expand-file-name "Macaulay2/d/foo.d" root))
           (c-file (expand-file-name "Macaulay2/d/foo-tmp.c" build))
           (source nil)
           (visited nil))
      (M2-d-test-make-tree root build "config.status"
                           (cons "Macaulay2/d/foo-tmp.c" M2-d-test-c-output))
      (write-region "" nil file nil 'nomessage)
      (unwind-protect
          (progn
            (setq source (find-file-noselect file))
            (with-temp-buffer
              (insert M2-d-test-c-translation)
              (setq M2-d--source-buffer source
                    M2-d--source-name "foo.d")
              (goto-char (point-min))
              (search-forward "return")
              (save-window-excursion
                (M2-d-visit-build-c-file)
                (setq visited (current-buffer))
                (should (equal buffer-file-name c-file))
                (should M2-d-c-mode)
                (should (looking-at " y;")))))
        (when (buffer-live-p visited)
          (kill-buffer visited))
        (when (buffer-live-p source)
          (kill-buffer source))))))

;;;; scc1 messages

(defconst M2-d-test-scc1-output
  "foo.d:4:15: error: unsuitable arguments
foo.d:5:0: error: warning: something odd
../sig/bar.dd:1:4: error: undefined package (no *.sig file found)
")

(ert-deftest M2-d-test-parse-scc1-output ()
  (should (equal (M2-d--parse-scc1-output M2-d-test-scc1-output)
                 '(("foo.d" 4 15 error "unsuitable arguments")
                   ("foo.d" 5 0 warning "something odd")
                   ("../sig/bar.dd" 1 4 error
                    "undefined package (no *.sig file found)")))))

(ert-deftest M2-d-test-diagnostic-region ()
  (M2-d-test-with-buffer "use a;\n\ty := x + \"a\";\n"
    ;; scc1 counts tabs as 8 columns and columns from 0.
    (let ((region (M2-d--diagnostic-region 2 15)))
      (should (equal (buffer-substring (car region) (cdr region)) "+")))
    (let ((region (M2-d--diagnostic-region 2 13)))
      (should (equal (buffer-substring (car region) (cdr region)) "x")))))

(ert-deftest M2-d-test-compilation-regexp ()
  (should (assq 'M2-d-scc1 compilation-error-regexp-alist-alist))
  (should (memq 'M2-d-scc1 compilation-error-regexp-alist))
  (with-temp-buffer
    (insert M2-d-test-scc1-output)
    (compilation-mode)
    (setq-local compilation-error-regexp-alist '(M2-d-scc1))
    (compilation--ensure-parse (point-max))
    (goto-char (point-min))
    (let* ((message (get-text-property (point) 'compilation-message))
           (loc (compilation--message->loc message)))
      ;; Column 15 counted from 0 is column 16 counted from 1.
      (should (= (compilation--loc->col loc) 16))
      (should (= (compilation--loc->line loc) 4))
      (should (= (compilation--message->type message) 2)))
    (forward-line 1)
    (should (= (compilation--message->type
                (get-text-property (point) 'compilation-message))
               1))))

(ert-deftest M2-d-test-compilation-regexp-before-gnu ()
  ;; In an ordinary compilation buffer, as for `compile-command', scc1's
  ;; messages get scc1's columns rather than those of the gnu rule.
  (with-temp-buffer
    (insert "../../../../Macaulay2/d/foo.d:4:15: error: unsuitable arguments\n")
    (compilation-mode)
    (compilation--ensure-parse (point-max))
    (goto-char (point-min))
    (let ((loc (compilation--message->loc
                (get-text-property (point) 'compilation-message))))
      (should (= (compilation--loc->col loc) 16)))))

;;;; translate commands

(defun M2-d-test-translate-range (command &optional setup)
  "Return (RANGE . LINE) that COMMAND passes to `M2-d--compile'.
SETUP, if non-nil, is called first to place point and mark."
  (M2-d-test-with-buffer (concat "-- comment\n"          ; 1
                                 "\n"                    ; 2
                                 "f(x:int):int := (\n"   ; 3
                                 "    y := x + 1;\n"     ; 4
                                 "    y);\n"             ; 5
                                 "\n"                    ; 6
                                 "g := 2;\n")            ; 7
    (let (result)
      (cl-letf (((symbol-function 'M2-d--compile)
                 (lambda (range line) (setq result (cons range line)))))
        (search-forward "y := ")
        (when setup (funcall setup))
        (call-interactively command))
      result)))

(ert-deftest M2-d-test-translate-commands ()
  (require 'cl-lib)
  (should (equal (M2-d-test-translate-range #'M2-d-translate-line-to-c)
                 '((4 . 4) . 4)))
  (should (equal (M2-d-test-translate-range #'M2-d-translate-to-c)
                 '((4 . 4) . 4)))
  (should (equal (M2-d-test-translate-range #'M2-d-translate-paragraph-to-c)
                 '((2 . 5) . 4)))
  (should (equal (M2-d-test-translate-range #'M2-d-translate-form-to-c)
                 '((3 . 5) . 4)))
  (should (equal (M2-d-test-translate-range #'M2-d-translate-buffer-to-c)
                 '(nil . 4)))
  (should (equal (M2-d-test-translate-range #'M2-d-translate-to-here-to-c)
                 '((1 . 4) . 4)))
  (should (equal (M2-d-test-translate-range #'M2-d-translate-from-here-to-c)
                 '((4 . 7) . 4)))
  ;; An active region, ending at the start of a line, leaves that line out.
  (let ((region (lambda ()
                  (transient-mark-mode 1)
                  (goto-char (point-min))
                  (forward-line 2)
                  (push-mark (point) t t)
                  (forward-line 3))))
    (should (equal (M2-d-test-translate-range #'M2-d-translate-to-c region)
                   '((3 . 5) . 6)))
    (should (equal (M2-d-test-translate-range #'M2-d-translate-region-to-c
                                              region)
                   '((3 . 5) . 6)))))

(defvar M2-blink-region-flag)
(defvar M2-blink-delay)

(ert-deftest M2-d-test-blink ()
  (require 'cl-lib)
  (let ((timers nil))
    (cl-letf (((symbol-function 'M2-d--compile) #'ignore)
              ((symbol-function 'run-with-timer)
               (lambda (delay _repeat fn) (push (cons delay fn) timers))))
      (M2-d-test-with-buffer "a := 1;\nb := 2;\n"
        ;; M2.el's options are used if set...
        (let ((M2-blink-region-flag t) (M2-blink-delay 0.5))
          (forward-line 1)
          (M2-d-translate-line-to-c)
          (should (equal (buffer-substring (overlay-start M2-d--blink-overlay)
                                           (overlay-end M2-d--blink-overlay))
                         "b := 2;"))
          (should (= (caar timers) 0.5))
          ;; ...and a stale timer leaves a later blink alone.
          (M2-d-translate-buffer-to-c)
          (funcall (cdr (nth 1 timers)))
          (should (overlay-buffer M2-d--blink-overlay))
          (funcall (cdr (nth 0 timers)))
          (should-not (overlay-buffer M2-d--blink-overlay)))
        (let ((M2-blink-region-flag nil))
          (setq timers nil)
          (M2-d-translate-line-to-c)
          (should-not timers))))))

;;;; auto-mode-alist

(ert-deftest M2-d-test-auto-mode ()
  (let ((mode (lambda (file) (assoc-default file auto-mode-alist #'string-match))))
    (should (eq (funcall mode "/src/M2/Macaulay2/d/actors.d") 'M2-d-mode))
    (should (eq (funcall mode "/src/M2/Macaulay2/c/test.d") 'M2-d-mode))
    (should (eq (funcall mode "/anywhere/interp.dd") 'M2-d-mode))
    (should-not (eq (funcall mode "/tmp/x.d") 'M2-d-mode))))

(provide 'M2-d-mode-tests)

;;; M2-d-mode-tests.el ends here
