#!/bin/bash
# Regenerates the website screenshots from the real app running in --demo mode (sample data only,
# nothing is read or written).   ./scripts/build.sh && ./scripts/screenshots.sh
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$(pwd)/dist/Plume.app"
OUT="$(cd ../web/assets && pwd)/screens"
mkdir -p "$OUT"
LIST="$(mktemp -d)/windows.swift"
cat > "$LIST" <<'SWIFT'
import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for w in list where (w[kCGWindowOwnerName as String] as? String) == "Plume" {
  print("\(w[kCGWindowNumber as String]!)\t\(w[kCGWindowName as String] as? String ?? "")")
}
SWIFT

# shoot <demo screen> <window title> <file>
shoot() {
  local screen="$1" title="$2" file="$3"
  pkill -x Plume 2>/dev/null || true; sleep 1
  open -n "$APP" --args --demo --demo-screen "$screen"
  sleep 4
  local id
  id=$(swift "$LIST" | awk -F'\t' -v t="$title" '$2 == t { print $1; exit }')
  [[ -n "$id" ]] || { echo "No window \"$title\" for $screen" >&2; return 1; }
  screencapture -x -o -l "$id" "$OUT/$file"
  echo "Saved $file"
}

shoot panel               "Plume"            panel.png
shoot panel-refine        "Plume"            panel-refine.png
shoot panel-streaming     "Plume"            panel-streaming.png
shoot menu                "Menu"             menu.png
shoot onboarding-provider "Welcome to Plume" onboarding-provider.png
shoot onboarding-setup    "Welcome to Plume" onboarding-setup.png
shoot onboarding-access   "Welcome to Plume" onboarding-access.png
shoot setup-local         "Welcome to Plume" setup-local.png
shoot onboarding-done     "Welcome to Plume" onboarding-done.png
shoot settings-general    "Plume Settings"   settings-general.png
shoot settings-providers  "Plume Settings"   settings-providers.png
shoot settings-styles     "Plume Settings"   settings-styles.png
shoot settings-updates    "Plume Settings"   settings-updates.png
pkill -x Plume 2>/dev/null || true
