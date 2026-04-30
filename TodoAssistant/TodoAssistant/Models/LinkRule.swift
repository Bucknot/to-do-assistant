import Foundation

/// A user-configured rule that turns regex pattern matches in task descriptions into clickable links.
struct LinkRule: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    /// Human-readable name shown in settings, e.g. "Jira Ticket".
    var name: String
    /// NSRegularExpression-compatible pattern. Matched as a substring — no need for ^ / $ anchors.
    var pattern: String
    /// URL template. Use $0 for the full match, $1 / $2 … for capture groups.
    /// Example: https://jira.example.com/browse/$0
    var urlTemplate: String
    var isEnabled: Bool

    init(
        id: UUID = UUID(),
        name: String,
        pattern: String,
        urlTemplate: String,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.urlTemplate = urlTemplate
        self.isEnabled = isEnabled
    }

    /// Returns a compiled regex, or nil when the pattern is invalid.
    func makeRegex() -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [])
    }

    /// Builds a URL by substituting $N placeholders in the template with captured groups from `match`.
    /// The substituted values are percent-encoded for use in a URL path component.
    func buildURL(match: NSTextCheckingResult, in string: String) -> URL? {
        var urlString = urlTemplate
        let nsString = string as NSString
        // Replace highest-index groups first so shorter "$1" doesn't clobber "$10" etc.
        for groupIndex in stride(from: match.numberOfRanges - 1, through: 0, by: -1) {
            let range = match.range(at: groupIndex)
            let raw = range.location != NSNotFound ? nsString.substring(with: range) : ""
            let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
            urlString = urlString.replacingOccurrences(of: "$\(groupIndex)", with: encoded)
        }
        return URL(string: urlString)
    }
}
