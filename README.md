# PCC Studio

A native workspace for running local Python programs. Open a built-in
example to see its result. Switch between the chart, table and source.
The editor saves a new copy when you change an example. Personal files
run only when requested.

Studio uses [PCC](https://github.com/allstoalls/pcc) for execution and
[pcc-gui](https://github.com/allstoalls/pcc-gui) for the application lifecycle,
surface state and native display updates. The host uses SwiftUI, AppKit,
UIKit and Charts. The compiled engine includes PCC's own dynamic Python
evaluator. It does not load CPython or use a server.

## Run a program

- Run with Command-Return. A script starts with fresh globals. Reset the
  console to drop the names shared across console submissions.
- Print a header and two comma-separated columns, one unique label and one
  number per row, to preview a chart. Other output appears as text.
- Choose Code to edit. Find uses Command-F. The outline lists functions
  and classes. Suggestions use keywords, builtins and declarations in the
  file. They do not infer types across packages.
- Select a line number for a breakpoint. Start debugging with Command-Shift-D.
  With no breakpoints the first executable line pauses. Continue, step or
  stop using the toolbar. Variables display simple values and the types of
  other objects.

Run only trusted programs. The local worker shares the app's process,
files and permissions. Fresh globals do not isolate imported modules.
Cancellation uses Python trace events and cannot preempt a blocking native
call. Only linked library modules are available. There is no automatic
package download.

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
and [the shared application host](https://github.com/allstoalls/pcc-gui/commit/0ac018e3162ce1b7158c5ede88cdabab0aad7c92).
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
a test bundle only.
