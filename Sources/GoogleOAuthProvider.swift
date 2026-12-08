import Foundation
import AppKit
import Network
import CryptoKit

@MainActor
final class GoogleOAuthProvider: ObservableObject {
    @Published var isConnected: Bool = false
    @Published var isAuthenticating: Bool = false
    @Published var userEmail: String?
    @Published var authError: String?

    private let defaults = UserDefaults.standard
    private let clientIdKey = "google_oauth_client_id"
    private let clientSecretKey = "google_oauth_client_secret"
    private let accessTokenKey = "google_oauth_access_token"
    private let refreshTokenKey = "google_oauth_refresh_token"
    private let tokenExpiryKey = "google_oauth_token_expiry"
    private let userEmailKey = "google_oauth_user_email"

    private var listener: NWListener?

    var clientId: String {
        get { defaults.string(forKey: clientIdKey) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: clientIdKey) }
    }

    var clientSecret: String {
        get { defaults.string(forKey: clientSecretKey) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: clientSecretKey) }
    }

    init() {
        let token = defaults.string(forKey: accessTokenKey) ?? ""
        let refresh = defaults.string(forKey: refreshTokenKey) ?? ""
        self.isConnected = !token.isEmpty || !refresh.isEmpty
        self.userEmail = defaults.string(forKey: userEmailKey)
    }

    func disconnect() {
        defaults.removeObject(forKey: accessTokenKey)
        defaults.removeObject(forKey: refreshTokenKey)
        defaults.removeObject(forKey: tokenExpiryKey)
        defaults.removeObject(forKey: userEmailKey)
        isConnected = false
        userEmail = nil
        authError = nil
    }

    func startOAuthFlow(onSuccess: @escaping () -> Void) {
        let cid = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cid.isEmpty else {
            authError = "Please enter your Google OAuth Client ID first."
            return
        }

        authError = nil
        isAuthenticating = true
        listener?.cancel()

        let verifier = Self.generateCodeVerifier()
        let challenge = Self.codeChallenge(for: verifier)

        do {
            let params = NWParameters.tcp
            let nwListener = try NWListener(using: params, on: .any)
            self.listener = nwListener

            nwListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self = self else { return }
                    switch state {
                    case .ready:
                        if let port = nwListener.port?.rawValue {
                            let redirectURI = "http://127.0.0.1:\(port)/callback"
                            self.openGoogleAuthURL(clientId: cid, redirectURI: redirectURI, codeChallenge: challenge)
                        }
                    case .failed(let error):
                        self.authError = "Local callback listener failed: \(error.localizedDescription)"
                        self.isAuthenticating = false
                    default:
                        break
                    }
                }
            }

            nwListener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                    guard let self = self,
                          let data = data,
                          let requestStr = String(data: data, encoding: .utf8) else {
                        connection.cancel()
                        return
                    }

                    let firstLine = requestStr.components(separatedBy: "\r\n").first ?? ""
                    let parts = firstLine.components(separatedBy: " ")
                    let path = parts.count > 1 ? parts[1] : "/"

                    let urlComponents = URLComponents(string: "http://127.0.0.1\(path)")
                    let code = urlComponents?.queryItems?.first(where: { $0.name == "code" })?.value
                    let err = urlComponents?.queryItems?.first(where: { $0.name == "error" })?.value

                    let html: String
                    if code != nil {
                        html = """
                        <html><body style="font-family:-apple-system,sans-serif;text-align:center;padding:48px;">
                        <h2>Connected to MeetingBar!</h2>
                        <p>You can close this browser tab and return to MeetingBar in your menu bar.</p>
                        </body></html>
                        """
                    } else {
                        html = """
                        <html><body style="font-family:-apple-system,sans-serif;text-align:center;padding:48px;">
                        <h2>Authentication Failed</h2>
                        <p>\(err ?? "No authorization code received.")</p>
                        </body></html>
                        """
                    }

                    let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
                    connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })

                    Task { @MainActor in
                        let port = self.listener?.port?.rawValue ?? 0
                        let redirectURI = "http://127.0.0.1:\(port)/callback"
                        self.listener?.cancel()
                        self.listener = nil

                        if let code = code {
                            await self.exchangeCodeForToken(
                                code: code,
                                clientId: cid,
                                clientSecret: self.clientSecret,
                                redirectURI: redirectURI,
                                codeVerifier: verifier,
                                onSuccess: onSuccess
                            )
                        } else {
                            self.authError = err ?? "Authorization cancelled."
                            self.isAuthenticating = false
                        }
                    }
                }
            }

            nwListener.start(queue: .main)
        } catch {
            authError = "Could not start local OAuth callback server: \(error.localizedDescription)"
            isAuthenticating = false
        }
    }

    private func openGoogleAuthURL(clientId: String, redirectURI: String, codeChallenge: String) {
        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "https://www.googleapis.com/auth/calendar.readonly email"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        if let url = comps.url {
            NSWorkspace.shared.open(url)
        }
    }

    private func exchangeCodeForToken(
        code: String,
        clientId: String,
        clientSecret: String,
        redirectURI: String,
        codeVerifier: String,
        onSuccess: @escaping () -> Void
    ) async {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var bodyItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "code_verifier", value: codeVerifier),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI)
        ]
        if !clientSecret.isEmpty {
            bodyItems.append(URLQueryItem(name: "client_secret", value: clientSecret))
        }

        var comps = URLComponents()
        comps.queryItems = bodyItems
        request.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let accessToken = json["access_token"] as? String {
                let expiresIn = (json["expires_in"] as? Double) ?? 3600
                defaults.set(accessToken, forKey: accessTokenKey)
                defaults.set(Date().addingTimeInterval(expiresIn - 60).timeIntervalSince1970, forKey: tokenExpiryKey)
                if let refreshToken = json["refresh_token"] as? String {
                    defaults.set(refreshToken, forKey: refreshTokenKey)
                }
                isConnected = true
                isAuthenticating = false
                onSuccess()
            } else {
                let errText = String(data: data, encoding: .utf8) ?? "Unknown token response"
                authError = "Token exchange failed: \(errText)"
                isAuthenticating = false
            }
        } catch {
            authError = "Token exchange error: \(error.localizedDescription)"
            isAuthenticating = false
        }
    }

    private func validAccessToken() async -> String? {
        let token = defaults.string(forKey: accessTokenKey) ?? ""
        let expiry = defaults.double(forKey: tokenExpiryKey)
        if !token.isEmpty && Date().timeIntervalSince1970 < expiry {
            return token
        }

        guard let refreshToken = defaults.string(forKey: refreshTokenKey), !refreshToken.isEmpty else {
            return token.isEmpty ? nil : token
        }

        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var items = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "grant_type", value: "refresh_token")
        ]
        if !clientSecret.isEmpty {
            items.append(URLQueryItem(name: "client_secret", value: clientSecret))
        }
        var comps = URLComponents()
        comps.queryItems = items
        request.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let newToken = json["access_token"] as? String {
                let expiresIn = (json["expires_in"] as? Double) ?? 3600
                defaults.set(newToken, forKey: accessTokenKey)
                defaults.set(Date().addingTimeInterval(expiresIn - 60).timeIntervalSince1970, forKey: tokenExpiryKey)
                return newToken
            }
        } catch {
            // Fall through
        }
        return nil
    }

    func fetchEvents(from startDate: Date, to endDate: Date) async -> [MeetingEvent] {
        guard isConnected, let token = await validAccessToken() else {
            return []
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var comps = URLComponents(string: "https://www.googleapis.com/calendar/v3/calendars/primary/events")!
        comps.queryItems = [
            URLQueryItem(name: "timeMin", value: iso.string(from: startDate)),
            URLQueryItem(name: "timeMax", value: iso.string(from: endDate)),
            URLQueryItem(name: "singleEvents", value: "true"),
            URLQueryItem(name: "orderBy", value: "startTime"),
            URLQueryItem(name: "maxResults", value: "100")
        ]

        guard let url = comps.url else { return [] }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 401 {
                authError = "Google session expired. Please reconnect in Settings."
                return []
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["items"] as? [[String: Any]] else {
                return []
            }

            if let summary = json["summary"] as? String, !summary.isEmpty {
                userEmail = summary
                defaults.set(summary, forKey: userEmailKey)
            }

            var results: [MeetingEvent] = []
            for item in items {
                if let status = item["status"] as? String, status == "cancelled" {
                    continue
                }
                // Skip events the current user declined
                if let attendees = item["attendees"] as? [[String: Any]],
                   attendees.contains(where: { ($0["self"] as? Bool == true) && ($0["responseStatus"] as? String == "declined") }) {
                    continue
                }

                let id = (item["id"] as? String) ?? UUID().uuidString
                let title = (item["summary"] as? String) ?? "(No title)"
                let location = item["location"] as? String
                let description = item["description"] as? String
                let htmlLink = (item["htmlLink"] as? String).flatMap(URL.init(string:))

                var conferenceURL: URL?
                if let hangout = item["hangoutLink"] as? String, let u = URL(string: hangout) {
                    conferenceURL = u
                } else if let confData = item["conferenceData"] as? [String: Any],
                          let entryPoints = confData["entryPoints"] as? [[String: Any]] {
                    for ep in entryPoints {
                        if (ep["entryPointType"] as? String) == "video",
                           let uri = ep["uri"] as? String,
                           let u = URL(string: uri) {
                            conferenceURL = u
                            break
                        }
                    }
                }

                guard let startObj = item["start"] as? [String: Any],
                      let endObj = item["end"] as? [String: Any] else { continue }

                let ( parsedStart, isAllDay ) = Self.parseGoogleDate(startObj)
                let ( parsedEnd, _ ) = Self.parseGoogleDate(endObj)
                guard let sDate = parsedStart, let eDate = parsedEnd else { continue }

                results.append(
                    MeetingEvent(
                        id: "gapi-\(id)",
                        title: title,
                        startDate: sDate,
                        endDate: eDate,
                        isAllDay: isAllDay,
                        rawLocation: location,
                        rawNotes: description,
                        eventURL: htmlLink,
                        calendarTitle: userEmail ?? "Google Calendar",
                        calendarColor: NSColor.systemBlue,
                        sourceType: .googleOAuth,
                        conferenceURL: conferenceURL
                    )
                )
            }
            return results
        } catch {
            return []
        }
    }

    private static func parseGoogleDate(_ dict: [String: Any]) -> (Date?, Bool) {
        if let dateTimeStr = dict["dateTime"] as? String {
            let isoFrac = ISO8601DateFormatter()
            isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = isoFrac.date(from: dateTimeStr) {
                return (d, false)
            }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            return (iso.date(from: dateTimeStr), false)
        }
        if let dateStr = dict["date"] as? String {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            df.timeZone = TimeZone.current
            return (df.date(from: dateStr), true)
        }
        return (nil, false)
    }

    private static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
