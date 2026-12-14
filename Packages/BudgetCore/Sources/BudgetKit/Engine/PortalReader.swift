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

            // A malformed credit tracker must never become a merchant offer.
            let tracker = name.contains(/(?i)\b(?:credits?$|welcome bonus|sign[- ]?up|minimum spend)\b/)
                || text.contains(/(?i)\$\s*[\d,.]+\s*(?:(?:out of|of|\/)\s*\$|earned|received|spent|(?:used|redeemed|remaining|left|available)\b)/)
                || text.contains(/(?i)\b(?:used|redeemed|earned|received|remaining|left|available):?\s*\$/)
            let toGo = text.firstMatch(of: /(?i)\$\s*[\d,.]+\s*to\s*go/)
            if toGo == nil, text.contains(/(?i)earned\s*this\s*year:?\s*\$/) { continue }
            if tracker || toGo != nil {
                let reading = if let toGo {
                    earnedMeter(name: name, progress: text[..<toGo.range.upperBound], terms: text[toGo.range.upperBound...],
                                currentMonth: calendar.component(.month, from: now))
                } else {
                    meter(name: name, text: text)
                }
                guard let reading else { continue }
                let title = name.replacing(/^\$\s*[\d,.]+\s*/, with: "")
                result.benefits.append(PortalSyncedBenefit(
                    portalKey: identifier(title), name: title, enrolled: toGo == nil ? enrolled : nil,
                    used: reading.used, limit: reading.limit, periodLabel: reading.period?.rawValue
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

    /// Current-period amounts come from the strip alone. The year-to-date figure
    /// and the offer copy can each include other amounts or enrollment language.
    private static func earnedMeter(name: String, progress: Substring, terms: Substring, currentMonth: Int)
        -> (used: Money, limit: Money, period: BenefitCadence?)? {
        let compact = progress.filter { !$0.isWhitespace }
            .replacing(/(?i)^creditearned:?/, with: "")
            .replacing(/(?i)^earnedthisyear:?\$\d+(?:,\d{3})*(?:\.\d{1,2})?/, with: "")
        guard !name.contains(/(?i)%|\b(?:points?|miles?|bonus|sign[- ]?up|spend|spent|threshold)\b/),
              let strip = compact.wholeMatch(of: /(?i)\$(\d+(?:,\d{3})*(?:\.\d{1,2})?)(?:earned|received)(?:([a-z]{3,9})\.?(?:[-–—]([a-z]{3,9})\.?)?)?\$(\d+(?:,\d{3})*(?:\.\d{1,2})?)togo/),
              let used = amount(strip.1), let left = amount(strip.4) else { return nil }
        let limit = used + left
        let period: BenefitCadence?
        if let start = strip.2 {
            let months = ["january", "february", "march", "april", "may", "june",
                          "july", "august", "september", "october", "november", "december"]
            func monthIndex(_ token: Substring) -> Int? {
                let label = token.lowercased()
                return months.firstIndex { $0 == label || $0.prefix(3) == label || ($0 == "september" && label == "sept") }
            }
            // Snapshots are assigned to the cycle containing the scan date.
            // Drop stale bank labels rather than moving an old reading into it.
            guard let first = monthIndex(start) else { return nil }
            if let end = strip.3 {
                guard let last = monthIndex(end), first <= currentMonth - 1, currentMonth - 1 <= last else { return nil }
                switch last - first + 1 {
                case 3 where first.isMultiple(of: 3): period = .quarterly
                case 6 where first.isMultiple(of: 6): period = .semiAnnual
                default: return nil
                }
            } else {
                guard first == currentMonth - 1 else { return nil }
                period = .monthly
            }
        } else if terms.contains(/(?i)\b(?:each|per)\s*(?:calendar\s*)?year\b/) {
            period = .calendarYear
        } else {
            let periods = cadences(name + " " + terms)
            period = periods.count == 1 ? periods.first : nil
        }
        if let cap = name.prefixMatch(of: /^\$\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)/).flatMap({ amount($0.1) }) {
            guard limit <= cap, limit == cap || period == .monthly || period == .quarterly || period == .semiAnnual else { return nil }
        }
        return (used, limit, period)
    }

    /// Require a real meter or explicit labels. Two prices in prose are not a tracker.
    private static func meter(name: String, text: String) -> (used: Money, limit: Money, period: BenefitCadence?)? {
        guard !(name + " " + text).contains(/(?i)%|[-−]\s*\$|\b(?:points?|miles?|bonus|sign[- ]?up|spend|spent|purchases?|up to|get|earn|receive|save|tax(?:es)?)\b/) else { return nil }
        let dollars = /\$\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)(?!\d|[.,]\d)/
        let values = text.matches(of: dollars)
        guard let first = values.first, let a = amount(first.1) else { return nil }
        let cap = name.prefixMatch(of: dollars).flatMap { amount($0.1) }
        let titlePeriods = cadences(name)
        let bodyPeriods = cadences(text)
        guard titlePeriods.count <= 1, bodyPeriods.count <= 1 else { return nil }
        let titlePeriod = titlePeriods.first
        let bodyPeriod = bodyPeriods.first
        let period = bodyPeriod ?? titlePeriod
        if values.count == 1 {
            // A headline can advertise a full year's credit paid in installments.
            // Only use it when the label and the explicit reading cover the same period.
            let label = text.replacing(dollars, with: "#")
                .replacing(/(?i)^(?:enrolled )?(?:progress:? )?(?:you(?: have|['’]ve) )?/, with: "")
                .replacing(/(?i)(?: so far)?(?: this (?:calendar |cardmember )?(?:year|quarter|month))?\.?(?: enrolled)?$/, with: "")
            guard let cap, a <= cap, name.contains(/(?i)\bcredits?$/),
                  let period, period == (titlePeriod ?? .calendarYear),
                  label.contains(/(?i)^(?:(?:used|redeemed|remaining|left):? *#|# (?:used|redeemed|remaining|left))$/)
            else { return nil }
            let remaining = label.contains(/(?i)\b(remaining|left)\b/)
            return (remaining ? cap - a : a, cap, period)
        }
        guard values.count == 2, let b = amount(values[1].1) else { return nil }
        func reading(_ used: Money, _ limit: Money) -> (Money, Money, BenefitCadence?)? {
            if let cap, cap != limit {
                guard cap > limit, titlePeriod == nil || titlePeriod == .calendarYear,
                      bodyPeriod == .monthly || bodyPeriod == .quarterly || bodyPeriod == .semiAnnual else { return nil }
            } else if let titlePeriod, let bodyPeriod, titlePeriod != bodyPeriod {
                return nil
            }
            return (used, limit, period)
        }
        let before = text[..<values[0].range.lowerBound]
        let between = text[values[0].range.upperBound..<values[1].range.lowerBound]
        let after = text[values[1].range.upperBound...]
        if between.contains(/(?i)^\s*(?:(?:used|earned|redeemed|received|remaining|left|available)\s+)?(?:of|out of|\/)\s*$/) {
            let remaining = before.contains(/(?i)(remaining|left|available):?\s*$/)
                || between.contains(/(?i)remaining|left|available/) || after.contains(/(?i)^\s*(remaining|left|available)\b/)
            return reading(remaining ? b - a : a, b)
        }
        if between.contains(/(?i)^\s*(used|earned|redeemed|received)\b/) {
            if after.contains(/(?i)^\s*(remaining|left|available|to go)\b/) { return reading(a, a + b) }
            if after.contains(/(?i)^\s*(limit|total|maximum)\b/) { return reading(a, b) }
        }
        if before.contains(/(?i)(used|earned|redeemed|received):?\s*$/) {
            if between.contains(/(?i)(remaining|left|available):?\s*$/) { return reading(a, a + b) }
            if between.contains(/(?i)(limit|total|maximum):?\s*$/) { return reading(a, b) }
        }
        if between.contains(/(?i)^\s*(remaining|left)\b/), after.contains(/(?i)^\s*(used|redeemed|received)\b/) {
            return reading(b, a + b)
        }
        return nil
    }

    private static func cadences(_ text: String) -> Set<BenefitCadence> {
        // Consume compound phrases first so “twice a year” isn't also annual.
        let labels: [(BenefitCadence, Regex<Substring>)] = [
            (.cardmemberYear, /(?i)\b(?:card ?member|anniversary)(?: year)?\b/),
            (.semiAnnual, /(?i)\b(?:semi[- ]?annual(?:ly)?|every (?:six|6) months|twice a year)\b/),
            (.quarterly, /(?i)\b(?:quarter(?:ly)?|q[1-4])\b/),
            (.monthly, /(?i)\b(?:month(?:ly)?|per mo)\b/),
            (.calendarYear, /(?i)\b(?:year(?:ly)?|annual(?:ly)?)\b/),
            (.oneTime, /(?i)\bone[- ]time\b/),
        ]
        var remaining = text
        var result = Set<BenefitCadence>()
        for (period, label) in labels where remaining.contains(label) {
            result.insert(period)
            remaining = remaining.replacing(label, with: "")
        }
        return result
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
