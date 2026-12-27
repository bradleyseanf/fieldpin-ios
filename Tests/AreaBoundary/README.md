# AreaBoundary checks

Run the harness on a macOS runner with a full Xcode installation and an iOS 17 or newer SDK. Keep these files outside the app target. The script accepts a path to the shipping Swift source from any working directory.

```sh
bash Tests/AreaBoundary/run.sh
```

By default it uses the app’s AreaBoundary.swift file. Set `DEVELOPER_DIR` to select another Xcode. Set `BOUNDARY_STRICT=1` to enable strict concurrency and warnings as errors.

The script first typechecks the unmodified wrapper against the iOS 17 deployment target. It then compiles a temporary macOS copy using fake Core Location and UIKit types. The only substitutions remove those two imports and redirect Application Support into a private temporary directory beside the script. The script refuses to run if the expected file path cannot be substituted. The test directory must be writable and support the backup exclusion attribute.

Each scenario gets a fresh process. The fake monitor controls event ordering and registration races. An event fence waits for the consumer to finish handling queued events. The tests cover opt-in, authorization, unlock, replay, delayed registration, reconfiguration, stale callbacks, repeated exits, listener and file failures, and cleanup across launches. The marker is a real empty file inside the test fixture.

Use these as a fast supplemental macOS CI check. They do not exercise Apple’s location daemon, actual encryption while the phone is locked, permission dialogs, or background wake timing. Run separate device tests before relying on those behaviors. Keep the fake API and the two import substitutions in sync with changes to the wrapper.
