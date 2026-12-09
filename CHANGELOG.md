# Changelog

## 0.0.3 — Unreleased

- Allow equalizer preamp from −12 to +12 dB in the UI, saved settings and DSP; show the sign and 0.5 dB adjustments accurately.

- Remove the equalizer’s extra fixed 3 dB attenuation; keep compensation for boosted bands and manual preamp. The Bass and Treble preset now uses 5 dB automatic attenuation instead of 8 dB.

- Add a persistent ten-band equalizer, preamp/headroom handling and fourteen presets, accessible directly from the full player. Process local media and, on iOS 27+, HLS through the native post-mix audio tap.
- Handle VK CAPTCHA/validation separately: preserve pending hearts, pause affected requests and library writes until manual verification, and resume synchronization/downloads afterward. Pace writes more slowly and back off on flood limits. Individual failed tracks do not prevent other favorite jobs from being attempted.

- Fix wave stalling after two batches: append is a boolean flag; values 2+ caused reproducible VK error 10. Keep retries for transient errors without modal alerts for code 10.

- Remove unreliable genre rankings from the listening profile.

- Retry transient read-only API/rate-limit/server errors with bounded backoff, without blindly replaying add/delete requests.
- Use the native VK track mix directly for Similar, preserve server ordering and complete batches, and use the boolean mix continuation flag correctly.
- Separate personal-wave history from track-mix sessions; add a My Music mix option.
- Synchronize new hearts with VK through an account-scoped persistent queue, with coalescing, retry, own-copy tracking and reconciliation after interrupted requests.
- Replace arbitrary genre playlist concatenation and literal audio keyword fallback with a matching collection selected by available official/play/follower signals. Preserve collection order and pagination; label its source rather than claiming a global genre chart.
- Add explicit migration of existing favorites and VK account library cleanup, including preview, progress and Stop. No library is cleared automatically. The management screen prominently offers deletion from the VK page; local files remain.


## 0.0.2 — 2026-12-08

### Playback and performance

- Isolated playback position, duration and buffer updates from the shared library state, avoiding list redraws on every playback tick.
- Added constant-time track lookup, batched catalog registration and bounded recent catalog/discovery history.
- Added background thumbnail decoding and bounded memory/disk artwork caches.
- Prepared the next two queue items ahead of playback; cancelled obsolete preparation when queues change.
- Fixed the wave-skip crash caused by attaching a prebuffered AVPlayerItem to a second player. Each playback item now has independent ownership while reusing the prepared asset.
- Added loaded-range indicators in the full and mini players, plus a loading state in the full player.
- Replaced random-with-replacement shuffle with shuffled cycles; Repeat starts a new cycle without immediately repeating the last track.
- Improved rapid next/previous navigation and cancellation of stale playback requests.
- Skipped confirmed unavailable media automatically. Persisted gray rows remain manually retryable; successful playback clears the mark, while network/authentication errors do not disable tracks.

### Discovery, search and navigation

- Fetched wave recommendations in batches, used seed-based recommendations for Similar and filtered recent recording duplicates across different VK owners.
- Persisted account-scoped Overview and chart metadata, retained cached results while refreshing and updated changed content in place.
- Added context-specific shimmer skeletons for track rows, artists, release grids and Overview; respected Reduce Motion.
- Preserved VK popularity order for track search and removed the differently ordered catalog fallback.
- Separated album/release search from user-playlist search, with independent continuation cursors and collection-type labels.
- Added a searchable multi-genre filter, a broad genre/subgenre catalog, custom genre names and up to five frequently applied genre choices.
- Kept genre tracks exclusively in the Tracks category; releases and playlists appear only in their respective categories.
- Made each bottom tab return to its root, including from nested screens, without discarding feed/chart caches.
- Fixed three-digit chart rank layout and added small Favorites indicators beside track menus in Overview destinations.

### Listening profile and lyrics

- Added a profile button in Music with persisted listening time, qualified plays and track/artist rankings.
- Added week, month and custom date ranges, per-day listening details and tappable vertical chart bars showing exact time.
- Added favorite genres from available VK metadata and background metadata enrichment for saved VK tracks.
- Added a centered, icon-only lyrics button below Play/Pause and a lyrics sheet supporting current audio-ID/timestamp responses and legacy lyrics-ID/plain-text responses, with a bounded session cache. The button appears only after text availability is confirmed in the background.
- Preserved older listening totals and explained when detailed historical period data is unavailable.

### Mac companion and verification

- Used a fresh build directory for renewal, temporarily excluded exact matching cached development profiles and verified the signed app before Wi-Fi installation.
- Required a sufficiently long, extended embedded profile expiration before recording renewal success; restored cached profiles after build failures.
- Added shuffle, recording-history, playback-failure, chart-cache, genre-preference, parser and listening-range regression checks, plus device diagnostics for item ownership and live VK features.
- Verified builds and Wi-Fi installation on the paired iPhone, exercised navigation/search/playback through Device Hub and confirmed live release/playlist separation, lyrics availability and a 100-track chart.

Genre discovery depends on VK collection curation and metadata. Earlier listening history cannot be reconstructed. HLS/background recovery and long-duration device behavior still require broader testing.

## Initial public snapshot — 2026-12-06

- Native SwiftUI music player with a local library, Favorites and editable playlists.
- Persisted Favorites ordering, native track menus and tap/drag seeking.
- Read-only VK web-session integration, catalog, personal/track mixes and chart.
- Artist track/release browsing, album detail resolution and multi-page loading.
- Local downloads with artwork and metadata; direct-file and HLS adapters.
- Card-based Overview and independent VK/local search with stale-request cancellation.
- Dark graphite/lime app identity and generated iOS app icon.
- Optional macOS menu-bar updater with a persistent schedule and Wi-Fi device installation.
- Model/parser checks, updater schedule checks and setup/architecture/status documentation.
- Public installer configuration uses local settings or environment variables instead of embedded device identifiers.

- Fixed updater availability detection by actively connecting to the paired phone instead of rejecting a stale discovery state.
- Added a Wi-Fi check button, a manual-action status window and connection parser checks.
