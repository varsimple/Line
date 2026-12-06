# Testing and verification

Run commands from the repository root.

## Pure model/parser checks

```sh
swiftc Line/Models.swift Line/VKCatalogParser.swift Tests/CatalogChecks.swift -o /tmp/line-catalog-checks
/tmp/line-catalog-checks
```

Checks cover decoding an older library, optional metadata, artwork selection, album/artist identities, chart block mapping, Codable round trips, favorite ordering, stale/duplicate order entries, continuation parsing and cross-page deduplication.

## Companion schedule checks

```sh
swiftc MacUpdater/UpdateSchedule.swift Tests/UpdateScheduleChecks.swift -o /tmp/line-schedule-checks
/tmp/line-schedule-checks
```

Checks cover the three-day interval, disabled state, retry timing after failure, success state and persistence. They do not simulate Apple's provisioning services or an actual three-day wall-clock run.

## Device connection checks

```sh
swiftc MacUpdater/DeviceConnection.swift Tests/DeviceConnectionChecks.swift -o /tmp/line-device-checks
/tmp/line-device-checks
```

Checks cover modern and legacy device responses, Wi-Fi, USB, stale connection state and mismatched device identity. A real Wi-Fi probe and build/install also succeeded on the paired iPhone.

## Build without signing

```sh
xcodebuild -project Line.xcodeproj -scheme Line \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/line-build CODE_SIGNING_ALLOWED=NO build
```

An installed simulator runtime is needed to run the app, but SDK compilation can be checked without booting a simulator.

Compile-check the companion without installing its LaunchAgent:

```sh
xcrun swiftc -O -framework AppKit \
  MacUpdater/UpdateSchedule.swift MacUpdater/DeviceConnection.swift MacUpdater/LineUpdater.swift \
  -o /tmp/line-updater-check
```

Validate existing companion configuration without changing files:

```sh
MacUpdater/install.sh --check-config
```

## Device regression checklist

1. Open Music and confirm Favorites is selected. Reorder tracks and relaunch to check persistence. Confirm a short tap opens the native menu and a hold/move invokes reordering.
2. Tap several positions on the seek bar, then drag it. Exercise play/pause, previous/next, queue, shuffle and repeat.
3. Browse Overview without opening cards. Confirm it presents cards rather than expanding every track list. Open a card and verify its content loads inside the destination.
4. Open search through a magnifying glass. Test On Device and VK sources, submit a query, change the text during a request, and leave/re-enter the page. Old responses must not replace a newer query.
5. Scroll a search or artist page through multiple continuations. Existing results should remain while loading; repeated IDs/cursors should not duplicate rows or create an infinite request loop.
6. Open an artist, switch between Tracks and Albums, open a release, and follow track/artist links. Verify a placeholder album title is resolved when details are available.
7. Like a remote song and verify local Favorites, download status, audio, artwork and saved relationships after relaunch. Unliking should retain the local file.
8. Check playback offline, with the screen locked, after headphone removal and during an interruption.
9. Test a real HLS source, background completion and app relaunch separately from direct-file downloads.
10. Run a manual companion update with a reachable phone, then test an unavailable phone, disabled automatic updates and an Xcode signing failure.

## Optional live VK diagnostic

A DEBUG build launched with `--verify-vk` runs a read-only check for a known song/artist, release metadata and multiple pages. With a paired device:

```sh
xcrun devicectl device process launch --terminate-existing \
  --device "$LINE_DEVICE_UDID" com.varsimple.Line -- --verify-vk
```

Use your actual app bundle identifier if changed. The report is written inside the app as `Documents/vk-checks.json`. It contains counters and public music metadata, not cookies, web tokens or signed media URLs. It should remain outside the repository. This check depends on a valid in-app session and a changing live catalog; counts are not fixed assertions.

## Verified versus pending

See the [feature status table](FEATURES.md#verification-and-remaining-work). A successful build establishes compilation, not complete audio-route, background-download or provisioning-lifecycle coverage.
