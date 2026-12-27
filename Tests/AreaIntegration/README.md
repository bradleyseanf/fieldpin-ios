# Automatic map sync checks

Run on macOS with a recent Swift toolchain. Keep this directory outside the app’s targets. The first command runs the model suite. The second runs the controller handoff suite using the fake Core Location monitor supplied with the boundary tests.

```sh
bash run.sh path/to/fieldpin-ios
BOUNDARY_FAKES=../AreaBoundary/Fakes.swift bash run.sh path/to/fieldpin-ios
```

The script builds a temporary macOS executable beside the test files. Each case runs in a new process with its own synthetic map and temporary storage.

- The first 60 cases use the app’s AreaModel, AreaRefresh, MapVisit, MapStart, map encoder, digest, transfer protocol, and Combine observer. A fake boundary emits the requested events.
- The additional 10 cases combine AreaModel and AreaBoundary. A fake CLMonitor controls persisted records, delivery order, subscription failures and cold launches.
- Both runs isolate the location manager, system permission state, app lifecycle, Keychain, map provider and watch link. The harness excludes the networking part of AreaGrid, imports the app’s local Swift types into a single test module and redirects file operations into the fixture.
- The tests use actual JSON and atomic writes in temporary files. They simulate protection classes, locked reads, storage failures, delayed requests and background task expiration.

These are supplemental CI checks for state transitions. They cannot validate OS permissions, physical movement, file encryption, Bluetooth, background execution time, or relaunch behavior on an iPhone. Run the app’s native build and device checks separately.
