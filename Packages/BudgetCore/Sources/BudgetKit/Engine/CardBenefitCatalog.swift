import Foundation

/// Built-in card benefit templates (Amex Gold, Amex Platinum, Chase Sapphire Reserve,
/// United Explorer, Chase Sapphire Preferred).
/// Every template is an editable starting point copied into `CardBenefitProfile` when persisted.
public enum CardBenefitCatalog {
    /// All built-in card product templates.
    public static let templates: [CardProductTemplate] = [
        amexGold,
        amexPlatinum,
        chaseSapphireReserve,
        unitedExplorer,
        chaseSapphirePreferred,
    ]

    /// Finds a template by its stable identifier.
    public static func template(id: String) -> CardProductTemplate? {
        templates.first { $0.id == id }
    }

    /// Name matches can preselect a starting point in setup. Never infer a product from
    /// a fee or a merchant, or create a profile just because its name resembles a template.
    public static func suggestedTemplate(for account: Account, in catalog: [CardProductTemplate] = templates) -> CardProductTemplate? {
        guard account.kind == .credit else { return nil }
        func words(_ text: String) -> String {
            " " + text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        }
        let institution = words(account.institution)
        let names = [words(account.displayName), words(account.name)]
        let matches = catalog.filter { template in
            let issuers = [template.issuer] + template.institutionKeywords
            guard issuers.contains(where: { !$0.isEmpty && institution.contains(words($0)) }) else { return false }
            return ([template.cardName] + template.nameKeywords).contains { alias in
                !alias.isEmpty && names.contains(where: { $0.contains(words(alias)) })
            }
        }
        return matches.count == 1 ? matches.first : nil
    }

    /// Builds merchant + descriptor `RuleMatch` pairs so keywords match regardless of bank formatting.
    private static func matchPairs(_ keywords: [String], direction: TransactionFilter.Direction? = nil,
                                   minAmount: DecimalAmount? = nil, maxAmount: DecimalAmount? = nil) -> [RuleMatch] {
        keywords.flatMap { kw in
            [
                RuleMatch(merchantContains: kw, direction: direction, minAmount: minAmount, maxAmount: maxAmount),
                RuleMatch(descriptorContains: kw, direction: direction, minAmount: minAmount, maxAmount: maxAmount),
            ]
        }
    }

    // MARK: - Amex Gold ($325)

    public static let amexGold = CardProductTemplate(
        id: "amex-gold",
        issuer: "American Express",
        cardName: "Amex Gold",
        annualFee: Money(325),
        nameKeywords: ["amex gold", "gold card"],
        institutionKeywords: ["amex", "american express"],
        defaultBenefits: [
            CardBenefit(
                id: "amex-gold-uber-cash",
                name: "Uber Cash",
                merchantLabel: "Uber & Uber Eats",
                notes: "$10/mo wallet credit added automatically to your Uber account when Gold is linked.",
                cadence: .monthly,
                periodAmount: Money(10),
                mode: .walletCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["uber cash", "uber credit"]),
                spendMatches: matchPairs(["uber"], direction: .moneyOut),
                portalKey: "uber_cash"
            ),
            CardBenefit(
                id: "amex-gold-dining",
                name: "Dining Credit",
                merchantLabel: "Grubhub, Seamless, Five Guys, Cheesecake Factory, Buffalo Wild Wings, Wonder",
                notes: "Requires one-time enrollment in the Amex app or portal.",
                cadence: .monthly,
                periodAmount: Money(10),
                mode: .statementCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["dining credit", "amex dining", "grubhub credit", "seamless credit"]),
                spendMatches: matchPairs(["grubhub", "seamless", "five guys", "cheesecake factory", "buffalo wild", "wonder"], direction: .moneyOut),
                portalKey: "dining"
            ),
            CardBenefit(
                id: "amex-gold-dunkin",
                name: "Dunkin' Credit",
                merchantLabel: "Dunkin'",
                notes: "Requires one-time enrollment. Works at U.S. Dunkin' locations and app.",
                cadence: .monthly,
                periodAmount: Money(7),
                mode: .statementCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["dunkin credit", "amex dunkin"]),
                spendMatches: matchPairs(["dunkin"], direction: .moneyOut),
                portalKey: "dunkin"
            ),
            CardBenefit(
                id: "amex-gold-resy",
                name: "Resy Credit",
                merchantLabel: "Resy & Tock restaurants",
                notes: "$50 Jan–Jun and $50 Jul–Dec at U.S. Resy/Tock restaurants. Enrollment required.",
                cadence: .semiAnnual,
                periodAmount: Money(50),
                mode: .statementCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["resy", "tock credit"]),
                spendMatches: matchPairs(["resy", "tock"], direction: .moneyOut),
                portalKey: "resy"
            ),
            CardBenefit(
                id: "amex-gold-hotel",
                name: "The Hotel Collection Credit",
                merchantLabel: "Amex Travel (2+ nights)",
                notes: "$100 on-property experience credit on prepaid 2+ consecutive night bookings.",
                cadence: .calendarYear,
                periodAmount: Money(100),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["hotel collection", "amex travel credit"]),
                spendMatches: matchPairs(["amex travel", "hotel collection"], direction: .moneyOut),
                isEnabled: true,
                isSituational: true,
                portalKey: "hotel_collection"
            ),
        ]
    )

    // MARK: - Amex Platinum ($895 refreshed lineup)

    public static let amexPlatinum = CardProductTemplate(
        id: "amex-platinum",
        issuer: "American Express",
        cardName: "Amex Platinum",
        annualFee: Money(895),
        nameKeywords: ["platinum"],
        institutionKeywords: ["amex", "american express"],
        defaultBenefits: [
            CardBenefit(
                id: "amex-plat-uber-cash",
                name: "Uber Cash",
                merchantLabel: "Uber & Uber Eats",
                notes: "$15/mo Jan–Nov and $35 in Dec ($200/yr total).",
                cadence: .monthly,
                periodAmount: Money(15),
                decemberBonus: Money(20),
                mode: .walletCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["uber cash", "uber credit"]),
                spendMatches: matchPairs(["uber"], direction: .moneyOut),
                portalKey: "uber_cash"
            ),
            CardBenefit(
                id: "amex-plat-uber-one",
                name: "Uber One Credit",
                merchantLabel: "Uber One membership",
                notes: "Up to $120/yr in statement credits on an auto-renewing Uber One membership.",
                cadence: .calendarYear,
                periodAmount: Money(120),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["uber one credit", "uberone credit"]),
                spendMatches: matchPairs(["uber one", "uberone"], direction: .moneyOut),
                portalKey: "uber_one"
            ),
            CardBenefit(
                id: "amex-plat-digital",
                name: "Digital Entertainment Credit",
                merchantLabel: "Disney+, ESPN+, Hulu, NYTimes, Peacock, WSJ, Paramount+, YouTube",
                notes: "Up to $25/mo ($300/yr). Requires one-time enrollment.",
                cadence: .monthly,
                periodAmount: Money(25),
                mode: .statementCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["digital ent", "entertainment credit", "amex digital"]),
                spendMatches: matchPairs(["disney", "espn", "hulu", "nytimes", "new york times", "peacock", "wall street journal", "wsj", "paramount", "youtube"], direction: .moneyOut),
                portalKey: "digital_ent"
            ),
            CardBenefit(
                id: "amex-plat-resy",
                name: "Resy Credit",
                merchantLabel: "Resy & Tock restaurants",
                notes: "$100/quarter ($400/yr) on U.S. Resy & Tock dining. Enrollment required.",
                cadence: .quarterly,
                periodAmount: Money(100),
                mode: .statementCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["resy", "tock credit"]),
                spendMatches: matchPairs(["resy", "tock"], direction: .moneyOut),
                portalKey: "resy"
            ),
            CardBenefit(
                id: "amex-plat-lululemon",
                name: "lululemon Credit",
                merchantLabel: "lululemon",
                notes: "$75/quarter ($300/yr) at U.S. stores & website. Enrollment required.",
                cadence: .quarterly,
                periodAmount: Money(75),
                mode: .statementCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["lululemon credit", "lululemon"]),
                spendMatches: matchPairs(["lululemon"], direction: .moneyOut),
                portalKey: "lululemon"
            ),
            CardBenefit(
                id: "amex-plat-hotel",
                name: "Hotel Credit",
                merchantLabel: "Fine Hotels + Resorts / Hotel Collection / Airbnb Luxe",
                notes: "$300 Jan–Jun & $300 Jul–Dec ($600/yr) on prepaid Amex Travel stays.",
                cadence: .semiAnnual,
                periodAmount: Money(300),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["fhr", "fine hotels", "hotel collection", "amex travel hotel"]),
                spendMatches: matchPairs(["amex travel", "fine hotels", "hotel collection", "airbnb luxe"], direction: .moneyOut),
                portalKey: "fhr_hotel"
            ),
            CardBenefit(
                id: "amex-plat-airline",
                name: "Airline Fee Credit",
                merchantLabel: "Selected qualifying airline",
                notes: "Up to $200/yr on incidental fees (bags, seat fees) with your enrolled airline.",
                cadence: .calendarYear,
                periodAmount: Money(200),
                mode: .statementCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["airline fee", "airline credit"]),
                spendMatches: matchPairs(["united", "delta", "american air", "jetblue", "southwest", "alaska air"], direction: .moneyOut),
                portalKey: "airline_fee"
            ),
            CardBenefit(
                id: "amex-plat-walmart",
                name: "Walmart+ Credit",
                merchantLabel: "Walmart+",
                notes: "Covers $12.95/mo Walmart+ monthly membership.",
                cadence: .monthly,
                periodAmount: Money(minorUnits: 1295),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["walmart credit", "walmart+ credit", "walmart plus credit"]),
                spendMatches: matchPairs(["walmart+", "walmart plus", "walmart"], direction: .moneyOut),
                portalKey: "walmart_plus"
            ),
            CardBenefit(
                id: "amex-plat-clear",
                name: "CLEAR Plus Credit",
                merchantLabel: "CLEAR Plus",
                notes: "Up to $199/yr toward CLEAR Plus airport security membership.",
                cadence: .calendarYear,
                periodAmount: Money(199),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["clear credit", "clear plus credit"]),
                spendMatches: matchPairs(["clearme", "clear plus"], direction: .moneyOut),
                portalKey: "clear_plus"
            ),
            CardBenefit(
                id: "amex-plat-equinox",
                name: "Equinox Credit",
                merchantLabel: "Equinox",
                notes: "Up to $300/yr on eligible Equinox memberships. Enable if you hold a membership.",
                cadence: .calendarYear,
                periodAmount: Money(300),
                mode: .statementCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["equinox credit"]),
                spendMatches: matchPairs(["equinox"], direction: .moneyOut),
                isEnabled: false,
                portalKey: "equinox"
            ),
            CardBenefit(
                id: "amex-plat-global-entry",
                name: "Global Entry / TSA PreCheck",
                merchantLabel: "US CBP / TSA",
                notes: "Up to $120 statement credit every 4 years.",
                cadence: .multiYear,
                periodAmount: Money(120),
                periodYears: 4,
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["global entry", "tsa precheck"]),
                spendMatches: matchPairs(["global entry", "tsa precheck", "cbp"], direction: .moneyOut),
                isEnabled: true,
                isSituational: true,
                portalKey: "global_entry"
            ),
        ]
    )

    // MARK: - Chase Sapphire Reserve ($795 refreshed lineup)

    public static let chaseSapphireReserve = CardProductTemplate(
        id: "chase-sapphire-reserve",
        issuer: "Chase",
        cardName: "Chase Sapphire Reserve",
        annualFee: Money(795),
        nameKeywords: ["sapphire reserve", "csr"],
        institutionKeywords: ["chase"],
        defaultBenefits: [
            CardBenefit(
                id: "csr-travel",
                name: "Annual Travel Credit",
                merchantLabel: "Travel purchases",
                notes: "Automatically reimburses the first $300 in travel each cardmember anniversary year.",
                cadence: .cardmemberYear,
                periodAmount: Money(300),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["travel credit", "chase travel credit"]),
                spendMatches: matchPairs(["airline", "hotel", "uber", "lyft", "transit", "parking", "airbnb"], direction: .moneyOut),
                portalKey: "csr_travel"
            ),
            CardBenefit(
                id: "csr-doordash-rest",
                name: "DoorDash Restaurant Promo",
                merchantLabel: "DoorDash",
                notes: "$15/mo in-app restaurant promo credit with DashPass.",
                cadence: .monthly,
                periodAmount: Money(15),
                mode: .walletCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["doordash credit"]),
                spendMatches: matchPairs(["doordash"], direction: .moneyOut),
                portalKey: "doordash_rest"
            ),
            CardBenefit(
                id: "csr-doordash-nonrest",
                name: "DoorDash Non-Restaurant Promos",
                merchantLabel: "DoorDash Grocery / Retail / Convenience",
                notes: "Two $10/mo promos ($20/mo total) on non-restaurant DoorDash orders.",
                cadence: .monthly,
                periodAmount: Money(20),
                usesPerPeriod: 2,
                perUseCap: Money(10),
                mode: .walletCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["doordash promo"]),
                spendMatches: matchPairs(["doordash", "dashmart", "7-eleven", "walgreens", "cvs"], direction: .moneyOut),
                portalKey: "doordash_grocery"
            ),
            CardBenefit(
                id: "csr-the-edit",
                name: "The Edit Hotel Credit",
                merchantLabel: "The Edit by Chase Travel",
                notes: "Two $250 credits ($500/calendar year) on prepaid 2-night minimum stays at The Edit.",
                cadence: .calendarYear,
                periodAmount: Money(500),
                usesPerPeriod: 2,
                perUseCap: Money(250),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["the edit", "chase travel credit", "edit hotel"]),
                spendMatches: matchPairs(["the edit", "chase travel"], direction: .moneyOut),
                portalKey: "csr_edit"
            ),
            CardBenefit(
                id: "csr-select-hotel",
                name: "Select Chase Travel Hotel Credit",
                merchantLabel: "IHG, Omni, Virgin, Minor, Montage via Chase Travel",
                notes: "$250/yr on prepaid 2-night minimum stays at participating Chase Travel hotel brands.",
                cadence: .calendarYear,
                periodAmount: Money(250),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["ihg credit", "omni credit", "chase hotel credit"]),
                spendMatches: matchPairs(["chase travel", "ihg", "omni", "montage"], direction: .moneyOut),
                isEnabled: true,
                isSituational: true,
                portalKey: "csr_select_hotel"
            ),
            CardBenefit(
                id: "csr-dining",
                name: "Exclusive Tables Dining Credit",
                merchantLabel: "Sapphire Reserve Exclusive Tables",
                notes: "$150 Jan–Jun & $150 Jul–Dec ($300/yr) on participating OpenTable Exclusive Tables.",
                cadence: .semiAnnual,
                periodAmount: Money(150),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["exclusive tables", "sapphire dining", "chase dining credit"]),
                spendMatches: matchPairs(["opentable", "exclusive tables"], direction: .moneyOut),
                portalKey: "csr_dining"
            ),
            CardBenefit(
                id: "csr-stubhub",
                name: "StubHub / viagogo Credit",
                merchantLabel: "StubHub & viagogo",
                notes: "$150 Jan–Jun & $150 Jul–Dec ($300/yr). Activation required.",
                cadence: .semiAnnual,
                periodAmount: Money(150),
                mode: .statementCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["stubhub credit", "viagogo credit", "stubhub"]),
                spendMatches: matchPairs(["stubhub", "viagogo"], direction: .moneyOut),
                portalKey: "csr_stubhub"
            ),
            CardBenefit(
                id: "csr-lyft",
                name: "Lyft Credit",
                merchantLabel: "Lyft",
                notes: "$10/mo in-app Lyft credit when Reserve is linked.",
                cadence: .monthly,
                periodAmount: Money(10),
                mode: .walletCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["lyft credit"]),
                spendMatches: matchPairs(["lyft"], direction: .moneyOut),
                portalKey: "csr_lyft"
            ),
            CardBenefit(
                id: "csr-peloton",
                name: "Peloton Credit",
                merchantLabel: "Peloton",
                notes: "Up to $10/mo ($120/yr) toward eligible Peloton memberships. Enable if used.",
                cadence: .monthly,
                periodAmount: Money(10),
                mode: .statementCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["peloton credit"]),
                spendMatches: matchPairs(["peloton"], direction: .moneyOut),
                isEnabled: false,
                portalKey: "csr_peloton"
            ),
            CardBenefit(
                id: "csr-apple",
                name: "Apple TV+ & Apple Music",
                merchantLabel: "Apple Subscriptions",
                notes: "Complimentary individual subscriptions linked via Chase portal.",
                cadence: .calendarYear,
                periodAmount: Money(250),
                mode: .companionVoucher,
                requiresEnrollment: true,
                creditMatches: matchPairs(["apple tv", "apple music"]),
                spendMatches: matchPairs(["apple.com/bill"], direction: .moneyOut),
                isEnabled: true,
                isSituational: true,
                portalKey: "csr_apple"
            ),
            CardBenefit(
                id: "csr-global-entry",
                name: "Global Entry / TSA PreCheck / NEXUS",
                merchantLabel: "US CBP / TSA / NEXUS",
                notes: "Up to $120 statement credit every 4 years.",
                cadence: .multiYear,
                periodAmount: Money(120),
                periodYears: 4,
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["global entry", "tsa precheck", "nexus"]),
                spendMatches: matchPairs(["global entry", "tsa precheck", "nexus", "cbp"], direction: .moneyOut),
                isEnabled: true,
                isSituational: true,
                portalKey: "global_entry"
            ),
        ]
    )

    // MARK: - United Explorer Card ($150 refreshed lineup)

    public static let unitedExplorer = CardProductTemplate(
        id: "united-explorer",
        issuer: "Chase",
        cardName: "United Explorer",
        annualFee: Money(150),
        nameKeywords: ["united explorer", "unitedsm explorer", "united℠ explorer", "explorer card"],
        institutionKeywords: ["chase", "united"],
        defaultBenefits: [
            CardBenefit(
                id: "united-rideshare",
                name: "Rideshare Credit",
                merchantLabel: "Uber & Lyft",
                notes: "Up to $5/mo ($60/yr) in statement credits on rideshare purchases.",
                cadence: .monthly,
                periodAmount: Money(5),
                mode: .statementCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["rideshare credit", "united rideshare"]),
                spendMatches: matchPairs(["uber", "lyft"], direction: .moneyOut),
                portalKey: "united_rideshare"
            ),
            CardBenefit(
                id: "united-instacart",
                name: "Instacart Credit",
                merchantLabel: "Instacart",
                notes: "$10/mo in Instacart credits in-app when paying with United Explorer.",
                cadence: .monthly,
                periodAmount: Money(10),
                mode: .walletCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["instacart credit"]),
                spendMatches: matchPairs(["instacart"], direction: .moneyOut),
                portalKey: "united_instacart"
            ),
            CardBenefit(
                id: "united-hotels",
                name: "United Hotels Credit",
                merchantLabel: "United Hotels",
                notes: "Up to $50 twice per cardmember anniversary year ($100/yr) on prepaid United Hotels stays.",
                cadence: .cardmemberYear,
                periodAmount: Money(100),
                usesPerPeriod: 2,
                perUseCap: Money(50),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["united hotels", "united hotel credit"]),
                spendMatches: matchPairs(["united hotels"], direction: .moneyOut),
                isEnabled: true,
                isSituational: true,
                portalKey: "united_hotels"
            ),
            CardBenefit(
                id: "united-cars",
                name: "Avis & Budget Rental Credit",
                merchantLabel: "cars.united.com (Avis / Budget)",
                notes: "Up to $25 twice per cardmember year ($50/yr) in travel bank / rental credit on cars.united.com.",
                cadence: .cardmemberYear,
                periodAmount: Money(50),
                usesPerPeriod: 2,
                perUseCap: Money(25),
                mode: .walletCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["avis credit", "budget rent credit", "united car"]),
                spendMatches: matchPairs(["avis", "budget rent", "cars.united"], direction: .moneyOut),
                isEnabled: true,
                isSituational: true,
                portalKey: "united_cars"
            ),
            CardBenefit(
                id: "united-jsx",
                name: "JSX Flight Credit",
                merchantLabel: "JSX",
                notes: "Up to $100 per cardmember year toward JSX flights booked directly.",
                cadence: .cardmemberYear,
                periodAmount: Money(100),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["jsx credit"]),
                spendMatches: matchPairs(["jsx"], direction: .moneyOut),
                isEnabled: true,
                isSituational: true,
                portalKey: "united_jsx"
            ),
            CardBenefit(
                id: "united-global-entry",
                name: "Global Entry / TSA PreCheck / NEXUS",
                merchantLabel: "US CBP / TSA / NEXUS",
                notes: "Up to $120 statement credit every 4 years.",
                cadence: .multiYear,
                periodAmount: Money(120),
                periodYears: 4,
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["global entry", "tsa precheck", "nexus"]),
                spendMatches: matchPairs(["global entry", "tsa precheck", "nexus", "cbp"], direction: .moneyOut),
                isEnabled: true,
                isSituational: true,
                portalKey: "global_entry"
            ),
        ]
    )

    // MARK: - Chase Sapphire Preferred ($95)

    public static let chaseSapphirePreferred = CardProductTemplate(
        id: "chase-sapphire-preferred",
        issuer: "Chase",
        cardName: "Chase Sapphire Preferred",
        annualFee: Money(95),
        nameKeywords: ["sapphire preferred", "csp"],
        institutionKeywords: ["chase"],
        defaultBenefits: [
            CardBenefit(
                id: "csp-hotel",
                name: "Annual Chase Travel Hotel Credit",
                merchantLabel: "Chase Travel",
                notes: "Up to $50 per cardmember anniversary year on hotel stays booked through Chase Travel.",
                cadence: .cardmemberYear,
                periodAmount: Money(50),
                mode: .statementCredit,
                requiresEnrollment: false,
                creditMatches: matchPairs(["hotel credit", "chase travel credit"]),
                spendMatches: matchPairs(["chase travel"], direction: .moneyOut),
                portalKey: "csp_hotel"
            ),
            CardBenefit(
                id: "csp-doordash",
                name: "DoorDash Non-Restaurant Promo",
                merchantLabel: "DoorDash Grocery & Convenience",
                notes: "$10/mo in-app promo on eligible non-restaurant DoorDash orders.",
                cadence: .monthly,
                periodAmount: Money(10),
                mode: .walletCredit,
                requiresEnrollment: true,
                creditMatches: matchPairs(["doordash promo", "doordash credit"]),
                spendMatches: matchPairs(["doordash", "dashmart"], direction: .moneyOut),
                portalKey: "doordash_grocery"
            ),
        ]
    )
}

extension Ledger {
    /// Reuse the configuration of a card already set up on this ledger, including
    /// issuer imports. Usage, enrollments, choices and account-scoped rules stay on that card.
    var benefitTemplates: [CardProductTemplate] {
        let copies = cardBenefitProfiles.compactMap { profile -> CardProductTemplate? in
            guard !profile.isOptedOut, !profile.benefits.isEmpty, profile.templateID == nil,
                  accounts.contains(where: { $0.kind == .credit && $0.id == profile.accountID }) else { return nil }
            var items = profile.benefits
            for i in items.indices {
                items[i].portalSnapshot = nil
                items[i].priorReadings = nil
                items[i].selectedChoice = nil
                items[i].enrollmentState = items[i].requiresEnrollment ? .requiredUnenrolled : .notRequired
                items[i].creditMatches.removeAll { $0.accountID != nil }
                items[i].spendMatches.removeAll { $0.accountID != nil }
            }
            return CardProductTemplate(id: "copy:\(profile.accountID)", issuer: profile.issuer,
                                       cardName: profile.cardName, annualFee: profile.annualFee,
                                       nameKeywords: [], institutionKeywords: [], defaultBenefits: items)
        }
        return CardBenefitCatalog.templates + copies
    }
}
