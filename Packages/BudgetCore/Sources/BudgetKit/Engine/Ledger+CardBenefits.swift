import Foundation

// Deterministic credit card benefit evaluation, cycle window math (monthly through multi-year),
// 10-day cross-period credit lag attribution, 14-day missing-credit detection, annual-fee ROI,
// all-cadence reset notifications, targeted offer matching, and portal sync sanitization.

extension Ledger {
    // MARK: - Public summaries & queries

    /// Evaluates all configured profiles, linked cards awaiting setup,
    /// active & ledger-discovered offers, today's cadence resets, expiring benefits (<= 10 days), and missing statement credits (>= 14 days).
    func cardBenefitsSummary() -> CardBenefitsSummary {
        let now = self.now
        let today = calendar.startOfDay(for: now)
        let activeCreditAccounts = accounts
            .filter { $0.kind == .credit }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        let accountByID = Dictionary(uniqueKeysWithValues: activeCreditAccounts.map { ($0.id, $0) })

        let resolution = resolveCreditCards(activeCreditAccounts: activeCreditAccounts)
        let resolved = resolution.resolved

        var profileSummaries: [CardProfileSummary] = []
        var refreshedToday: [CardBenefitStatus] = []
        var expiringSoon: [CardBenefitStatus] = []
        var missingCredits: [CardBenefitStatus] = []

        for item in resolved {
            let account = accountByID[item.profile.accountID] ?? accounts.first(where: { $0.id == item.profile.accountID })
            let rows = preparedCardRows(for: item.profile.accountID)
            let evaluated = evaluateProfile(
                item.profile,
                account: account,
                isAutoDetected: item.isAutoDetected,
                detectionNote: item.detectionNote,
                preparedRows: rows,
                today: today
            )
            profileSummaries.append(evaluated.summary)
            refreshedToday.append(contentsOf: evaluated.refreshed)
            expiringSoon.append(contentsOf: evaluated.expiringSoon)
            missingCredits.append(contentsOf: evaluated.missing)
        }

        let ambiguous = resolution.ambiguous
        let other = resolution.other
        let unconfigured = ambiguous + other
        let templates = benefitTemplates
        var fees: [String: Money] = [:]
        var suggested: [String: String] = [:]
        for card in unconfigured {
            if let fee = detectAnnualFeeInfo(in: preparedCardRows(for: card.id)), fee.isRecent {
                fees[card.id] = fee.billedFee
            }
            if let template = CardBenefitCatalog.suggestedTemplate(for: card, in: templates) {
                suggested[card.id] = template.id
            }
        }

        let offersProgress = evaluateOffers(
            accountByID: accountByID,
            resolvedProfiles: resolved,
            profileSummaries: profileSummaries,
            today: today
        )
        let totalFees = profileSummaries.map(\.annualFee).sum()
        let totalAvailable = profileSummaries.map(\.annualizedAvailable).sum()
        let totalRedeemed = profileSummaries.map(\.redeemedThisYear).sum()
        let totalRemaining = profileSummaries.map(\.activeRemainingNow).sum()
        let offersSaved = offersProgress.map(\.earnedCredit).sum()

        refreshedToday.sort { ($0.cardName, $0.benefit.name) < ($1.cardName, $1.benefit.name) }
        expiringSoon.sort {
            if $0.daysLeft != $1.daysLeft { return $0.daysLeft < $1.daysLeft }
            if $0.remaining != $1.remaining { return $0.remaining > $1.remaining }
            return $0.benefit.name < $1.benefit.name
        }
        missingCredits.sort {
            ($0.earliestPendingSpendDate ?? now) < ($1.earliestPendingSpendDate ?? now)
        }

        let note = benefitsSummaryNote(
            profiles: profileSummaries,
            totalFees: totalFees,
            totalRedeemed: totalRedeemed,
            expiringSoon: expiringSoon,
            missingCredits: missingCredits,
            refreshedToday: refreshedToday
        )

        var summary = CardBenefitsSummary(
            asOf: now,
            profiles: profileSummaries,
            unconfiguredCreditCards: unconfigured,
            ambiguousCreditCards: ambiguous,
            otherCreditCards: other,
            suggestedTemplates: suggested,
            templates: templates,
            offers: offersProgress,
            totalAnnualFees: totalFees,
            totalAnnualizedAvailable: totalAvailable,
            totalRedeemedThisYear: totalRedeemed,
            totalRemainingThisCycle: totalRemaining,
            refreshedToday: refreshedToday,
            expiringSoon: expiringSoon,
            missingCredits: missingCredits,
            totalOffersSaved: offersSaved,
            note: note
        )
        summary.suggestedFees = fees
        return summary
    }

    /// Computes all currently triggered benefit alerts: all-cadence resets today,
    /// expiring thresholds (10d, 5d, 24h), 14-day missing statement credits,
    /// 3-day offer expiry reminders, and 30-day annual fee renewals.
    func benefitAlerts() -> BenefitAlerts {
        let now = self.now
        let today = calendar.startOfDay(for: now)
        let activeList = accounts
            .filter { $0.kind == .credit }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        let activeCreditAccounts = Dictionary(uniqueKeysWithValues: activeList.map { ($0.id, $0) })
        let resolution = resolveCreditCards(activeCreditAccounts: activeList)
        let resolved = resolution.resolved

        var alerts: [BenefitAlert] = []
        var refreshedCount = 0
        var expiringCount = 0
        var missingCount = 0
        var profileSummaries: [CardProfileSummary] = []

        for item in resolved {
            let profile = item.profile
            let rows = preparedCardRows(for: profile.accountID)
            let evaluated = evaluateProfile(
                profile,
                account: activeCreditAccounts[profile.accountID],
                isAutoDetected: item.isAutoDetected,
                detectionNote: item.detectionNote,
                preparedRows: rows,
                today: today
            )
            profileSummaries.append(evaluated.summary)

            // 1. All-cadence reset / refresh alerts grouped by (accountID, cadence, periodKey).
            var refreshGroups: [BenefitCadence: [CardBenefitStatus]] = [:]
            for status in evaluated.refreshed where status.remaining.minorUnits > 0 {
                refreshGroups[status.benefit.cadence, default: []].append(status)
            }
            for cadence in BenefitCadence.allCases where cadence != .oneTime {
                guard let statuses = refreshGroups[cadence], !statuses.isEmpty else { continue }
                let totalRemaining = statuses.map(\.remaining).sum()
                let periodKey = statuses[0].periodKey
                let names = statuses.map(\.benefit.name).joined(separator: ", ")
                let daysLeft = statuses.map(\.daysLeft).max() ?? 1
                let periodDesc = cadencePeriodDescription(cadence, start: statuses[0].periodStart, end: statuses[0].periodEnd)
                let title = "\(profile.cardName) \(cadence.label.lowercased()) credits refreshed"
                let message = "\(Self.amount(totalRemaining)) ready for \(periodDesc): \(names)."
                alerts.append(BenefitAlert(
                    id: "refreshed:\(profile.accountID):\(cadence.rawValue):\(periodKey)",
                    kind: .refreshed,
                    threshold: .refreshed,
                    cadence: cadence,
                    accountID: profile.accountID,
                    cardName: profile.cardName,
                    benefitID: statuses.count == 1 ? statuses[0].benefit.id : "cadence-\(cadence.rawValue)",
                    benefitName: names,
                    periodKey: periodKey,
                    remaining: totalRemaining,
                    daysLeft: daysLeft,
                    title: title,
                    message: message,
                    link: .benefits
                ))
                refreshedCount += 1
            }

            // 2. Expiring benefit alerts (10 days, 5 days, 24 hours).
            for status in evaluated.expiringSoon {
                let threshold: BenefitAlert.Threshold
                let title: String
                let message: String
                if status.daysLeft <= 1 {
                    threshold = .hours24
                    title = "Last 24h for \(status.benefit.name)"
                    message = "\(Self.amount(status.remaining)) on \(profile.cardName) expires at the end of today."
                } else if status.daysLeft <= 5 {
                    threshold = .days5
                    title = "\(status.daysLeft)d left for \(status.benefit.name)"
                    message = "\(Self.amount(status.remaining)) unused on \(profile.cardName) (\(status.benefit.cadence.label.lowercased()))."
                } else {
                    threshold = .days10
                    title = "\(status.daysLeft)d left for \(status.benefit.name)"
                    message = "\(Self.amount(status.remaining)) still available on \(profile.cardName) this \(status.benefit.cadence.shortLabel)."
                }
                alerts.append(BenefitAlert(
                    id: "expiring:\(profile.accountID):\(status.benefit.id):\(status.periodKey):\(threshold.rawValue)",
                    kind: .expiring,
                    threshold: threshold,
                    cadence: status.benefit.cadence,
                    accountID: profile.accountID,
                    cardName: profile.cardName,
                    benefitID: status.benefit.id,
                    benefitName: status.benefit.name,
                    periodKey: status.periodKey,
                    remaining: status.remaining,
                    daysLeft: status.daysLeft,
                    title: title,
                    message: message,
                    link: .benefits
                ))
                expiringCount += 1
            }

            // 3. Missing statement credit 14+ days after qualifying spend.
            for status in evaluated.missing {
                let spendDate = status.earliestPendingSpendDate ?? today
                let ageDays = max(14, calendar.dateComponents([.day], from: calendar.startOfDay(for: spendDate), to: today).day ?? 14)
                let title = "Missing \(status.benefit.name) credit (\(ageDays)d)"
                let message = "Qualifying spend of \(Self.amount(status.qualifyingSpend)) on \(profile.cardName) posted \(ageDays) days ago without a statement credit."
                alerts.append(BenefitAlert(
                    id: "missing:\(profile.accountID):\(status.benefit.id):\(status.periodKey)",
                    kind: .missingCredit,
                    threshold: .missing14d,
                    cadence: status.benefit.cadence,
                    accountID: profile.accountID,
                    cardName: profile.cardName,
                    benefitID: status.benefit.id,
                    benefitName: status.benefit.name,
                    periodKey: status.periodKey,
                    remaining: status.remaining,
                    daysLeft: status.daysLeft,
                    title: title,
                    message: message,
                    link: .benefits
                ))
                missingCount += 1
            }

            // 4. Annual fee renewal check (within 30 days).
            if profile.annualFee.minorUnits > 0,
               let renewal = evaluated.summary.daysUntilRenewal,
               (1...30).contains(renewal) {
                let title = "\(profile.cardName) renewal in \(renewal)d"
                let message = "Annual fee is \(Self.amount(profile.annualFee)). Redeemed \(Self.amount(evaluated.summary.redeemedThisYear)) this year so far."
                alerts.append(BenefitAlert(
                    id: "renewal:\(profile.accountID):\(calendar.component(.year, from: now))",
                    kind: .renewalSoon,
                    threshold: .renewal30d,
                    cadence: nil,
                    accountID: profile.accountID,
                    cardName: profile.cardName,
                    benefitID: "renewal",
                    benefitName: "Annual fee renewal",
                    periodKey: String(calendar.component(.year, from: now)),
                    remaining: profile.annualFee,
                    daysLeft: renewal,
                    title: title,
                    message: message,
                    link: .benefits
                ))
            }
        }

        // 5. Enrolled offers expiring within 3 days.
        for offer in evaluateOffers(accountByID: activeCreditAccounts, resolvedProfiles: resolved, profileSummaries: profileSummaries, today: today) {
            guard offer.offer.status == .enrolled,
                  let days = offer.daysUntilExpiry,
                  (0...3).contains(days) else { continue }
            let dayText = days == 0 ? "today" : (days == 1 ? "tomorrow" : "in \(days) days")
            alerts.append(BenefitAlert(
                id: "offer:\(offer.offer.accountID):\(offer.offer.id)",
                kind: .offerExpiring,
                threshold: .offer3d,
                cadence: nil,
                accountID: offer.offer.accountID,
                cardName: offer.cardName,
                benefitID: offer.offer.id,
                benefitName: offer.offer.merchant,
                periodKey: offer.offer.expiresOn.map(dayKey) ?? dayKey(now),
                remaining: offer.offer.maxReward ?? offer.offer.rewardAmount ?? .zero,
                daysLeft: max(days, 1),
                title: "\(offer.offer.merchant) offer expires \(dayText)",
                message: "\(offer.offer.headline) on \(offer.cardName).",
                link: .benefits
            ))
        }

        alerts.sort { a, b in
            let pa = Self.alertSortPriority(a)
            let pb = Self.alertSortPriority(b)
            if pa != pb { return pa > pb }
            if a.daysLeft != b.daysLeft { return a.daysLeft < b.daysLeft }
            if a.remaining != b.remaining { return a.remaining > b.remaining }
            return a.id < b.id
        }

        return BenefitAlerts(
            dayKey: dayKey(now),
            refreshedCount: refreshedCount,
            expiringCount: expiringCount,
            missingCreditCount: missingCount,
            alerts: alerts
        )
    }

    /// Morning Summary digest facts for benefit resets across ALL cadences (monthly, quarterly,
    /// semi-annual, calendar year, cardmember anniversary, and multi-year).
    func benefitRefreshDigestFacts(from end: Date = Date.distantFuture) -> [DayDigest.Fact] {
        _ = end
        let now = self.now
        let today = calendar.startOfDay(for: now)
        let activeList = accounts.filter { $0.kind == .credit }
        let activeCreditAccounts = Dictionary(uniqueKeysWithValues: activeList.map { ($0.id, $0) })
        let resolved = resolveCreditCards(activeCreditAccounts: activeList).resolved

        var byCadence: [BenefitCadence: [CardBenefitStatus]] = [:]
        for item in resolved {
            let profile = item.profile
            let rows = preparedCardRows(for: profile.accountID)
            let evaluated = evaluateProfile(
                profile,
                account: activeCreditAccounts[profile.accountID],
                isAutoDetected: item.isAutoDetected,
                detectionNote: item.detectionNote,
                preparedRows: rows,
                today: today
            )
            for status in evaluated.refreshed where status.remaining.minorUnits > 0 {
                byCadence[status.benefit.cadence, default: []].append(status)
            }
        }

        let orderedCadences = BenefitCadence.allCases.filter { $0 != .oneTime && !(byCadence[$0] ?? []).isEmpty }
        guard !orderedCadences.isEmpty else { return [] }

        let allStatuses = orderedCadences.flatMap { byCadence[$0] ?? [] }
        let total = allStatuses.map(\.remaining).sum()
        let cadenceList = orderedCadences.map { $0.label.lowercased() }.joined(separator: ", ")
        let previewNames = allStatuses.prefix(3).map { "\($0.cardName) \($0.benefit.name)" }.joined(separator: ", ")
        let extra = allStatuses.count > 3 ? ", +\(allStatuses.count - 3) more" : ""
        let text = "Refreshed \(cadenceList) perks: \(Self.amount(total)) ready across \(allStatuses.count) credits (\(previewNames)\(extra))."
        return [DayDigest.Fact(kind: .bills, text: text)]
    }

    /// Qualifying offers & credits currently active for a given merchant name (used by Merchant detail & Ask).
    func cardBenefits(forMerchant merchant: String) -> (benefits: [CardBenefitStatus], offers: [CardOfferProgress]) {
        let needle = RuleText.Field(merchant)
        let summary = cardBenefitsSummary()
        let matchedBenefits = summary.profiles.flatMap(\.benefits).filter { status in
            guard status.benefit.isEnabled else { return false }
            let labelField = RuleText.Field(status.benefit.merchantLabel)
            if labelField.plain.contains(needle.plain) || needle.plain.contains(RuleText.Field(status.benefit.name).plain) {
                return true
            }
            return (status.benefit.creditMatches + status.benefit.spendMatches).contains { match in
                let candidate = match.merchantContains ?? match.descriptorContains ?? ""
                let f = RuleText.Field(candidate)
                return !f.plain.isEmpty && (needle.plain.contains(f.plain) || f.plain.contains(needle.plain) || needle.squashed.contains(f.squashed))
            }
        }
        let matchedOffers = summary.offers.filter { progress in
            let f = RuleText.Field(progress.offer.merchant)
            return f.plain.contains(needle.plain) || needle.plain.contains(f.plain) || needle.squashed.contains(f.squashed)
        }
        return (matchedBenefits, matchedOffers)
    }

    // MARK: - Saved profiles & fee suggestions

    struct ResolvedProfile {
        let profile: CardBenefitProfile
        let isAutoDetected: Bool
        let detectionNote: String?
    }

    struct CardResolutionResult {
        let resolved: [ResolvedProfile]
        let ambiguous: [Account]
        let other: [Account]
    }

    struct AnnualFeeInfo {
        let billedFee: Money
        let month: Int
        let day: Int
        let isRecent: Bool
    }

    /// Resolves effective card benefit profiles without mutating persisted state during read calls.
    func resolveCreditCards(activeCreditAccounts: [Account]? = nil) -> CardResolutionResult {
        let creditAccounts = activeCreditAccounts ?? accounts
            .filter { $0.kind == .credit }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        let storedByAccountID = Dictionary(cardBenefitProfiles.map { ($0.accountID, $0) }, uniquingKeysWith: { _, latest in latest })

        var resolved: [ResolvedProfile] = []
        var ambiguous: [Account] = []
        var other: [Account] = []

        for account in creditAccounts {
            if var stored = storedByAccountID[account.id] {
                if stored.isOptedOut {
                    other.append(account)
                    continue
                }
                var note: String?
                if stored.anniversaryMonth == nil && stored.renewalDate == nil,
                   let feeInfo = detectAnnualFeeInfo(in: preparedCardRows(for: account.id)) {
                    stored.anniversaryMonth = feeInfo.month
                    stored.anniversaryDay = feeInfo.day
                    note = "Anniversary detected from annual fee"
                }
                resolved.append(ResolvedProfile(profile: stored, isAutoDetected: false, detectionNote: note))
            } else {
                ambiguous.append(account)
            }
        }

        resolved.sort { $0.profile.cardName.localizedCaseInsensitiveCompare($1.profile.cardName) == .orderedAscending }
        return CardResolutionResult(resolved: resolved, ambiguous: ambiguous, other: other)
    }

    func resolvedProfile(for accountID: String) -> ResolvedProfile? {
        resolveCreditCards().resolved.first { $0.profile.accountID == accountID }
    }

    func detectAnnualFeeInfo(in preparedRows: [PreparedRow]) -> AnnualFeeInfo? {
        // Only suggest clearly described fees. Memberships and subscriptions can cost the same.
        let feeRows = preparedRows.filter { p in
            let row = p.row
            guard row.amount.isNegative, !row.isPending, row.postedAt <= now else { return false }
            return [p.text.descriptor.plain, p.text.merchant.plain].contains {
                $0 == "ANNUAL MEMBERSHIP FEE" || $0 == "RENEWAL MEMBERSHIP FEE"
                    || $0 == "ANNUAL FEE" || $0.contains("CARD ANNUAL FEE")
            }
        }
        guard let latest = feeRows.max(by: { $0.row.postedAt < $1.row.postedAt }) else { return nil }
        let comps = calendar.dateComponents([.month, .day], from: latest.row.postedAt)
        let ageDays = calendar.dateComponents([.day], from: latest.row.postedAt, to: now).day ?? 999
        return AnnualFeeInfo(
            billedFee: latest.row.amount.magnitude,
            month: comps.month ?? 1,
            day: comps.day ?? 1,
            isRecent: ageDays <= 430
        )
    }

    // MARK: - Cycle window & evaluation engine

    struct CycleWindow {
        let key: String
        let start: Date
        let end: Date
        let expectedAmount: Money
    }

    struct PreparedRow {
        let row: LedgerTransaction
        let text: RuleText
    }

    func preparedCardRows(for accountID: String) -> [PreparedRow] {
        transactions
            .filter { $0.accountID == accountID && !$0.isHidden }
            .map { PreparedRow(row: $0, text: RuleText($0)) }
    }

    /// Safely constructs a midnight local/ledger calendar date clamping `day` to the month's length (handles Feb 29).
    private func safeDate(year: Int, month: Int, day: Int) -> Date {
        let first = calendar.date(from: DateComponents(year: year, month: month, day: 1))!
        let maxDay = calendar.range(of: .day, in: .month, for: first)?.count ?? 28
        let clampedDay = min(max(day, 1), maxDay)
        return calendar.date(from: DateComponents(year: year, month: month, day: clampedDay))!
    }

    func periodWindow(for benefit: CardBenefit, profile: CardBenefitProfile, containing date: Date) -> CycleWindow {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1

        switch benefit.cadence {
        case .monthly:
            let start = safeDate(year: y, month: m, day: 1)
            let end = calendar.date(byAdding: .month, value: 1, to: start)!
            let expected = m == 12 ? (benefit.periodAmount + (benefit.decemberBonus ?? .zero)) : benefit.periodAmount
            return CycleWindow(key: String(format: "%04d-%02d", y, m), start: start, end: end, expectedAmount: expected)

        case .quarterly:
            let q = (m - 1) / 3 + 1
            let sm = (q - 1) * 3 + 1
            let start = safeDate(year: y, month: sm, day: 1)
            let end = calendar.date(byAdding: .month, value: 3, to: start)!
            return CycleWindow(key: String(format: "%04d-Q%d", y, q), start: start, end: end, expectedAmount: benefit.periodAmount)

        case .semiAnnual:
            let h = m <= 6 ? 1 : 2
            let sm = h == 1 ? 1 : 7
            let start = safeDate(year: y, month: sm, day: 1)
            let end = calendar.date(byAdding: .month, value: 6, to: start)!
            return CycleWindow(key: String(format: "%04d-H%d", y, h), start: start, end: end, expectedAmount: benefit.periodAmount)

        case .calendarYear:
            let start = safeDate(year: y, month: 1, day: 1)
            let end = safeDate(year: y + 1, month: 1, day: 1)
            return CycleWindow(key: String(format: "%04d", y), start: start, end: end, expectedAmount: benefit.periodAmount)

        case .cardmemberYear:
            let (am, ad) = effectiveAnniversaryMonthDay(for: profile)
            let anchorThisYear = safeDate(year: y, month: am, day: ad)
            let startDay = calendar.startOfDay(for: date)
            let anchorYear = startDay >= anchorThisYear ? y : (y - 1)
            let start = safeDate(year: anchorYear, month: am, day: ad)
            let end = safeDate(year: anchorYear + 1, month: am, day: ad)
            return CycleWindow(key: "anniv-\(anchorYear)", start: start, end: end, expectedAmount: benefit.periodAmount)

        case .multiYear:
            let span = max(benefit.periodYears ?? 4, 1)
            let baseYear = 2024
            let offset = y - baseYear
            let floored = offset >= 0 ? (offset / span) * span : ((offset - span + 1) / span) * span
            let startYear = baseYear + floored
            let start = safeDate(year: startYear, month: 1, day: 1)
            let end = safeDate(year: startYear + span, month: 1, day: 1)
            return CycleWindow(key: "multi-\(startYear)", start: start, end: end, expectedAmount: benefit.periodAmount)

        case .oneTime:
            let anchorMonth = calendar.startOfDay(for: startOfMonth)
            let start = calendar.date(byAdding: .year, value: -5, to: anchorMonth)!
            let end = calendar.date(byAdding: .year, value: 20, to: anchorMonth)!
            return CycleWindow(key: "once", start: start, end: end, expectedAmount: benefit.periodAmount)
        }
    }

    private func effectiveAnniversaryMonthDay(for profile: CardBenefitProfile) -> (month: Int, day: Int) {
        if let m = profile.anniversaryMonth, (1...12).contains(m) {
            return (m, min(max(profile.anniversaryDay ?? 1, 1), 31))
        }
        if let renewal = profile.renewalDate {
            let c = calendar.dateComponents([.month, .day], from: renewal)
            return (c.month ?? 1, c.day ?? 1)
        }
        return (1, 1)
    }

    private func nextRenewal(for profile: CardBenefitProfile, today: Date) -> (date: Date?, days: Int?) {
        if let explicit = profile.renewalDate {
            let rDay = calendar.startOfDay(for: explicit)
            if rDay >= today {
                return (rDay, calendar.dateComponents([.day], from: today, to: rDay).day)
            }
            let c = calendar.dateComponents([.month, .day], from: explicit)
            let y = calendar.component(.year, from: today)
            var next = safeDate(year: y, month: c.month ?? 1, day: c.day ?? 1)
            if next < today { next = safeDate(year: y + 1, month: c.month ?? 1, day: c.day ?? 1) }
            return (next, calendar.dateComponents([.day], from: today, to: next).day)
        }
        guard let m = profile.anniversaryMonth, (1...12).contains(m) else { return (nil, nil) }
        let d = profile.anniversaryDay ?? 1
        let y = calendar.component(.year, from: today)
        var next = safeDate(year: y, month: m, day: d)
        if next < today { next = safeDate(year: y + 1, month: m, day: d) }
        return (next, calendar.dateComponents([.day], from: today, to: next).day)
    }

    private func evaluateProfile(
        _ profile: CardBenefitProfile,
        account: Account?,
        isAutoDetected: Bool = false,
        detectionNote: String? = nil,
        preparedRows: [PreparedRow],
        today: Date
    ) -> (summary: CardProfileSummary, refreshed: [CardBenefitStatus], expiringSoon: [CardBenefitStatus], missing: [CardBenefitStatus]) {
        var statuses: [CardBenefitStatus] = []
        var refreshed: [CardBenefitStatus] = []
        var expiringSoon: [CardBenefitStatus] = []
        var missing: [CardBenefitStatus] = []

        var annualizedAvailableMinor: Int64 = 0
        var redeemedThisYearMinor: Int64 = 0
        var activeRemainingMinor: Int64 = 0
        var expiringCount = 0
        var attentionCount = 0

        let yearStart = safeDate(year: calendar.component(.year, from: today), month: 1, day: 1)

        for benefit in profile.benefits {
            let currentWindow = periodWindow(for: benefit, profile: profile, containing: now)
            let prevWindow = benefit.cadence == .oneTime
                ? nil
                : periodWindow(for: benefit, profile: profile, containing: currentWindow.start.addingTimeInterval(-1))
            let nextWindow = benefit.cadence == .oneTime
                ? nil
                : periodWindow(for: benefit, profile: profile, containing: currentWindow.end)

            let currentStatus = evaluateBenefitCycle(
                benefit: benefit,
                profile: profile,
                window: currentWindow,
                previousWindow: prevWindow,
                nextWindow: nextWindow,
                preparedRows: preparedRows,
                today: today
            )
            statuses.append(currentStatus)

            guard benefit.isEnabled else { continue }

            annualizedAvailableMinor += annualizedValueMinor(of: benefit)
            activeRemainingMinor += currentStatus.remaining.minorUnits
            redeemedThisYearMinor += redeemedValueInYear(
                benefit: benefit,
                profile: profile,
                yearStart: yearStart,
                currentStatus: currentStatus,
                preparedRows: preparedRows,
                today: today
            )

            if benefit.cadence != .oneTime && calendar.isDate(today, inSameDayAs: currentWindow.start) {
                refreshed.append(currentStatus)
            }

            let canExpireAlert = benefit.cadence != .oneTime
                && currentStatus.remaining.minorUnits > 0
                && (currentStatus.state == .unused || currentStatus.state == .partial || currentStatus.state == .needsEnrollment)
            if canExpireAlert && currentStatus.daysLeft <= 10 {
                expiringSoon.append(currentStatus)
                expiringCount += 1
                attentionCount += 1
            }

            // Missing 14d credit check on current cycle OR immediately preceding cycle within 35d lookback.
            if let missingStatus = findMissingCreditStatus(
                benefit: benefit,
                profile: profile,
                currentStatus: currentStatus,
                prevWindow: prevWindow,
                preparedRows: preparedRows,
                today: today
            ) {
                missing.append(missingStatus)
                attentionCount += 1
            }
        }

        statuses.sort { a, b in
            let ra = Self.benefitDisplayRank(a)
            let rb = Self.benefitDisplayRank(b)
            if ra != rb { return ra > rb }
            if a.daysLeft != b.daysLeft { return a.daysLeft < b.daysLeft }
            if a.remaining != b.remaining { return a.remaining > b.remaining }
            return a.benefit.name < b.benefit.name
        }

        let renewal = nextRenewal(for: profile, today: today)
        let displayAccountName = account?.nickname ?? profile.cardName
        let summary = CardProfileSummary(
            profile: profile,
            accountName: displayAccountName,
            mask: account?.mask,
            annualizedAvailable: Money(minorUnits: annualizedAvailableMinor),
            redeemedThisYear: Money(minorUnits: redeemedThisYearMinor),
            activeRemainingNow: Money(minorUnits: activeRemainingMinor),
            expiringSoonCount: expiringCount,
            needsAttentionCount: attentionCount,
            nextRenewalDate: renewal.date,
            daysUntilRenewal: renewal.days,
            isAutoDetected: isAutoDetected,
            detectionNote: detectionNote,
            benefits: statuses
        )
        return (summary, refreshed, expiringSoon, missing)
    }

    private func evaluateBenefitCycle(
        benefit: CardBenefit,
        profile: CardBenefitProfile,
        window: CycleWindow,
        previousWindow: CycleWindow?,
        nextWindow: CycleWindow?,
        preparedRows: [PreparedRow],
        today: Date
    ) -> CardBenefitStatus {
        let lagWindowEnd = calendar.date(byAdding: .day, value: 10, to: window.end)!
        let spendRows = matchingSpendRows(for: benefit, in: window, preparedRows: preparedRows)
        let qualifyingSpendMinor = spendRows.reduce(Int64(0)) { $0 + $1.row.amount.magnitude.minorUnits }

        // Credits direct inside [window.start, window.end) excluding any claimed by previousWindow via 10d lag.
        var attributedCredits: [LedgerTransaction] = []
        var clawbacks: [LedgerTransaction] = []

        for prepared in preparedRows {
            let row = prepared.row
            guard !row.isPending, row.postedAt >= window.start, row.postedAt < lagWindowEnd else { continue }
            guard row.categorization?.categoryID != BudgetCategory.transferID,
                  !Categorizer.looksLikePayment(row) else { continue }

            if isPositiveCreditMatch(prepared, benefit: benefit) {
                if row.postedAt < window.end {
                    // Belongs to `window` unless claimed by `previousWindow`'s boundary lag.
                    if let prev = previousWindow,
                       belongsToPreviousPeriod(credit: row, previousWindow: prev, currentWindow: window, benefit: benefit, preparedRows: preparedRows) {
                        continue
                    }
                    attributedCredits.append(row)
                } else if let next = nextWindow,
                          belongsToPreviousPeriod(credit: row, previousWindow: window, currentWindow: next, benefit: benefit, preparedRows: preparedRows) {
                    attributedCredits.append(row)
                }
            } else if isClawbackMatch(prepared, benefit: benefit), row.postedAt < window.end {
                clawbacks.append(row)
            }
        }

        // Apply perUseCap / usesPerPeriod if configured.
        let orderedCredits = attributedCredits.sorted { $0.postedAt < $1.postedAt }
        var grossCreditMinor: Int64 = 0
        var usesCount = 0
        for (idx, credit) in orderedCredits.enumerated() {
            if let maxUses = benefit.usesPerPeriod, idx >= maxUses { break }
            let rawMinor = credit.amount.minorUnits
            let cappedMinor = benefit.perUseCap.map { min(rawMinor, $0.minorUnits) } ?? rawMinor
            grossCreditMinor += cappedMinor
            usesCount += 1
        }
        let clawbackMinor = clawbacks.reduce(Int64(0)) { $0 + $1.amount.magnitude.minorUnits }
        let netCreditMinor = max(0, grossCreditMinor - clawbackMinor)

        let markKey = BenefitRedemptionMark.makeID(accountID: profile.accountID, benefitID: benefit.id, periodKey: window.key)
        let manualMark = benefitRedemptionMarks[markKey]

        // Only apply portalSnapshot if it was synced inside the active window (not stale from a previous cycle).
        let activeSnapshot = (benefit.priorReadings?[window.key] ?? benefit.portalSnapshot).flatMap { snap in
            snap.syncedAt >= window.start && snap.syncedAt < window.end ? snap : nil
        }

        let endDay = calendar.startOfDay(for: window.end)
        let daysLeft = benefit.cadence == .oneTime
            ? 999
            : max(1, calendar.dateComponents([.day], from: today, to: endDay).day ?? 1)

        var effectiveUsedMinor = netCreditMinor
        if let snap = activeSnapshot {
            effectiveUsedMinor = max(effectiveUsedMinor, snap.creditUsed.minorUnits)
        }
        // A purchase alone says nothing about whether the wallet applied a credit.
        // A manual correction takes precedence over both sources for this cycle.
        if let mark = manualMark {
            effectiveUsedMinor = mark.isRedeemed ? (mark.amount ?? window.expectedAmount).minorUnits : 0
        }

        let expectedMinor = activeSnapshot?.creditLimit.minorUnits ?? window.expectedAmount.minorUnits
        let state: CardBenefitStatus.State
        let remainingMinor: Int64
        let usedPercent: Int

        if !benefit.isEnabled {
            state = .paused
            remainingMinor = 0
            usedPercent = 0
        } else {
            remainingMinor = max(0, expectedMinor - effectiveUsedMinor)
            usedPercent = expectedMinor > 0 ? Int(min(100, (effectiveUsedMinor * 100) / expectedMinor)) : (effectiveUsedMinor > 0 ? 100 : 0)
            if expectedMinor > 0 && effectiveUsedMinor >= expectedMinor {
                state = .redeemed
            } else if benefit.requiresEnrollment && benefit.enrollmentState == .requiredUnenrolled && activeSnapshot?.enrolled != true {
                state = .needsEnrollment
            } else if effectiveUsedMinor > 0 {
                state = .partial
            } else if qualifyingSpendMinor > 0 && benefit.mode == .statementCredit && manualMark?.isRedeemed != false {
                state = .pendingCredit
            } else {
                state = .unused
            }
        }

        let earliestSpendDate = spendRows.map(\.row.postedAt).min()
        return CardBenefitStatus(
            accountID: profile.accountID,
            cardName: profile.cardName,
            benefit: benefit,
            periodKey: window.key,
            periodStart: window.start,
            periodEnd: window.end,
            daysLeft: daysLeft,
            expectedAmount: Money(minorUnits: expectedMinor),
            postedCredit: Money(minorUnits: netCreditMinor),
            qualifyingSpend: Money(minorUnits: qualifyingSpendMinor),
            qualifyingTransactionsCount: spendRows.count,
            earliestPendingSpendDate: earliestSpendDate,
            usesCount: usesCount,
            usesExpected: benefit.usesPerPeriod,
            remaining: Money(minorUnits: remainingMinor),
            usedPercent: usedPercent,
            state: state,
            matchedCreditRowIDs: orderedCredits.map(\.id) + clawbacks.map(\.id),
            matchedSpendRowIDs: spendRows.map(\.row.id),
            manualMark: manualMark,
            portalSnapshot: activeSnapshot
        )
    }

    private func findMissingCreditStatus(
        benefit: CardBenefit,
        profile: CardBenefitProfile,
        currentStatus: CardBenefitStatus,
        prevWindow: CycleWindow?,
        preparedRows: [PreparedRow],
        today: Date
    ) -> CardBenefitStatus? {
        guard benefit.mode == .statementCredit else { return nil }
        func qualifies(_ status: CardBenefitStatus) -> Bool {
            guard status.state == .pendingCredit,
                  status.manualMark == nil,
                  let spendDate = status.earliestPendingSpendDate else { return false }
            let ageDays = calendar.dateComponents([.day], from: calendar.startOfDay(for: spendDate), to: today).day ?? 0
            return (14...45).contains(ageDays)
        }
        if qualifies(currentStatus) { return currentStatus }

        if let prevWindow,
           (calendar.dateComponents([.day], from: prevWindow.end, to: now).day ?? 99) <= 35 {
            let prevPrev = periodWindow(for: benefit, profile: profile, containing: prevWindow.start.addingTimeInterval(-1))
            let current = periodWindow(for: benefit, profile: profile, containing: prevWindow.end)
            let prevStatus = evaluateBenefitCycle(
                benefit: benefit,
                profile: profile,
                window: prevWindow,
                previousWindow: prevPrev,
                nextWindow: current,
                preparedRows: preparedRows,
                today: today
            )
            if qualifies(prevStatus) { return prevStatus }
        }
        return nil
    }

    /// Disjoint cross-period attribution rule for credits posting within 10 days after a period boundary:
    /// a credit posted in `[boundary, boundary + 10d)` belongs to `previousWindow` iff `previousWindow` had
    /// uncredited qualifying spend and `currentWindow` had zero qualifying spend on or before `credit.postedAt`.
    private func belongsToPreviousPeriod(
        credit: LedgerTransaction,
        previousWindow: CycleWindow,
        currentWindow: CycleWindow,
        benefit: CardBenefit,
        preparedRows: [PreparedRow]
    ) -> Bool {
        let boundary = previousWindow.end
        let cutoff = calendar.date(byAdding: .day, value: 10, to: boundary)!
        guard credit.postedAt >= boundary && credit.postedAt < cutoff else { return false }

        let prevSpend = matchingSpendRows(for: benefit, in: previousWindow, preparedRows: preparedRows)
        guard !prevSpend.isEmpty else { return false }

        let prevDirectCredits = preparedRows.reduce(Int64(0)) { sum, p in
            guard p.row.postedAt >= previousWindow.start, p.row.postedAt < boundary,
                  p.row.categorization?.categoryID != BudgetCategory.transferID,
                  !Categorizer.looksLikePayment(p.row),
                  isPositiveCreditMatch(p, benefit: benefit) else { return sum }
            return sum + p.row.amount.minorUnits
        }
        guard prevDirectCredits < previousWindow.expectedAmount.minorUnits else { return false }

        let currentSpendBeforeCredit = preparedRows.contains { p in
            p.row.postedAt >= currentWindow.start
                && p.row.postedAt <= credit.postedAt
                && isSpendMatch(p, benefit: benefit)
        }
        return !currentSpendBeforeCredit
    }

    private func matchingSpendRows(for benefit: CardBenefit, in window: CycleWindow, preparedRows: [PreparedRow]) -> [PreparedRow] {
        preparedRows.filter { p in
            p.row.postedAt >= window.start && p.row.postedAt < window.end && isSpendMatch(p, benefit: benefit)
        }
    }

    private func isSpendMatch(_ prepared: PreparedRow, benefit: CardBenefit) -> Bool {
        let row = prepared.row
        guard row.amount.isNegative, row.categorization?.categoryID != BudgetCategory.transferID else { return false }
        return benefit.spendMatches.contains { match in
            RuleMatcher(BudgetRule(id: "benefit-spend", match: match, categoryID: "dining"), filesMoneyIn: false)
                .applies(to: row, prepared.text)
        }
    }

    private func isPositiveCreditMatch(_ prepared: PreparedRow, benefit: CardBenefit) -> Bool {
        let row = prepared.row
        guard row.amount.minorUnits > 0 else { return false }
        return benefit.creditMatches.contains { match in
            RuleMatcher(BudgetRule(id: "benefit-credit", match: match, categoryID: BudgetCategory.incomeID), filesMoneyIn: true)
                .applies(to: row, prepared.text)
        }
    }

    private func isClawbackMatch(_ prepared: PreparedRow, benefit: CardBenefit) -> Bool {
        let row = prepared.row
        guard row.amount.isNegative else { return false }
        let desc = prepared.text.descriptor.plain
        guard desc.contains("CLAWBACK") || desc.contains("REVERSAL") || desc.contains("CREDIT REV") || desc.contains("CREDIT ADJ") else {
            return false
        }
        return benefit.creditMatches.contains { match in
            var normalized = match
            normalized.direction = nil
            return RuleMatcher(BudgetRule(id: "benefit-clawback", match: normalized, categoryID: "dining"), filesMoneyIn: false)
                .applies(to: row, prepared.text)
        }
    }

    private func annualizedValueMinor(of benefit: CardBenefit) -> Int64 {
        switch benefit.cadence {
        case .monthly: benefit.periodAmount.minorUnits * 12 + (benefit.decemberBonus?.minorUnits ?? 0)
        case .quarterly: benefit.periodAmount.minorUnits * 4
        case .semiAnnual: benefit.periodAmount.minorUnits * 2
        case .calendarYear, .cardmemberYear, .oneTime: benefit.periodAmount.minorUnits
        case .multiYear: benefit.periodAmount.minorUnits / Int64(max(benefit.periodYears ?? 4, 1))
        }
    }

    private func redeemedValueInYear(
        benefit: CardBenefit,
        profile: CardBenefitProfile,
        yearStart: Date,
        currentStatus: CardBenefitStatus,
        preparedRows: [PreparedRow],
        today: Date
    ) -> Int64 {
        switch benefit.cadence {
        case .cardmemberYear, .multiYear, .oneTime:
            return currentStatus.expectedAmount.minorUnits - currentStatus.remaining.minorUnits
        case .monthly, .quarterly, .semiAnnual, .calendarYear:
            var seenKeys: Set<String> = []
            var cursor = yearStart
            var totalMinor: Int64 = 0
            while cursor <= now {
                let window = periodWindow(for: benefit, profile: profile, containing: cursor)
                if seenKeys.insert(window.key).inserted {
                    if window.key == currentStatus.periodKey {
                        totalMinor += (currentStatus.expectedAmount.minorUnits - currentStatus.remaining.minorUnits)
                    } else {
                        let prev = periodWindow(for: benefit, profile: profile, containing: window.start.addingTimeInterval(-1))
                        let next = periodWindow(for: benefit, profile: profile, containing: window.end)
                        let st = evaluateBenefitCycle(
                            benefit: benefit,
                            profile: profile,
                            window: window,
                            previousWindow: prev,
                            nextWindow: next,
                            preparedRows: preparedRows,
                            today: today
                        )
                        totalMinor += (st.expectedAmount.minorUnits - st.remaining.minorUnits)
                    }
                }
                cursor = window.end
            }
            return totalMinor
        }
    }

    private func evaluateOffers(
        accountByID: [String: Account],
        resolvedProfiles: [ResolvedProfile],
        profileSummaries: [CardProfileSummary],
        today: Date
    ) -> [CardOfferProgress] {
        var out: [CardOfferProgress] = []
        var explicitMatchedRowIDs: Set<String> = []
        let displayNameByAccountID = Dictionary(
            uniqueKeysWithValues: profileSummaries.map { card in
                (card.id, card.mask.map { "\(card.accountName) ••\($0)" } ?? card.accountName)
            }
        )

        let refundExclusions = ["REFUND", "RETURN", "REVERSAL", "PAYMENT"]
        for offer in cardOffers where accountByID[offer.accountID] != nil {
            let cardName = displayNameByAccountID[offer.accountID]
                ?? accountByID[offer.accountID]?.shortLabel
                ?? "Card"
            let needle = RuleText.Field(offer.merchant)
            let startBound = offer.enrolledAt ?? offer.addedAt
            let endBound = offer.expiresOn.map { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0))! } ?? Date.distantFuture

            let rows = transactions.filter { row in
                guard offer.status != .available, !row.isPending,
                      row.accountID == offer.accountID,
                      !row.isHidden,
                      row.postedAt >= startBound,
                      row.postedAt < endBound,
                      row.categorization?.categoryID != BudgetCategory.transferID,
                      !Categorizer.looksLikePayment(row) else { return false }
                let m = RuleText.Field(row.merchant)
                let d = RuleText.Field(row.rawDescription)
                if row.amount.minorUnits > 0 {
                    guard !explicitMatchedRowIDs.contains(row.id),
                          !refundExclusions.contains(where: { m.plain.contains($0) || d.plain.contains($0) }) else { return false }
                }
                return !needle.squashed.isEmpty && (m.squashed.contains(needle.squashed) || d.squashed.contains(needle.squashed))
            }
            for row in rows where row.amount.minorUnits > 0 {
                explicitMatchedRowIDs.insert(row.id)
            }

            let spentMinor = rows.filter { $0.amount.isNegative }.reduce(Int64(0)) { $0 + $1.amount.magnitude.minorUnits }
            let creditMinor = rows.filter { $0.amount.minorUnits > 0 }.reduce(Int64(0)) { $0 + $1.amount.minorUnits }
            let daysUntil = offer.expiresOn.map { calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: $0)).day ?? 0 }

            var effectiveOffer = offer
            if creditMinor > 0 && effectiveOffer.status != .used {
                effectiveOffer.status = .used
            } else if let d = daysUntil, d < 0, effectiveOffer.status != .used {
                effectiveOffer.status = .expired
            }

            out.append(CardOfferProgress(
                offer: effectiveOffer,
                cardName: cardName,
                spentTowardOffer: Money(minorUnits: spentMinor),
                earnedCredit: Money(minorUnits: creditMinor),
                daysUntilExpiry: daysUntil,
                matchedTransactionCount: rows.count
            ))
        }

        // Auto-discover earned offer & promo statement credits across all linked .credit accounts (last 365 days).
        let benefitByAccount = Dictionary(uniqueKeysWithValues: resolvedProfiles.map { ($0.profile.accountID, $0.profile.benefits) })
        let oneYearAgo = calendar.date(byAdding: .day, value: -365, to: today) ?? today
        let offerMarkers = [
            "OFFER CREDIT", "PROMO CREDIT", "CASH BACK OFFER",
            "MERCHANT OFFER", "SHOP SMALL", "STATEMENT OFFER", "CASHBACK OFFER",
        ]
        for row in transactions where row.amount.minorUnits > 0 && !row.isPending && !row.isHidden && row.postedAt >= oneYearAgo {
            guard let account = accountByID[row.accountID],
                  !explicitMatchedRowIDs.contains(row.id),
                  row.categorization?.categoryID != BudgetCategory.transferID,
                  !Categorizer.looksLikePayment(row) else { continue }

            let prepared = PreparedRow(row: row, text: RuleText(row))
            if let benefits = benefitByAccount[row.accountID],
               benefits.contains(where: { isPositiveCreditMatch(prepared, benefit: $0) }) {
                continue
            }

            let text = "\(prepared.text.descriptor.plain) \(prepared.text.merchant.plain)"
            guard !refundExclusions.contains(where: { text.contains($0) }),
                  offerMarkers.contains(where: { text.contains($0) }) else { continue }

            let merchantLabel = row.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = merchantLabel.isEmpty ? "Card offer" : merchantLabel
            let cardName = displayNameByAccountID[row.accountID] ?? account.shortLabel
            let offer = CardOffer(
                id: "auto-offer-\(row.id)",
                accountID: row.accountID,
                issuer: account.institution,
                merchant: label,
                title: label,
                headline: "Offer credit detected in ledger",
                rewardAmount: row.amount,
                maxReward: row.amount,
                source: .merchantRule,
                status: .used,
                addedAt: row.postedAt
            )
            out.append(CardOfferProgress(
                offer: offer,
                cardName: cardName,
                spentTowardOffer: .zero,
                earnedCredit: row.amount,
                daysUntilExpiry: nil,
                matchedTransactionCount: 1
            ))
        }

        return out.sorted { a, b in
            let ra = Self.offerStatusRank(a.offer.status)
            let rb = Self.offerStatusRank(b.offer.status)
            if ra != rb { return ra > rb }
            let da = a.daysUntilExpiry ?? 999
            let db = b.daysUntilExpiry ?? 999
            if da != db { return da < db }
            return a.offer.merchant < b.offer.merchant
        }
    }

    private func cadencePeriodDescription(_ cadence: BenefitCadence, start: Date, end: Date) -> String {
        switch cadence {
        case .monthly: start.formatted(.dateTime.month(.wide))
        case .quarterly: "Q\(((calendar.component(.month, from: start) - 1) / 3) + 1)"
        case .semiAnnual: calendar.component(.month, from: start) <= 6 ? "Jan–Jun" : "Jul–Dec"
        case .calendarYear: String(calendar.component(.year, from: start))
        case .cardmemberYear: "your cardmember year"
        case .multiYear: "\(calendar.component(.year, from: start))–\(calendar.component(.year, from: end) - 1)"
        case .oneTime: "one-time use"
        }
    }

    private func benefitsSummaryNote(
        profiles: [CardProfileSummary],
        totalFees: Money,
        totalRedeemed: Money,
        expiringSoon: [CardBenefitStatus],
        missingCredits: [CardBenefitStatus],
        refreshedToday: [CardBenefitStatus]
    ) -> String {
        if profiles.isEmpty {
            return "Choose a linked credit card to import perks or set them up manually."
        }
        var parts: [String] = []
        parts.append("\(Self.amount(totalRedeemed)) redeemed vs \(Self.amount(totalFees)) in annual fees.")
        if !missingCredits.isEmpty {
            parts.append("\(missingCredits.count) statement credit\(missingCredits.count == 1 ? "" : "s") missing after 14+ days.")
        } else if !expiringSoon.isEmpty {
            let expiringTotal = expiringSoon.map(\.remaining).sum()
            parts.append("\(Self.amount(expiringTotal)) across \(expiringSoon.count) perk\(expiringSoon.count == 1 ? "" : "s") expiring soon.")
        } else if !refreshedToday.isEmpty {
            parts.append("\(refreshedToday.count) perk\(refreshedToday.count == 1 ? "" : "s") refreshed today.")
        }
        return parts.joined(separator: " ")
    }

    private static func benefitDisplayRank(_ s: CardBenefitStatus) -> Int {
        switch s.state {
        case .pendingCredit: 6
        case .needsEnrollment: 5
        case .partial: 4
        case .unused: s.daysLeft <= 10 ? 4 : 3
        case .redeemed: 2
        case .paused: 1
        }
    }

    private static func alertSortPriority(_ a: BenefitAlert) -> Int {
        switch a.kind {
        case .missingCredit: 5
        case .expiring: 2 + a.threshold.rank
        case .offerExpiring: 3
        case .refreshed: 2
        case .renewalSoon: 1
        }
    }

    private static func offerStatusRank(_ s: CardOffer.Status) -> Int {
        switch s {
        case .enrolled: 4
        case .available: 3
        case .used: 2
        case .expired: 1
        }
    }
}
