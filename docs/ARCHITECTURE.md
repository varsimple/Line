# Architecture

## Components

| File | Responsibility |
| --- | --- |
| `LineApp.swift` | App entry, MusicStore, local library views, track menu and player |
| `Models.swift` | Codable library/music models, favorite ordering and pagination values |
| `VKClient.swift` | Web login, Keychain credentials, token refresh, request pacing and operation allowlist |
| `VKLibrarySync.swift` | Account-scoped durable favorite queue, coalescing, retries and cleanup progress |
| `VKLibraryAPI.swift` | Own-library pagination, reconciliation and mutation response handling |
| `LibraryManagementView.swift` | Explicit migration, previews and confirmed VK account cleanup |
| `VKMusicAPI.swift` | Catalog/search/mix/artist/album operations and stream resolution |
| `VKCatalogParser.swift` | Pure parsing of VK records, blocks, artwork and continuation tokens |
| `VKViews.swift` | Overview loading, collection pages, destinations and pagination footer |
| `VKOverview.swift` | Overview cards and group presentation |
| `SearchView.swift` | Independent search page, request lifecycle and search pagination |
| `MusicStore+VK.swift` | Catalog registration, local artwork and mix queue integration |
| `HLSDownloads.swift` | Background HLS session, download callbacks and app delegate integration |
| `PlaybackSeekBar.swift` | Isolated progress/buffering state, tap/drag seeking and accessibility adjustments |
| `PlaybackFailurePolicy.swift` | Unsupported media classification separated from transient network errors |
| `MusicFeatures.swift` | Listening persistence, account-scoped Overview cache and contextual shimmer skeletons |
| `ChartView.swift` | Account-scoped chart cache, change detection and ranked chart presentation |
| `GenrePicker.swift` | Multi-genre selection, custom names and frequently applied choices |
| `ListeningProfileView.swift` | Listening periods, interactive charts and track/artist/genre rankings |
| `Equalizer.swift`, `LINEEqualizerDSP.m` | Persistent presets and real-time ten-band audio tap, including iOS 27 HLS post-mix processing |
| `VKVerificationView.swift` | Manual VK CAPTCHA/validation flow, trusted VK origins and success-token handoff |
| `LyricsView.swift` | On-demand lyrics presentation |
| `TrackReordering.swift` | Native menu presentation, separate long-press gesture and row movement |
| `VKIntegrationChecks.swift` | DEBUG-only live diagnostics; favorite sync check is an explicit single-favorite write check |
| `MacUpdater/` | Menu-bar companion, persistent schedule and installation script |

## Data flow

```mermaid
flowchart LR
    VK[VK web services] --> Client[VKClient + parser]
    Client --> Overview[Overview metadata/cards]
    Overview --> Collection[Opened collection]
    Client --> Search[Separate search page]
    Collection --> Store[MusicStore]
    Search --> Store
    Store --> Player[AVPlayer]
    Store --> Downloads[Direct / HLS downloads]
    Downloads --> Local[Local audio, artwork and library]
    Local --> Store
```

Overview never recursively opens every card. It keeps the catalog metadata and previews included in the initial response, but only registers a collection's tracks when that collection is opened. More overview sections are an explicit action.

Search owns a separate SearchState. A new submission cancels the previous request and changes a generation token. Results are accepted only for the current generation. Query edits and navigation invalidate old operations. Search does not replace the overview's state.

## Identity and local state

A Track has a local UUID and may have a VK `owner_id_audio_id` identity. Registration reuses an existing local UUID for a known VK identity and preserves favorite flags, downloaded-file references and artwork. Distinct VK uploads can have the same title; title text is not used as a global deduplication key.

Albums use owner/playlist identity. Artists keep source IDs and names. Relationships are retained in the saved Track metadata. Source playlists are distinguished from releases where VK supplies a type; opening a playlist should not fabricate an album relationship for every song.

Favorites is a virtual system playlist. Its contents come from favorite flags, ordered using `favoriteOrder`. Invalid or duplicate stored IDs are ignored, and remaining favorites are appended. Reordering also updates the queue when it represents that exact Favorites set.

The library is written atomically to the app's Documents directory. Downloaded audio and JPEG artwork also live there. HLS packages remain at the system-managed location; a home-relative path is saved instead of moving the package.

## Authentication and requests

The login view uses WKWebView with the default WebKit data store. After login, the client uses the web session to obtain credentials and persists those credentials in Keychain. Passwords are not stored by Line.

VKClient only accepts its explicit allowlist of read methods. Requests carry the web token in their body, use bounded timeouts and are paced. An authentication failure can trigger a single refresh/retry; rate-limit and other service failures become user-visible errors. Raw authentication responses are not logged.

The web integration is not a stable public API contract. Parsers and request adapters therefore remain isolated from playback and library code.

## Pagination

VKContinuation describes paging mechanisms:

- Catalog sections: section ID plus `start_from` cursor.
- Track/performer search: query or artist plus numeric offset.
- Album contents: album identity plus numeric offset.
- Release/user-playlist search: separate numeric offsets and result types.
- Genre filters: bounded round-robin work over selected genres, preserving per-genre collection offsets.

Collection and search pages request continuation when the footer appears. They track successfully consumed keys, reject stale generations, deduplicate music identities, and stop repeated cursors. A failed page keeps existing results and offers retry. Overview keeps separate continuation work for its catalog sources and advances only on More Sections.

## Playback and downloads

MusicStore owns AVPlayer, the current track and queue. Remote playback resolves a fresh stream URL; a saved local asset is preferred when available. AVAudioSession is configured for playback, and MediaPlayer commands map to store operations.

A like is saved before the transfer starts, so a failed transfer does not lose the favorite. A queue limits concurrent direct/HLS work to two transfers. Direct files are validated as audio before being marked downloaded. HLS delegates persist completed asset locations. Local artwork is fetched separately and can be retried later.

A mix keeps a seed identity, boolean append continuation flag and generation. Personal playback uses common (or my_music on explicit selection); Similar uses track_mix with entity_id directly. Full batches preserve server order. Track mixes use session history, while the personal mix uses persisted recent recording history. Starting a new mix excludes its seed, not the unrelated previous queue. Transient read errors receive at most two retries with backoff; failed/exhausted refills pause rather than issuing requests every playback tick. Add/delete are reconciled by the durable account-scoped queue instead of blindly retried inside request.

A shuffled bag draws each queued UUID once per cycle; appends do not reinsert consumed tracks. The next two eligible items are prepared ahead. A prepared asset can be reused, but an AVPlayerItem is never transferred to another AVPlayer: AVFoundation may retain its ownership asynchronously after detachment. Progress and loaded-range updates publish through a separate object so periodic ticks do not invalidate track lists.

Confirmed unavailable streams are persisted as gray rows and skipped by automatic selection. An explicit row tap can retry them. Only successful readiness clears the persisted mark; transient network/authentication errors are not treated as unavailable media.

Listening time comes from monotonic elapsed time while AVPlayer is playing, rather than seek position. Totals publish at a reduced rate and persist through a serial writer. Daily track/genre details enable period reports; older aggregates are preserved without inventing missing historical detail. For a current track advertising lyrics, availability is checked asynchronously and the button appears only after nonempty text is confirmed. Text is reused through a bounded session cache.

## Mac companion

The companion reads configuration outside the checkout, actively probes the configured physical device with `devicectl device info details`, validates device identity and a connected `localNetwork` transport through `DeviceConnection.swift`, and runs tools with structured Process arguments. Xcode signs using the selected development team, and devicectl installs the built app. No shell is used to interpolate build parameters in the running companion.

Renewal uses a fresh build directory, temporarily excludes matching cached development profiles, verifies the signed app and requires a sufficiently long expiration later than the previous successful profile. Matching cached profiles are restored after the attempt.

Schedule and status are persisted separately from the project. A launchd user agent starts the app at login and restarts it after an unsuccessful exit. This is a local rebuild/reinstall helper, not a server or a remote code-update service.
