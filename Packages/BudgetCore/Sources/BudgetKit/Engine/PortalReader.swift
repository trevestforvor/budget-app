import Foundation

/// Shared by the on-device web reader and explicit paste. Input is one short rendered
/// block per tile. Only the structured, filtered result is eligible for upload.
public enum PortalReader {
    public static func read(headers: [String] = [], blocks: [String], accountID: String, issuer: String,
                            now: Date, calendar: Calendar = .current) throws -> PortalSyncPayload {
        guard let draft = try preview(headers: headers, blocks: blocks, accountID: accountID, issuer: issuer,
                                      now: now, calendar: calendar) else {
            throw BudgetAPIError.rejected("No supported credits or offers found. Open one card’s benefits or offers, or paste the details instead.")
        }
        return draft
    }

    /// A bank can paint empty placeholders before the terms arrive. Only an empty
    /// result is retryable. Card conflicts must stop the search immediately.
    public static func preview(headers: [String], blocks: [String], accountID: String, issuer: String,
                               now: Date, calendar: Calendar = .current) throws -> PortalSyncPayload? {
        var result = PortalSyncPayload(accountID: accountID, issuer: issuer, syncedAt: now)
        for header in headers.prefix(40) where header.count <= 120 {
            for match in header.matches(of: /(?i)(?:ending(?: in)?|[•*·]{2,}|\.{3}|…|\s-)\s*(\d{4,5})\b/) {
                let mask = String(match.1)
                if let previous = result.detectedCardMask, previous != mask {
                    throw BudgetAPIError.rejected("More than one card is visible. Open a single card’s benefits and try again.")
                }
                result.detectedCardMask = mask
                let name = header[..<match.range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                if name.count <= 60, name.contains(where: \.isLetter), !name.contains("$"),
                   !name.contains(/\d{4}/), !name.contains(/(?i)\b(hello|welcome|balance|account|sign in|payment)\b/) {
                    result.detectedCardName = name
                }
            }
        }

        for block in blocks.prefix(600) where block.count <= 600 {
            let lines = block.split(whereSeparator: \.isNewline)
                .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
            guard let name = lines.first, name.count <= 80, name.contains(where: \.isLetter),
                  !name.contains(/(?i)\b(balance|payment due|account number|available credit|amount due|credit limit)\b/),
                  lines.count > 1 else { continue }
            let text = lines.dropFirst().joined(separator: " ")
            let enrolled: Bool? = if text.contains(/(?i)\b(not enrolled|enroll now|enrollment required|not activated|not added|add to card|activate now)\b/) {
                false
            } else if text.contains(/(?i)\b(enrolled|added to card|activated|offer added|already added)\b/) {
                true
            } else { nil }

            if let meter = meter(text) {
                let title = name.replacing(/^\$[\d,.]+\s+/, with: "")
                result.benefits.append(PortalSyncedBenefit(
                    portalKey: identifier(title), name: title, enrolled: enrolled, used: meter.used, limit: meter.limit,
                    periodLabel: cadence(name + " " + text)?.rawValue
                ))
            } else if let offer = offer(name: name, text: text, enrolled: enrolled == true, calendar: calendar) {
                result.offers.append(offer)
            }
        }
        let (clean, _) = PortalPayloadSanitizer.sanitize(result)
        return clean.benefits.isEmpty && clean.offers.isEmpty ? nil : clean
    }

    private static func amount(_ value: Substring) -> Money? {
        guard let n = Decimal(string: String(value).replacing(",", with: ""), locale: Locale(identifier: "en_US_POSIX")),
              n >= 0, n <= 1_000_000 else { return nil }
        return Money(n)
    }

    /// Require a real meter or explicit labels. Two prices in prose are not a tracker.
    private static func meter(_ text: String) -> (used: Money, limit: Money)? {
        let values = text.matches(of: /\$\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)(?![\d.])/)
        guard values.count == 2, let a = amount(values[0].1), let b = amount(values[1].1) else { return nil }
        let before = text[..<values[0].range.lowerBound]
        let between = text[values[0].range.upperBound..<values[1].range.lowerBound]
        let after = text[values[1].range.upperBound...]
        if between.contains(/(?i)^\s*(?:(?:used|earned|redeemed|received|remaining|left|available)\s+)?(?:of|out of|\/)\s*$/) {
            let remaining = before.contains(/(?i)(remaining|left|available):?\s*$/)
                || between.contains(/(?i)remaining|left|available/) || after.contains(/(?i)^\s*(remaining|left|available)\b/)
            return (remaining ? b - a : a, b)
        }
        if between.contains(/(?i)^\s*(used|earned|redeemed|received)\b/) {
            if after.contains(/(?i)^\s*(remaining|left|available|to go)\b/) { return (a, a + b) }
            if after.contains(/(?i)^\s*(limit|total|maximum)\b/) { return (a, b) }
        }
        if before.contains(/(?i)(used|earned|redeemed|received):?\s*$/) {
            if between.contains(/(?i)(remaining|left|available):?\s*$/) { return (a, a + b) }
            if between.contains(/(?i)(limit|total|maximum):?\s*$/) { return (a, b) }
        }
        return nil
    }

    private static func cadence(_ text: String) -> BenefitCadence? {
        if text.contains(/(?i)\b(cardmember|card member|anniversary)\b/) { return .cardmemberYear }
        if text.contains(/(?i)\b(semi[- ]?annual(?:ly)?|every (?:six|6) months|twice a year)\b/) { return .semiAnnual }
        if text.contains(/(?i)\b(quarter(?:ly)?|q[1-4])\b/) { return .quarterly }
        if text.contains(/(?i)\b(month(?:ly)?|per mo)\b/) { return .monthly }
        if text.contains(/(?i)\b(year(?:ly)?|annual(?:ly)?)\b/) { return .calendarYear }
        if text.contains(/(?i)\bone[- ]time\b/) { return .oneTime }
        return nil
    }

    private static func offer(name: String, text: String, enrolled: Bool, calendar: Calendar) -> PortalSyncedOffer? {
        let headline = text.split(separator: /(?i)\s+(?:expires?|valid (?:through|until)|not added|add to card|added to card|not enrolled|enrolled|offer added|already added|activate now|not activated|activated)\b/).first.map(String.init) ?? ""
        guard headline.count <= 160 else { return nil }
        let minimum = headline.firstMatch(of: /(?i)\b(?:spend(?:ing)?|purchase of)\s+(?:at least\s+)?\$\s*([\d,]+(?:\.\d{1,2})?)/).flatMap { amount($0.1) }
        let cap = headline.firstMatch(of: /(?i)\b(?:up to|max(?:imum)?(?: of)?)\s*\$\s*([\d,]+(?:\.\d{1,2})?)/).flatMap { amount($0.1) }
            ?? headline.firstMatch(of: /(?i)\$\s*([\d,]+(?:\.\d{1,2})?)\s+(?:cash\s*back\s+)?maximum\b/).flatMap { amount($0.1) }
        let percent = headline.firstMatch(of: /(?i)(?:^|[^\d.])(\d{1,3})\s*%\s*(?:cash\s*)?(?:back|off)\b/).flatMap { Int($0.1) }
        let reward = headline.firstMatch(of: /(?i)\b(?:get|earn|receive|save)\s+\$\s*([\d,]+(?:\.\d{1,2})?)/).flatMap { amount($0.1) }
            ?? headline.firstMatch(of: /(?i)\$\s*([\d,]+(?:\.\d{1,2})?)\s+(?:(?:cash\s*)?(?:back|off)|statement credit)\b/).flatMap { amount($0.1) }
        guard reward != nil || percent.map({ (1...100).contains($0) }) == true else { return nil }
        var expiry: Date?
        if let date = text.firstMatch(of: /(?i)\b(?:expires?(?: on)?|valid (?:through|until))[: ]+(\d{1,2})[\/-](\d{1,2})[\/-](\d{4}|\d{2})\b/),
           let month = Int(date.1), let day = Int(date.2), let year = Int(date.3) {
            let components = DateComponents(year: year < 100 ? 2000 + year : year, month: month, day: day, hour: 12)
            if components.isValidDate(in: calendar) { expiry = calendar.date(from: components) }
        }
        if expiry == nil, let date = text.firstMatch(of: /(?i)\b(?:expires?(?: on)?|valid (?:through|until))[: ]+([a-z]{3,9}\s+\d{1,2},?\s+\d{4})\b/) {
            let parser = DateFormatter()
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.calendar = calendar
            parser.timeZone = calendar.timeZone
            parser.dateFormat = "MMM d yyyy"
            if let day = parser.date(from: String(date.1).replacing(",", with: "")) {
                expiry = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)
            }
        }
        let expiryKey = expiry.map { date in
            "\(calendar.component(.year, from: date))-\(calendar.component(.month, from: date))-\(calendar.component(.day, from: date))"
        }
        let identity = [name, headline, expiryKey ?? ""]
        return PortalSyncedOffer(externalID: identifier(identity.joined(separator: "|")), merchant: name,
            title: name, headline: headline, minSpend: minimum, rewardAmount: percent == nil ? reward : nil,
            rewardPercent: percent, maxReward: cap, expiresOn: expiry, enrolled: enrolled)
    }

    // Deterministic across processes and syncs. Hash only public terms, never page IDs or URLs.
    private static func identifier(_ text: String) -> String {
        let hash = text.lowercased().utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        let letters = Array("abcdefghijklmnop")
        return "tile-" + String((0..<16).map { letters[Int(hash >> ($0 * 4) & 15)] })
    }
}
