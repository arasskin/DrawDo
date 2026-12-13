# iCare source backup

This branch snapshots the current iCare working tree and its native dependencies.
The app source is in `icare/`. The exact local Turtle Software source (Datafriend,
Littlebear, shared containers, and third-party code) is in
`backups/icare-native/turtle_software/`. These are actual files, not submodule links.
`backups/icare-native/manifest.json` records source revisions and SHA-256 hashes;
the snapshot also includes the uncommitted changes present at backup time.

## Restore and build

From the root of a fresh checkout of this branch:

```sh
export TURTLE_SOFTWARE_DIR="$(pwd)/backups/icare-native/turtle_software"
cd icare
flutter pub get
clojure -M:cljd compile
cd ios
pod install
cd ..
flutter build ios --release
```

Use your own Apple development signing identity and provisioning configuration.
For Android, use `flutter build apk --release` after the Flutter/ClojureDart steps.
The same `TURTLE_SOFTWARE_DIR` also selects the native sources for the notification
service; see `icare/push_notification_service/README.md` for service configuration.

Firebase client configuration is included. Server credentials, signing keys,
provisioning profiles, local task databases, dependency caches, and built apps
are not part of this source backup. Supply private credentials separately for
notification delivery and deployment.

The latest iOS release build and targeted checks passed in the source workspace
before this backup. The DrawDo files outside these backup paths remain at the
parent revision; other work in the local DrawDo workspace is not included.
