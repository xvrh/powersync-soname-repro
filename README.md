# powersync-soname-repro

Minimal Flutter app showing that `package:powersync` (Dart) and
[powersync-kotlin] cannot coexist in one Android process. The app opens a
Dart `PowerSyncDatabase`, then constructs a Kotlin `PowerSyncDatabase`, then
uses the Dart one again. The process dies with a native SIGSEGV.

There is no backend involved. Both databases are local-only and never
connect.

[powersync-kotlin]: https://github.com/powersync-ja/powersync-kotlin

## Run it

```
flutter run
```

on any Android device or emulator. The sequence runs automatically on
launch and the process crashes a few seconds in.

## What happens

```
REPRO: 1. Opening Dart PowerSyncDatabase…
REPRO:    Dart PowerSync OK — core 0.4.13/670c312e
REPRO:    insert: OK
REPRO: 2. Constructing Kotlin PowerSyncDatabase in the same process…
REPRO:    Kotlin PowerSync OK — core 0.4.13/670c312e
REPRO: 3. Using the Dart PowerSyncDatabase again…
REPRO:    select powersync_rs_version(): OK
Fatal signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0xffff00000000002a in tid 10117 (DartWorker)
```

The crash fires on the first INSERT into a PowerSync-managed table after
the Kotlin database exists. On some runs that INSERT instead fails with
`SqliteException(1): SQL logic error`, and the SIGSEGV comes later, from
`disconnectAndClear()` (step 4 of the app).

Backtrace (Pixel 8 Pro, Android 16, arm64):

```
#00 pc 000000000007ebd4  base.apk!libsqliteJni.so (offset 0x3a58000)
#01 pc 000000000007e8a4  base.apk!libsqliteJni.so (offset 0x3a58000)
#02 pc 00000000000588c0  base.apk!libsqliteJni.so (offset 0x3a58000)
#03 pc 000000000003b87c  base.apk!libpowersync.so (offset 0x3838000)
#04 pc 0000000000098ac8  base.apk (offset 0x38a4000)
#05 pc 000000000004c30c  base.apk (offset 0x38a4000) (sqlite3_step+440)
#06 pc 0000000000008194  [anon:dart-code]
```

Reading it bottom-up: Dart FFI calls `sqlite3_step` in Dart's own
`libsqlite3.so` (the module at APK offset 0x38a4000). That statement enters
the PowerSync core extension. The extension then calls back into SQLite —
but the frames land in `libsqliteJni.so`, the SQLite copy bundled by
androidx-sqlite for the Kotlin SDK. One statement crosses two independent
SQLite instances, and the process dies.

One more detail: the extension frame is labeled `libpowersync.so`, but APK
offset 0x3838000 is the file `lib/arm64-v8a/libpowersync_core.so` (the copy
shipped by `powersync_flutter_libs`). The label comes from the library's
`DT_SONAME`. Both PowerSync core copies in the APK declare the same SONAME:

```
lib/arm64-v8a/libpowersync_core.so  ->  DT_SONAME: libpowersync.so   (Dart copy)
lib/arm64-v8a/libpowersync.so       ->  DT_SONAME: libpowersync.so   (Kotlin copy)
```

Android's linker dedupes `dlopen` by SONAME, so the Kotlin SDK's
`dlopen("libpowersync.so")` returns the already-loaded Dart copy instead of
loading its own file. The second `sqlite3_powersync_init` on that single
image rebinds the extension's `sqlite3_api` pointer to androidx-sqlite's
routine table, and every later Dart-side call through the extension runs on
the wrong SQLite instance.

Both copies here are the exact same core version (0.4.13/670c312e), so
version alignment does not avoid the crash.

## Environment

| | |
|---|---|
| Flutter | 3.44.2 stable |
| powersync (Dart) | 2.3.1 (powersync_flutter_libs 0.5.0) |
| powersync-kotlin | com.powersync:core 1.13.0 |
| PowerSync core (both sides) | 0.4.13/670c312e |
| Device | Pixel 8 Pro, Android 16, arm64 (also seen on other devices) |

## Where the pieces are

- [lib/main.dart](lib/main.dart) — the Dart side and the repro sequence.
- [android/app/src/main/kotlin/com/example/powersync_soname_repro/MainActivity.kt](android/app/src/main/kotlin/com/example/powersync_soname_repro/MainActivity.kt)
  — constructs the Kotlin `PowerSyncDatabase` when asked over a
  MethodChannel.
- [android/app/build.gradle.kts](android/app/build.gradle.kts) — adds
  `com.powersync:core:1.13.0`.
