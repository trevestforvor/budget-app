import Foundation

// Credit card benefits, annual fee ROI tracking, targeted card offers, portal sync snapshots, and alerts
// (server 0.7.0). Every wire enum decodes tolerantly so newer server values don't break older app builds.

/// How often a card benefit resets. Tolerant -> `.calendarYear`.
public enum BenefitCadence: String, Hashable, Sendable, Codable, CaseIterable {
    case monthly
    case quarterly
    case semiAnnual
    case calendarYear
    case cardmemberYear
    case multiYear
    case oneTime

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .calendarYear
    }

    public var label: String {
        switch self {
        case .monthly: "Monthly"
        case .quarterly: "Quarterly"
        case .semiAnnual: "Semi-annual"
        case .calendarYear: "Calendar year"
        case .cardmemberYear: "Anniversary year"
        case .multiYear: "Multi-year"
        case .oneTime: "One-time"
        }
    }

    public var shortLabel: String {
        switch self {
        case .monthly: "mo"
        case .quarterly: "qtr"
        case .semiAnnual: "6 mo"
        case .calendarYear: "yr"
        case .cardmemberYear: "anniv"
        case .multiYear: "multi-yr"
        case .oneTime: "once"
        }
    }

    /// Plain-English reset schedule description.
    public var resetScheduleLabel: String {
        switch self {
        case .monthly: "Resets 1st of month"
        case .quarterly: "Resets Jan, Apr, Jul, Oct 1"
        case .semiAnnual: "Resets Jan 1 & Jul 1"
        case .calendarYear: "Resets Jan 1"
        case .cardmemberYear: "Resets card anniversary"
        case .multiYear: "Resets every N years"
        case .oneTime: "One-time benefit"
        }
    }
}

/// How the cardholder receives the value of a benefit. Tolerant -> `.statementCredit`.
public enum RedemptionMode: String, Hashable, Sendable, Codable, CaseIterable {
    case statementCredit
    case walletCredit
    case companionVoucher
    case spendThreshold

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .statementCredit
    }

    public var label: String {
        switch self {
        case .statementCredit: "Statement credit"
        case .walletCredit: "Wallet / promo credit"
        case .companionVoucher: "Membership / certificate"
        case .spendThreshold: "Spend threshold"
        }
    }
}

/// Whether the issuer requires one-time activation/enrollment before spend earns credits. Tolerant -> `.notRequired`.
public enum EnrollmentState: String, Hashable, Sendable, Codable, CaseIterable {
    case notRequired
    case requiredUnenrolled
    case enrolled

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .notRequired
    }

    public var label: String {
        switch self {
        case .notRequired: "Automatic"
        case .requiredUnenrolled: "Enroll first"
        case .enrolled: "Enrolled"
        }
    }
}

/// Last benefit meter reading captured on-device from an issuer portal (`WKWebView` sync).
public struct PortalBenefitSnapshot: Hashable, Sendable, Codable {
    public var enrolled: Bool?
    public var creditUsed: Money
    public var creditLimit: Money
    public var periodLabel: String?
    public var sourceLabel: String
    public var syncedAt: Date

    public init(enrolled: Bool? = nil, creditUsed: Money, creditLimit: Money, periodLabel: String? = nil,
                sourceLabel: String = "Issuer portal", syncedAt: Date) {
        self.enrolled = enrolled
        self.creditUsed = creditUsed
        self.creditLimit = creditLimit
        self.periodLabel = periodLabel
        self.sourceLabel = sourceLabel
        self.syncedAt = syncedAt
    }
}

/// One configured perk or credit belonging to a credit card profile.
public struct CardBenefit: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var name: String
    public var merchantLabel: String
    public var notes: String?
    public var cadence: BenefitCadence
    public var periodAmount: Money
    /// Extra bonus added in December (for example, Amex Platinum Uber Cash gets +$20 in Dec for $35 total).
    public var decemberBonus: Money?
    /// Optional cap on how many uses exist in one period (for example, 2 x $10 DoorDash promos or 2 x $250 stays).
    public var usesPerPeriod: Int?
    /// Maximum credit reimbursed per individual qualifying use.
    public var perUseCap: Money?
    /// Span in years when `cadence == .multiYear` (defaults to 4).
    public var periodYears: Int?
    public var mode: RedemptionMode
    public var requiresEnrollment: Bool
    public var enrollmentState: EnrollmentState
    public var selectedChoice: String?
    /// Matches statement credits posted by the issuer (`moneyIn` or reversal clawbacks).
    public var creditMatches: [RuleMatch]
    /// Matches qualifying purchases (`moneyOut`) so the engine detects pending / missing statement credits.
    public var spendMatches: [RuleMatch]
    public var isEnabled: Bool
    /// Situational perks (e.g., 2-night hotel stays, 4-year Global Entry) flagged distinctly in value rollups.
    public var isSituational: Bool
    /// Optional stable key for issuer portal sync reconciliation.
    public var portalKey: String?
    public var portalSnapshot: PortalBenefitSnapshot?
    /// One previous reading per cycle for year-to-date totals when a new meter replaces it.
    public var priorReadings: [String: PortalBenefitSnapshot]?

    public init(id: String, name: String, merchantLabel: String, notes: String? = nil,
                cadence: BenefitCadence, periodAmount: Money, decemberBonus: Money? = nil,
                usesPerPeriod: Int? = nil, perUseCap: Money? = nil, periodYears: Int? = nil,
                mode: RedemptionMode = .statementCredit, requiresEnrollment: Bool = false,
                enrollmentState: EnrollmentState = .notRequired, selectedChoice: String? = nil,
                creditMatches: [RuleMatch] = [], spendMatches: [RuleMatch] = [],
                isEnabled: Bool = true, isSituational: Bool = false,
                portalKey: String? = nil, portalSnapshot: PortalBenefitSnapshot? = nil) {
        self.id = id
        self.name = name
        self.merchantLabel = merchantLabel
        self.notes = notes
        self.cadence = cadence
        self.periodAmount = periodAmount
        self.decemberBonus = decemberBonus
        self.usesPerPeriod = usesPerPeriod
        self.perUseCap = perUseCap
        self.periodYears = periodYears
        self.mode = mode
        self.requiresEnrollment = requiresEnrollment
        self.enrollmentState = requiresEnrollment ? (enrollmentState == .notRequired ? .requiredUnenrolled : enrollmentState) : enrollmentState
        self.selectedChoice = selectedChoice
        self.creditMatches = creditMatches
        self.spendMatches = spendMatches
        self.isEnabled = isEnabled
        self.isSituational = isSituational
        self.portalKey = portalKey
        self.portalSnapshot = portalSnapshot
    }
}

/// Credit card benefit configuration attached to one `.credit` account in `LedgerState`.
public struct CardBenefitProfile: Identifiable, Hashable, Sendable, Codable {
    /// Matches `accountID`.
    public var id: String
    public var accountID: String
    public var templateID: String?
    public var cardName: String
    public var issuer: String
    public var annualFee: Money
    public var anniversaryMonth: Int?
    public var anniversaryDay: Int?
    public var renewalDate: Date?
    public var benefits: [CardBenefit]
    public var isOptedOut: Bool
    public var updatedAt: Date

    public init(accountID: String, templateID: String? = nil, cardName: String, issuer: String,
                annualFee: Money, anniversaryMonth: Int? = nil, anniversaryDay: Int? = nil,
                renewalDate: Date? = nil, benefits: [CardBenefit] = [], isOptedOut: Bool = false, updatedAt: Date) {
        self.id = accountID
        self.accountID = accountID
        self.templateID = templateID
        self.cardName = cardName
        self.issuer = issuer
        self.annualFee = annualFee
        self.anniversaryMonth = anniversaryMonth
        self.anniversaryDay = anniversaryDay
        self.renewalDate = renewalDate
        self.benefits = benefits
        self.isOptedOut = isOptedOut
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, accountID, templateID, cardName, issuer, annualFee
        case anniversaryMonth, anniversaryDay, renewalDate, benefits, isOptedOut, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accountID = try c.decode(String.self, forKey: .accountID)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? accountID
        templateID = try c.decodeIfPresent(String.self, forKey: .templateID)
        cardName = try c.decode(String.self, forKey: .cardName)
        issuer = try c.decode(String.self, forKey: .issuer)
        annualFee = try c.decodeIfPresent(Money.self, forKey: .annualFee) ?? .zero
        anniversaryMonth = try c.decodeIfPresent(Int.self, forKey: .anniversaryMonth)
        anniversaryDay = try c.decodeIfPresent(Int.self, forKey: .anniversaryDay)
        renewalDate = try c.decodeIfPresent(Date.self, forKey: .renewalDate)
        benefits = try c.decodeIfPresent([CardBenefit].self, forKey: .benefits) ?? []
        isOptedOut = try c.decodeIfPresent(Bool.self, forKey: .isOptedOut) ?? false
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
    }
}

/// Manual check-off / wallet usage record for a specific benefit cycle.
public struct BenefitRedemptionMark: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var accountID: String
    public var benefitID: String
    public var periodKey: String
    public var isRedeemed: Bool
    public var amount: Money?
    public var note: String?
    public var markedAt: Date

    public init(accountID: String, benefitID: String, periodKey: String, isRedeemed: Bool,
                amount: Money? = nil, note: String? = nil, markedAt: Date) {
        self.id = Self.makeID(accountID: accountID, benefitID: benefitID, periodKey: periodKey)
        self.accountID = accountID
        self.benefitID = benefitID
        self.periodKey = periodKey
        self.isRedeemed = isRedeemed
        self.amount = amount
        self.note = note
        self.markedAt = markedAt
    }

    public static func makeID(accountID: String, benefitID: String, periodKey: String) -> String {
        "\(accountID):\(benefitID):\(periodKey)"
    }
}

/// Targeted merchant card offer (Amex Offer, Chase Offer, or custom offer) tracked alongside card spend.
public struct CardOffer: Identifiable, Hashable, Sendable, Codable {
    /// Where the offer came from. Tolerant -> `.manual`.
    public enum Source: String, Hashable, Sendable, Codable, CaseIterable {
        case manual
        case portalSync
        case merchantRule

        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .manual
        }
    }

    /// Lifecycle state of a merchant offer. Tolerant -> `.available`.
    public enum Status: String, Hashable, Sendable, Codable, CaseIterable {
        case available
        case enrolled
        case used
        case expired

        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .available
        }

        public var label: String {
            switch self {
            case .available: "Available"
            case .enrolled: "Added to card"
            case .used: "Earned"
            case .expired: "Expired"
            }
        }
    }

    public var id: String
    public var accountID: String
    public var issuer: String
    public var merchant: String
    public var title: String
    public var headline: String
    public var minSpend: Money?
    public var rewardAmount: Money?
    public var rewardPercent: Int?
    public var maxReward: Money?
    public var expiresOn: Date?
    public var categoryHint: String?
    public var source: Source
    public var status: Status
    public var enrolledAt: Date?
    public var addedAt: Date

    public init(id: String, accountID: String, issuer: String, merchant: String, title: String, headline: String,
                minSpend: Money? = nil, rewardAmount: Money? = nil, rewardPercent: Int? = nil, maxReward: Money? = nil,
                expiresOn: Date? = nil, categoryHint: String? = nil, source: Source = .manual, status: Status = .enrolled,
                enrolledAt: Date? = nil, addedAt: Date) {
        self.id = id
        self.accountID = accountID
        self.issuer = issuer
        self.merchant = merchant
        self.title = title
        self.headline = headline
        self.minSpend = minSpend
        self.rewardAmount = rewardAmount
        self.rewardPercent = rewardPercent
        self.maxReward = maxReward
        self.expiresOn = expiresOn
        self.categoryHint = categoryHint
        self.source = source
        self.status = status
        self.enrolledAt = enrolledAt
        self.addedAt = addedAt
    }
}

/// An editable starter or a reusable configuration from this ledger.
public struct CardProductTemplate: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var issuer: String
    public var cardName: String
    public var annualFee: Money
    public var nameKeywords: [String]
    public var institutionKeywords: [String]
    public var defaultBenefits: [CardBenefit]

    public init(id: String, issuer: String, cardName: String, annualFee: Money,
                nameKeywords: [String], institutionKeywords: [String], defaultBenefits: [CardBenefit]) {
        self.id = id
        self.issuer = issuer
        self.cardName = cardName
        self.annualFee = annualFee
        self.nameKeywords = nameKeywords
        self.institutionKeywords = institutionKeywords
        self.defaultBenefits = defaultBenefits
    }
}

/// Evaluated cycle status for one benefit as of `Ledger.now`.
public struct CardBenefitStatus: Identifiable, Hashable, Sendable, Codable {
    /// Current state of the benefit cycle. Tolerant -> `.unused`.
    public enum State: String, Hashable, Sendable, Codable, CaseIterable {
        case unused
        case pendingCredit
        case partial
        case redeemed
        case needsEnrollment
        case paused

        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unused
        }

        public var label: String {
            switch self {
            case .unused: "Unused"
            case .pendingCredit: "Awaiting credit"
            case .partial: "Partial"
            case .redeemed: "Redeemed"
            case .needsEnrollment: "Enroll first"
            case .paused: "Disabled"
            }
        }
    }

    public var id: String
    public var accountID: String
    public var cardName: String
    public var benefit: CardBenefit
    public var periodKey: String
    public var periodStart: Date
    public var periodEnd: Date
    public var daysLeft: Int
    public var expectedAmount: Money
    public var postedCredit: Money
    public var qualifyingSpend: Money
    public var qualifyingTransactionsCount: Int
    public var earliestPendingSpendDate: Date?
    public var usesCount: Int
    public var usesExpected: Int?
    public var remaining: Money
    public var usedPercent: Int
    public var state: State
    public var matchedCreditRowIDs: [String]
    public var matchedSpendRowIDs: [String]
    public var manualMark: BenefitRedemptionMark?
    public var portalSnapshot: PortalBenefitSnapshot?

    public init(accountID: String, cardName: String, benefit: CardBenefit, periodKey: String,
                periodStart: Date, periodEnd: Date, daysLeft: Int, expectedAmount: Money,
                postedCredit: Money, qualifyingSpend: Money, qualifyingTransactionsCount: Int,
                earliestPendingSpendDate: Date? = nil, usesCount: Int = 0, usesExpected: Int? = nil,
                remaining: Money, usedPercent: Int, state: State,
                matchedCreditRowIDs: [String] = [], matchedSpendRowIDs: [String] = [],
                manualMark: BenefitRedemptionMark? = nil, portalSnapshot: PortalBenefitSnapshot? = nil) {
        self.id = "\(accountID):\(benefit.id):\(periodKey)"
        self.accountID = accountID
        self.cardName = cardName
        self.benefit = benefit
        self.periodKey = periodKey
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.daysLeft = daysLeft
        self.expectedAmount = expectedAmount
        self.postedCredit = postedCredit
        self.qualifyingSpend = qualifyingSpend
        self.qualifyingTransactionsCount = qualifyingTransactionsCount
        self.earliestPendingSpendDate = earliestPendingSpendDate
        self.usesCount = usesCount
        self.usesExpected = usesExpected
        self.remaining = remaining
        self.usedPercent = usedPercent
        self.state = state
        self.matchedCreditRowIDs = matchedCreditRowIDs
        self.matchedSpendRowIDs = matchedSpendRowIDs
        self.manualMark = manualMark
        self.portalSnapshot = portalSnapshot
    }
}

/// Annual fee ROI and benefit status breakdown for one configured card profile.
public struct CardProfileSummary: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var profile: CardBenefitProfile
    public var accountName: String
    public var mask: String?
    public var annualFee: Money
    public var annualizedAvailable: Money
    public var redeemedThisYear: Money
    public var netFeeCoveredSoFar: Money
    public var activeRemainingNow: Money
    public var expiringSoonCount: Int
    public var needsAttentionCount: Int
    public var nextRenewalDate: Date?
    public var daysUntilRenewal: Int?
    public var isAutoDetected: Bool
    public var detectionNote: String?
    public var benefits: [CardBenefitStatus]

    public init(profile: CardBenefitProfile, accountName: String, mask: String? = nil,
                annualizedAvailable: Money, redeemedThisYear: Money, activeRemainingNow: Money,
                expiringSoonCount: Int, needsAttentionCount: Int,
                nextRenewalDate: Date? = nil, daysUntilRenewal: Int? = nil,
                isAutoDetected: Bool = false, detectionNote: String? = nil,
                benefits: [CardBenefitStatus]) {
        self.id = profile.accountID
        self.profile = profile
        self.accountName = accountName
        self.mask = mask
        self.annualFee = profile.annualFee
        self.annualizedAvailable = annualizedAvailable
        self.redeemedThisYear = redeemedThisYear
        self.netFeeCoveredSoFar = redeemedThisYear - profile.annualFee
        self.activeRemainingNow = activeRemainingNow
        self.expiringSoonCount = expiringSoonCount
        self.needsAttentionCount = needsAttentionCount
        self.nextRenewalDate = nextRenewalDate
        self.daysUntilRenewal = daysUntilRenewal
        self.isAutoDetected = isAutoDetected
        self.detectionNote = detectionNote
        self.benefits = benefits
    }

    enum CodingKeys: String, CodingKey {
        case id, profile, accountName, mask, annualFee, annualizedAvailable
        case redeemedThisYear, netFeeCoveredSoFar, activeRemainingNow
        case expiringSoonCount, needsAttentionCount, nextRenewalDate, daysUntilRenewal
        case isAutoDetected, detectionNote, benefits
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profile = try c.decode(CardBenefitProfile.self, forKey: .profile)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? profile.accountID
        accountName = try c.decode(String.self, forKey: .accountName)
        mask = try c.decodeIfPresent(String.self, forKey: .mask)
        annualFee = try c.decodeIfPresent(Money.self, forKey: .annualFee) ?? profile.annualFee
        annualizedAvailable = try c.decodeIfPresent(Money.self, forKey: .annualizedAvailable) ?? .zero
        redeemedThisYear = try c.decodeIfPresent(Money.self, forKey: .redeemedThisYear) ?? .zero
        netFeeCoveredSoFar = try c.decodeIfPresent(Money.self, forKey: .netFeeCoveredSoFar) ?? (redeemedThisYear - profile.annualFee)
        activeRemainingNow = try c.decodeIfPresent(Money.self, forKey: .activeRemainingNow) ?? .zero
        expiringSoonCount = try c.decodeIfPresent(Int.self, forKey: .expiringSoonCount) ?? 0
        needsAttentionCount = try c.decodeIfPresent(Int.self, forKey: .needsAttentionCount) ?? 0
        nextRenewalDate = try c.decodeIfPresent(Date.self, forKey: .nextRenewalDate)
        daysUntilRenewal = try c.decodeIfPresent(Int.self, forKey: .daysUntilRenewal)
        isAutoDetected = try c.decodeIfPresent(Bool.self, forKey: .isAutoDetected) ?? false
        detectionNote = try c.decodeIfPresent(String.self, forKey: .detectionNote)
        benefits = try c.decodeIfPresent([CardBenefitStatus].self, forKey: .benefits) ?? []
    }
}

/// Spend & credit progress against one targeted card offer.
public struct CardOfferProgress: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var offer: CardOffer
    public var cardName: String
    public var spentTowardOffer: Money
    public var earnedCredit: Money
    public var daysUntilExpiry: Int?
    public var matchedTransactionCount: Int

    public init(offer: CardOffer, cardName: String, spentTowardOffer: Money, earnedCredit: Money,
                daysUntilExpiry: Int? = nil, matchedTransactionCount: Int) {
        self.id = offer.id
        self.offer = offer
        self.cardName = cardName
        self.spentTowardOffer = spentTowardOffer
        self.earnedCredit = earnedCredit
        self.daysUntilExpiry = daysUntilExpiry
        self.matchedTransactionCount = matchedTransactionCount
    }
}

/// Portfolio-wide card benefits & offers snapshot served by `GET /v1/benefits`.
public struct CardBenefitsSummary: Hashable, Sendable, Codable {
    public var asOf: Date
    public var profiles: [CardProfileSummary]
    public var unconfiguredCreditCards: [Account]
    /// Cards awaiting setup, regardless of issuer or fee.
    public var ambiguousCreditCards: [Account]
    /// Cards explicitly hidden by the user.
    public var otherCreditCards: [Account]
    /// Best template id guess (`accountID -> templateID`) for unconfigured cards.
    public var suggestedTemplates: [String: String]
    public var suggestedFees: [String: Money] = [:]
    public var templates: [CardProductTemplate]
    public var offers: [CardOfferProgress]
    public var totalAnnualFees: Money
    public var totalAnnualizedAvailable: Money
    public var totalRedeemedThisYear: Money
    public var totalRemainingThisCycle: Money
    public var refreshedToday: [CardBenefitStatus]
    public var expiringSoon: [CardBenefitStatus]
    public var missingCredits: [CardBenefitStatus]
    public var totalOffersSaved: Money
    public var note: String

    public init(asOf: Date, profiles: [CardProfileSummary], unconfiguredCreditCards: [Account],
                ambiguousCreditCards: [Account] = [], otherCreditCards: [Account] = [],
                suggestedTemplates: [String: String], templates: [CardProductTemplate], offers: [CardOfferProgress],
                totalAnnualFees: Money, totalAnnualizedAvailable: Money, totalRedeemedThisYear: Money,
                totalRemainingThisCycle: Money, refreshedToday: [CardBenefitStatus],
                expiringSoon: [CardBenefitStatus], missingCredits: [CardBenefitStatus],
                totalOffersSaved: Money, note: String) {
        self.asOf = asOf
        self.profiles = profiles
        self.unconfiguredCreditCards = unconfiguredCreditCards
        self.ambiguousCreditCards = ambiguousCreditCards
        self.otherCreditCards = otherCreditCards
        self.suggestedTemplates = suggestedTemplates
        self.templates = templates
        self.offers = offers
        self.totalAnnualFees = totalAnnualFees
        self.totalAnnualizedAvailable = totalAnnualizedAvailable
        self.totalRedeemedThisYear = totalRedeemedThisYear
        self.totalRemainingThisCycle = totalRemainingThisCycle
        self.refreshedToday = refreshedToday
        self.expiringSoon = expiringSoon
        self.missingCredits = missingCredits
        self.totalOffersSaved = totalOffersSaved
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case asOf, profiles, unconfiguredCreditCards, ambiguousCreditCards, otherCreditCards
        case suggestedTemplates, suggestedFees, templates, offers, totalAnnualFees, totalAnnualizedAvailable
        case totalRedeemedThisYear, totalRemainingThisCycle, refreshedToday, expiringSoon
        case missingCredits, totalOffersSaved, note
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        asOf = try c.decode(Date.self, forKey: .asOf)
        profiles = try c.decodeIfPresent([CardProfileSummary].self, forKey: .profiles) ?? []
        unconfiguredCreditCards = try c.decodeIfPresent([Account].self, forKey: .unconfiguredCreditCards) ?? []
        ambiguousCreditCards = try c.decodeIfPresent([Account].self, forKey: .ambiguousCreditCards) ?? []
        otherCreditCards = try c.decodeIfPresent([Account].self, forKey: .otherCreditCards) ?? []
        suggestedTemplates = try c.decodeIfPresent([String: String].self, forKey: .suggestedTemplates) ?? [:]
        suggestedFees = try c.decodeIfPresent([String: Money].self, forKey: .suggestedFees) ?? [:]
        templates = try c.decodeIfPresent([CardProductTemplate].self, forKey: .templates) ?? []
        offers = try c.decodeIfPresent([CardOfferProgress].self, forKey: .offers) ?? []
        totalAnnualFees = try c.decodeIfPresent(Money.self, forKey: .totalAnnualFees) ?? .zero
        totalAnnualizedAvailable = try c.decodeIfPresent(Money.self, forKey: .totalAnnualizedAvailable) ?? .zero
        totalRedeemedThisYear = try c.decodeIfPresent(Money.self, forKey: .totalRedeemedThisYear) ?? .zero
        totalRemainingThisCycle = try c.decodeIfPresent(Money.self, forKey: .totalRemainingThisCycle) ?? .zero
        refreshedToday = try c.decodeIfPresent([CardBenefitStatus].self, forKey: .refreshedToday) ?? []
        expiringSoon = try c.decodeIfPresent([CardBenefitStatus].self, forKey: .expiringSoon) ?? []
        missingCredits = try c.decodeIfPresent([CardBenefitStatus].self, forKey: .missingCredits) ?? []
        totalOffersSaved = try c.decodeIfPresent(Money.self, forKey: .totalOffersSaved) ?? .zero
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
}

/// One push/in-app benefit alert or cadence reset notification.
public struct BenefitAlert: Identifiable, Hashable, Sendable, Codable {
    /// Alert category. Tolerant -> `.expiring`.
    public enum Kind: String, Hashable, Sendable, Codable, CaseIterable {
        case refreshed
        case expiring
        case missingCredit
        case offerExpiring
        case renewalSoon

        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .expiring
        }
    }

    /// Exact trigger threshold. Tolerant -> `.days10`.
    public enum Threshold: String, Hashable, Sendable, Codable, CaseIterable {
        case refreshed
        case days10
        case days5
        case hours24
        case missing14d
        case offer3d
        case renewal30d

        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .days10
        }

        /// Escalation rank within `.expiring` so higher urgency re-notifies in the same period.
        public var rank: Int {
            switch self {
            case .days10: 1
            case .days5: 2
            case .hours24: 3
            case .refreshed, .missing14d, .offer3d, .renewal30d: 1
            }
        }
    }

    public var id: String
    public var kind: Kind
    public var threshold: Threshold
    public var cadence: BenefitCadence?
    public var accountID: String
    public var cardName: String
    public var benefitID: String
    public var benefitName: String
    public var periodKey: String
    public var remaining: Money
    public var daysLeft: Int
    public var title: String
    public var message: String
    public var link: Checkup.Link

    public init(id: String, kind: Kind, threshold: Threshold, cadence: BenefitCadence? = nil,
                accountID: String, cardName: String, benefitID: String, benefitName: String,
                periodKey: String, remaining: Money, daysLeft: Int, title: String, message: String,
                link: Checkup.Link = .benefits) {
        self.id = id
        self.kind = kind
        self.threshold = threshold
        self.cadence = cadence
        self.accountID = accountID
        self.cardName = cardName
        self.benefitID = benefitID
        self.benefitName = benefitName
        self.periodKey = periodKey
        self.remaining = remaining
        self.daysLeft = daysLeft
        self.title = title
        self.message = message
        self.link = link
    }
}

/// Current benefit alert evaluation (`GET /v1/alerts/benefits`).
public struct BenefitAlerts: Hashable, Sendable, Codable {
    public var dayKey: String
    public var refreshedCount: Int
    public var expiringCount: Int
    public var missingCreditCount: Int
    public var alerts: [BenefitAlert]

    public init(dayKey: String, refreshedCount: Int, expiringCount: Int,
                missingCreditCount: Int, alerts: [BenefitAlert]) {
        self.dayKey = dayKey
        self.refreshedCount = refreshedCount
        self.expiringCount = expiringCount
        self.missingCreditCount = missingCreditCount
        self.alerts = alerts
    }
}

/// Per-device preferences for benefit expiry, missing credit, and all-cadence refresh notifications.
public struct BenefitAlertPreferences: Hashable, Sendable, Codable {
    public var enabled: Bool
    /// Alerts at 10 days, 5 days, and 24 hours before period end.
    public var expiringAlerts: Bool
    /// Alerts 14 days after qualifying spend if no credit has posted.
    public var missingCreditAlerts: Bool
    /// Notifications on reset day for monthly, quarterly, semi-annual, yearly, anniversary, and multi-year perks.
    public var cadenceRefreshAlerts: Bool
    /// Include refreshed-perk bullets across all cadences in Morning Summary.
    public var includeDigestRefreshFacts: Bool
    /// Alerts 3 days before an enrolled targeted offer expires.
    public var offerExpiringAlerts: Bool
    /// Alerts 30 days before an annual fee renewal date.
    public var renewalAlerts: Bool
    public var mutedBenefitIDs: [String]

    public init(enabled: Bool = true, expiringAlerts: Bool = true, missingCreditAlerts: Bool = true,
                cadenceRefreshAlerts: Bool = true, includeDigestRefreshFacts: Bool = true,
                offerExpiringAlerts: Bool = true, renewalAlerts: Bool = true, mutedBenefitIDs: [String] = []) {
        self.enabled = enabled
        self.expiringAlerts = expiringAlerts
        self.missingCreditAlerts = missingCreditAlerts
        self.cadenceRefreshAlerts = cadenceRefreshAlerts
        self.includeDigestRefreshFacts = includeDigestRefreshFacts
        self.offerExpiringAlerts = offerExpiringAlerts
        self.renewalAlerts = renewalAlerts
        self.mutedBenefitIDs = mutedBenefitIDs
    }
}

/// One parsed benefit tracker entry sent from the on-device `WKWebView` portal sync sheet.
public struct PortalSyncedBenefit: Hashable, Sendable, Codable {
    public var portalKey: String
    public var name: String
    public var enrolled: Bool?
    public var used: Money
    public var limit: Money
    public var periodLabel: String?

    public func matches(_ benefit: CardBenefit) -> Bool {
        benefit.portalKey?.lowercased() == portalKey.lowercased()
            || RuleText.Field(benefit.name).squashed == RuleText.Field(name).squashed
    }

    public init(portalKey: String, name: String, enrolled: Bool? = nil, used: Money, limit: Money, periodLabel: String? = nil) {
        self.portalKey = portalKey
        self.name = name
        self.enrolled = enrolled
        self.used = used
        self.limit = limit
        self.periodLabel = periodLabel
    }
}

/// One parsed merchant offer sent from the on-device `WKWebView` portal sync sheet.
public struct PortalSyncedOffer: Hashable, Sendable, Codable {
    public var externalID: String
    public var merchant: String
    public var title: String
    public var headline: String
    public var minSpend: Money?
    public var rewardAmount: Money?
    public var rewardPercent: Int?
    public var maxReward: Money?
    public var expiresOn: Date?
    public var enrolled: Bool

    public init(externalID: String, merchant: String, title: String, headline: String,
                minSpend: Money? = nil, rewardAmount: Money? = nil, rewardPercent: Int? = nil,
                maxReward: Money? = nil, expiresOn: Date? = nil, enrolled: Bool) {
        self.externalID = externalID
        self.merchant = merchant
        self.title = title
        self.headline = headline
        self.minSpend = minSpend
        self.rewardAmount = rewardAmount
        self.rewardPercent = rewardPercent
        self.maxReward = maxReward
        self.expiresOn = expiresOn
        self.enrolled = enrolled
    }
}

/// Sanitized sync payload sent by the iOS in-app portal sheet (`POST /v1/benefits/portal-sync`).
public struct PortalSyncPayload: Identifiable, Hashable, Sendable, Codable {
    public var id: String { accountID }
    public var accountID: String
    public var issuer: String
    public var detectedCardMask: String?
    public var detectedCardName: String?
    public var syncedAt: Date
    public var benefits: [PortalSyncedBenefit]
    public var offers: [PortalSyncedOffer]

    public init(accountID: String, issuer: String, detectedCardMask: String? = nil, detectedCardName: String? = nil,
                syncedAt: Date, benefits: [PortalSyncedBenefit] = [], offers: [PortalSyncedOffer] = []) {
        self.accountID = accountID
        self.issuer = issuer
        self.detectedCardMask = detectedCardMask
        self.detectedCardName = detectedCardName
        self.syncedAt = syncedAt
        self.benefits = benefits
        self.offers = offers
    }

    enum CodingKeys: String, CodingKey {
        case accountID, issuer, detectedCardMask, detectedCardName, syncedAt, benefits, offers
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accountID = try c.decode(String.self, forKey: .accountID)
        issuer = try c.decodeIfPresent(String.self, forKey: .issuer) ?? ""
        detectedCardMask = try c.decodeIfPresent(String.self, forKey: .detectedCardMask)
        detectedCardName = try c.decodeIfPresent(String.self, forKey: .detectedCardName)
        syncedAt = try c.decode(Date.self, forKey: .syncedAt)
        benefits = try c.decodeIfPresent([PortalSyncedBenefit].self, forKey: .benefits) ?? []
        offers = try c.decodeIfPresent([PortalSyncedOffer].self, forKey: .offers) ?? []
    }
}

/// Result of applying an on-device portal sync payload.
public struct PortalSyncReport: Hashable, Sendable, Codable {
    public var accountID: String
    public var updatedBenefits: Int
    public var createdOffers: Int
    public var updatedOffers: Int
    public var rejectedStrings: Int
    public var summary: String

    public init(accountID: String, updatedBenefits: Int, createdOffers: Int, updatedOffers: Int,
                rejectedStrings: Int, summary: String) {
        self.accountID = accountID
        self.updatedBenefits = updatedBenefits
        self.createdOffers = createdOffers
        self.updatedOffers = updatedOffers
        self.rejectedStrings = rejectedStrings
        self.summary = summary
    }
}

// MARK: - Action payloads & API

/// Creates or updates a card benefit profile on an existing credit account.
public struct SaveCardBenefitProfile: Hashable, Sendable, Codable {
    public var accountID: String
    public var templateID: String?
    public var cardName: String
    public var issuer: String
    public var annualFee: Money
    public var anniversaryMonth: Int?
    public var anniversaryDay: Int?
    public var renewalDate: Date?
    public var applyTemplateDefaults: Bool
    public var isOptedOut: Bool
    /// Undo payload when removing a newly created profile or restoring a prior one.
    public var removesProfile: Bool
    public var restore: CardBenefitProfile?

    public init(accountID: String, templateID: String? = nil, cardName: String, issuer: String,
                annualFee: Money, anniversaryMonth: Int? = nil, anniversaryDay: Int? = nil,
                renewalDate: Date? = nil, applyTemplateDefaults: Bool = true, isOptedOut: Bool = false,
                removesProfile: Bool = false, restore: CardBenefitProfile? = nil) {
        self.accountID = accountID
        self.templateID = templateID
        self.cardName = cardName
        self.issuer = issuer
        self.annualFee = annualFee
        self.anniversaryMonth = anniversaryMonth
        self.anniversaryDay = anniversaryDay
        self.renewalDate = renewalDate
        self.applyTemplateDefaults = applyTemplateDefaults
        self.isOptedOut = isOptedOut
        self.removesProfile = removesProfile
        self.restore = restore
    }

    enum CodingKeys: String, CodingKey {
        case accountID, templateID, cardName, issuer, annualFee, anniversaryMonth, anniversaryDay
        case renewalDate, applyTemplateDefaults, isOptedOut, removesProfile, restore
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accountID = try c.decode(String.self, forKey: .accountID)
        templateID = try c.decodeIfPresent(String.self, forKey: .templateID)
        cardName = try c.decodeIfPresent(String.self, forKey: .cardName) ?? ""
        issuer = try c.decodeIfPresent(String.self, forKey: .issuer) ?? ""
        annualFee = try c.decodeIfPresent(Money.self, forKey: .annualFee) ?? .zero
        anniversaryMonth = try c.decodeIfPresent(Int.self, forKey: .anniversaryMonth)
        anniversaryDay = try c.decodeIfPresent(Int.self, forKey: .anniversaryDay)
        renewalDate = try c.decodeIfPresent(Date.self, forKey: .renewalDate)
        applyTemplateDefaults = try c.decodeIfPresent(Bool.self, forKey: .applyTemplateDefaults) ?? true
        isOptedOut = try c.decodeIfPresent(Bool.self, forKey: .isOptedOut) ?? false
        removesProfile = try c.decodeIfPresent(Bool.self, forKey: .removesProfile) ?? false
        restore = try c.decodeIfPresent(CardBenefitProfile.self, forKey: .restore)
    }
}

/// Adds or updates a single benefit on a card profile.
public struct SaveCardBenefit: Hashable, Sendable, Codable {
    public var accountID: String
    public var benefit: CardBenefit

    public init(accountID: String, benefit: CardBenefit) {
        self.accountID = accountID
        self.benefit = benefit
    }
}

/// Removes one benefit from a card profile.
public struct RemoveCardBenefit: Hashable, Sendable, Codable {
    public var accountID: String
    public var benefitID: String

    public init(accountID: String, benefitID: String) {
        self.accountID = accountID
        self.benefitID = benefitID
    }
}

/// Marks or unmarks a benefit cycle as manually redeemed (useful for wallet credits and certificates).
public struct MarkBenefitRedeemed: Hashable, Sendable, Codable {
    public var accountID: String
    public var benefitID: String
    public var periodKey: String
    public var isRedeemed: Bool
    public var amount: Money?
    public var note: String?
    /// True on undo to delete a previously absent mark rather than storing `isRedeemed = false`.
    public var clearsMark: Bool

    public init(accountID: String, benefitID: String, periodKey: String, isRedeemed: Bool,
                amount: Money? = nil, note: String? = nil, clearsMark: Bool = false) {
        self.accountID = accountID
        self.benefitID = benefitID
        self.periodKey = periodKey
        self.isRedeemed = isRedeemed
        self.amount = amount
        self.note = note
        self.clearsMark = clearsMark
    }

    enum CodingKeys: String, CodingKey {
        case accountID, benefitID, periodKey, isRedeemed, amount, note, clearsMark
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accountID = try c.decode(String.self, forKey: .accountID)
        benefitID = try c.decode(String.self, forKey: .benefitID)
        periodKey = try c.decode(String.self, forKey: .periodKey)
        isRedeemed = try c.decode(Bool.self, forKey: .isRedeemed)
        amount = try c.decodeIfPresent(Money.self, forKey: .amount)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        clearsMark = try c.decodeIfPresent(Bool.self, forKey: .clearsMark) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(accountID, forKey: .accountID)
        try c.encode(benefitID, forKey: .benefitID)
        try c.encode(periodKey, forKey: .periodKey)
        try c.encode(isRedeemed, forKey: .isRedeemed)
        try c.encodeIfPresent(amount, forKey: .amount)
        try c.encodeIfPresent(note, forKey: .note)
        if clearsMark { try c.encode(true, forKey: .clearsMark) }
    }
}

/// Saves, updates, or removes a targeted merchant card offer.
public struct SaveCardOffer: Hashable, Sendable, Codable {
    public var offer: CardOffer
    public var removesOfferID: String?
    public var restore: CardOffer?

    public init(offer: CardOffer, removesOfferID: String? = nil, restore: CardOffer? = nil) {
        self.offer = offer
        self.removesOfferID = removesOfferID
        self.restore = restore
    }
}

/// Client and server interface for card benefits & offers tracking.
public protocol CardBenefitsAPI: Sendable {
    func cardBenefitsSummary() async throws -> CardBenefitsSummary
    func benefitAlerts() async throws -> BenefitAlerts
    func applyPortalSync(_ payload: PortalSyncPayload) async throws -> PortalSyncReport
}

extension ServerStatus {
    /// First server version with card benefits, offers, portal sync, and benefit alerts (`0.7.0`).
    public static let cardBenefitsSince = "0.7.0"
}
