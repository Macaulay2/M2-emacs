# Editing the Macaulay2 interpreter's D sources

This is for Macaulay2 developers. `M2-d-mode.el` comes with the rest of the
Macaulay2 Emacs package (see [README.md](README.md)), and needs no setup of its
own beyond that.

The Macaulay2 interpreter is written in D, a language that the `scc1`
translator turns into C. `M2-d-mode` is for editing these sources. It is
selected for `.dd` files, and for `.d` files under `Macaulay2/d` and
`Macaulay2/c`, so other `.d` files, such as D programs and make dependency
files, are not affected.

Besides highlighting, indentation, `imenu` and defun motion (`C-M-a`, `C-M-e`),
it works with a build tree of Macaulay2:

| Key                         | Command                                                       |
|-----------------------------|---------------------------------------------------------------|
| `C-c C-o`                   | Show the C that the build generated for the current line      |
| `C-RET` or `f11`            | Translate the buffer with `scc1`; show the C for line/region  |
| `C-c C-j`                   | ... show the C for the current line                           |
| `C-c C-r`                   | ... show the C for the region                                 |
| `C-c C-p`                   | ... show the C for the current paragraph                      |
| `C-c C-f`                   | ... show the C for the current top-level form                 |
| `C-c C-b`                   | ... show all of the C                                         |
| `C-c C-<up>`                | ... show the C for the lines before point                     |
| `C-c C-<down>`              | ... show the C for the lines after point                      |
| `C-c TAB`                   | Complete the keyword at point                                 |

The translate keys are the keys that send code to Macaulay2 in `M2-mode`, which
come from ESS; `C-c C-f` is ESS's key for evaluating a function. As in
`M2-mode`, the text is highlighted for a moment, following
`M2-blink-region-flag` and `M2-blink-delay`. The buffer is always translated as
a whole, saved or not, and the C buffer starts at the C for point. In the C
buffer, `C-c C-o` goes back to the D source, `C-RET` or `C-j` visits the same
place in the C file that the build generated (in another window with `C-u`),
`a` shows or hides the rest of the C, and `g` runs `scc1` again. If `scc1`
reports errors, they are shown in a compilation buffer instead. `M-x flymake-mode` (Emacs 26 or later) shows
`scc1`'s errors as you type.

The build tree is found automatically: `M2-d-build-directory` if it is set,
otherwise `$M2BUILDDIR`, then `BUILD/build` in the source tree, then the most
recently built tree under `BUILD`. `M-x M2-d-show-build-directory` reports which
one is used. To choose one per checkout, put this in the source tree's
`.dir-locals.el`:

```elisp
((M2-d-mode . ((M2-d-build-directory . "BUILD/cmake"))))
```

`M2-d-mode` also sets `compile-command` to build the current file, unless the
file sets its own. Indentation is by `M2-d-indent-offset` columns per level of
parentheses. By default each file's offset is guessed from its contents, since
the older sources use 5 columns and the newer ones 4.
