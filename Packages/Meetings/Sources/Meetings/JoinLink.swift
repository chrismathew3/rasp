import Foundation

/// Finds the link that joins a call among everything people paste into invitations.
enum JoinLink {
    /// Only links that join. The same sites are full of help pages and dial-in numbers.
    private static let services: [(host: String, path: String)] = [
        ("meet.google.com", "/([a-z]{3}-[a-z]{4}-[a-z]{3}|lookup/)"), ("zoom.us", "/(j|w|my|s|wc)/"), ("zoomgov.com", "/(j|w|my|s|wc)/"),
        ("teams.microsoft.com", "/(l/meetup-join|meet)/"), ("teams.live.com", "/meet/"), ("webex.com", "/(meet|join|j\\.php|[^/]+/j\\.php|wbxmjs|[^/]+/meet)"),
        ("whereby.com", "/."), ("meet.goto.com", "/."), ("gotomeet.me", "/."), ("gotomeeting.com", "/join/"), ("chime.aws", "/[0-9]"),
        ("facetime.apple.com", "/join"), ("app.slack.com", "/huddle/"), ("meet.jit.si", "/."), ("v.ringcentral.com", "/(join|j)/"),
        ("meetings.dialpad.com", "/."), ("app.gather.town", "/."), ("riverside.fm", "/studio/"),
    ]

    /// Looks through each text in turn, so put the most trusted first.
    static func find(in texts: [String?]) -> URL? {
        for text in texts.compactMap(\.self) {
            for match in text.replacing("&amp;", with: "&").matches(of: /(?i)(?:https?:\/\/)?[a-z0-9-]+(?:\.[a-z0-9-]+)+\/[^\s<>"'\]\)]+/) {
                if let url = join(String(match.output)) { return url }
            }
        }
        return nil
    }

    private static func join(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!"))
        let bare = text.replacing(/(?i)^https?:\/\//, with: "")
        guard let parts = URLComponents(string: "https://" + bare), let host = parts.host?.lowercased() else { return nil }
        // Outlook and Google wrap links to check them first. The real one is inside.
        if host.hasSuffix("safelinks.protection.outlook.com") || (host == "www.google.com" && parts.path == "/url") {
            return parts.queryItems?.first { $0.name == "url" || $0.name == "q" }?.value.flatMap(join)
        }
        let joins = services.contains { service in
            (host == service.host || host.hasSuffix("." + service.host))
                && parts.path.range(of: "^" + service.path, options: [.regularExpression, .caseInsensitive]) != nil
        }
        return joins ? parts.url : nil
    }
}
