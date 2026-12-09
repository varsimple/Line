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

## Playback performance regression (device required)

- Play music while repeatedly searching, paginating and switching screens. In Instruments, verify that playback ticks update only progress views, and thumbnail decoding runs outside the main thread.
- Run a track mix and personal wave, skip rapidly, then start a different queue while recommendations are loading. No old wave tracks should enter the new queue. Only two upcoming media items should remain buffered; wave history is limited to twenty previous tracks.
- Scroll results repeatedly with downloaded artwork. The decoded image cache is limited to 32 MiB; thumbnail HTTP cache to 4 MiB memory / 64 MiB disk. Catalog metadata keeps the active queue, latest result batch and up to 400 recent entries.
- Throttle the connection and seek beyond the buffered range. Check the light buffer segment and loading label in the full player, then check the mini-player buffer segment. Prebuffering is best effort and depends on AVFoundation and the media server.
- Run companion renewal twice: unchanged/short-lived/missing embedded profiles must produce an error, never a successful renewal. Verify that only exact team/bundle/device development profiles are temporarily removed and restored after a failure. The Apple service may return an unchanged profile even after a clean build; use the Xcode account UI to diagnose this case.

Compilation and pure checks do not establish device frame times, memory usage, or successful Apple profile renewal.

## Buffered-item ownership regression

A DEBUG device launch with `--verify-playback` runs forty silent handoffs, alternating immediate skips with warmed players, and repeats consumption of each prepared resource. Each handoff must create a distinct `AVPlayerItem`; an item previously attached to a warm player must never be attached to the playback player. Detaching an item does not synchronously release AVFoundation's internal ownership. The report is `Documents/playback-checks.json`; require `finished: true`, `switches: 40` and no error. This checks local media ownership and preroll races, not network throughput or VK availability.

## Shuffle, discovery, failure handling and overview policies

```sh
swiftc Line/Models.swift Tests/PlaybackPolicyChecks.swift -o /tmp/line-playback-policy-checks
/tmp/line-playback-policy-checks
swiftc Line/Models.swift Line/PlaybackFailurePolicy.swift Tests/PlaybackFailureChecks.swift -o /tmp/line-failure-checks
/tmp/line-failure-checks
```

The first suite covers complete 1,000-item shuffle cycles, repeat boundaries, queue appends/removals, exclusion of unavailable tracks, recording deduplication across VK owners, a bounded 500-record discovery history, listening totals and stable in-place overview refreshes. The second distinguishes unsupported/denied media from transient network and server failures, including nested AVFoundation errors.

A DEBUG device launch with `--verify-music-features` writes `Documents/music-features-checks.json`. It reads genre/user-playlist search, a second playlist page, playlist contents, two mix batches and seeded recommendations. No VK library mutations are made. A live check on December 8, 2026 returned 30 playlists from 27 owners, 30 new results on the next page, a 41-track playlist and 30 distinct seeded recommendations. Actual response sizes can be smaller than requested (the mix returned three tracks per batch).

Overview metadata persists in an account-scoped cache and refreshes after 15 minutes or pull-to-refresh; old content remains while fetching. Signed audio URLs are stripped before persistence. A first load uses an animated skeleton that respects Reduce Motion. Tab views retain navigation and scroll state.

Genre discovery searches user/editorial collections by genre name, then takes previews from the first two collections. This is not a guaranteed server-side genre tag filter. Playlist search has an independent offset cursor; changing result categories cancels stale work. A confirmed unavailable stream is skipped automatically and marked gray indefinitely (an already downloaded usable copy remains playable). Tapping its row explicitly retries playback. A ready-to-play item clears the persisted mark; a failed retry leaves it gray. Offline, rate-limit and login errors do not disable recordings. Automatic skips stop after ten consecutive media failures.

Listening statistics begin with this version, use actual playback time (not seek position), count a play at 30 seconds or half of a short recording, and persist periodically/on pause/background. Previous listening cannot be reconstructed. Statistics and discovery history remain on the device.


## Search, chart and detailed listening updates

```sh
swiftc Line/Models.swift Line/VKCatalogParser.swift Tests/SearchStatisticsChecks.swift -o /tmp/line-search-statistics-checks
/tmp/line-search-statistics-checks
```

Checks cover release/playlist classification, genre and lyrics metadata, legacy listening-data migration, day/range totals, genre aggregates, chart change detection, stripping signed URLs from chart persistence, genre continuation encoding and the five most frequently applied genre choices. A DEBUG launch with `--verify-search-refresh` verifies real search, release pagination, playlist separation, lyrics availability and chart size without writing to VK.

The December 8 live check returned 30 releases and another 30 on page two, 30 playlists with no overlap with those releases, 100 server-ranked tracks, 100 chart entries, genre metadata on 30 search tracks and a successfully loaded lyric text. Counts depend on VK. The diagnostics record only availability/counts, never lyric text, credentials or signed audio links.

Search uses VK popularity order (`audio.search sort=2`) without replacing failures with differently ordered catalogue results. Albums and playlists use independent endpoints/cursors. Genre choices are a filter of the existing search; the tracks tab contains only tracks, release and playlist tabs contain only their respective collections. Genre selection supports multiple choices, custom names and a persistent top five based on confirmed filter applications, excluding cancelled drafts.

Charts are cached per VK account for fifteen minutes, restored before refresh and retained while loading. Pull-to-refresh forces a server check. Only meaningful track/order changes replace the displayed chart. Verify rank 100 fits at the normal text size. Repeated taps on each bottom tab return to that tab's root, including from nested search/collection/profile screens; cached feed/chart data remains intact.

Listening stats support seven days, thirty days and a custom date interval. Tap a vertical bar to show listening time for that day/bucket. Longer intervals aggregate weeks/months. Legacy versions recorded daily time but only lifetime song/artist totals: a subset of those old days cannot have reconstructed track/play details and is labeled accordingly. Genre rankings use only VK metadata. Lyrics support both the current `audio_id`/timestamp format and legacy `lyrics_id`/plain text; availability is checked in the background, and the player icon is shown only after a nonempty lyric response is confirmed.

Overview destinations (including search, chart and collections) show a small filled heart beside a track's action menu when it is in local Favorites. Toggle a like and verify the indicator updates immediately without refetching.


### 0.0.3 synchronization

`swiftc Line/Models.swift Line/WaveRecoveryPolicy.swift Line/VKLibrarySync.swift Tests/VKLibrarySyncChecks.swift -o /tmp/line-sync-checks && /tmp/line-sync-checks` checks rapid unlike during add, returned own IDs, persistence, retry, duplicate prevention, account isolation, non-mutating cleanup preview, sequential deletion and cancellation using a fake service. It never writes to a real VK account.

Read-only live checks on the paired iPhone confirmed `common`, `my_music` and `track_mix` return tracks. `audio.getPopular` is unavailable with the current account/API (code 3); keyword search for phonk is not a genre popularity chart. A deliberate single-favorite live check confirmed an existing local favorite is present in the own VK library with no pending synchronization job. Unlike is covered by the fake service; no bulk account deletion is part of diagnostics.

`swiftc Line/Models.swift Line/VKCatalogParser.swift Tests/GenreSelectionChecks.swift -o /tmp/line-genre-checks && /tmp/line-genre-checks` checks matching genre names/aliases, real collection-level play/follower metadata, official-source preference, release exclusion and source-label persistence. This is collection selection, not a global genre track ranking.

The read-only 0.0.3 device diagnostic loaded 100 Phonk tracks with a further 100-item page (97 new normalized recordings), 35 Rock tracks, 3 tracks from each personal mix batch and 3 from the native track mix. The own-library snapshot contained 945 records, all owned by the active account. These are observed counts, not fixed API guarantees or proof of a global genre popularity ranking.


### Wave continuation regression

A paired-device comparison reproduced VK error 10 for append=2 and append=3 in both common and my_music. append=0, repeated append=1 and omission returned fresh batches. The web-token API takes a boolean continuation flag, not a page number; earlier internal API documentation was incorrect for this authorization.

`swiftc Line/Models.swift Tests/MixRequestChecks.swift -o /tmp/line-mix-request-checks && /tmp/line-mix-request-checks` checks twenty logical batches per mode without ever generating append values above 1 and preserves the seed. `--verify-mix-stream` performs twelve real requests for each of common, my_music and track_mix, reporting counts and unique recording totals without credentials or audio URLs.

`swiftc Line/WaveRecoveryPolicy.swift Tests/WaveRecoveryChecks.swift -o /tmp/line-wave-recovery-checks && /tmp/line-wave-recovery-checks` checks transient classification and the bounded 3/8/20-second refill backoff. Code 10 does not produce a global modal or refill error caption. Other errors retain their normal presentation.

### Equalizer and verification regression

`swiftc Line/Models.swift Tests/VerificationChecks.swift -o /tmp/line-verification-checks && /tmp/line-verification-checks` checks native VK result payloads, nested web messages, legacy image challenges, security redirects, large remixstlid values and trusted origins.

`--verify-equalizer` runs muted playback on the paired device for mono/stereo fixtures, a downloaded library item and a freshly resolved VK stream. The fixture checks use the “Бас и высокие” preset and verify that disabling processing removes the audio mix. Diagnostic settings do not overwrite saved equalizer preferences. Reports contain only status and error codes in `Documents/equalizer-checks.json`; no media URLs or credentials.

The native bridge uses VKCaptchaGetResult and captures success_token redirects. A CAPTCHA from library synchronization no longer blocks unrelated read requests. Processing failures retry a fresh player item without an audio mix before classifying a recording as unavailable. A live interactive CAPTCHA still requires a person to finish the challenge; parser checks do not establish end-to-end acceptance by VK.

On December 9, 2026 the paired iPhone passed all eight playback cases (mono/stereo, processing on/off, downloaded and freshly resolved streaming media with/without processing) and all four mix-removal checks. Verification parsing and playback-failure policy checks passed. Live human completion of a CAPTCHA remains unverified.
