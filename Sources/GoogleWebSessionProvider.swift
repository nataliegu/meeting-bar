import Foundation
import AppKit
import WebKit

struct ScrapedGoogleEvent: Codable {
    let id: String
    let title: String
    let startMinutesFromMidnight: Int
    let endMinutesFromMidnight: Int
    let isAllDay: Bool
    let room: String?
    let joinURL: String?
    let notes: String?
}

struct ScrapedGooglePayload: Codable {
    let email: String?
    let events: [ScrapedGoogleEvent]
}

final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class GoogleWebSessionProvider: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    @Published var isConnected: Bool = false
    @Published var isSyncing: Bool = false
    @Published var connectedEmail: String?
    @Published var statusMessage: String = "Not connected"

    var onEventsUpdated: (() -> Void)?

    private var webView: WKWebView!
    private var popupWebView: WKWebView?
    private var signInWindow: NSWindow?
    private var bannerLabel: NSTextField?
    private var cachedEvents: [MeetingEvent] = []
    private var lastSyncedDayKey: String = ""
    private var lastPageReloadDate: Date = .distantPast
    private let defaults = UserDefaults.standard
    private let connectedKey = "google_web_session_connected"
    private let emailKey = "google_web_session_email"

    private static func currentDayKey() -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day], from: Date())
        return "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)"
    }

    private static func todayCalendarDayURL() -> URL {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day], from: Date())
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return URL(string: "https://calendar.google.com/calendar/u/0/r/day/\(y)/\(m)/\(d)")!
    }

    private var directSignInURL: URL {
        let cont = Self.todayCalendarDayURL().absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "https%3A%2F%2Fcalendar.google.com%2Fcalendar%2Fu%2F0%2Fr%2Fday"
        return URL(string: "https://accounts.google.com/ServiceLogin?service=cl&passive=true&continue=\(cont)&followup=\(cont)")!
    }

    override init() {
        super.init()
        self.isConnected = defaults.bool(forKey: connectedKey)
        self.connectedEmail = defaults.string(forKey: emailKey)
        if isConnected {
            self.statusMessage = connectedEmail.map { "Connected (\($0))" } ?? "Connected"
        }
        setupWebView()
    }

    private func setupWebView() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15"
    }

    /// Opens a native window so the user can sign into their Google Account directly
    func openSignInWindow() {
        // Close the menu bar popover first so it doesn't intercept mouse/keyboard focus
        NotificationCenter.default.post(name: Notification.Name("MeetingBarClosePopover"), object: nil)

        // Switch to regular app activation policy while window is open so text inputs & buttons work properly
        NSApp.setActivationPolicy(.regular)

        if signInWindow == nil {
            let win = KeyableWindow(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 720),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = "Sign in to Google Calendar — MeetingBar"
            win.center()
            win.isReleasedWhenClosed = false
            win.delegate = self

            let container = NSView(frame: win.contentView!.bounds)
            container.autoresizingMask = [.width, .height]

            // Top status bar inside the window
            let topBar = NSView(frame: NSRect(x: 0, y: 672, width: 620, height: 48))
            topBar.autoresizingMask = [.width, .minYMargin]
            topBar.wantsLayer = true
            topBar.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

            let label = NSTextField(labelWithString: "Sign in to your Google Account below. MeetingBar will sync automatically once your calendar loads.")
            label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            label.frame = NSRect(x: 14, y: 14, width: 420, height: 20)
            label.lineBreakMode = .byTruncatingTail
            label.autoresizingMask = [.width]
            topBar.addSubview(label)
            self.bannerLabel = label

            let reloadBtn = NSButton(title: "Sign-In Page", target: self, action: #selector(loadDirectSignIn))
            reloadBtn.bezelStyle = .rounded
            reloadBtn.frame = NSRect(x: 440, y: 10, width: 95, height: 28)
            reloadBtn.autoresizingMask = [.minXMargin]
            topBar.addSubview(reloadBtn)

            let doneBtn = NSButton(title: "Done", target: self, action: #selector(closeSignInWindow))
            doneBtn.bezelStyle = .rounded
            doneBtn.keyEquivalent = "\r"
            doneBtn.frame = NSRect(x: 540, y: 10, width: 68, height: 28)
            doneBtn.autoresizingMask = [.minXMargin]
            topBar.addSubview(doneBtn)

            webView.frame = NSRect(x: 0, y: 0, width: 620, height: 672)
            webView.autoresizingMask = [.width, .height]

            container.addSubview(topBar)
            container.addSubview(webView)
            win.contentView = container
            self.signInWindow = win
        }

        signInWindow?.makeKeyAndOrderFront(nil)
        signInWindow?.makeFirstResponder(webView)
        NSApp.activate(ignoringOtherApps: true)

        // Go directly to Google's ServiceLogin endpoint so the user never gets stuck on the marketing landing page
        let targetURL = isConnected ? Self.todayCalendarDayURL() : directSignInURL
        webView.load(URLRequest(url: targetURL))
    }

    @objc private func loadDirectSignIn() {
        popupWebView?.removeFromSuperview()
        popupWebView = nil
        webView.load(URLRequest(url: directSignInURL))
    }

    @objc private func closeSignInWindow() {
        signInWindow?.orderOut(nil)
        restoreAccessoryPolicy()
        Task {
            await syncEventsFromWebView()
        }
    }

    func windowWillClose(_ notification: Notification) {
        restoreAccessoryPolicy()
        Task {
            await syncEventsFromWebView()
        }
    }

    private func restoreAccessoryPolicy() {
        popupWebView?.removeFromSuperview()
        popupWebView = nil
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: - WKUIDelegate (Critical for target="_blank" buttons & SSO popups!)

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // If a button/link has target="_blank" with a concrete URL (like the Google "Sign in" button),
        // load it directly in the main webView!
        if let url = navigationAction.request.url, url.absoluteString != "about:blank" && !url.absoluteString.isEmpty {
            webView.load(navigationAction.request)
            return nil
        }

        // Otherwise, if an SSO provider (like Okta / Google Popup) opens a child window via window.open(),
        // mount a child WKWebView inside our window so window.opener communication works properly.
        popupWebView?.removeFromSuperview()
        let popup = WKWebView(frame: webView.frame, configuration: configuration)
        popup.autoresizingMask = [.width, .height]
        popup.navigationDelegate = self
        popup.uiDelegate = self
        popup.customUserAgent = webView.customUserAgent
        webView.superview?.addSubview(popup)
        self.popupWebView = popup
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView == popupWebView {
            popupWebView?.removeFromSuperview()
            popupWebView = nil
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let currentURL = webView.url?.absoluteString else { return }

        // If Google redirected to the unauthenticated workspace marketing landing page, bounce straight to ServiceLogin!
        if currentURL.contains("workspace.google.com") {
            webView.load(URLRequest(url: directSignInURL))
            return
        }

        // Also check if calendar.google.com served the static marketing page (no calendar app loaded)
        if currentURL == "https://calendar.google.com/" || currentURL == "https://calendar.google.com/calendar" {
            Task {
                let isMarketingPage = (try? await webView.evaluateJavaScript("document.title.includes('Easier Time Management') && !document.querySelector('[data-eventid], [role=\"main\"]')")) as? Bool ?? false
                if isMarketingPage {
                    webView.load(URLRequest(url: directSignInURL))
                }
            }
            return
        }

        if currentURL.contains("calendar.google.com/calendar/") && !currentURL.contains("accounts.google.com") {
            let todayURL = Self.todayCalendarDayURL()
            if !currentURL.contains(todayURL.path) {
                webView.load(URLRequest(url: todayURL))
                return
            }

            Task {
                let isMarketingPage = (try? await webView.evaluateJavaScript("document.title.includes('Easier Time Management') && !document.querySelector('[role=\"main\"], [data-eventid]')")) as? Bool ?? false
                if isMarketingPage {
                    webView.load(URLRequest(url: directSignInURL))
                    return
                }

                isConnected = true
                defaults.set(true, forKey: connectedKey)
                bannerLabel?.stringValue = "✓ Google Calendar connected! Syncing your meetings..."
                bannerLabel?.textColor = .systemGreen

                // Wait briefly for Google Calendar's SPA event chips to finish rendering
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                await extractEventsFromLoadedPage()
            }
        } else if currentURL.contains("accounts.google.com") {
            bannerLabel?.stringValue = "Please sign in with your Google Account below."
            bannerLabel?.textColor = .labelColor
        }
    }

    func disconnect() {
        isConnected = false
        connectedEmail = nil
        cachedEvents = []
        statusMessage = "Not connected"
        defaults.set(false, forKey: connectedKey)
        defaults.removeObject(forKey: emailKey)

        let dataStore = WKWebsiteDataStore.default()
        dataStore.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            let googleRecords = records.filter { $0.displayName.contains("google") }
            dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: googleRecords) {}
        }
        onEventsUpdated?()
    }

    func fetchEvents() async -> [MeetingEvent] {
        guard isConnected else { return [] }
        let todayKey = Self.currentDayKey()
        if lastSyncedDayKey != todayKey {
            // Day changed! Discard yesterday's cached events immediately and force fresh sync for today
            cachedEvents = []
            await syncEventsFromWebView(forceNavigateToToday: true)
        } else if cachedEvents.isEmpty {
            await syncEventsFromWebView(forceNavigateToToday: true)
        } else {
            Task {
                await syncEventsFromWebView(forceNavigateToToday: false)
            }
        }
        return cachedEvents
    }

    func syncEventsFromWebView(forceNavigateToToday: Bool = false) async {
        guard isConnected, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        let todayURL = Self.todayCalendarDayURL()
        let todayKey = Self.currentDayKey()
        let currentURL = webView.url?.absoluteString ?? ""
        let needsDayNavigation = forceNavigateToToday
            || lastSyncedDayKey != todayKey
            || !currentURL.contains(todayURL.path)
            || Date().timeIntervalSince(lastPageReloadDate) > 300

        if needsDayNavigation {
            lastPageReloadDate = Date()
            webView.load(URLRequest(url: todayURL))
            try? await Task.sleep(nanoseconds: 3_500_000_000)
        } else {
            await extractEventsFromLoadedPage()
        }
    }

    private func extractEventsFromLoadedPage() async {
        let js = """
        (async function() {
            function sleep(ms) { return new Promise(r => setTimeout(r, ms)); }

            function parseTimeStr(s) {
                if (!s) return null;
                s = s.trim().toLowerCase().replace(/\\u202f/g, ' ').replace(/\\s+/g, ' ');
                const m = s.match(/(\\d{1,2})(?::(\\d{2}))?\\s*(am|pm)?/);
                if (!m) return null;
                let h = parseInt(m[1], 10);
                const mins = m[2] ? parseInt(m[2], 10) : 0;
                const ampm = m[3];
                if (ampm === 'pm' && h < 12) h += 12;
                if (ampm === 'am' && h === 12) h = 0;
                return { minutes: h * 60 + mins, ampm: ampm };
            }

            function parseRange(text) {
                if (!text) return null;
                const clean = text.replace(/\\u2013|\\u2014/g, '-').replace(/\\s+to\\s+/gi, ' - ');
                const rangeMatch = clean.match(/(\\d{1,2}(?::\\d{2})?\\s*(?:am|pm)?)\\s*-\\s*(\\d{1,2}(?::\\d{2})?\\s*(?:am|pm)?)/i);
                if (!rangeMatch) return null;
                let startRaw = rangeMatch[1].trim();
                let endRaw = rangeMatch[2].trim();
                const endHasAmPm = /(am|pm)/i.exec(endRaw);
                const startHasAmPm = /(am|pm)/i.exec(startRaw);
                if (!startHasAmPm && endHasAmPm) {
                    const sh = parseInt(startRaw, 10);
                    const eh = parseInt(endRaw, 10);
                    if (endHasAmPm[1].toLowerCase() === 'pm' && sh === 11 && (eh === 12 || eh < 11)) {
                        startRaw += 'am';
                    } else {
                        startRaw += endHasAmPm[1];
                    }
                }
                const s = parseTimeStr(startRaw);
                const e = parseTimeStr(endRaw);
                if (!s || !e) return null;
                return { start: s.minutes, end: e.minutes >= s.minutes ? e.minutes : e.minutes + 60 };
            }

            let email = null;
            const accountBtn = document.querySelector('[aria-label*="@"]');
            if (accountBtn) {
                const em = accountBtn.getAttribute('aria-label').match(/[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}/);
                if (em) email = em[0];
            }
            if (!email && document.body) {
                const htmlMatch = document.body.innerHTML.match(/[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}/);
                if (htmlMatch) email = htmlMatch[0];
            }

            const chips = Array.from(document.querySelectorAll('[data-eventchip], [data-eventid]')).filter(el => {
                return el.getAttribute('data-eventid') && el.offsetParent !== null;
            });

            const seenIds = new Set();
            const results = [];

            for (const chip of chips) {
                const evId = chip.getAttribute('data-eventid');
                if (!evId || seenIds.has(evId)) continue;
                seenIds.add(evId);

                const rawText = (chip.getAttribute('aria-label') || chip.innerText || '').trim();
                if (!rawText) continue;

                if (/declined/i.test(rawText)) continue;

                let range = parseRange(rawText);
                let isAllDay = false;
                if (!range) {
                    isAllDay = true;
                    range = { start: 0, end: 1439 };
                }

                let title = rawText.split(/\\n|,/)[0].trim();
                const parts = rawText.split(',').map(p => p.trim()).filter(Boolean);
                if (parts.length >= 2 && parseRange(parts[0])) {
                    title = parts[1];
                } else {
                    const lines = (chip.innerText || '').split('\\n').map(l => l.trim()).filter(Boolean);
                    for (const line of lines) {
                        if (!parseRange(line) && !/^\\d{1,2}(:\\d{2})?\\s*(am|pm)?$/i.test(line)) {
                            title = line;
                            break;
                        }
                    }
                }

                let room = null;
                let joinURL = null;
                let notes = null;

                for (const part of parts) {
                    if (part.toLowerCase().startsWith('location:')) {
                        room = part.substring(9).trim();
                    }
                }

                try {
                    chip.click();
                    await sleep(180);
                    const dialog = document.querySelector('[role="dialog"]');
                    if (dialog) {
                        const links = Array.from(dialog.querySelectorAll('a[href]')).map(a => a.href);
                        for (const href of links) {
                            if (/meet\\.google\\.com|zoom\\.us|zoom\\.com|teams\\.microsoft\\.com|webex\\.com|tuple\\.app|around\\.co/i.test(href)) {
                                joinURL = href;
                                break;
                            }
                        }
                        const dialogLines = (dialog.innerText || '').split('\\n').map(l => l.trim()).filter(Boolean);
                        for (const dl of dialogLines) {
                            if (!room && /room|floor|bldg|building|hq|conf|office/i.test(dl) && dl !== title && dl.length < 90) {
                                room = dl;
                            }
                        }
                        const closeBtn = dialog.querySelector('[aria-label*="Close"], [data-idom-class*="close"]');
                        if (closeBtn) closeBtn.click();
                        else document.body.click();
                        await sleep(60);
                    }
                } catch (e) {}

                results.push({
                    id: evId,
                    title: title || '(No title)',
                    startMinutesFromMidnight: range.start,
                    endMinutesFromMidnight: range.end,
                    isAllDay: isAllDay,
                    room: room,
                    joinURL: joinURL,
                    notes: notes
                });
            }

            return JSON.stringify({ email: email, events: results });
        })();
        """

        do {
            guard let jsonStr = try await webView.callAsyncJavaScript(
                "return await " + js,
                arguments: [:],
                in: nil,
                contentWorld: .page
            ) as? String,
            let data = jsonStr.data(using: .utf8) else {
                return
            }

            let payload = try JSONDecoder().decode(ScrapedGooglePayload.self, from: data)
            if let email = payload.email, !email.isEmpty {
                self.connectedEmail = email
                self.defaults.set(email, forKey: emailKey)
                self.statusMessage = "Connected (\(email))"
            } else {
                self.statusMessage = "Connected to Google Calendar"
            }

            let cal = Calendar.current
            let startOfToday = cal.startOfDay(for: Date())
            let todayURL = Self.todayCalendarDayURL()

            // Verify the webView is actually on today's date path (not yesterday's)
            if let currentPath = webView.url?.path,
               currentPath.contains("/r/day/"),
               !currentPath.hasSuffix(todayURL.path) {
                webView.load(URLRequest(url: todayURL))
                return
            }

            var built: [MeetingEvent] = []
            for item in payload.events {
                let start = startOfToday.addingTimeInterval(TimeInterval(item.startMinutesFromMidnight * 60))
                let end = startOfToday.addingTimeInterval(TimeInterval(max(item.startMinutesFromMidnight + 15, item.endMinutesFromMidnight) * 60))
                let confURL = item.joinURL.flatMap(URL.init(string:))

                built.append(
                    MeetingEvent(
                        id: "gweb-\(Self.currentDayKey())-\(item.id)",
                        title: item.title,
                        startDate: start,
                        endDate: end,
                        isAllDay: item.isAllDay,
                        rawLocation: item.room,
                        rawNotes: item.notes,
                        eventURL: todayURL,
                        calendarTitle: connectedEmail ?? "Google Calendar",
                        calendarColor: NSColor.systemBlue,
                        sourceType: .googleOAuth,
                        conferenceURL: confURL
                    )
                )
            }

            self.lastSyncedDayKey = Self.currentDayKey()
            self.cachedEvents = built
            self.bannerLabel?.stringValue = "✓ Synced \(built.count) event(s) from \(connectedEmail ?? "Google Calendar")! Click Done to close."
            self.onEventsUpdated?()
        } catch {
            // Keep existing cached events if JS evaluation fails during page transition
        }
    }
}
