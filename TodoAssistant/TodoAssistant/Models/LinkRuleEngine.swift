import Foundation
import AppKit

/// Applies URL detection and user-defined link rules to a plain-text string,
/// returning an `AttributedString` with `.link` attributes on matched ranges.
enum LinkRuleEngine {

    /// Processes `text` with the system URL detector first, then each enabled rule in order.
    /// Ranges already linked by an earlier rule are skipped to prevent double-linking.
    ///
    /// - Parameters:
    ///   - rules: User-configured link rules to apply after system URL detection.
    ///   - text: The plain string to annotate.
    /// - Returns: An `AttributedString` with link attributes and a flag indicating whether
    ///   any links were inserted.
    static func apply(rules: [LinkRule], to text: String) -> (AttributedString, hasLinks: Bool) {
        let nsAttr = NSMutableAttributedString(string: text)
        let nsString = text as NSString
        let fullRange = NSRange(location: 0, length: nsString.length)
        var hasLinks = false
        var linkedRanges: [NSRange] = []

        func overlaps(_ candidate: NSRange) -> Bool {
            linkedRanges.contains { NSIntersectionRange($0, candidate).length > 0 }
        }

        func link(_ url: URL, at range: NSRange) {
            nsAttr.addAttribute(.link, value: url, range: range)
            linkedRanges.append(range)
            hasLinks = true
        }

        // 1. System URL detection (handles http/https/mailto/etc.)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            detector.enumerateMatches(in: text, options: [], range: fullRange) { result, _, _ in
                guard let result, let url = result.url, !overlaps(result.range) else { return }
                link(url, at: result.range)
            }
        }

        // 2. User-defined link rules, applied in the order they appear in settings.
        for rule in rules where rule.isEnabled {
            guard let regex = rule.makeRegex() else { continue }
            regex.enumerateMatches(in: text, options: [], range: fullRange) { result, _, _ in
                guard let result, !overlaps(result.range) else { return }
                guard let url = rule.buildURL(match: result, in: text) else { return }
                link(url, at: result.range)
            }
        }

        if let attrStr = try? AttributedString(nsAttr, including: \.appKit) {
            return (attrStr, hasLinks)
        }
        return (AttributedString(text), false)
    }
}
