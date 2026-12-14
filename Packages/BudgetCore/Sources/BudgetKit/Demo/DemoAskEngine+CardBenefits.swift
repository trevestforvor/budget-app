import Foundation

extension DemoAskEngine {
    /// Answers questions about credit card perks, expiring credits, annual fee ROI, or targeted offers
    /// using `DemoToolbox.cardBenefits` so all amounts match grounded tool figures.
    func cardBenefitsIntent(_ q: String, _ cid: String) -> AskReply? {
        let directPhrases = [
            "card benefit", "credit card benefit", "card perk", "annual fee", "expiring credit",
            "expiring perk", "unused credit", "unused perk", "missing credit", "statement credit",
            "card offer", "card reward", "unused offer", "expiring offer",
        ]
        let combinedHit = (q.contains("benefit") || q.contains("perk") || q.contains("offer") || q.contains("fee"))
            && (q.contains("card") || ledger.cardBenefitProfiles.contains { profile in
                [profile.cardName, profile.issuer].contains { $0.count >= 3 && q.contains($0.lowercased()) }
            })
        guard directPhrases.contains(where: q.contains) || combinedHit else { return nil }

        let onlyExpiring = q.contains("expir") || q.contains("left") || q.contains("unused")
        let out = DemoToolbox(ledger: ledger, decisions: nil).cardBenefits(accountID: nil, onlyExpiring: onlyExpiring, merchant: nil)
        let summary = ledger.cardBenefitsSummary()

        var sentences: [String] = []
        if summary.profiles.isEmpty {
            sentences.append("No cards have benefit profiles configured yet. Open Card benefits to import perks from your issuer or set up a card manually.")
        } else {
            sentences.append("You have redeemed \(summary.totalRedeemedThisYear.display) in card benefits this year against \(summary.totalAnnualFees.display) in annual fees, with \(summary.totalRemainingThisCycle.display) remaining in active cycles.")
            if !summary.missingCredits.isEmpty {
                let names = summary.missingCredits.prefix(3).map { "\($0.benefit.name) on \($0.cardName)" }.joined(separator: ", ")
                sentences.append("Missing statement credits after 14+ days: \(names).")
            } else if !summary.expiringSoon.isEmpty {
                let first = summary.expiringSoon[0]
                sentences.append("Soonest expiring perk: \(first.benefit.name) on \(first.cardName) has \(first.remaining.display) left.")
            }
        }

        return reply(
            cid,
            text: sentences.joined(separator: " "),
            figures: out.figures,
            tools: [call("cardBenefits", ["onlyExpiring": .bool(onlyExpiring)])],
            followUps: ["Which card benefits are expiring soon?", "Open Benefits"]
        )
    }
}
