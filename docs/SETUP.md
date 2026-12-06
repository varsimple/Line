# Setup

## Requirements

- macOS with Xcode and an installed iOS SDK.
- iOS 17.4 or later. An iPhone 15 Pro Max was used for device checks.
- An Apple development team configured in Xcode. A Personal Team can be used for a personal-device build.
- XcodeGen when regenerating the checked-in Xcode project.
- For the optional companion: macOS 13+, Xcode command-line tools and a paired iPhone.

The project has no third-party Swift package dependencies. It has been built with Xcode 27.2.

## Build and run

1. Clone the repository and open `Line.xcodeproj`.
2. Select the Line target, set your development team, and choose a unique bundle identifier if necessary.
3. Pair your iPhone in Xcode's device manager, confirm trust, and enable Developer Mode on the phone.
4. Choose the phone as the run destination and run the app.
5. If iOS asks you to trust the development profile, complete that on the phone.

For Wi-Fi installs, finish device pairing first and keep the Mac and iPhone reachable on the same local network. The app does not require the Mac during normal playback.

`project.yml` is the project-generation source. After adding/removing source files or changing target settings:

```sh
xcodegen generate
```

Xcode UI changes may be overwritten by regeneration; keep shared target changes in `project.yml`. Do not commit your signing identity or device configuration.

## Connect VK

Open Overview (`Обзор`) and select Connect VK (`Подключить ВК`). Sign in directly on the embedded VK page, including any verification required by VK. Then choose the continue button below the web view.

Login is local to the app; it does not import cookies from Safari automatically. No password, cookie or token needs to be pasted into source files or documentation. If the session expires, repeat the in-app login.

Music, favorites and playlists saved in Line are local. They are not synchronized back to VK.

## Import audio

Use the plus button in Music to select audio from Files or iCloud Drive. The app copies the selected files into its container. Imported files initially appear under All Tracks; like them to put them in Favorites.

## Install the Mac companion

The public source does not include an Apple Team ID or a physical-device UDID. Supply your own values on first installation:

```sh
export LINE_TEAM_ID="YOUR_TEAM_ID"
export LINE_DEVICE_UDID="YOUR_IPHONE_UDID"
# Optional; use the same bundle identifier as the iOS target.
export LINE_BUNDLE_ID="com.example.Line"

MacUpdater/install.sh --check-config
MacUpdater/install.sh
```

Use the team selected in Xcode and the identifier shown for your paired device in Xcode/devicectl. The placeholder strings above are not usable credentials or configuration.

The installer validates configuration before building the helper. Existing local settings are reused on subsequent installations; environment variables override them. The checkout path is refreshed during installation, so reinstall the helper if you move the project.

Files installed on the Mac:

| Location | Purpose |
| --- | --- |
| `~/Applications/Line Updater.app` | Menu-bar app |
| `~/Library/LaunchAgents/com.varsimple.LineUpdater.plist` | Per-user launchd agent |
| `~/Library/Application Support/LineUpdater/config.json` | Local project/team/device configuration |
| `~/Library/Application Support/LineUpdater/schedule.json` | Enabled state, next run, retries and signing expiration |
| `~/Library/Application Support/LineUpdater/status.json` | Current progress/status |
| `~/Library/Logs/LineUpdater/update.log` | Last build and install log |

Click **L** in the menu bar to toggle automatic updates, run **Check iPhone over Wi-Fi** (Проверить iPhone по Wi‑Fi), or start a manual update. Manual actions open a status window with progress and the result. The connection check actively establishes a device connection; it does not rely on a cached discovery list. USB connections are reported separately. The companion builds the configured local checkout; it does not pull from GitHub. Manual changes to local source will be included in the next build.

The usual interval is three days. A failed attempt retries after 15 minutes while automatic updates are enabled. A nearer signing-profile expiration can move the next attempt earlier. The Mac must be awake and the paired phone reachable over Wi-Fi. Account/signing errors may require completing a sign-in or other action in Xcode; the app does not promise unattended renewal through every free-profile lifecycle.

To request a manual update from Terminal:

```sh
"$HOME/Applications/Line Updater.app/Contents/MacOS/LineUpdater" --update-now
```

To check the phone without rebuilding, run the same binary with `--check-device`. Connection results are stored in `~/Library/Application Support/LineUpdater/connection.json`. This check does not change the update schedule.

To stop automatic updates, use the menu switch. To stop the helper itself:

```sh
launchctl bootout "gui/$(id -u)/com.varsimple.LineUpdater"
```

To remove login startup as well, remove the corresponding LaunchAgent plist after stopping it. Saved settings are separate from the source checkout and can be retained for later installation.
