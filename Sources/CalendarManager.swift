import Foundation
import EventKit
import AppKit
import Combine

@MainActor
final class CalendarManager: ObservableObject {
    @Published var events: [MeetingEvent] = []
    @Published var availableCalendars: [CalendarInfo] = []
    @Published var disabledCalendarIDs: Set<String> = []
    @Published var eventKitAuthorized: Bool = false
    @Published var eventKitAuthStatusText: String = "Checking..."
    @Published var isRefreshing: Bool = false
    @Published var lastUpdated: Date?

    @Published var googleICSURL: String {
        didSet {
            UserDefaults.standard.set(googleICSURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "google_ics_url")
        }
    }

    @Published var showAllDayEvents: Bool {
        didSet {
            UserDefaults.standard.set(showAllDayEvents, forKey: "show_all_day_events")
            Task { await refreshAll() }
        }
    }

    @Published var maxMenuBarTitleLength: Int {
        didSet {
            UserDefaults.standard.set(maxMenuBarTitleLength, forKey: "max_menubar_title_length")
            onMenuBarUpdate?()
        }
    }

    @Published var preferredMenuBarIcon: String {
        didSet {
            UserDefaults.standard.set(preferredMenuBarIcon, forKey: "preferred_menubar_icon")
            onMenuBarUpdate?()
        }
    }

    let googleOAuth = GoogleOAuthProvider()
    let googleWebSession = GoogleWebSessionProvider()
    var onMenuBarUpdate: (() -> Void)?

    private let eventStore = EKEventStore()
    private var refreshTimer: Timer?
    private let disabledCalendarsKey = "disabled_calendar_ids"

    init() {
        self.googleICSURL = UserDefaults.standard.string(forKey: "google_ics_url") ?? ""
        self.showAllDayEvents = UserDefaults.standard.object(forKey: "show_all_day_events") as? Bool ?? false
        let savedLen = UserDefaults.standard.integer(forKey: "max_menubar_title_length")
        self.maxMenuBarTitleLength = savedLen > 0 ? savedLen : 22
        self.preferredMenuBarIcon = UserDefaults.standard.string(forKey: "preferred_menubar_icon") ?? "auto"

        if let savedDisabled = UserDefaults.standard.stringArray(forKey: disabledCalendarsKey) {
            self.disabledCalendarIDs = Set(savedDisabled)
        }

        googleWebSession.onEventsUpdated = { [weak self] in
            guard let self = self else { return }
            Task { @MainActor in
                await self.refreshAll()
            }
        }

        setupNotifications()
        startTimer()

        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .fullAccess {
            eventKitAuthorized = true
            eventKitAuthStatusText = "Connected"
        }

        Task {
            await refreshAll()
            if status == .notDetermined {
                await requestEventKitAccessAndRefresh()
            }
        }
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: eventStore,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                await self.refreshAll()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                await self.refreshAll()
            }
        }

        NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                await self.refreshAll()
            }
        }
    }

    private func startTimer() {
        // Tick every 20 seconds so countdowns in the menu bar stay fresh
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                self.onMenuBarUpdate?()
                // Full calendar re-fetch every 3 minutes or if never updated
                if let last = self.lastUpdated, Date().timeIntervalSince(last) < 180 {
                    return
                }
                await self.refreshAll()
            }
        }
    }

    func requestEventKitAccessAndRefresh() async {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .authorized:
            eventKitAuthorized = true
            eventKitAuthStatusText = "Connected"
        case .notDetermined:
            do {
                let granted: Bool
                if #available(macOS 14.0, *) {
                    granted = try await eventStore.requestFullAccessToEvents()
                } else {
                    granted = try await eventStore.requestAccess(to: .event)
                }
                eventKitAuthorized = granted
                eventKitAuthStatusText = granted ? "Connected" : "Permission Denied"
            } catch {
                eventKitAuthorized = false
                eventKitAuthStatusText = "Error: \(error.localizedDescription)"
            }
        case .denied, .restricted:
            eventKitAuthorized = false
            eventKitAuthStatusText = "Denied (Enable in System Settings → Privacy & Security → Calendars)"
        case .writeOnly:
            eventKitAuthorized = false
            eventKitAuthStatusText = "Write-only (Grant Full Access in System Settings)"
        @unknown default:
            eventKitAuthorized = false
            eventKitAuthStatusText = "Unknown"
        }

        await refreshAll()
    }

    func toggleCalendar(_ id: String) {
        if disabledCalendarIDs.contains(id) {
            disabledCalendarIDs.remove(id)
        } else {
            disabledCalendarIDs.insert(id)
        }
        UserDefaults.standard.set(Array(disabledCalendarIDs), forKey: disabledCalendarsKey)
        Task { await refreshAll() }
    }

    func refreshAll() async {
        isRefreshing = true
        defer {
            isRefreshing = false
            lastUpdated = Date()
            onMenuBarUpdate?()
        }

        let cal = Calendar.current
        let now = Date()
        let startOfToday = cal.startOfDay(for: now)
        // Look ahead until end of tomorrow so late-night users still see their next meeting
        let endOfWindow = cal.date(byAdding: .day, value: 2, to: startOfToday) ?? now.addingTimeInterval(86400 * 2)

        var combined: [MeetingEvent] = []

        // 1. Fetch from macOS EventKit
        if eventKitAuthorized {
            let ekCalendars = eventStore.calendars(for: .event)
            self.availableCalendars = ekCalendars.map {
                CalendarInfo(
                    id: $0.calendarIdentifier,
                    title: $0.title,
                    color: $0.color ?? NSColor.systemBlue,
                    source: $0.source.title
                )
            }.sorted { "\($0.source)-\($0.title)" < "\($1.source)-\($1.title)" }

            let activeCalendars = ekCalendars.filter { !disabledCalendarIDs.contains($0.calendarIdentifier) }
            if !activeCalendars.isEmpty {
                let predicate = eventStore.predicateForEvents(
                    withStart: startOfToday,
                    end: endOfWindow,
                    calendars: activeCalendars
                )
                let ekEvents = eventStore.events(matching: predicate)
                for ek in ekEvents {
                    if ek.status == .canceled { continue }
                    // Check if current user declined
                    if let attendees = ek.attendees,
                       attendees.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) {
                        continue
                    }

                    let event = MeetingEvent(
                        id: "ek-\(ek.calendarItemIdentifier)-\(Int(ek.startDate.timeIntervalSince1970))",
                        title: ek.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? ek.title! : "(No title)",
                        startDate: ek.startDate,
                        endDate: ek.endDate,
                        isAllDay: ek.isAllDay,
                        rawLocation: ek.location,
                        rawNotes: ek.notes,
                        eventURL: ek.url,
                        calendarTitle: ek.calendar.title,
                        calendarColor: ek.calendar.color ?? NSColor.systemGreen,
                        sourceType: .eventKit,
                        conferenceURL: nil
                    )
                    combined.append(event)
                }
            }
        }

        // 2. Fetch from Built-in Google Account Web Session if connected
        if googleWebSession.isConnected {
            let webEvents = await googleWebSession.fetchEvents()
            combined.append(contentsOf: webEvents)
        }

        // 3. Fetch from Google Calendar OAuth API if connected
        if googleOAuth.isConnected {
            let gEvents = await googleOAuth.fetchEvents(from: startOfToday, to: endOfWindow)
            combined.append(contentsOf: gEvents)
        }

        // 3. Fetch from Google Calendar Secret iCal (.ics) URL if configured
        let trimmedICS = googleICSURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedICS.isEmpty, let url = URL(string: trimmedICS) {
            if let (data, _) = try? await URLSession.shared.data(from: url),
               let content = String(data: data, encoding: .utf8) {
                let icsEvents = ICSParser.parseEvents(
                    from: content,
                    calendarTitle: "Google Calendar (iCal)",
                    windowStart: startOfToday,
                    windowEnd: endOfWindow
                )
                combined.append(contentsOf: icsEvents)
            }
        }

        // Filter all-day events unless enabled
        let filtered = combined.filter { showAllDayEvents || !$0.isAllDay }

        // Deduplicate by normalized title + start timestamp
        var dedupedByKey: [String: MeetingEvent] = [:]
        for ev in filtered {
            let key = "\(ev.title.lowercased().trimmingCharacters(in: .whitespaces))|\(Int(ev.startDate.timeIntervalSince1970))"
            if let existing = dedupedByKey[key] {
                // Prefer the one with a join link or room
                if existing.joinLink == nil && ev.joinLink != nil {
                    dedupedByKey[key] = ev
                }
            } else {
                dedupedByKey[key] = ev
            }
        }

        self.events = dedupedByKey.values.sorted {
            if $0.startDate == $1.startDate {
                return $0.endDate < $1.endDate
            }
            return $0.startDate < $1.startDate
        }
    }

    // MARK: - Computed Schedule Helpers

    /// Meetings occurring today
    var todaysMeetings: [MeetingEvent] {
        let cal = Calendar.current
        return events.filter { cal.isDateInToday($0.startDate) || ($0.startDate < Date() && $0.endDate > cal.startOfDay(for: Date())) }
    }

    /// The primary meeting to feature in the menu bar and hero card:
    /// - If a meeting starts within the next 10 minutes, prioritize that upcoming meeting.
    /// - Otherwise if a timed meeting is currently in progress, show that in-progress meeting.
    /// - Otherwise show the next upcoming non-all-day meeting today (or tomorrow if none left today).
    var featuredMeeting: MeetingEvent? {
        let now = Date()
        let timedEvents = events.filter { !$0.isAllDay && $0.endDate > now }

        let nextUpcoming = timedEvents.first { $0.startDate > now }
        let currentActive = timedEvents.first { $0.startDate <= now && $0.endDate > now }

        if let upcoming = nextUpcoming, upcoming.startDate.timeIntervalSince(now) <= 10 * 60 {
            return upcoming
        }
        if let active = currentActive {
            return active
        }
        return nextUpcoming
    }

    /// The strictly next upcoming meeting after `now` (if `featuredMeeting` is currently in progress)
    var nextUpcomingAfterCurrent: MeetingEvent? {
        let now = Date()
        guard let featured = featuredMeeting else { return nil }
        return events.first { !$0.isAllDay && $0.startDate > now && $0.id != featured.id }
    }

    var isAnyGoogleConnected: Bool {
        googleWebSession.isConnected || googleOAuth.isConnected || !googleICSURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Formatted string for the macOS Menu Bar
    var menuBarTitle: String {
        guard let meeting = featuredMeeting else {
            if !eventKitAuthorized && !isAnyGoogleConnected {
                return "Connect Calendar"
            }
            return "No upcoming meetings"
        }

        let shortTitle = truncateTitle(meeting.title, maxLength: maxMenuBarTitleLength)
        let now = Date()

        if meeting.isHappeningNow {
            let minsLeft = max(1, Int(ceil(meeting.endDate.timeIntervalSince(now) / 60.0)))
            return "\(shortTitle) • \( Self.formatDurationShort(minutes: minsLeft) ) left"
        } else {
            let minsUntil = max(0, Int(ceil(meeting.startDate.timeIntervalSince(now) / 60.0)))
            if minsUntil == 0 {
                return "\(shortTitle) • Now"
            }
            return "\(shortTitle) • in \( Self.formatDurationShort(minutes: minsUntil) )"
        }
    }

    var menuBarIconName: String {
        if preferredMenuBarIcon != "auto" {
            return preferredMenuBarIcon
        }
        guard let meeting = featuredMeeting else {
            return "calendar"
        }
        let now = Date()
        let minsUntil = meeting.startDate.timeIntervalSince(now) / 60.0
        if meeting.isHappeningNow || (minsUntil >= 0 && minsUntil <= 5) {
            return "video.badge.checkmark"
        }
        return "calendar.badge.clock"
    }

    private func truncateTitle(_ title: String, maxLength: Int) -> String {
        if title.count <= maxLength { return title }
        let idx = title.index(title.startIndex, offsetBy: maxLength)
        return String(title[..<idx]).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func formatDurationShort(minutes: Int) -> String {
        if minutes < 60 {
            return "\(minutes)m"
        }
        let hours = minutes / 60
        let rem = minutes % 60
        if rem == 0 {
            return "\(hours)h"
        }
        return "\(hours)h \(rem)m"
    }

    static func relativeBadgeText(for meeting: MeetingEvent, now: Date = Date()) -> String {
        if meeting.isAllDay {
            return "All Day"
        }
        if meeting.endDate <= now {
            return "Ended"
        }
        if meeting.startDate <= now && meeting.endDate > now {
            let minsLeft = max(1, Int(ceil(meeting.endDate.timeIntervalSince(now) / 60.0)))
            return "Now • \(formatDurationShort(minutes: minsLeft)) left"
        }
        let minsUntil = max(1, Int(ceil(meeting.startDate.timeIntervalSince(now) / 60.0)))
        if !Calendar.current.isDateInToday(meeting.startDate) {
            return "Tomorrow • in \(formatDurationShort(minutes: minsUntil))"
        }
        return "Starts in \(formatDurationShort(minutes: minsUntil))"
    }
}
