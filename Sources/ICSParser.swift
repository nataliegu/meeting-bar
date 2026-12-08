import Foundation
import AppKit

enum ICSParser {
    static func parseEvents(from icsContent: String, calendarTitle: String = "Google Calendar (iCal)", windowStart: Date, windowEnd: Date) -> [MeetingEvent] {
        // Unfold RFC 5545 folded lines (CRLF + space/tab or LF + space/tab)
        let unfolded = icsContent
            .replacingOccurrences(of: "\r\n ", with: "")
            .replacingOccurrences(of: "\r\n\t", with: "")
            .replacingOccurrences(of: "\n ", with: "")
            .replacingOccurrences(of: "\n\t", with: "")

        let lines = unfolded.components(separatedBy: .newlines)
        var events: [MeetingEvent] = []

        var inEvent = false
        var currentFields: [(key: String, params: [String: String], value: String)] = []

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line == "BEGIN:VEVENT" {
                inEvent = true
                currentFields = []
                continue
            }
            if line == "END:VEVENT" {
                if inEvent {
                    if let parsed = buildEvents(from: currentFields, calendarTitle: calendarTitle, windowStart: windowStart, windowEnd: windowEnd) {
                        events.append(contentsOf: parsed)
                    }
                }
                inEvent = false
                continue
            }
            if inEvent, let colonIndex = line.firstIndex(of: ":") {
                let left = String(line[..<colonIndex])
                let value = unescapeICS(String(line[line.index(after: colonIndex)...]))
                let parts = left.components(separatedBy: ";")
                let key = parts[0].uppercased()
                var params: [String: String] = [:]
                for part in parts.dropFirst() {
                    let kv = part.components(separatedBy: "=")
                    if kv.count == 2 {
                        params[kv[0].uppercased()] = kv[1]
                    }
                }
                currentFields.append((key: key, params: params, value: value))
            }
        }

        return events
    }

    private static func buildEvents(
        from fields: [(key: String, params: [String: String], value: String)],
        calendarTitle: String,
        windowStart: Date,
        windowEnd: Date
    ) -> [MeetingEvent]? {
        var uid = UUID().uuidString
        var summary = "(No title)"
        var location: String?
        var description: String?
        var url: URL?
        var status: String?
        var startDate: Date?
        var endDate: Date?
        var isAllDay = false

        for field in fields {
            switch field.key {
            case "UID":
                uid = field.value
            case "SUMMARY":
                if !field.value.isEmpty { summary = field.value }
            case "LOCATION":
                if !field.value.isEmpty { location = field.value }
            case "DESCRIPTION":
                if !field.value.isEmpty { description = field.value }
            case "URL":
                url = URL(string: field.value)
            case "STATUS":
                status = field.value.uppercased()
            case "DTSTART":
                let (date, allDay) = parseICSDate(field.value, params: field.params)
                startDate = date
                isAllDay = allDay
            case "DTEND":
                let (date, _) = parseICSDate(field.value, params: field.params)
                endDate = date
            default:
                break
            }
        }

        if status == "CANCELLED" {
            return nil
        }

        guard let start = startDate else { return nil }
        let end = endDate ?? start.addingTimeInterval(isAllDay ? 86400 : 3600)

        // Check if within window
        guard end > windowStart && start < windowEnd else {
            return nil
        }

        let event = MeetingEvent(
            id: "ics-\(uid)-\(Int(start.timeIntervalSince1970))",
            title: summary,
            startDate: start,
            endDate: end,
            isAllDay: isAllDay,
            rawLocation: location,
            rawNotes: description,
            eventURL: url,
            calendarTitle: calendarTitle,
            calendarColor: NSColor.systemBlue,
            sourceType: .googleICS,
            conferenceURL: nil
        )
        return [event]
    }

    private static func parseICSDate(_ raw: String, params: [String: String]) -> (Date?, Bool) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if params["VALUE"] == "DATE" || trimmed.count == 8 {
            let df = DateFormatter()
            df.dateFormat = "yyyyMMdd"
            df.timeZone = TimeZone.current
            return (df.date(from: trimmed), true)
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        if trimmed.hasSuffix("Z") {
            df.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            df.timeZone = TimeZone(secondsFromGMT: 0)
            return (df.date(from: trimmed), false)
        } else {
            df.dateFormat = "yyyyMMdd'T'HHmmss"
            if let tzName = params["TZID"], let tz = TimeZone(identifier: tzName) {
                df.timeZone = tz
            } else {
                df.timeZone = TimeZone.current
            }
            return (df.date(from: trimmed), false)
        }
    }

    private static func unescapeICS(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\,", with: ",")
            .replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }
}
