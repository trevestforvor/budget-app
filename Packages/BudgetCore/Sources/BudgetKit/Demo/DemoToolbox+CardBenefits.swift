import Foundation

extension DemoToolbox {
    /// `cardBenefits` read tool: returns configured card fee ROI, active/expiring/refreshed perks,
    /// missing statement credits, and targeted card offers, with every currency amount registered as a `Figure`.
    func cardBenefits(accountID: String?, onlyExpiring: Bool, merchant: String?) -> (result: JSONValue, figures: [Figure]) {
        let summary = ledger.cardBenefitsSummary()
        var figures: [Figure] = [
            Figure(id: "benefits-fees", label: "Annual fees", detail: nil, value: summary.totalAnnualFees),
            Figure(id: "benefits-redeemed", label: "Redeemed this year", detail: nil, value: summary.totalRedeemedThisYear),
            Figure(id: "benefits-remaining", label: "Remaining this cycle", detail: nil, value: summary.totalRemainingThisCycle),
            Figure(id: "benefits-available", label: "Annualized value", detail: nil, value: summary.totalAnnualizedAvailable),
            Figure(id: "benefits-offers-saved", label: "Offers earned", detail: nil, value: summary.totalOffersSaved),
        ]

        if let merchant, !merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let match = ledger.cardBenefits(forMerchant: merchant)
            let benefitJSON: [JSONValue] = match.benefits.map { st in
                figures.append(Figure(id: "mb-\(st.benefit.id)-rem", label: "\(st.benefit.name) remaining", detail: st.cardName, value: st.remaining))
                return .object([
                    "accountID": .string(st.accountID),
                    "cardName": .string(st.cardName),
                    "benefitID": .string(st.benefit.id),
                    "name": .string(st.benefit.name),
                    "cadence": .string(st.benefit.cadence.label),
                    "periodKey": .string(st.periodKey),
                    "state": .string(st.state.rawValue),
                    "remaining": .string(st.remaining.display),
                    "daysLeft": .number(Double(st.daysLeft)),
                ])
            }
            let offerJSON: [JSONValue] = match.offers.map { p in
                if let reward = p.offer.maxReward ?? p.offer.rewardAmount {
                    figures.append(Figure(id: "mo-\(p.offer.id)", label: "\(p.offer.merchant) offer", detail: p.cardName, value: reward))
                }
                return .object([
                    "id": .string(p.offer.id),
                    "cardName": .string(p.cardName),
                    "merchant": .string(p.offer.merchant),
                    "headline": .string(p.offer.headline),
                    "status": .string(p.offer.status.rawValue),
                    "spentTowardOffer": .string(p.spentTowardOffer.display),
                ])
            }
            return (.object([
                "merchant": .string(merchant),
                "matchingBenefits": .array(benefitJSON),
                "matchingOffers": .array(offerJSON),
            ]), figures)
        }

        let filteredProfiles = summary.profiles.filter { accountID == nil || $0.profile.accountID == accountID }
        let cardsJSON: [JSONValue] = filteredProfiles.map { card in
            figures.append(Figure(id: "card-fee-\(card.id)", label: "\(card.accountName) fee", detail: nil, value: card.annualFee))
            figures.append(Figure(id: "card-ytd-\(card.id)", label: "\(card.accountName) redeemed YTD", detail: nil, value: card.redeemedThisYear))
            figures.append(Figure(id: "card-rem-\(card.id)", label: "\(card.accountName) active left", detail: nil, value: card.activeRemainingNow))
            let rows = card.benefits.filter { !onlyExpiring || ($0.daysLeft <= 10 && $0.remaining.minorUnits > 0) }
            let benefitsJSON: [JSONValue] = rows.map { st in
                figures.append(Figure(id: "b-\(st.id)-rem", label: "\(st.benefit.name) left", detail: card.accountName, value: st.remaining))
                figures.append(Figure(id: "b-\(st.id)-exp", label: "\(st.benefit.name) cycle value", detail: card.accountName, value: st.expectedAmount))
                return .object([
                    "benefitID": .string(st.benefit.id),
                    "name": .string(st.benefit.name),
                    "cadence": .string(st.benefit.cadence.label),
                    "periodKey": .string(st.periodKey),
                    "state": .string(st.state.rawValue),
                    "expected": .string(st.expectedAmount.display),
                    "remaining": .string(st.remaining.display),
                    "daysLeft": .number(Double(st.daysLeft)),
                ])
            }
            return .object([
                "accountID": .string(card.id),
                "cardName": .string(card.accountName),
                "annualFee": .string(card.annualFee.display),
                "redeemedThisYear": .string(card.redeemedThisYear.display),
                "activeRemainingNow": .string(card.activeRemainingNow.display),
                "benefits": .array(benefitsJSON),
            ])
        }

        return (.object([
            "totalAnnualFees": .string(summary.totalAnnualFees.display),
            "totalRedeemedThisYear": .string(summary.totalRedeemedThisYear.display),
            "totalRemainingThisCycle": .string(summary.totalRemainingThisCycle.display),
            "expiringSoonCount": .number(Double(summary.expiringSoon.count)),
            "missingCreditsCount": .number(Double(summary.missingCredits.count)),
            "refreshedTodayCount": .number(Double(summary.refreshedToday.count)),
            "cards": .array(cardsJSON),
        ]), figures)
    }
}
