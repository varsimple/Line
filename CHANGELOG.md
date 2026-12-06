# Changelog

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
