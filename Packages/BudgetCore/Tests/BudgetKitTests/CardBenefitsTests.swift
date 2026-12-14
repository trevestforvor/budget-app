import Foundation
import Testing
@testable import BudgetKit

@Suite("Card benefits & offers")
struct CardBenefitsTests {
    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private static func baseState(cardID: String = "amex-gold-1", fee: Money = Money(325)) -> LedgerState {
        var state = LedgerState.empty
        state.accounts = [
            Account(id: cardID, name: "Gold Card", institution: "American Express", kind: .credit, balance: Money(-120), source: .plaid, mask: "1008"),
        ]
        return state
    }

    @Test("Templates cover Amex Gold ($325), Amex Platinum ($895), CSR ($795), United Explorer ($150), and CSP ($95)")
    func catalogAndSuggestions() {
        #expect(CardBenefitCatalog.templates.map(\.id) == [
            "amex-gold", "amex-platinum", "chase-sapphire-reserve", "united-explorer", "chase-sapphire-preferred",
        ])
        #expect(CardBenefitCatalog.amexGold.annualFee == Money(325))
        #expect(CardBenefitCatalog.amexPlatinum.annualFee == Money(895))
        #expect(CardBenefitCatalog.chaseSapphireReserve.annualFee == Money(795))
        #expect(CardBenefitCatalog.unitedExplorer.annualFee == Money(150))
        #expect(CardBenefitCatalog.chaseSapphirePreferred.annualFee == Money(95))

        let gold = Account(id: "c1", name: "American Express Gold Card", institution: "American Express", kind: .credit, balance: .zero, source: .plaid)
        let plat = Account(id: "c2", name: "Platinum Card®", institution: "American Express", kind: .credit, balance: .zero, source: .plaid)
        let csr = Account(id: "c3", name: "Chase Sapphire Reserve", institution: "Chase", kind: .credit, balance: .zero, source: .plaid)
        let explorer = Account(id: "c4", name: "UnitedSM Explorer Card", institution: "Chase", kind: .credit, balance: .zero, source: .plaid)
        let csp = Account(id: "c5", name: "Card", institution: "Chase", kind: .credit, balance: .zero, source: .plaid, nickname: "Sapphire Preferred")
        let generic = Account(id: "c6", name: "Custom Rewards", institution: "Local Credit Union", kind: .credit, balance: .zero, source: .fileImport)

        #expect(CardBenefitCatalog.suggestedTemplate(for: gold)?.id == "amex-gold")
        #expect(CardBenefitCatalog.suggestedTemplate(for: plat)?.id == "amex-platinum")
        #expect(CardBenefitCatalog.suggestedTemplate(for: csr)?.id == "chase-sapphire-reserve")
        #expect(CardBenefitCatalog.suggestedTemplate(for: explorer)?.id == "united-explorer")
        #expect(CardBenefitCatalog.suggestedTemplate(for: csp)?.id == "chase-sapphire-preferred")
        #expect(CardBenefitCatalog.suggestedTemplate(for: generic) == nil)
    }

    @Test("All 7 cadences compute accurate windows, Dec Uber bonus, and leap-safe Feb 29 anniversary")
    func cycleWindowsAndLeapYear() {
        let profile = CardBenefitProfile(
            accountID: "c1",
            templateID: "amex-platinum",
            cardName: "Platinum Card",
            issuer: "American Express",
            annualFee: Money(895),
            anniversaryMonth: 2,
            anniversaryDay: 29,
            benefits: [
                CardBenefit(id: "m", name: "Uber Cash", merchantLabel: "Uber", cadence: .monthly, periodAmount: Money(15), decemberBonus: Money(20)),
                CardBenefit(id: "q", name: "Resy", merchantLabel: "Resy", cadence: .quarterly, periodAmount: Money(100)),
                CardBenefit(id: "s", name: "Hotel", merchantLabel: "FHR", cadence: .semiAnnual, periodAmount: Money(300)),
                CardBenefit(id: "cy", name: "Airline", merchantLabel: "Airline", cadence: .calendarYear, periodAmount: Money(200)),
                CardBenefit(id: "ay", name: "Travel", merchantLabel: "Travel", cadence: .cardmemberYear, periodAmount: Money(300)),
                CardBenefit(id: "my", name: "Global Entry", merchantLabel: "CBP", cadence: .multiYear, periodAmount: Money(120), periodYears: 4),
                CardBenefit(id: "ot", name: "Welcome", merchantLabel: "Bonus", cadence: .oneTime, periodAmount: Money(50)),
            ],
            updatedAt: Self.date(2026, 1, 1)
        )
        let dec = Ledger(state: Self.baseState(cardID: "c1", fee: Money(895)), now: Self.date(2026, 12, 15), calendar: Self.utc)
        let monthly = dec.periodWindow(for: profile.benefits[0], profile: profile, containing: Self.date(2026, 12, 15))
        #expect(monthly.key == "2026-12" && monthly.expectedAmount == Money(35))

        let q4 = dec.periodWindow(for: profile.benefits[1], profile: profile, containing: Self.date(2026, 10, 1))
        #expect(q4.key == "2026-Q4")

        let h2 = dec.periodWindow(for: profile.benefits[2], profile: profile, containing: Self.date(2026, 7, 1))
        #expect(h2.key == "2026-H2")

        let cy = dec.periodWindow(for: profile.benefits[3], profile: profile, containing: Self.date(2026, 6, 1))
        #expect(cy.key == "2026")

        // Non-leap year 2026 clamps Feb 29 -> Feb 28 safely without crashing or drifting.
        let beforeAnniv = dec.periodWindow(for: profile.benefits[4], profile: profile, containing: Self.date(2026, 2, 27))
        let onAnniv = dec.periodWindow(for: profile.benefits[4], profile: profile, containing: Self.date(2026, 2, 28))
        #expect(beforeAnniv.key == "anniv-2025")
        #expect(onAnniv.key == "anniv-2026")

        let my = dec.periodWindow(for: profile.benefits[5], profile: profile, containing: Self.date(2027, 5, 1))
        #expect(my.key == "multi-2024")
        let myNext = dec.periodWindow(for: profile.benefits[5], profile: profile, containing: Self.date(2028, 1, 1))
        #expect(myNext.key == "multi-2028")

        let ot = dec.periodWindow(for: profile.benefits[6], profile: profile, containing: Self.date(2026, 9, 20))
        #expect(ot.key == "once")
    }

    @Test("10-day cross-period credit lag attributes Aug 29 spend + Sept 3 credit to Aug without double-counting")
    func crossPeriodLagAndNoDoubleCount() {
        var state = Self.baseState()
        state.cardBenefitProfiles = [
            CardBenefitProfile(
                accountID: "amex-gold-1",
                templateID: "amex-gold",
                cardName: "Gold Card",
                issuer: "American Express",
                annualFee: Money(325),
                benefits: [
                    CardBenefit(
                        id: "dining",
                        name: "Dining Credit",
                        merchantLabel: "Grubhub",
                        cadence: .monthly,
                        periodAmount: Money(10),
                        creditMatches: [RuleMatch(descriptorContains: "DINING CREDIT")],
                        spendMatches: [RuleMatch(merchantContains: "Grubhub", direction: .moneyOut)]
                    ),
                ],
                updatedAt: Self.date(2026, 8, 1)
            ),
        ]
        state.transactions = [
            LedgerTransaction(id: "tx-spend-aug", accountID: "amex-gold-1", postedAt: Self.date(2026, 8, 29),
                              merchant: "Grubhub", rawDescription: "GRUBHUB*ORDER", amount: Money(-14),
                              categorization: Categorization(categoryID: "dining", confidence: 1, tier: .user, needsReview: false),
                              isPending: false, source: .plaid),
            LedgerTransaction(id: "tx-credit-sep3", accountID: "amex-gold-1", postedAt: Self.date(2026, 9, 3),
                              merchant: "Dining credit", rawDescription: "AMEX DINING CREDIT", amount: Money(10),
                              categorization: Categorization(categoryID: "card-rewards", confidence: 1, tier: .user, needsReview: false),
                              isPending: false, source: .plaid),
        ]

        // Evaluating in September: Sept 3 credit went to August, so September stays unused ($10 remaining),
        // while YTD redeemed includes August ($10).
        let sept = Ledger(state: state, now: Self.date(2026, 9, 10), calendar: Self.utc)
        let summary = sept.cardBenefitsSummary()
        let card = summary.profiles[0]
        let dining = card.benefits[0]
        #expect(dining.periodKey == "2026-09")
        #expect(dining.postedCredit == .zero)
        #expect(dining.remaining == Money(10))
        #expect(dining.state == .unused)
        #expect(card.redeemedThisYear == Money(10))
    }

    @Test("Clawbacks subtract credit and perUseCap / usesPerPeriod enforce per-use maximums")
    func clawbacksAndPerUseCaps() {
        var state = Self.baseState()
        state.cardBenefitProfiles = [
            CardBenefitProfile(
                accountID: "amex-gold-1",
                templateID: "chase-sapphire-reserve",
                cardName: "Sapphire Reserve",
                issuer: "Chase",
                annualFee: Money(795),
                benefits: [
                    CardBenefit(
                        id: "doordash-nonrest",
                        name: "DoorDash Non-Restaurant",
                        merchantLabel: "DoorDash",
                        cadence: .monthly,
                        periodAmount: Money(20),
                        usesPerPeriod: 2,
                        perUseCap: Money(10),
                        creditMatches: [RuleMatch(descriptorContains: "DOORDASH PROMO")],
                        spendMatches: [RuleMatch(merchantContains: "DoorDash", direction: .moneyOut)]
                    ),
                    CardBenefit(
                        id: "resy",
                        name: "Resy Credit",
                        merchantLabel: "Resy",
                        cadence: .quarterly,
                        periodAmount: Money(100),
                        creditMatches: [RuleMatch(descriptorContains: "RESY CREDIT")],
                        spendMatches: [RuleMatch(merchantContains: "Resy", direction: .moneyOut)]
                    ),
                ],
                updatedAt: Self.date(2026, 9, 1)
            ),
        ]
        state.transactions = [
            // Single $18 credit should cap at 1 use * $10 perUseCap.
            LedgerTransaction(id: "c1", accountID: "amex-gold-1", postedAt: Self.date(2026, 9, 4),
                              merchant: "DoorDash Promo", rawDescription: "DOORDASH PROMO CREDIT", amount: Money(18),
                              categorization: nil, isPending: false, source: .plaid),
            // $100 credit followed by $40 clawback reversal nets to $60.
            LedgerTransaction(id: "c2", accountID: "amex-gold-1", postedAt: Self.date(2026, 9, 5),
                              merchant: "Resy Credit", rawDescription: "RESY CREDIT", amount: Money(100),
                              categorization: nil, isPending: false, source: .plaid),
            LedgerTransaction(id: "c3", accountID: "amex-gold-1", postedAt: Self.date(2026, 9, 10),
                              merchant: "Resy Reversal", rawDescription: "RESY CREDIT CLAWBACK", amount: Money(-40),
                              categorization: nil, isPending: false, source: .plaid),
        ]

        let ledger = Ledger(state: state, now: Self.date(2026, 9, 15), calendar: Self.utc)
        let benefits = ledger.cardBenefitsSummary().profiles[0].benefits
        let dd = benefits.first { $0.benefit.id == "doordash-nonrest" }!
        #expect(dd.postedCredit == Money(10))
        #expect(dd.usesCount == 1 && dd.usesExpected == 2)
        #expect(dd.remaining == Money(10))

        let resy = benefits.first { $0.benefit.id == "resy" }!
        #expect(resy.postedCredit == Money(60))
        #expect(resy.remaining == Money(40))
        #expect(resy.state == .partial)
    }

    @Test("Alerts fire at 10d/5d/24h expiry, 14d missing credit, and all-cadence resets + DayDigest facts")
    func alertsAndAllCadenceRefreshes() {
        var state = Self.baseState()
        state.cardBenefitProfiles = [
            CardBenefitProfile(
                accountID: "amex-gold-1",
                templateID: "amex-platinum",
                cardName: "Amex Platinum",
                issuer: "American Express",
                annualFee: Money(895),
                anniversaryMonth: 7,
                anniversaryDay: 1,
                benefits: [
                    CardBenefit(id: "m", name: "Uber Cash", merchantLabel: "Uber", cadence: .monthly, periodAmount: Money(15)),
                    CardBenefit(id: "q", name: "Resy", merchantLabel: "Resy", cadence: .quarterly, periodAmount: Money(100)),
                    CardBenefit(id: "s", name: "Hotel", merchantLabel: "FHR", cadence: .semiAnnual, periodAmount: Money(300)),
                    CardBenefit(id: "cy", name: "Airline", merchantLabel: "Airline", cadence: .calendarYear, periodAmount: Money(200)),
                    CardBenefit(id: "ay", name: "Anniversary Travel", merchantLabel: "Travel", cadence: .cardmemberYear, periodAmount: Money(300)),
                    CardBenefit(
                        id: "dunkin",
                        name: "Dunkin'",
                        merchantLabel: "Dunkin'",
                        cadence: .monthly,
                        periodAmount: Money(7),
                        creditMatches: [RuleMatch(descriptorContains: "DUNKIN CREDIT")],
                        spendMatches: [RuleMatch(merchantContains: "Dunkin", direction: .moneyOut)]
                    ),
                ],
                updatedAt: Self.date(2026, 1, 1)
            ),
        ]

        // 1. July 1 hits monthly + quarterly + semiAnnual + cardmemberYear (July 1 anniversary) all at once!
        let july1 = Ledger(state: state, now: Self.date(2026, 7, 1, 10), calendar: Self.utc)
        let julyAlerts = july1.benefitAlerts()
        let julyCadences = Set(julyAlerts.alerts.filter { $0.kind == .refreshed }.compactMap(\.cadence))
        #expect(julyCadences == [.monthly, .quarterly, .semiAnnual, .cardmemberYear])
        let digestJuly1 = july1.dayDigest("2026-07-01", from: Self.date(2026, 7, 1, 0))
        #expect(digestJuly1.facts.contains { $0.text.contains("Refreshed monthly, quarterly, semi-annual, anniversary year perks") })

        // 2. January 1 hits monthly, quarterly, semiAnnual, and calendarYear.
        let jan1 = Ledger(state: state, now: Self.date(2026, 1, 1, 10), calendar: Self.utc)
        let janCadences = Set(jan1.benefitAlerts().alerts.filter { $0.kind == .refreshed }.compactMap(\.cadence))
        #expect(janCadences == [.monthly, .quarterly, .semiAnnual, .calendarYear])

        // 3. September 21 (10d left), September 26 (5d left), September 30 (last 24h) hit days10 -> days5 -> hours24!
        let d10 = Ledger(state: state, now: Self.date(2026, 9, 21), calendar: Self.utc).benefitAlerts().alerts
        #expect(d10.contains { $0.benefitID == "dunkin" && $0.threshold == .days10 })

        let d5 = Ledger(state: state, now: Self.date(2026, 9, 26), calendar: Self.utc).benefitAlerts().alerts
        #expect(d5.contains { $0.benefitID == "dunkin" && $0.threshold == .days5 })

        let h24 = Ledger(state: state, now: Self.date(2026, 9, 30), calendar: Self.utc).benefitAlerts().alerts
        #expect(h24.contains { $0.benefitID == "dunkin" && $0.threshold == .hours24 })

        // 4. Qualifying Dunkin' purchase 15 days ago with no credit suppresses expiry nagging and fires missing14d.
        var missingState = state
        missingState.transactions = [
            LedgerTransaction(id: "dunkin-1", accountID: "amex-gold-1", postedAt: Self.date(2026, 9, 5),
                              merchant: "Dunkin'", rawDescription: "DUNKIN #3401", amount: Money(-7.50),
                              categorization: nil, isPending: false, source: .plaid),
        ]
        let sep20 = Ledger(state: missingState, now: Self.date(2026, 9, 20), calendar: Self.utc).benefitAlerts().alerts
        #expect(sep20.contains { $0.benefitID == "dunkin" && $0.kind == .missingCredit && $0.threshold == .missing14d })
        #expect(!sep20.contains { $0.benefitID == "dunkin" && $0.kind == .expiring })
    }

    @Test("Actions, lossless undo, portal sync sanitizer, and ID migration")
    func actionsUndoSanitizerAndMigration() throws {
        var ledger = Ledger(state: Self.baseState(), now: Self.date(2026, 9, 20), calendar: Self.utc)

        // Setup profile -> undo removes it.
        let r1 = try ledger.perform(.saveCardBenefitProfile(SaveCardBenefitProfile(
            accountID: "amex-gold-1",
            templateID: "amex-gold",
            cardName: "Amex Gold",
            issuer: "American Express",
            annualFee: Money(325)
        )))
        #expect(ledger.cardBenefitProfiles.count == 1)
        _ = try ledger.perform(try #require(r1.undo))
        #expect(ledger.cardBenefitProfiles.isEmpty)

        // Re-create profile, add custom benefit, mark Uber Cash redeemed, save offer, then undo cleanly.
        _ = try ledger.perform(.saveCardBenefitProfile(SaveCardBenefitProfile(
            accountID: "amex-gold-1", templateID: "amex-gold", cardName: "Amex Gold", issuer: "American Express", annualFee: Money(325)
        )))
        let custom = CardBenefit(id: "custom-1", name: "Bike Share", merchantLabel: "Lyft", cadence: .monthly, periodAmount: Money(5))
        let r2 = try ledger.perform(.saveCardBenefit(SaveCardBenefit(accountID: "amex-gold-1", benefit: custom)))
        #expect(ledger.cardBenefitProfiles[0].benefits.contains { $0.id == "custom-1" })
        let r3 = try ledger.perform(.removeCardBenefit(RemoveCardBenefit(accountID: "amex-gold-1", benefitID: "custom-1")))
        #expect(!ledger.cardBenefitProfiles[0].benefits.contains { $0.id == "custom-1" })
        _ = try ledger.perform(try #require(r3.undo))
        #expect(ledger.cardBenefitProfiles[0].benefits.contains { $0.id == "custom-1" })
        _ = try ledger.perform(try #require(r2.undo))
        #expect(!ledger.cardBenefitProfiles[0].benefits.contains { $0.id == "custom-1" })

        let mark = MarkBenefitRedeemed(accountID: "amex-gold-1", benefitID: "amex-gold-uber-cash", periodKey: "2026-09", isRedeemed: true)
        let r4 = try ledger.perform(.markBenefitRedeemed(mark))
        #expect(ledger.benefitRedemptionMarks.count == 1)
        _ = try ledger.perform(try #require(r4.undo))
        #expect(ledger.benefitRedemptionMarks.isEmpty)

        // Portal sync rejects strings containing 6+ consecutive digits while applying valid entries.
        let report = try ledger.applyPortalSync(PortalSyncPayload(
            accountID: "amex-gold-1",
            issuer: "American Express",
            syncedAt: Self.date(2026, 9, 20),
            benefits: [
                PortalSyncedBenefit(portalKey: "dining", name: "Dining Credit", enrolled: true, used: Money(10), limit: Money(10), periodLabel: "2026-09"),
                PortalSyncedBenefit(portalKey: "bad", name: "Card 378282246310005", enrolled: true, used: Money(5), limit: Money(10)),
            ],
            offers: [
                PortalSyncedOffer(externalID: "amex-sg-1", merchant: "Sweetgreen", title: "Sweetgreen", headline: "Spend $30, get $10", enrolled: true),
            ]
        ))
        #expect(report.updatedBenefits == 1)
        #expect(report.createdOffers == 1)
        #expect(report.rejectedStrings == 1)

        // ID migration moves profile, marks, and offers to the new account ID.
        var migrated = ledger
        migrated.renameIDs(accounts: ["amex-gold-1": "plaid:gold-hashed"], rows: [:])
        #expect(migrated.cardBenefitProfiles.map(\.accountID) == ["plaid:gold-hashed"])
        #expect(migrated.cardOffers.map(\.accountID) == ["plaid:gold-hashed"])
    }

    @Test("Demo Ask queries card benefits with grounded amounts and checkup links to .benefits")
    func demoCheckupAndAskGrounding() async throws {
        let api = LedgerBudgetAPI(latency: .zero)
        let summary = try await api.cardBenefitsSummary()
        #expect(!summary.profiles.isEmpty)
        #expect(summary.profiles[0].benefits.contains { $0.benefit.id == "amex-gold-dining" && $0.state == .redeemed })

        let checkup = try await api.checkup()
        let section = try #require(checkup.sections.first { $0.id == "benefits" })
        #expect(section.findings.allSatisfy { $0.link == .benefits })

        let reply = try await api.ask("What card benefits do I have and what is expiring soon?", conversationID: nil)
        #expect(reply.toolCalls.map(\.name) == ["cardBenefits"])
        #expect(Grounding.ungroundedAmounts(in: reply.text, allowed: reply.figures.map(\.value)).isEmpty, "\(reply.text)")
    }

    @Test("Fees, single credits and spending never select a product, hide a card or redeem another card’s wallet")
    func setupAndWalletEvidence() throws {
        var state = Self.baseState()
        state.accounts += [
            Account(id: "generic", name: "Ultimate Rewards®", institution: "Chase", kind: .credit, balance: .zero, source: .plaid),
            Account(id: "prime", name: "Prime Visa", institution: "Chase", kind: .credit, balance: .zero, source: .plaid),
        ]
        state.transactions = [
            LedgerTransaction(id: "fee", accountID: "generic", postedAt: Self.date(2026, 4, 12),
                              merchant: "Annual fee", rawDescription: "ANNUAL MEMBERSHIP FEE", amount: Money(-550),
                              categorization: nil, isPending: false, source: .plaid),
            LedgerTransaction(id: "credit", accountID: "generic", postedAt: Self.date(2026, 6, 3),
                              merchant: "Travel Credit", rawDescription: "TRAVEL CREDIT", amount: Money(45),
                              categorization: nil, isPending: false, source: .plaid),
            LedgerTransaction(id: "purchase", accountID: "generic", postedAt: Self.date(2026, 9, 2),
                              merchant: "Uber Eats", rawDescription: "UBER *EATS", amount: Money(-18),
                              categorization: nil, isPending: false, source: .plaid),
            LedgerTransaction(id: "promo", accountID: "prime", postedAt: Self.date(2026, 8, 20),
                              merchant: "Bike Shop", rawDescription: "OFFER CREDIT BIKE SHOP", amount: Money(20),
                              categorization: nil, isPending: false, source: .plaid),
        ]
        var ledger = Ledger(state: state, now: Self.date(2026, 9, 20), calendar: Self.utc)
        let summary = ledger.cardBenefitsSummary()
        #expect(summary.profiles.isEmpty)
        #expect(ledger.cardBenefitProfiles.isEmpty)
        #expect(summary.ambiguousCreditCards.count == 3)
        #expect(summary.suggestedFees == ["generic": Money(550)])
        #expect(summary.suggestedTemplates == ["amex-gold-1": "amex-gold"])
        #expect(summary.totalOffersSaved == Money(20))

        for id in ["amex-gold-1", "generic"] {
            _ = try ledger.perform(.saveCardBenefitProfile(SaveCardBenefitProfile(
                accountID: id, templateID: "amex-gold", cardName: "Gold", issuer: "American Express", annualFee: Money(325)
            )))
        }
        let after = ledger.cardBenefitsSummary()
        #expect(after.profiles.first { $0.id == "generic" }?.profile.anniversaryMonth == 4)
        #expect(after.profiles.flatMap(\.benefits).filter { $0.benefit.portalKey == "uber_cash" }.allSatisfy { $0.state == .unused })
        #expect(after.profiles.flatMap(\.benefits).contains { $0.state == .needsEnrollment })
        #expect(after.totalRedeemedThisYear == .zero)
    }

    @Test("Live portal previews wait for content but never ignore a card conflict")
    func portalPreview() throws {
        let now = Self.date(2026, 9, 20)
        func preview(_ headers: [String], _ blocks: [String]) throws -> PortalSyncPayload? {
            try PortalReader.preview(headers: headers, blocks: blocks, accountID: "card", issuer: "Example CU", now: now)
        }
        #expect(try preview([], ["Balance\n$30", "Loading…"]) == nil)
        #expect(throws: BudgetAPIError.self) { try preview(["Everyday ··1001", "Everyday ··1002"], []) }
        let result = try #require(try preview(["Everyday ··1001"], [
            "City Ride\n$4 earned\n$6 to go",
            "Bookshop\n$10 statement credit on a purchase of $60 or more",
            "Neighborhood Cafe\nEarn 15% cash back with a $7.50 cash back maximum",
        ]))
        #expect(result.detectedCardMask == "1001")
        #expect(result.benefits.first?.limit == Money(10))
        #expect(result.offers.first?.rewardAmount == Money(10))
        #expect(result.offers.first?.minSpend == Money(60))
        #expect(result.offers.last?.rewardPercent == 15)
        #expect(result.offers.last?.maxReward == Money(7.50))
    }

    @Test("Title limits require a matching usage period and explicit credit progress")
    func creditProgress() throws {
        let draft = try PortalReader.read(blocks: [
            "$200 Travel Credit\n$35 used this year",
            "$200 Airline Fee Credit\nEnrolled\n$165 remaining this year",
            "$120 Annual Dining Credit\nProgress: $5.50 of $10 used this month",
            "$25 Monthly Transit Credit\nRemaining: $8.50 this month",
            "Music Credit\n$15.50 of $20 remaining this quarter",
            "Museum Credit\nYou’ve used $12 out of $30 this year.",
            "Garden Credit\n$8 remaining, $2 used twice a year",
            "Bookshop\nGet 15% back. Three days left",
        ], accountID: "card", issuer: "Amex", now: Self.date(2026, 9, 20))
        #expect(draft.offers.map(\.rewardPercent) == [15])
        #expect(draft.benefits.map(\.used) == [Money(35), Money(35), Money(5.50), Money(16.50), Money(4.50), Money(12), Money(2)])
        #expect(draft.benefits.map(\.limit) == [Money(200), Money(200), Money(10), Money(25), Money(20), Money(30), Money(10)])
        #expect(draft.benefits.map(\.periodLabel) == ["calendarYear", "calendarYear", "monthly", "monthly", "quarterly", "calendarYear", "semiAnnual"])
        #expect(draft.benefits.first?.name == "Travel Credit")
        #expect(draft.benefits.first { $0.name == "Airline Fee Credit" }?.enrolled == true)
    }

    @Test("Unclear credits, marketing and spend trackers never produce a reading or a merchant offer")
    func rejectAmbiguousCreditProgress() throws {
        let preview = try PortalReader.preview(headers: [], blocks: [
            "$120 Dining Credit\n$5 used this month",
            "$120 Annual Dining Credit\n$5 used this month",
            "$120 Annual Dining Credit\n$5 of $120 used this month",
            "$120 Dining Credit\n$5 of $10 used this month and this year",
            "$120 Dining Credit\n$5 remaining",
            "$200 Travel Credit\nEnrolled",
            "$200 Travel Credit\nEarn $200 in statement credits each year",
            "$200 Travel Credit\nGet $35 remaining this year",
            "$200 Travel Credit\n$300 remaining this year",
            "$200 Travel Credit\n$30 of $250 used this year",
            "$200 Travel Credit\n$220 of $200 remaining",
            "$200 Travel Credit\n50% used this year",
            "Points\n$20 of $100 used",
            "Welcome bonus\n$200 of $300 spent to get $10 back",
            "Sign-up bonus\n$35 of $200",
            "Minimum spend\n$50 used, $100 remaining",
        ], accountID: "card", issuer: "Amex", now: Self.date(2026, 9, 20))
        #expect(preview == nil)
    }

    @Test("Credit strips pair current earnings with To Go and ignore year-to-date and promotional amounts")
    func issuerCreditStrips() throws {
        let draft = try PortalReader.read(blocks: [
            "$240 Sample Credit\nEarned this Year: $77.11\n$15 Earned Oct - Dec $45 To Go\nGet up to $60 back quarterly for eligible purchases. Enrollment required.",
            "$240 Music Credit\n$20EarnedDec$0ToGoGet up to $240 per year when enrolled.",
            "$200 Bike Credit\nCredit Earned\nEarnedthisYear:$125.00$25.50EarnedJul–Dec$74.50ToGo",
            "$110 Museum Credit\n$10\u{00a0}Received\u{00a0}$100\u{00a0}To\u{00a0}Go\nEligible purchases each year.",
            "$120 Theater Credit\n$3.00 Earned $117 To Go\nGet up to $120 per calendar year for monthly passes.",
        ], accountID: "card", issuer: "Amex", now: Self.date(2026, 12, 2))
        #expect(draft.offers.isEmpty)
        #expect(draft.benefits.allSatisfy { $0.enrolled == nil })
        #expect(draft.benefits.map(\.used) == [Money(15), Money(20), Money(25.50), Money(10), Money(3)])
        #expect(draft.benefits.map(\.limit) == [Money(60), Money(20), Money(100), Money(110), Money(120)])
        #expect(draft.benefits.map(\.periodLabel) == ["quarterly", "monthly", "semiAnnual", "calendarYear", "calendarYear"])
    }

    @Test("Amex readings stay on the selected card in the current period and refresh without duplicates")
    func importAmexActivity() throws {
        let now = Self.date(2026, 9, 20)
        var state = LedgerState.empty
        state.accounts = [Account(id: "card", name: "Example", institution: "American Express", kind: .credit,
                                  balance: .zero, source: .fileImport, mask: "1234")]
        var ledger = Ledger(state: state, now: now, calendar: Self.utc)
        let site = try #require(CardIssuerPortal.find("Amex"))
        #expect(site.allows(site.benefitsDashboard))
        #expect(CardIssuerPortal.find("Chase")?.benefitsDashboard == nil)
        let draft = try PortalReader.read(headers: ["••01234"], blocks: [
            "$240 Sample Credit\nEarned this Year: $77.11 $15 Earned Jul - Sept $45 To Go",
            "$120 Music Credit\n$4 Earned September $6 To Go",
            "$120 Other Credit\n$8 Earned Aug $2 To Go",
            "$240 Older Credit\n$30 Earned Apr - Jun $30 To Go",
            "$200 Future Credit\n$80 Earned Oct - Dec $20 To Go",
            "$200 Partial Credit\n$6 Earned Septem $4 To Go",
        ], accountID: "card", issuer: "Amex", now: now, calendar: Self.utc)
        #expect(draft.benefits.count == 2)
        _ = try ledger.applyPortalSync(draft)
        _ = try ledger.applyPortalSync(draft)
        let summary = ledger.cardBenefitsSummary()
        let card = try #require(summary.profiles.first)
        #expect(card.benefits.count == 2)
        #expect(card.benefits.contains { $0.benefit.cadence == .quarterly && $0.remaining == Money(45) })
        #expect(card.benefits.contains { $0.benefit.cadence == .monthly && $0.remaining == Money(6) })
        #expect(summary.totalRemainingThisCycle == Money(51))
    }

    @Test("Do not create credit from a spend threshold, points, annual aggregate, or incomplete strip")
    func rejectIncompleteStrips() throws {
        let draft = try PortalReader.preview(headers: [], blocks: [
            "Travel threshold\n$250 Spent $750 To Go to earn $100 back",
            "Bonus points\n$30 Earned Dec $15 To Go",
            "$100 Cafe Credit\nEarned this Year: $50.15",
            "$100 Cafe Credit\nEarned this Year: $50 of $100",
            "$100 Cafe Credit\nEarnedthisYear:$50.15$10EarnedDec",
            "$150 Membership Credit\n$12 Received this year",
            "Membership Credit\n$12 Earned Dec\nGet $10 back plus applicable taxes.",
            "Membership\n$12EarnedDecGet $10 back plus applicable taxes.",
            "$50 Art Credit\n$20 Earned Jan–Apr $30 To Go",
            "$50 Art Credit\n$60 Earned Dec $5 To Go",
        ], accountID: "card", issuer: "Amex", now: Self.date(2026, 12, 2))
        #expect(draft == nil)
    }

    @Test("Read previously unknown meters, unique same-merchant offers, and explicit enrollment")
    func discoverAndRepeat() throws {
        let now = Self.date(2026, 9, 20)
        var state = LedgerState.empty
        state.accounts = ["first", "second"].map {
            Account(id: $0, name: "Credit card", institution: "Example CU", kind: .credit, balance: .zero,
                    source: .fileImport, mask: $0 == "first" ? "1234" : "5678")
        }
        var ledger = Ledger(state: state, now: now, calendar: Self.utc)
        let draft = try PortalReader.read(headers: ["Transit Plus ••01234"], blocks: [
            "City Bike Credit\n$12.50 remaining of $20 monthly\nEnrolled",
            "City Bike Credit\n$12.50 remaining of $20 monthly\nEnrolled",
            "Studio Pass\n$0 of $100 used this quarter\nNot enrolled",
            "Gallery\n$10 used\n$25 remaining\nAnnual",
            "Example Shop\nSpend $30, get $10 back\nExpires 10/15/2026\nAdded to card",
            "Example Shop\n15% cash back up to $12\nExpires November 1, 2026\nAdd to card",
            "Bad Card 4111 1111 1111 1111\n$1 of $50 used",
            "Unrelated\nA $50 cost with a $10 fee",
            "Available credit\n$20 of $100",
        ], accountID: "first", issuer: "Example CU", now: now, calendar: Self.utc)
        #expect(draft.detectedCardName == "Transit Plus")
        #expect(draft.detectedCardMask == "01234")
        #expect(draft.benefits.count == 3)
        #expect(draft.benefits.first?.used == Money(7.50))
        #expect(draft.benefits.last?.limit == Money(35))
        #expect(draft.offers.count == 2)
        #expect(draft.offers.first?.minSpend == Money(30))
        #expect(draft.offers.first?.rewardAmount == Money(10))
        #expect(draft.offers.first?.expiresOn == Self.date(2026, 10, 15))
        #expect(draft.offers.first?.enrolled == true)
        #expect(draft.offers.last?.rewardPercent == 15 && draft.offers.last?.maxReward == Money(12))
        #expect(draft.offers.last?.enrolled == false)
        #expect(draft.offers.last?.expiresOn == Self.date(2026, 11, 1))
        let report = try ledger.applyPortalSync(draft)
        #expect(report.createdOffers == 2 && report.updatedBenefits == 3)
        let again = try ledger.applyPortalSync(draft)
        #expect(again.createdOffers == 0 && again.updatedOffers == 2)
        let summary = ledger.cardBenefitsSummary()
        let card = try #require(summary.profiles.first)
        #expect(card.accountName == "Transit Plus")
        #expect(card.benefits.count == 3 && summary.offers.count == 2)
        #expect(card.benefits.contains { $0.benefit.cadence == .quarterly && $0.state == .needsEnrollment })
        #expect(card.benefits.contains { $0.benefit.cadence == .monthly && $0.remaining == Money(12.50) })
        let copy = try #require(summary.templates.first { $0.id == "copy:first" })
        _ = try ledger.perform(.saveCardBenefitProfile(.init(accountID: "second", templateID: copy.id,
            cardName: "My other card", issuer: copy.issuer, annualFee: .zero)))
        let other = try #require(ledger.cardBenefitProfiles.first { $0.accountID == "second" })
        #expect(other.benefits.count == 3 && other.templateID == nil)
        #expect(other.benefits.allSatisfy { $0.portalSnapshot == nil && $0.enrollmentState != .enrolled })
        #expect(ledger.cardOffers.allSatisfy { $0.accountID == "first" })
    }

    @Test("Reject conflicting identity, other issuers, unsafe fields, and empty scans before any mutation")
    func identityAndPrivacy() throws {
        let now = Self.date(2026, 9, 20)
        var state = Self.baseState()
        state.accounts.append(Account(id: "other", name: "Card", institution: "Chase", kind: .credit,
                                      balance: .zero, source: .plaid, mask: "1008"))
        var ledger = Ledger(state: state, now: now, calendar: Self.utc)
        let valid = PortalSyncedBenefit(portalKey: "local", name: "Local credit", used: .zero, limit: Money(25))
        for payload in [
            PortalSyncPayload(accountID: "other", issuer: "Amex", detectedCardMask: "1008", syncedAt: now, benefits: [valid]),
            PortalSyncPayload(accountID: "other", issuer: "Chase", detectedCardMask: "9999", syncedAt: now, benefits: [valid]),
            PortalSyncPayload(accountID: "bad", issuer: "Chase", detectedCardMask: "1008", syncedAt: now, benefits: [valid]),
            PortalSyncPayload(accountID: "other", issuer: "Chase", syncedAt: now, benefits: []),
            PortalSyncPayload(accountID: "other", issuer: "Chase", syncedAt: now, benefits: [
                PortalSyncedBenefit(portalKey: "x", name: "password=example", used: .zero, limit: Money(5)),
                PortalSyncedBenefit(portalKey: "y", name: "Email me@example.org", used: .zero, limit: Money(5)),
                PortalSyncedBenefit(portalKey: "z", name: "Bad meter", used: Money(100), limit: Money(25)),
            ])
        ] {
            #expect(throws: BudgetAPIError.self) { try ledger.applyPortalSync(payload) }
        }
        #expect(ledger.cardBenefitProfiles.isEmpty)
        #expect(throws: BudgetAPIError.self) {
            try PortalReader.read(headers: ["Card ••1008", "Card ••9999"], blocks: ["Gym\n$1 of $10"],
                                  accountID: "other", issuer: "Chase", now: now)
        }
        let site = try #require(CardIssuerPortal.find("Chase - Cards"))
        #expect(site.allows(URL(string: "https://secure.chase.com/dashboard")))
        #expect(!site.allows(URL(string: "http://secure.chase.com")))
        #expect(!site.allows(URL(string: "https://chase.com.fake.org")))
        #expect(!site.allows(URL(string: "https://notchase.com")))
        #expect(!site.allows(URL(string: "https://fake.org@chase.com")))
        #expect(CardIssuerPortal.find("Example CU") == nil)
    }

    @Test("Refreshing the next month preserves previous savings, ignores stale results and respects overrides")
    func meterHistory() throws {
        let september = Self.date(2026, 9, 20)
        let october = Self.date(2026, 10, 2)
        var ledger = Ledger(state: Self.baseState(), now: september, calendar: Self.utc)
        func meter(_ used: Int64, at date: Date) -> PortalSyncPayload {
            PortalSyncPayload(accountID: "amex-gold-1", issuer: "Amex", syncedAt: date, benefits: [
                PortalSyncedBenefit(portalKey: "bike", name: "Bike", used: Money(minorUnits: used),
                                    limit: Money(20), periodLabel: "monthly")
            ])
        }
        _ = try ledger.applyPortalSync(meter(900, at: september))
        ledger.now = october
        _ = try ledger.applyPortalSync(meter(400, at: october))
        _ = try ledger.applyPortalSync(meter(0, at: september))
        #expect(ledger.cardBenefitsSummary().totalRedeemedThisYear == Money(13))
        #expect(ledger.cardBenefitsSummary().totalRemainingThisCycle == Money(16))
        let mark = try ledger.perform(.markBenefitRedeemed(.init(
            accountID: "amex-gold-1", benefitID: "portal-bike", periodKey: "2026-10", isRedeemed: false)))
        #expect(ledger.cardBenefitsSummary().totalRedeemedThisYear == Money(9))
        _ = try ledger.perform(try #require(mark.undo))
        #expect(ledger.cardBenefitsSummary().totalRedeemedThisYear == Money(13))

        let saved = ledger.cardBenefitProfiles[0]
        for hidden in [true, false] {
            _ = try ledger.perform(.saveCardBenefitProfile(.init(accountID: saved.id, cardName: "Unknown",
                issuer: "American Express", annualFee: .zero, applyTemplateDefaults: false, isOptedOut: hidden)))
            #expect(ledger.cardBenefitsSummary().profiles.isEmpty == hidden)
        }
        #expect(ledger.cardBenefitProfiles[0].benefits == saved.benefits)
        #expect(ledger.cardBenefitProfiles[0].cardName == saved.cardName)
    }
}
