import Foundation
import AppKit

enum CalendarSourceType: String, Codable {
    case eventKit = "macOS Calendar"
    case googleOAuth = "Google API"
    case googleICS = "Google iCal"
}

struct CalendarInfo: Identifiable, Hashable {
    let id: String
    let title: String
    let color: NSColor
    let source: String
}

struct MeetingLinkInfo: Equatable {
    let url: URL
    let provider: String
    let iconName: String
}

struct MeetingEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let rawLocation: String?
    let rawNotes: String?
    let eventURL: URL?
    let calendarTitle: String
    let calendarColor: NSColor
    let sourceType: CalendarSourceType
    let conferenceURL: URL?

    var isHappeningNow: Bool {
        let now = Date()
        return startDate <= now && endDate > now
    }

    var isPast: Bool {
        endDate <= Date()
    }

    /// Detects the best video/meeting join link from conferenceURL, eventURL, location, or notes
    var joinLink: MeetingLinkInfo? {
        var candidates: [String] = []
        if let conf = conferenceURL?.absoluteString, !conf.isEmpty {
            candidates.append(conf)
        }
        if let loc = rawLocation, !loc.isEmpty {
            candidates.append(loc)
        }
        if let urlStr = eventURL?.absoluteString, !urlStr.isEmpty {
            candidates.append(urlStr)
        }
        if let notes = rawNotes, !notes.isEmpty {
            candidates.append(notes)
        }

        let fullText = candidates.joined(separator: "\n")
        let urls = Self.extractURLs(from: fullText)

        // First pass: known meeting providers
        for url in urls {
            if let info = Self.classifyMeetingURL(url, requireKnownProvider: true) {
                return info
            }
        }

        // Second pass: if conferenceURL or location explicitly is a URL, use it
        if let conf = conferenceURL, let info = Self.classifyMeetingURL(conf, requireKnownProvider: false) {
            return info
        }
        if let loc = rawLocation, let locURL = Self.extractURLs(from: loc).first,
           let info = Self.classifyMeetingURL(locURL, requireKnownProvider: false) {
            return info
        }

        return nil
    }

    /// Extracts physical room or clean location text (excluding raw join URLs)
    var roomDisplay: String? {
        // Also check notes for "Room:" or similar if location is just a URL
        if let loc = rawLocation?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty {
            // Remove URLs from location string
            var cleaned = loc
            for url in Self.extractURLs(from: loc) {
                cleaned = cleaned.replacingOccurrences(of: url.absoluteString, with: "")
            }
            cleaned = cleaned
                .replacingOccurrences(of: "()", with: "")
                .replacingOccurrences(of: "[]", with: "")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-•,;:|")))

            if !cleaned.isEmpty {
                return cleaned
            }
        }
        return nil
    }

    /// Clean notes snippet without huge boilerplate blocks
    var cleanNotesPreview: String? {
        guard let notes = rawNotes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty else {
            return nil
        }
        // Strip HTML tags if present (Google Calendar often includes <a> or <br>)
        let withoutHTML = notes
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return withoutHTML.isEmpty ? nil : withoutHTML
    }

    private static func extractURLs(from text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return detector.matches(in: text, options: [], range: range).compactMap { $0.url }
    }

    private static func classifyMeetingURL(_ url: URL, requireKnownProvider: Bool) -> MeetingLinkInfo? {
        guard let host = url.host?.lowercased() else { return nil }
        let path = url.path.lowercased()

        if host.contains("meet.google.com") {
            return MeetingLinkInfo(url: url, provider: "Google Meet", iconName: "video.fill")
        }
        if host.contains("zoom.us") || host.contains("zoom.com") {
            return MeetingLinkInfo(url: url, provider: "Zoom", iconName: "video.fill")
        }
        if host.contains("teams.microsoft.com") || host.contains("teams.live.com") {
            return MeetingLinkInfo(url: url, provider: "Microsoft Teams", iconName: "video.fill")
        }
        if host.contains("webex.com") {
            return MeetingLinkInfo(url: url, provider: "Webex", iconName: "video.fill")
        }
        if host.contains("tuple.app") {
            return MeetingLinkInfo(url: url, provider: "Tuple", iconName: "video.fill")
        }
        if host.contains("around.co") {
            return MeetingLinkInfo(url: url, provider: "Around", iconName: "video.fill")
        }
        if host.contains("chime.aws") {
            return MeetingLinkInfo(url: url, provider: "Amazon Chime", iconName: "video.fill")
        }
        if host.contains("app.slack.com") && path.contains("huddle") {
            return MeetingLinkInfo(url: url, provider: "Slack Huddle", iconName: "headphones")
        }
        if host.contains("whereby.com") {
            return MeetingLinkInfo(url: url, provider: "Whereby", iconName: "video.fill")
        }

        if !requireKnownProvider && (url.scheme == "https" || url.scheme == "http") {
            // Skip plain Google Calendar event viewer links unless nothing else is available
            if host.contains("calendar.google.com") && path.contains("/event") {
                return nil
            }
            return MeetingLinkInfo(url: url, provider: "Meeting Link", iconName: "link")
        }
        return nil
    }
}
