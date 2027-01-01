# PCC Studio

The standalone Mac application runs its workspace and native controls in PCC.
Its entry, standard library, console and execution engine are compiled by PCC.
The signed application carries the desktop modules as Python sources. PCC
loads them at startup and calls AppKit through the Objective-C runtime.
There is no separate UI framework or embedded CPython in this build.

## Standalone Mac app

Use adjacent [PCC](https://github.com/allstoalls/pcc) and
[pcc-gui](https://github.com/allstoalls/pcc-gui) checkouts on Apple silicon.
Set `PCC_GUI_ROOT` for a different GUI checkout. A compatible PCC runtime
archive must be available to the compiler. To build and verify locally, run

```sh
uv run python tools/package_pcc_studio.py --out "build/native/PCC Studio.app"
"build/native/PCC Studio.app/Contents/MacOS/PCCStudio" --check-window
```

Use a fresh output directory. To package an existing compiled entry,
add `--engine /path/to/compiled-pcc_studio_native`. Add
`--package-site /absolute/path/to/site-packages` to include a trusted PCC
package tree. Run `--check-window` with the default example only, since it
executes that example. It exercises real native controls, per-tab selection,
undo, Run, Console, Stop, and a NumPy operation if installed.

Use Command-O for a file and Command-Shift-O for a project. A project
expands one directory at a time. Command-B resolves a Python definition,
including simple imports and aliases. Command-Return runs the editor buffer
in its own PCC process. A second persistent process owns the console.
Command-Shift-I invokes the native `pcc1` compiler on the current source as
a Python library. Set `PCC1` to its absolute path if necessary. The Preview
pane accepts a working directory's `figure.png`. The app runs trusted code
with the user's permissions.

The earlier hosted Mac and iOS app remains a reference while the standalone
workspace gains parity. The hosted debugger, split panes, project-wide
rename UI, session restoration and mobile host are still separate.

## Hosted application reference

The hosted build below uses SwiftUI, AppKit, UIKit and Charts. It shares
the PCC script runner, persistent console and Python evaluator with the
standalone application. Keep the hosted implementation and its tests until
the native replacement has passed the same workflows.

## Browse a project

The **+** menu offers New Script, Open File, Open Folder and Import Copy.
On Mac, Command-O opens the original UTF-8 file in an editor tab and
Command-Shift-O opens a project folder. An edit to an original saves back
to its location. Import Copy makes a separate workspace document. Opening
a document never runs it. Start directly in a project with
`open -a "PCC Studio" --args --project /path/to/project`.

The navigator lists only the opened folder. Expanding a subfolder reads
one more level on demand. The filter searches loaded Python filenames.
Definition navigation resolves target paths before expansion. Hidden
folders, linked paths, build trees, environments and vendored projects
are skipped. A definition lookup reads the current buffer and the specific
source modules it needs, with a bounded in-memory cache. Open buffers
take precedence over disk contents. Filter by a filename or relative path.

Use Command-click or Command-B on a Python reference, then Command-[ to
return and Command-] to go forward. The resolver handles common local
declarations, import aliases, packages, relative imports and class methods.
Ambiguous declarations offer a choice. Dynamic attributes, wildcard imports,
generated declarations and full type inference are outside its scope.
The separate project-wide search and rename tool uses lexical matching.

In the active code editor on Mac, choose **IR** or press Command-Option-I.
The read-only view compiles a snapshot with `pcc1 --python-library --emit-llvm`
and shows the compiler path. Choose Source to return. The module references
its dependencies without linking or executing a program. This view previews
up to 4 MiB and stops after 60 seconds. It shows compiler output for the
current file, independent of console evaluation. Set `PCC1` to an absolute
path to inspect output from a particular compiler.

## Run a program

- Command-T creates a tab, Command-Shift-[ and Command-Shift-] switch
  documents and Command-Shift-W closes the current tab. Drag a title to
  reorder, move it to a split, or use the tab menu. On Mac, dropping on
  the window icon or releasing outside opens a detached editor. Close the
  detached window to dock it. Move the console to the bottom or right.
  Selection, scroll and undo belong to each open document. Pane layout
  survives relaunch. A conflicting disk edit leaves the draft in memory.
- A link such as `pccstudio://open?name=example.py` selects an existing
  workspace script. No link executes a script. Set `PCC_STUDIO_WORKSPACE`
  before launch to use a separate workspace when testing.

- Run with Command-Return. A script starts with fresh globals. Reset the
  console to drop the names shared across console submissions.
- Print a header and two comma-separated columns, one unique label and one
  number per row, to preview a chart. Other output appears as text.
- Choose Code to edit. Find uses Command-F. Command-Shift-T opens project
  symbols. Select an identifier first to show its definitions and other
  occurrences. Suggestions include project declarations. In a folder,
  use explicit symbol search instead of rescanning every file at each edit.
  Syntax checks
  compile without executing a script. They do not check inferred types.
- Review individual occurrences before renaming. The index uses spelling,
  skips strings and comments, and can match unrelated scopes. It scans
  at most 4 MiB of project text with a 40,000-token cap per file.
  A file changed after preview blocks the update.
- Open Environment to inspect loaded modules, set the run time limit or
  install a trusted, single-file Python module. Scripts saved in the same
  workspace can import each other by module name. Changing the library
  setting resets the console. This build has no package resolver.
- Select a line number for a breakpoint. Start debugging with Command-Shift-D.
  With no breakpoints the first executable line pauses. Continue, step or
  stop using the toolbar. Add a watch by variable name. The debugger
  displays a bounded preview of values and main-script stack frames.

Run only trusted programs. On Mac, Run starts a private copy of the PCC
executable. The Mac console uses a separate persistent process. Variables
and imported objects survive between submissions. Reset, a change of
search paths, a stop or a worker failure starts a fresh namespace on the
next submission. No previous commands are replayed. Stop and the time limit
can terminate a blocked Mac script or console command. Debugging and iOS
execution share the app process and stop cooperatively on Python trace
events. They cannot interrupt a blocking native call.
The time limit excludes debugger pauses. All modes share the user's file
permissions. A separate worker provides no security sandbox.

## Packages and figures on Mac

For a trusted local package directory, set `PCC_STUDIO_PACKAGE_SITE` to its
absolute path before launching Studio. Enable **Use installed modules** in
Environment. The project directory comes first, followed by the workspace
libraries, the selected site and any packaged modules. The setting applies
to user scripts and the console. Compiled dependencies need PCC-compatible
extensions.

To make a local Mac build usable without a shell environment, pass
`--package-site /absolute/path/to/site-packages` to `tools/package_studio.py`.
The packager copies the staged directory to the app resources, then signs
the app. It rejects links and files with foreign extension names. Prepare a
trusted directory outside the bundle. Include the package sources, generated
configuration, data, licenses and PCC-built extensions for the target.
The packager does not resolve dependencies or convert foreign binaries.

Run gives each script a temporary directory and sets `MPLBACKEND=Agg`
and a private `MPLCONFIGDIR`. A successful script can write `figure.png`
there to show the image in Preview. Console output remains available.
The worker accepts a regular PNG up to 16 MiB, 8192 pixels per dimension
and 24 million pixels in total. It discards the previous figure on a new
run. Debug and interactive submissions do not collect image files.

The Mac NumPy check uses the 2.4.4 sources, generated configuration and
the PCC extensions for core, linear algebra, FFT and random. Build all of
them with the matching PCC headers. In particular, the date API must be
initialized before `np.arange` can inspect its arguments. In the console
enter `import numpy as np` and then `np.arange(5) ** 2`. The result should
be `array([ 0,  1,  4,  9, 16])`. The plain build does not install NumPy.
Native Matplotlib support is tracked
in [PCC issue 406](https://github.com/allstoalls/pcc/issues/406).

## Local build

Use an Apple silicon Mac with Xcode selected. Keep these checkouts together.
The compiler and runtime archive must have matching code generation inputs.
The initial host targets macOS 14 and iOS 17 or newer.

```text
pcc/
pcc-gui/
pcc-studio/
```

Use a compiler with [iOS POSIX providers](https://github.com/allstoalls/pcc/commit/b1e2f3f7311cbc7008ed10db768d8a58b19a12e8)
and [the shared document host](https://github.com/allstoalls/pcc-gui/commit/a243d1f431387878c6373e8ace92450b2df2c586).
Use the archive printed by PCC's `scripts/build_runtime_archive.py` for
`arm64-apple-darwin`, `arm64-apple-ios17.0-simulator` or `arm64-apple-ios17.0`.
In a shared workspace the build coordinator supplies this archive.

```sh
uv sync
export PCC_RUNTIME_ARCHIVE="$MAC_ARCHIVE"
uv run python tools/package_studio.py --target mac --out 'build/mac/PCC Studio.app'
export PCC_RUNTIME_ARCHIVE="$SIMULATOR_ARCHIVE"
uv run python tools/package_studio.py --target simulator --out 'build/ios/PCC Studio.app'
xcrun simctl install "$UDID" 'build/ios/PCC Studio.app'
xcrun simctl launch "$UDID" org.allstoalls.pcc.studio
```

Select a booted device identifier for `UDID`. Use a new output directory
per build. Set `PCC_GUI_ROOT` to use a separate pcc-gui checkout. With
`--program path/to/main.py` the app runs that trusted bundled script at launch.
Use `--xcframework --out build/PCCStudio.xcframework` for the Swift host only.
It still needs a compatible engine. Device installation requires an identity,
matching profile and entitlements. An ad hoc build alone cannot be installed
on a physical iPhone.

## Checks

Run `uv run pytest -x tests` for host references. The native engine can run
source passed to its `--run` argument. The separate [engine check](tests/EngineCheck.swift)
exercises the compiled worker across real request and result buffers,
including interruption, recovery and stepping. It replaces the UI host in
a test bundle only. For the Mac process check, compile
`apple/StudioBridge.swift`, `apple/ScriptProcess.swift` and
`tests/WorkerCheck.swift` together with `xcrun swiftc -parse-as-library`.
Pass the actual Studio executable as the first argument. The check verifies
the engine identity and standard modules, imports a newly written module,
reads a PNG, rejects invalid output, stops a blocked script, times out a loop
and verifies a subsequent run. It checks extension discovery without loading
a binary. To locate a failing import, run the checks below in order.
`ENGINE` is the Mac app executable. The site paths must be absolute.

```sh
./WorkerCheck "$ENGINE" --super
./WorkerCheck "$ENGINE" --numpy "$NUMPY_SITE"
./WorkerCheck "$ENGINE" "$NUMPY_SITE" "$PLOT_SITE"
```

Each command includes the preceding checks. The first adds a singleton
using zero-argument `super().__new__`. The second imports NumPy 2.4.4 and
checks numeric and date ranges, integer powers, FFT, seeded random integers,
a linear solve and array addition. It also uses the persistent console.
The last plots an array using Matplotlib and checks
that the worker accepted the image from `savefig("figure.png")`. If both
packages are installed together, pass just that site for the last check.
