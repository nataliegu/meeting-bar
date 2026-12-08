#!/bin/zsh
set -euo pipefail

REPO_URL="https://github.com/nataliegu/meeting-bar.git"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "⬇️  Cloning MeetingBar..."
git clone --depth 1 "${REPO_URL}" "${TMP_DIR}/meeting-bar"

echo "🔨 Building and installing MeetingBar.app..."
chmod +x "${TMP_DIR}/meeting-bar/build.sh"
"${TMP_DIR}/meeting-bar/build.sh"

echo "🚀 Launching MeetingBar..."
killall MeetingBar 2>/dev/null || true
open "${HOME}/Applications/MeetingBar.app"

echo "✅ Done! Look for MeetingBar in your top macOS menu bar."
