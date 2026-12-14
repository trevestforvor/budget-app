import Foundation

/// Only the app's own directory may determine where a sign-in opens. An institution
/// string, imported profile, or server-provided template can never supply a URL.
public struct CardIssuerPortal: Hashable, Sendable {
    public let name: String
    public let domain: String
    private let aliases: [String]

    private init(_ name: String, _ domain: String, _ aliases: [String] = []) {
        self.name = name
        self.domain = domain
        self.aliases = aliases
    }

    private static let directory = [
        Self("American Express", "americanexpress.com", ["Amex"]),
        Self("Chase", "chase.com", ["JPMorgan Chase", "JP Morgan Chase"]),
        Self("Bank of America", "bankofamerica.com", ["BofA"]),
        Self("Capital One", "capitalone.com"),
        Self("Citi", "citi.com", ["Citibank", "Citi Cards"]),
        Self("U.S. Bank", "usbank.com", ["US Bank", "USBank"]),
        Self("Wells Fargo", "wellsfargo.com"),
    ]

    #if DEBUG && targetEnvironment(simulator)
    public static let simulated = Self("Simulated issuer", "bank.example")
    #endif

    public static func find(_ institution: String) -> Self? {
        let words = institution.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        return directory.first { portal in
            ([portal.name] + portal.aliases).contains { alias in
                let key = alias.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
                return words == key || words.hasPrefix(key + " ")
            }
        }
    }

    public var home: URL? { URL(string: "https://www.\(domain)/") }

    /// Amex's public U.S. Benefits Dashboard entry point. The bank resolves the
    /// selected card after sign-in. Never construct a URL from a card or page ID.
    public var benefitsDashboard: URL? {
        guard domain == "americanexpress.com" else { return nil }
        return URL(string: "https://global.americanexpress.com/card-benefits/view-all")
    }

    public func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host()?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        return host == domain || host.hasSuffix("." + domain)
    }

    public static func sameIssuer(_ a: String, _ b: String) -> Bool {
        if let portal = find(a) { return portal == find(b) }
        return a.caseInsensitiveCompare(b) == .orderedSame
    }

    public static func matches(mask: String?, detected: String?) -> Bool {
        guard let detected else { return true }
        guard let mask, (4...5).contains(detected.count), mask.count >= 4 else { return false }
        return mask.suffix(min(mask.count, detected.count)) == detected.suffix(min(mask.count, detected.count))
    }
}
