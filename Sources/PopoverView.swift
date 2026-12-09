import SwiftUI
import AppKit

struct PopoverView: View {
    @ObservedObject var manager: CalendarManager
    @ObservedObject var googleOAuth: GoogleOAuthProvider
    @ObservedObject var googleWebSession: GoogleWebSessionProvider

    @State private var showFullSchedule: Bool = true
    @State private var showPastMeetings: Bool = false
    @State private var selectedTab: Tab = .schedule
    @State private var expandedMeetingID: String?
    @State private var copiedBadgeText: String?

    enum Tab {
        case schedule
        case settings
    }

    init(manager: CalendarManager) {
        self.manager = manager
        self.googleOAuth = manager.googleOAuth
        self.googleWebSession = manager.googleWebSession
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider()

            if selectedTab == .schedule {
                scheduleContent
            } else {
                settingsContent
            }

            Divider()

            footerBar
        }
        .frame(width: 390)
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.todayHeaderFormatter.string(from: Date()))
                    .font(.system(size: 14, weight: .semibold))
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                    Text(statusSubtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            if let copied = copiedBadgeText {
                Text(copied)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.green)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(0.12))
                    .cornerRadius(4)
                    .transition(.opacity)
            }

            Button {
                Task { await manager.refreshAll() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
                    .rotationEffect(.degrees(manager.isRefreshing ? 360 : 0))
            }
            .buttonStyle(.borderless)
            .help("Refresh Calendars")

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    selectedTab = (selectedTab == .schedule) ? .settings : .schedule
                }
            } label: {
                Image(systemName: selectedTab == .settings ? "calendar" : "gearshape.fill")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(.borderless)
            .help(selectedTab == .settings ? "Back to Schedule" : "Calendar & Source Settings")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var statusDotColor: Color {
        if manager.eventKitAuthorized || manager.isAnyGoogleConnected {
            return .green
        }
        return .orange
    }

    private var statusSubtitle: String {
        var sources: [String] = []
        if let email = googleWebSession.connectedEmail, googleWebSession.isConnected {
            sources.append("Google (\(email))")
        } else if googleWebSession.isConnected {
            sources.append("Google Account")
        }
        if googleOAuth.isConnected { sources.append("Google API") }
        if !manager.googleICSURL.isEmpty { sources.append("Google iCal") }
        if manager.eventKitAuthorized { sources.append("macOS Calendar") }
        if sources.isEmpty { return "No calendar connected" }
        return sources.joined(separator: " + ")
    }

    // MARK: - Main Schedule Tab

    private var scheduleContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Prominent Google Account & macOS Calendar connection bar whenever Google is not connected yet
                if !manager.isAnyGoogleConnected {
                    connectGoogleBannerCard
                } else if !manager.eventKitAuthorized && !manager.isAnyGoogleConnected {
                    permissionCalloutCard
                }

                // Featured Next / Current Meeting Card
                if let featured = manager.featuredMeeting {
                    featuredMeetingCard(featured)

                    // If featured is currently in progress, also show a compact pill for the next meeting after it
                    if featured.isHappeningNow, let upNext = manager.nextUpcomingAfterCurrent {
                        upNextBanner(upNext)
                    }
                } else {
                    noUpcomingMeetingCard
                }

                // Toggleable "Rest of the schedule for the day"
                todaysScheduleSection
            }
            .padding(14)
        }
        .frame(maxHeight: 490)
    }

    private var connectGoogleBannerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .foregroundColor(.accentColor)
                    .font(.system(size: 16, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Connect Your Google Account")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Sign in once to pull your Google Calendar meetings, rooms & Meet/Zoom links.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }

            HStack(spacing: 8) {
                Button {
                    googleWebSession.openSignInWindow()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "globe")
                        Text("Sign in with Google")
                            .fontWeight(.semibold)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                if !manager.eventKitAuthorized {
                    Button("Grant macOS Calendar") {
                        Task { await manager.requestEventKitAccessAndRefresh() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button("More Options…") {
                    selectedTab = .settings
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.1))
        .cornerRadius(10)
    }

    private var permissionCalloutCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "calendar.badge.exclamationmark")
                    .foregroundColor(.orange)
                    .font(.system(size: 16))
                Text("Connect Your Calendar")
                    .font(.system(size: 13, weight: .semibold))
            }
            Text("Grant access to macOS Calendar or connect Google Calendar directly in Settings.")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            HStack(spacing: 8) {
                Button("Grant macOS Calendar Access") {
                    Task { await manager.requestEventKitAccessAndRefresh() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Open Settings") {
                    selectedTab = .settings
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1))
        .cornerRadius(10)
    }

    private func featuredMeetingCard(_ meeting: MeetingEvent) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Top badge row
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(meeting.isHappeningNow ? Color.green : Color.accentColor)
                        .frame(width: 7, height: 7)
                    Text(meeting.isHappeningNow ? "HAPPENING NOW" : "NEXT MEETING")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(meeting.isHappeningNow ? .green : .accentColor)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background((meeting.isHappeningNow ? Color.green : Color.accentColor).opacity(0.14))
                .cornerRadius(6)

                Spacer()

                Text(CalendarManager.relativeBadgeText(for: meeting))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(meeting.isHappeningNow ? .green : .primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07))
                    .cornerRadius(6)
            }

            // Title & Time
            VStack(alignment: .leading, spacing: 4) {
                Text(meeting.title)
                    .font(.system(size: 16, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Text(Self.formatTimeRange(start: meeting.startDate, end: meeting.endDate))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)

                    Text("•")
                        .foregroundColor(.secondary)

                    Circle()
                        .fill(Color(nsColor: meeting.calendarColor))
                        .frame(width: 7, height: 7)
                    Text(meeting.calendarTitle)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

            Divider()

            // Room / Location row
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(meeting.roomDisplay != nil ? .orange : .secondary)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Room / Location")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                    if let room = meeting.roomDisplay {
                        Text(room)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.primary)
                            .textSelection(.enabled)
                    } else {
                        Text(meeting.joinLink != nil ? "Online only (no physical room listed)" : "No room specified")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                if let room = meeting.roomDisplay {
                    Button {
                        copyToClipboard(room, label: "Room copied")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .help("Copy Room")
                }
            }

            // Joining Link Action Area
            if let linkInfo = meeting.joinLink {
                HStack(spacing: 8) {
                    Button {
                        NSWorkspace.shared.open(linkInfo.url)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: linkInfo.iconName)
                                .font(.system(size: 12, weight: .semibold))
                            Text("Join \(linkInfo.provider)")
                                .font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(Color.accentColor)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)

                    Button {
                        copyToClipboard(linkInfo.url.absoluteString, label: "Link copied")
                    } label: {
                        Image(systemName: "link")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 32, height: 32)
                            .background(Color.primary.opacity(0.08))
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                    .help("Copy Joining Link: \(linkInfo.url.absoluteString)")
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "video.slash")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Text("No video joining link found in invite")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
            }

            // Optional Notes preview
            if let notes = meeting.cleanNotesPreview {
                DisclosureGroup("Meeting Notes / Description") {
                    ScrollView {
                        Text(notes)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(.top, 4)
                    }
                    .frame(maxHeight: 90)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(NSColor.controlBackgroundColor))
                .shadow(color: Color.black.opacity(0.06), radius: 4, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(meeting.isHappeningNow ? Color.green.opacity(0.45) : Color.accentColor.opacity(0.3), lineWidth: 1)
        )
    }

    private func upNextBanner(_ nextMeeting: MeetingEvent) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "forward.frame.fill")
                .font(.system(size: 11))
                .foregroundColor(.accentColor)
            Text("Up Next:")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
            Text(nextMeeting.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            Spacer()
            Text(CalendarManager.relativeBadgeText(for: nextMeeting))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.accentColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.accentColor.opacity(0.08))
        .cornerRadius(8)
    }

    private var noUpcomingMeetingCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 24))
                .foregroundColor(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("You're all clear!")
                    .font(.system(size: 14, weight: .semibold))
                Text("No more upcoming meetings on your schedule today.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(10)
    }

    // MARK: - Today's Schedule Section

    private var todaysScheduleSection: some View {
        let allToday = manager.todaysMeetings
        let visibleMeetings = allToday.filter { showPastMeetings || !$0.isPast }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showFullSchedule.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showFullSchedule ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                        Text("TODAY'S SCHEDULE (\(visibleMeetings.count))")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()

                if showFullSchedule && allToday.contains(where: { $0.isPast }) {
                    Button {
                        withAnimation { showPastMeetings.toggle() }
                    } label: {
                        Text(showPastMeetings ? "Hide Earlier" : "Show Earlier")
                            .font(.system(size: 11))
                            .foregroundColor(.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }

            if showFullSchedule {
                if visibleMeetings.isEmpty {
                    Text("No meetings left for today.")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 6) {
                        ForEach(visibleMeetings) { meeting in
                            scheduleRow(meeting)
                        }
                    }
                }
            }
        }
    }

    private func scheduleRow(_ meeting: MeetingEvent) -> some View {
        let isExpanded = expandedMeetingID == meeting.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(Color(nsColor: meeting.calendarColor))
                    .frame(width: 3, height: 30)
                    .cornerRadius(1.5)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(meeting.title)
                            .font(.system(size: 12, weight: meeting.isHappeningNow ? .bold : .medium))
                            .foregroundColor(meeting.isPast ? .secondary : .primary)
                            .strikethrough(meeting.isPast, color: .secondary)
                            .lineLimit(1)

                        if meeting.isHappeningNow {
                            Text("NOW")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.2))
                                .foregroundColor(.green)
                                .cornerRadius(4)
                        }
                    }

                    HStack(spacing: 6) {
                        Text( meeting.isAllDay ? "All Day" : Self.formatTimeRange(start: meeting.startDate, end: meeting.endDate) )
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)

                        if let room = meeting.roomDisplay {
                            Text("• \(room)")
                                .font(.system(size: 11))
                                .foregroundColor(.orange)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer()

                if let linkInfo = meeting.joinLink, !meeting.isPast {
                    Button {
                        NSWorkspace.shared.open(linkInfo.url)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: linkInfo.iconName)
                                .font(.system(size: 10))
                            Text("Join")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.15))
                        .foregroundColor(.accentColor)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .help("Join via \(linkInfo.provider)")
                }

                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.15)) {
                    expandedMeetingID = isExpanded ? nil : meeting.id
                }
            }

            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Text("Room:")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                        Text(meeting.roomDisplay ?? "None listed")
                            .font(.system(size: 11))
                            .textSelection(.enabled)
                        Spacer()
                        if let room = meeting.roomDisplay {
                            Button("Copy") {
                                copyToClipboard(room, label: "Room copied")
                            }
                            .font(.system(size: 10))
                            .buttonStyle(.borderless)
                        }
                    }

                    if let linkInfo = meeting.joinLink {
                        HStack(spacing: 6) {
                            Image(systemName: "link")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Text("\(linkInfo.provider):")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.secondary)
                            Button(linkInfo.url.host ?? "Open Link") {
                                NSWorkspace.shared.open(linkInfo.url)
                            }
                            .font(.system(size: 11))
                            .buttonStyle(.link)
                            Spacer()
                            Button("Copy Link") {
                                copyToClipboard(linkInfo.url.absoluteString, label: "Link copied")
                            }
                            .font(.system(size: 10))
                            .buttonStyle(.borderless)
                        }
                    }

                    if let notes = meeting.cleanNotesPreview {
                        Text(notes)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(4)
                            .textSelection(.enabled)
                    }
                }
                .padding(.leading, 11)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(NSColor.controlBackgroundColor).opacity(meeting.isPast ? 0.55 : 1.0))
        .cornerRadius(8)
    }

    // MARK: - Settings Tab (macOS EventKit + Direct Google Calendar)

    private var settingsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // 1. Direct 1-Click Google Account Sign-In
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "person.badge.key.fill")
                            .foregroundColor(.accentColor)
                        Text("1. Google Account (Direct Sign-In)")
                            .font(.system(size: 13, weight: .bold))
                        Spacer()
                        Text(googleWebSession.isConnected ? (googleWebSession.connectedEmail ?? "Connected") : "Not Connected")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(googleWebSession.isConnected ? .green : .orange)
                    }

                    Text("Sign into your Google Account directly in MeetingBar (works with personal Gmail and corporate Google Workspace / Okta SSO):")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    HStack(spacing: 8) {
                        Button {
                            googleWebSession.openSignInWindow()
                        } label: {
                            Label(
                                googleWebSession.isConnected ? "Open / Switch Google Account" : "Sign in with Google Account",
                                systemImage: "globe"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        if googleWebSession.isConnected {
                            Button("Sync Now") {
                                Task {
                                    await googleWebSession.syncEventsFromWebView(forceNavigateToToday: true)
                                    await manager.refreshAll()
                                }
                            }
                            .controlSize(.small)

                            Button("Disconnect") {
                                googleWebSession.disconnect()
                                Task { await manager.refreshAll() }
                            }
                            .controlSize(.small)
                        }
                    }
                }

                Divider()

                // 2. macOS Calendar (EventKit)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "apple.logo")
                        Text("2. macOS Calendar (EventKit)")
                            .font(.system(size: 13, weight: .bold))
                        Spacer()
                        Text(manager.eventKitAuthorized ? "Connected" : "Not Connected")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(manager.eventKitAuthorized ? .green : .orange)
                    }

                    if !manager.eventKitAuthorized {
                        Text(manager.eventKitAuthStatusText)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        HStack {
                            Button("Request Access") {
                                Task { await manager.requestEventKitAccessAndRefresh() }
                            }
                            .controlSize(.small)

                            Button("Open System Settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .controlSize(.small)
                        }
                    } else if !manager.availableCalendars.isEmpty {
                        Text("Select which calendars appear in MeetingBar:")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)

                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(manager.availableCalendars) { cal in
                                HStack(spacing: 8) {
                                    Toggle(isOn: Binding(
                                        get: { !manager.disabledCalendarIDs.contains(cal.id) },
                                        set: { _ in manager.toggleCalendar(cal.id) }
                                    )) {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(Color(nsColor: cal.color))
                                                .frame(width: 8, height: 8)
                                            Text(cal.title)
                                                .font(.system(size: 12))
                                            Text("(\(cal.source))")
                                                .font(.system(size: 10))
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    .toggleStyle(.checkbox)
                                }
                            }
                        }
                        .padding(8)
                        .background(Color(NSColor.controlBackgroundColor))
                        .cornerRadius(8)
                    }
                }

                Divider()

                // 2. Direct Google Calendar via Secret iCal (.ics) URL
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "globe")
                        Text("2. Google Calendar Direct (Secret iCal URL)")
                            .font(.system(size: 13, weight: .bold))
                    }
                    Text("Fastest direct Google Calendar link (no OAuth project needed): In Google Calendar Web → Settings → select your calendar → Integrate calendar → copy 'Secret address in iCal format'.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    HStack(spacing: 6) {
                        TextField("https://calendar.google.com/calendar/ical/.../basic.ics", text: $manager.googleICSURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))

                        Button("Sync") {
                            Task { await manager.refreshAll() }
                        }
                        .controlSize(.small)
                    }
                }

                Divider()

                // 3. Direct Google Calendar OAuth 2.0 API
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "key.fill")
                        Text("3. Google Calendar API (OAuth 2.0)")
                            .font(.system(size: 13, weight: .bold))
                        Spacer()
                        if googleOAuth.isConnected {
                            Text(googleOAuth.userEmail ?? "Connected")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.green)
                        }
                    }

                    Text("Connect directly via Google Cloud OAuth Desktop Client ID:")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    TextField("Google OAuth Client ID (e.g. xxx.apps.googleusercontent.com)", text: Binding(
                        get: { googleOAuth.clientId },
                        set: { googleOAuth.clientId = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))

                    SecureField("Client Secret (if required by your Desktop OAuth client)", text: Binding(
                        get: { googleOAuth.clientSecret },
                        set: { googleOAuth.clientSecret = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))

                    if let err = googleOAuth.authError {
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundColor(.red)
                    }

                    HStack {
                        if googleOAuth.isConnected {
                            Button("Disconnect Google OAuth") {
                                googleOAuth.disconnect()
                                Task { await manager.refreshAll() }
                            }
                            .controlSize(.small)
                        } else {
                            Button(googleOAuth.isAuthenticating ? "Waiting for Browser..." : "Sign in with Google") {
                                googleOAuth.startOAuthFlow {
                                    Task { await manager.refreshAll() }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(googleOAuth.isAuthenticating)
                        }
                    }
                }

                Divider()

                // 4. Display Preferences
                VStack(alignment: .leading, spacing: 8) {
                    Text("Display Preferences")
                        .font(.system(size: 13, weight: .bold))

                    Toggle("Include all-day events in schedule", isOn: $manager.showAllDayEvents)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))

                    HStack {
                        Text("Menu bar title max length:")
                            .font(.system(size: 12))
                        Stepper("\(manager.maxMenuBarTitleLength) chars", value: $manager.maxMenuBarTitleLength, in: 10...45, step: 2)
                            .font(.system(size: 12))
                    }

                    HStack {
                        Text("Menu bar icon:")
                            .font(.system(size: 12))
                        Picker("", selection: $manager.preferredMenuBarIcon) {
                            Label("Auto (Calendar / Video)", systemImage: "calendar.badge.clock").tag("auto")
                            Label("Video Camera", systemImage: "video.fill").tag("video.fill")
                            Label("Calendar", systemImage: "calendar").tag("calendar")
                            Label("Clock", systemImage: "clock.fill").tag("clock.fill")
                            Label("Bell", systemImage: "bell.fill").tag("bell.fill")
                        }
                        .labelsHidden()
                        .frame(width: 190)
                    }
                }
            }
            .padding(14)
        }
        .frame(maxHeight: 490)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Button {
                if let calAppURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
                    NSWorkspace.shared.open(calAppURL)
                }
            } label: {
                Label("Open Calendar", systemImage: "calendar")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)

            Spacer()

            if let updated = manager.lastUpdated {
                Text("Updated \(Self.shortTimeFormatter.string(from: updated))")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Text("Quit")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - Utilities

    private func copyToClipboard(_ text: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation {
            copiedBadgeText = label
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation {
                copiedBadgeText = nil
            }
        }
    }

    private static let todayHeaderFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "EEEE, MMM d"
        return df
    }()

    private static let shortTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()

    static func formatTimeRange(start: Date, end: Date) -> String {
        "\(shortTimeFormatter.string(from: start)) – \(shortTimeFormatter.string(from: end))"
    }
}
