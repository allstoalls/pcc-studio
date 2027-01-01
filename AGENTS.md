# PCC Studio

Develop Studio itself in PCC. The standalone Mac entry is
`studio/pcc_studio_native.py`. Its desktop modules live in `desktop/`.
Use the same PCC engine for user code, the persistent console and their
tests. Put shared native controls and platform access in pcc-gui and fix
missing compiler and runtime semantics in pcc.

The hosted Apple implementation and its tests are migration references.
Keep them until the PCC application has equivalent, verified workflows.
Do not add application features to the Swift host. Reuse existing PCC
modules and port the behavior checks as each capability moves.

Follow the system appearance. Verify foreground, background, caret,
selection and grouped button labels in the native window. Close temporary
test windows when finished and leave only the requested application running.
