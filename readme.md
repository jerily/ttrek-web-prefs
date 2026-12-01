# ttrek-web-prefs

A private Tcl package for per-browser preferences. Declare choices and defaults, read them from safe handlers, and let visitors save a choice with a same-origin form. Each preference uses its own host-only cookie. [Mounting and command manual](docs/ttrek-web-prefs.md)

With the dependencies from `ttrek.json` available to the Tcl interpreter, run `tclsh tests/all.tcl` or configure CMake and run CTest.
