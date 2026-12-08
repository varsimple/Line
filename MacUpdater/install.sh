#!/bin/zsh
set -eu
project_root="${0:A:h:h}"
updater_app="$HOME/Applications/Line Updater.app"
support_dir="$HOME/Library/Application Support/LineUpdater"
agent_path="$HOME/Library/LaunchAgents/com.varsimple.LineUpdater.plist"
check_only="${1:-}"
/usr/bin/python3 - "$project_root" "$support_dir" "$check_only" <<'PYCONFIG'
import json, os, pathlib, re, sys, tempfile
root, support, mode = sys.argv[1:]
path = pathlib.Path(support) / 'config.json'
existing = {}
if path.exists():
    try:
        existing = json.loads(path.read_text())
    except (ValueError, OSError):
        raise SystemExit('Cannot read the existing updater configuration.')
team = os.environ.get('LINE_TEAM_ID') or existing.get('teamID', '')
device = os.environ.get('LINE_DEVICE_UDID') or existing.get('deviceUDID', '')
bundle = os.environ.get('LINE_BUNDLE_ID') or existing.get('bundleID', 'com.varsimple.Line')
if not re.fullmatch(r'[A-Z0-9]{10}', team):
    raise SystemExit('Set LINE_TEAM_ID to your Apple development team ID, or keep a valid local updater config.')
if not re.fullmatch(r'[A-Za-z0-9-]{8,128}', device):
    raise SystemExit('Set LINE_DEVICE_UDID to your paired iPhone UDID, or keep a valid local updater config.')
if not re.fullmatch(r'[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+', bundle):
    raise SystemExit('Set LINE_BUNDLE_ID to a valid bundle identifier.')
if mode == '--check-config':
    print('Updater configuration is valid. No files were changed.')
    sys.exit(0)
path.parent.mkdir(parents=True, exist_ok=True)
configuration = {'projectRoot': root, 'teamID': team, 'deviceUDID': device, 'bundleID': bundle}
with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, delete=False) as temporary:
    json.dump(configuration, temporary)
    temporary_path = pathlib.Path(temporary.name)
try:
    temporary_path.chmod(0o600)
    temporary_path.replace(path)
finally:
    temporary_path.unlink(missing_ok=True)
PYCONFIG
if [[ "$check_only" == "--check-config" ]]; then
    exit 0
fi
mkdir -p "$updater_app/Contents/MacOS" "$updater_app/Contents/Resources" "$support_dir" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/LineUpdater"
xcrun swiftc -O -framework AppKit "$project_root/MacUpdater/UpdateSchedule.swift" "$project_root/MacUpdater/DeviceConnection.swift" "$project_root/MacUpdater/LineUpdater.swift" -o "$updater_app/Contents/MacOS/LineUpdater"
/usr/bin/python3 - "$project_root" "$updater_app" "$support_dir" "$agent_path" <<'PY'
import json, plistlib, sys, os
root, app, support, agent = sys.argv[1:]
with open(app+'/Contents/Info.plist','wb') as f:
 plistlib.dump({'CFBundleExecutable':'LineUpdater','CFBundleIdentifier':'com.varsimple.LineUpdater','CFBundleName':'Line Updater','CFBundleDisplayName':'Line Updater','CFBundlePackageType':'APPL','CFBundleShortVersionString':'0.0.3','CFBundleVersion':'3','LSUIElement':True,'LSMinimumSystemVersion':'13.0','NSHighResolutionCapable':True},f)
with open(agent,'wb') as f:
 plistlib.dump({'Label':'com.varsimple.LineUpdater','ProgramArguments':[app+'/Contents/MacOS/LineUpdater'],'RunAtLoad':True,'KeepAlive':{'SuccessfulExit':False},'ThrottleInterval':30,'StandardOutPath':os.path.expanduser('~/Library/Logs/LineUpdater/agent.log'),'StandardErrorPath':os.path.expanduser('~/Library/Logs/LineUpdater/agent.log')},f)
os.chmod(agent,0o644)
PY
codesign --force --sign - "$updater_app"
launchctl bootout "gui/$(id -u)/com.varsimple.LineUpdater" 2>/dev/null || true
agent_loaded=false
for attempt in {1..10}; do
    if launchctl bootstrap "gui/$(id -u)" "$agent_path" 2>/dev/null; then
        agent_loaded=true
        break
    fi
    sleep 0.5
done
if [[ "$agent_loaded" != true ]]; then
    echo "Не удалось запустить Line Updater" >&2
    exit 1
fi
echo "Installed: $updater_app"
