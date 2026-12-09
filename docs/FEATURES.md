# Implemented features

This document describes the current implementation, not a future roadmap.

## Music and playlists

The Music tab opens local Favorites. All imported or explicitly saved tracks remain available under All Tracks. Favorites is a system playlist derived from favorite flags and a separately persisted ordering list.

A short tap on a track's three-dot button opens the native menu. Holding and moving the handle in Favorites invokes row reordering. Move Up and Move Down actions provide an alternative. Unliking a track removes it from Favorites but keeps its downloaded file. Deleting a track from Line removes its local copy and playlist references.

Users can create, rename and delete local playlists. Favorites cannot be renamed or deleted. Imported files are copied into the app container, so removing Line's copy does not remove the original file in Files.

## Overview and search

Overview combines personal cards and discovery sections returned by VK. It does not render full track lists for every card or register those preview tracks with the player store. A card opens a dedicated collection page. Additional overview sections are requested with the More Sections button.

The magnifying glass opens a separate search page from the main tabs, collection pages, queue and player. The search source can be switched between VK and On Device. VK queries are submitted explicitly; local search filters imported/saved tracks. VK results have track, artist and album categories. Editing a query or leaving the page invalidates stale requests.

Search results and collection pages load additional pages as their pagination footer becomes visible. IDs are deduplicated and repeated continuation tokens are stopped.

## VK discovery

- Personal VK Mix uses common; an optional My Music mix uses my_music. Subsequent requests always use append=1 (a flag, not a page index). Server ordering is preserved, with separate session history for track mixes and persistent recent history for the personal mix.
- Similar directly starts VK's track_mix with the chosen track's entity_id; no legacy recommendation fallback, random ordering or truncated batches.
- For a local file without a VK ID, matching requires an unambiguous title/artist match with a close duration.
- Charts come from the VK chart section rather than a substitute recommendation list.
- Artist tracks and releases have separate views. Artist tracks combine the catalog with performer-only search, including entries outside the short catalog showcase.
- Album details are resolved by owner and playlist ID. A placeholder such as `unnamed` can be replaced by the actual album metadata.

New hearts are synchronized with VK using audio.add/audio.delete. Pending desired states and returned own-library IDs are stored per account. Existing favorites are migrated only by an explicit action in the profile. Cleanup previews a snapshot and deletes sequentially; Stop preserves unfinished entries. Downloaded Line files remain; VK recommendation history is not reset.

## Downloads and metadata

Liking a remote track persists the favorite immediately and queues a local download. The separate Download action saves without requiring a like. At most two transfers run at once. Errors can be retried from the track menu. Unfinished favorite downloads are retried on app startup.

Direct audio uses URLSession. HLS uses AVAssetDownloadURLSession and keeps the system-managed local asset path. The app does not implement a DRM-key acquisition flow.

Artwork is saved as a local JPEG. Track, album and artist metadata is stored in `library.json`; original audio tags are not rewritten. Album and artist pages can fall back to saved local entries when the network request fails.

## Playback

AVPlayer provides playback. The app includes a mini-player above tab navigation, a full player, a queue, previous/next, shuffle and repeat. Tapping or dragging the seek bar selects a playback position. Background audio and lock-screen commands are configured. Interruptions and headphone removal pause playback.

## Mac companion

Line Updater runs as a per-user LaunchAgent and exposes an L menu-bar item. It shows enabled state, progress, next update, last success and signing-profile expiration. Automatic updates normally run every three days; a nearer profile expiration can schedule an earlier attempt. Failed attempts retry after 15 minutes while automatic updates are enabled. Manual updates and an active Wi-Fi availability check are available from the menu and status window. Manual actions show progress and their result. A cached disconnected device entry does not prevent an active connection attempt.

The companion checks that the configured iPhone is connected over the local network, invokes Xcode to build/sign, then installs with devicectl. It does not launch playback or fetch remote Git changes. It builds the source checkout configured on the Mac.

## Verification and remaining work

| Area | Evidence / status |
| --- | --- |
| iPhone build and install | Verified on an iPhone 15 Pro Max over Wi-Fi |
| VK login, catalog, search, mix, chart | Verified with a live session |
| Separate search and card navigation | Verified on the device, including local and VK results |
| Artist pagination | A live NIKITA check returned multiple pages; results vary over time |
| Album metadata | The placeholder album for a test result resolved to a named, multi-track release |
| Favorite ordering | Persistence checks pass; native Move Down was exercised on-device |
| Long-press drag | Implemented; needs further touch/long-list testing |
| Direct download | Verified with artwork and metadata surviving restart |
| HLS and background recovery | Implemented; broader device testing remains |
| Calls and audio-route interruptions | Handlers implemented; broader scenario testing remains |
| Mac updater | A real build/sign/install over Wi-Fi succeeded |
| Three-day schedule | Schedule calculations and persisted state are checked; a full multi-day run remains to be observed |
| Free profile expiration | Expiration is displayed; automatic behavior at expiration needs a real lifecycle test |

Other known gaps: queue/position restoration, audio export with embedded metadata, broader catalog-format coverage, and interface localization beyond Russian.


## December 2026 playback and discovery update

- Shuffle uses a bag without replacement, with full cycles only when Repeat is enabled.
- Confirmed unavailable VK streams are skipped automatically and displayed in gray indefinitely. Tapping retries them and successful playback clears the mark; transient network failures do not mark them unavailable.
- Wave and track-based discovery fetch batches, use seeded recommendations where available, and exclude recent recording/title duplicates across different VK owners.
- Overview keeps account-scoped metadata on disk, preserves navigation/scroll state between tabs, merges refreshed blocks in place and shows a shimmer skeleton for initial loading.
- Music includes a profile screen with local listening time, qualified plays, top tracks/artists and a weekly chart.
- Search includes genre collection shortcuts (including Phonk), independent user-playlist search and pagination for results and playlist contents.

Genre matching depends on collection names and curation. Statistics start with this update; there is no historical VK listening import.


Search refinements include VK popularity order, distinct release/playlist requests, a searchable multi-genre filter with frequent choices, context-specific skeletons, cached chart results with room for three-digit ranks, and bottom tabs that return to their roots. Detailed listening views add period selection, tappable vertical bars and metadata-based genre rankings. Available lyrics can be opened from the player. Liked tracks in Overview lists show a small heart beside their menu.


## Equalizer and VK verification

The full player exposes a ten-band equalizer with fourteen presets, custom gains, −12 to +12 dB preamp and automatic headroom. Settings persist in UserDefaults, affect the current audio tap immediately and attach to each subsequent playback item. The real-time C DSP uses atomic settings, per-item filter memory, smoothed gains and no locks or allocations in its processing callback. iOS 27+ uses a post-mix MTAudioProcessingTap for both files and HLS; older systems support file-based assets only. FairPlay-protected audio cannot be processed by this API.

VK errors 14/17 require manual CAPTCHA/account verification. Original request parameters and challenge data are kept only in memory. The app supports image/text CAPTCHA and the VK-hosted verification page; no automatic CAPTCHA solver is used. Pending favorite jobs remain on disk. A successful verified mutation response can be consumed by its original queue job rather than blindly executing the mutation twice. Requests wait behind verification, and pending downloads and synchronization resume afterward. Library cleanup paused by verification resumes its remaining snapshot unless the user stops it. Write requests are paced at 1.5 seconds, reads at 0.6 seconds; VK flood errors add a cooldown.
