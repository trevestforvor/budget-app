import Foundation

extension Ledger {
    /// Seeds Gold Card benefit tracking and targeted card offers in the demo ledger.
    /// Does not consume from `SeededGenerator` or mutate `transactions`, keeping all existing deterministic tests unchanged.
    mutating func addDemoCardBenefits() {
        var benefits = CardBenefitCatalog.amexGold.defaultBenefits
        for i in benefits.indices {
            switch benefits[i].id {
            case "amex-gold-dining":
                benefits[i].enrollmentState = .enrolled
            case "amex-gold-resy":
                benefits[i].name = "Resy / Tablesy Credit"
                benefits[i].enrollmentState = .enrolled
                benefits[i].creditMatches += [
                    RuleMatch(merchantContains: "Tablesy"),
                    RuleMatch(descriptorContains: "SUMMIT TABLESY"),
                ]
                benefits[i].spendMatches += [
                    RuleMatch(merchantContains: "Tablesy", direction: .moneyOut),
                ]
            case "amex-gold-dunkin":
                benefits[i].enrollmentState = .enrolled
            default:
                break
            }
        }

        let today = calendar.startOfDay(for: now)
        let renewalMonth = calendar.date(byAdding: .month, value: 1, to: startOfMonth)!
        let renewalDate = calendar.date(byAdding: .day, value: 14, to: renewalMonth)!

        cardBenefitProfiles = [
            CardBenefitProfile(
                accountID: Self.cardID,
                templateID: CardBenefitCatalog.amexGold.id,
                cardName: "Gold Card",
                issuer: "Summit Card",
                annualFee: Money(325),
                anniversaryMonth: calendar.component(.month, from: renewalDate),
                anniversaryDay: calendar.component(.day, from: renewalDate),
                renewalDate: renewalDate,
                benefits: benefits,
                updatedAt: now
            )
        ]

        cardOffers = [
            CardOffer(
                id: "offer-demo-sweetgreen",
                accountID: Self.cardID,
                issuer: "Summit Card",
                merchant: "Sweetgreen",
                title: "Summit Offer · Sweetgreen",
                headline: "Spend $30+, get $15 back",
                minSpend: Money(30),
                rewardAmount: Money(15),
                expiresOn: calendar.date(byAdding: .day, value: 15, to: today),
                categoryHint: "dining",
                source: .manual,
                status: .used,
                enrolledAt: calendar.date(byAdding: .day, value: -45, to: today),
                addedAt: calendar.date(byAdding: .day, value: -45, to: today)!
            ),
            CardOffer(
                id: "offer-demo-wholefoods",
                accountID: Self.cardID,
                issuer: "Summit Card",
                merchant: "Whole Foods Market",
                title: "Summit Offer · Whole Foods Market",
                headline: "Spend $100, get $15 back",
                minSpend: Money(100),
                rewardAmount: Money(15),
                expiresOn: calendar.date(byAdding: .day, value: 2, to: today),
                categoryHint: "groceries",
                source: .portalSync,
                status: .enrolled,
                enrolledAt: calendar.date(byAdding: .day, value: -18, to: today),
                addedAt: calendar.date(byAdding: .day, value: -18, to: today)!
            ),
        ]
    }
}
