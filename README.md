<p align="center">
  <img src="AppIcon1024.png" width="128" height="128" alt="MeetingBar App Icon" />
</p>

<h1 align="center">MeetingBar</h1>

<p align="center">
  A lightweight, native macOS menu bar calendar widget built with Swift & SwiftUI.<br/>
  See your next meeting countdown in the menu bar, click for the physical room & one-click join link, and view the rest of today's schedule.
</p>

---

## ✨ Features

- **Live Menu Bar Countdown:** Displays your next meeting title and time remaining until it starts (e.g. `Design Sync • in 12m`), or time left while a meeting is in progress (`Design Sync • 18m left`).
- **One-Click Join Link Detection:** Automatically detects **Google Meet**, **Zoom**, **Microsoft Teams**, **Webex**, **Slack Huddle**, **Tuple**, **Around**, and **Amazon Chime** links from calendar invites and displays a prominent **Join** button + quick copy link button.
- **Physical Room Extraction:** Cleanly separates physical conference room names from video URLs in the location field, with a one-click copy button.
- **Rest of Today's Schedule:** Expandable list of all remaining meetings for the day (with a toggle to show/hide earlier finished meetings). Click any meeting row to view its room, join link, and notes.
- **Multiple Calendar Sources (Works Together & Deduplicates):**
  1. **Direct Google Account Sign-In:** Sign into your Google Account directly inside the app (supports personal Gmail and corporate Google Workspace / Okta SSO).
  2. **macOS Calendar (EventKit):** Reads any iCloud, Google, or Exchange calendars already connected to macOS Calendar, with per-calendar toggles.
  3. **Google Calendar Secret iCal (`.ics`) URL or Google OAuth 2.0:** Optional direct `.ics` feed or custom OAuth client support.
- **Customizable Menu Bar Appearance:** Choose your preferred menu bar icon style and title truncation length in Settings (`⚙️`).

---

## 🚀 Installation

### Requirements
- **macOS 14.0 (Sonoma)** or later
- **Xcode Command Line Tools** (`swiftc` — install via `xcode-select --install` if not already installed)

### Option 1: One-Line Install (Recommended)
Run this command in Terminal to clone, compile, sign, install to `~/Applications/MeetingBar.app`, and launch automatically:

```bash
curl -fsSL https://raw.githubusercontent.com/nataliegu/meeting-bar/main/install.sh | zsh
```

### Option 2: Download Prebuilt App from Releases
1. Download **`MeetingBar.app.zip`** from the [latest GitHub Release](https://github.com/nataliegu/meeting-bar/releases/latest).
2. Unzip and move **`MeetingBar.app`** to `~/Applications` or `/Applications`.
3. Since the app is ad-hoc signed, clear the macOS quarantine flag on first download and launch it:
   ```bash
   xattr -cr ~/Applications/MeetingBar.app
   open ~/Applications/MeetingBar.app
   ```

### Option 3: Clone & Build from Source
```bash
git clone https://github.com/nataliegu/meeting-bar.git
cd meeting-bar
./build.sh
open ~/Applications/MeetingBar.app
```

*(To install to `/Applications` instead of `~/Applications`, run `INSTALL_DIR=/Applications ./build.sh`.)*

---

## 🔧 Connecting Your Calendar

1. Click the **MeetingBar** widget in the top-right macOS menu bar.
2. Choose how you want to connect your calendar:
   - **Sign in with Google:** Click the blue **Sign in with Google** button, log into your Google Account in the window that opens, and click **Done** once your calendar loads.
   - **macOS Calendar:** Click **Grant macOS Calendar** to allow EventKit access. You can toggle specific calendars on/off under **Settings (`⚙️`)**.
   - **Secret iCal URL:** Open **Settings (`⚙️`)** and paste your Google Calendar's *Secret address in iCal format* (`.ics` link).

### Launch at Login (Optional)
To have **MeetingBar** start automatically when you log into your Mac:
1. Open **System Settings → General → Login Items & Extensions**.
2. Click the **`+`** button under **Open at Login** and select `~/Applications/MeetingBar.app`.
