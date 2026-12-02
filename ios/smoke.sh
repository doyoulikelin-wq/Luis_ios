#!/bin/bash
# Usage: bash ios/smoke.sh /path/to/Debug-iphonesimulator/Luis.app [artifact-directory]
set -euo pipefail
app="${1:?Pass a Debug simulator Luis.app}"
out="${2:-${TMPDIR:-/tmp}/luis-ios-smoke}"
mkdir -p "$out"
udid="${LUIS_SIMULATOR_UDID:-}"
if [[ -z "$udid" ]]; then
  udid=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
iphones = [device for runtime, group in devices.items() if ".iOS-" in runtime
           for device in group if device["name"].startswith("iPhone") and device.get("isAvailable", True)]
if not iphones:
    sys.exit("No available iPhone simulator runtime")
print(next((d for d in iphones if d["state"] == "Booted"), iphones[-1])["udid"])')
fi
bundle_id=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$app/Info.plist")
nonce=$(uuidgen)
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$app"
container=$(xcrun simctl get_app_container "$udid" "$bundle_id" data)
receipt="$container/Library/Caches/luis-ui-smoke.json"
xcrun simctl launch --terminate-running-process "$udid" "$bundle_id" --luis-ui-smoke "$nonce"

status=1
for ((attempt=0; attempt<90; attempt++)); do
  if [[ -f "$receipt" ]] && python3 -c 'import json,sys; sys.exit(json.load(open(sys.argv[1]))["nonce"].lower() != sys.argv[2].lower())' "$receipt" "$nonce"; then
    cp "$receipt" "$out/page.json"
    cat "$out/page.json"
    if python3 -c 'import json,sys; sys.exit(not json.load(open(sys.argv[1]))["ready"])' "$receipt"; then status=0; fi
    break
  fi
  sleep 1
done
xcrun simctl io "$udid" screenshot "$out/launch.png"
if [[ "$status" != 0 ]]; then
  echo "WKWebView did not confirm 20 topics, enabled questions, the idle canvas frame and the native voice bridge." >&2
fi
exit "$status"
