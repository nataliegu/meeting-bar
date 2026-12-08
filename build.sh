#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="MeetingBar"
INSTALL_DIR="${INSTALL_DIR:-${HOME}/Applications}"
APP_BUNDLE="${INSTALL_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

ARCH="$(uname -m)"
echo "Building ${APP_NAME} (${ARCH})..."
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${PROJECT_DIR}/Info.plist" "${CONTENTS_DIR}/Info.plist"
if [[ -f "${PROJECT_DIR}/AppIcon.icns" ]]; then
  cp "${PROJECT_DIR}/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

swiftc \
  -O \
  -target "${ARCH}-apple-macosx14.0" \
  -framework AppKit \
  -framework SwiftUI \
  -framework EventKit \
  -framework WebKit \
  -framework Network \
  -framework CryptoKit \
  "${PROJECT_DIR}/Sources/Models.swift" \
  "${PROJECT_DIR}/Sources/ICSParser.swift" \
  "${PROJECT_DIR}/Sources/GoogleOAuthProvider.swift" \
  "${PROJECT_DIR}/Sources/GoogleWebSessionProvider.swift" \
  "${PROJECT_DIR}/Sources/CalendarManager.swift" \
  "${PROJECT_DIR}/Sources/PopoverView.swift" \
  "${PROJECT_DIR}/Sources/App.swift" \
  -o "${MACOS_DIR}/${APP_NAME}"

codesign --force --deep --sign - "${APP_BUNDLE}"
swift -e "import AppKit; if let img = NSImage(contentsOfFile: \"${PROJECT_DIR}/AppIcon.icns\") { NSWorkspace.shared.setIcon(img, forFile: \"${APP_BUNDLE}\", options: []) }" || true
touch "${APP_BUNDLE}"
echo "✓ Built and installed ${APP_BUNDLE}"
