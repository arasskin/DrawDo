# iCare Native · December 17, 2026

This branch captures the native planner, shared DrawDo UI, native text editing and accessibility, the physics and icon assets used by Friends, and the iPhone 13 benchmark tables in `output/icare-*.csv`. See [iCare Native](DrawDo/README.md) and [DrawDo UI](ui/README.md).

The matching Datafriend, Littlebear, containers and required vendor sources are in `backups/icare-native/turtle_software/`. They include working changes since Turtle Software revision `340c204`. Use this snapshot for the native app. The older root copies of Datafriend and Littlebear belong to the base revision. The Flutter reference contributes the schema and licensed Dekko font here. Its separate source backup is on `backup/icare-2026-12-12`.

## Reproduce the build

In a fresh checkout, link the bundled dependencies into the expected sibling location if it is unused.

```sh
ln -s "$PWD/backups/icare-native/turtle_software" ../turtle_software
cmake -S DrawDo -B DrawDo/build/host-ui -G Ninja -DCMAKE_BUILD_TYPE=Debug
cmake --build DrawDo/build/host-ui
ctest --test-dir DrawDo/build/host-ui --output-on-failure
```

For host builds with an existing sibling checkout, pass `-DTURTLE_SOFTWARE_ROOT="$PWD/backups/icare-native/turtle_software"` when configuring CMake to use the recorded version.

The default device build uses a separate test identity. `--upgrade-icare` replaces Flutter iCare on a phone with an existing schema 9 database and matching Keychain identity. Back up the app data first. No phone databases, identities, provisioning profiles or signed builds are included.
