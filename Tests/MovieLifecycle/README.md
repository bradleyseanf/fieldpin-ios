# Movie lifecycle checks

Run on macOS with Xcode selected.

~~~sh
bash Tests/MovieLifecycle/run.sh
~~~

The script compiles the current CameraModel, FinderLink and local FieldpinKit in a temporary directory. It removes the camera and Photos imports from a temporary copy of CameraModel. Test doubles supply capture events, permissions, app state, in-memory preferences and watch replies. No device, simulator, network or sign-in is needed.

The suite checks who started the movie, when the watch disconnected and which camera session owns each callback. It also covers reconnects, repeated requests, errors and inactive sessions. Camera hardware, Bluetooth delivery and saving actual files to Photos require device testing.
