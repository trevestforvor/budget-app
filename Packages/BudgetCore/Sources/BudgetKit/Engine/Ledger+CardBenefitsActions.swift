import Foundation

extension Ledger {
    // MARK: - Validation helpers

    private func cleanBenefitString(_ raw: String, field: String, maxLength: Int = 120) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw BudgetAPIError.rejected("Enter a \(field).") }
        if trimmed.range(of: #"[0-9]{6,}"#, options: .regularExpression) != nil {
            throw BudgetAPIError.rejected("Leave out long account or card numbers.")
        }
        return trimmed.count > maxLength ? String(trimmed.prefix(maxLength)) : trimmed
    }

    private func cleanOptionalBenefitString(_ raw: String?, maxLength: Int = 200) throws -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.range(of: #"[0-9]{6,}"#, options: .regularExpression) != nil {
            throw BudgetAPIError.rejected("Leave out long account or card numbers.")
        }
        return trimmed.count > maxLength ? String(trimmed.prefix(maxLength)) : trimmed
    }

    // MARK: - Save / remove card benefit profile

    func saveCardBenefitProfilePreview(_ p: SaveCardBenefitProfile) throws -> ActionPreview {
        if p.removesProfile {
            guard let existing = cardBenefitProfiles.first(where: { $0.accountID == p.accountID }) else {
                throw BudgetAPIError.notFound
            }
            return ActionPreview(
                title: "Remove card benefit profile for \(existing.cardName)",
                detail: "Transactions and category history stay in your ledger."
            )
        }
        if let restore = p.restore {
            return ActionPreview(
                title: "Restore \(restore.cardName) benefits",
                effects: [Figure(id: "fee", label: "Annual fee", detail: nil, value: restore.annualFee)]
            )
        }
        guard let account = accounts.first(where: { $0.id == p.accountID }), account.kind == .credit else {
            throw BudgetAPIError.rejected("Card benefit profiles can only be attached to a credit card account.")
        }
        let cardName = try cleanBenefitString(p.cardName, field: "card name", maxLength: 60)
        _ = try cleanBenefitString(p.issuer, field: "issuer name", maxLength: 60)
        guard p.annualFee.minorUnits >= 0 else { throw BudgetAPIError.rejected("Annual fee cannot be negative.") }
        if let m = p.anniversaryMonth, !(1...12).contains(m) {
            throw BudgetAPIError.rejected("Anniversary month must be between 1 and 12.")
        }
        if let d = p.anniversaryDay, !(1...31).contains(d) {
            throw BudgetAPIError.rejected("Anniversary day must be between 1 and 31.")
        }
        let template = benefitTemplates.first { $0.id == p.templateID }
        if p.applyTemplateDefaults, p.templateID != nil, template == nil {
            throw BudgetAPIError.rejected("This template is no longer available. Refresh Card benefits and try again.")
        }
        let benefitCount = p.applyTemplateDefaults
            ? (template?.defaultBenefits.count ?? cardBenefitProfiles.first(where: { $0.accountID == p.accountID })?.benefits.count ?? 0)
            : (cardBenefitProfiles.first(where: { $0.accountID == p.accountID })?.benefits.count ?? 0)
        let title = p.isOptedOut
            ? "Hide \(cardName) from Card Benefits"
            : (cardBenefitProfiles.contains(where: { $0.accountID == p.accountID })
                ? "Update \(cardName) benefits"
                : "Track \(cardName) benefits")
        let detail = p.isOptedOut
            ? "Recurring card perks will be hidden; earned card offers still appear."
            : (benefitCount > 0 ? "\(benefitCount) perk\(benefitCount == 1 ? "" : "s") configured." : "Custom card profile ready for perks.")
        return ActionPreview(
            title: title,
            detail: detail,
            effects: [Figure(id: "annual-fee", label: "Annual fee", detail: p.issuer, value: p.annualFee)]
        )
    }

    mutating func performSaveCardBenefitProfile(_ p: SaveCardBenefitProfile) throws -> ActionResult {
        if p.removesProfile {
            guard let index = cardBenefitProfiles.firstIndex(where: { $0.accountID == p.accountID }) else {
                throw BudgetAPIError.notFound
            }
            let removed = cardBenefitProfiles.remove(at: index)
            return ActionResult(
                message: "Removed benefit profile for \(removed.cardName).",
                undo: .saveCardBenefitProfile(SaveCardBenefitProfile(
                    accountID: removed.accountID,
                    templateID: removed.templateID,
                    cardName: removed.cardName,
                    issuer: removed.issuer,
                    annualFee: removed.annualFee,
                    restore: removed
                ))
            )
        }
        let previous = cardBenefitProfiles.first(where: { $0.accountID == p.accountID })
        if let restore = p.restore {
            upsertProfile(restore)
            let undo: AppAction = previous.map {
                .saveCardBenefitProfile(SaveCardBenefitProfile(accountID: $0.accountID, templateID: $0.templateID, cardName: $0.cardName, issuer: $0.issuer, annualFee: $0.annualFee, restore: $0))
            } ?? .saveCardBenefitProfile(SaveCardBenefitProfile(accountID: restore.accountID, cardName: restore.cardName, issuer: restore.issuer, annualFee: restore.annualFee, removesProfile: true))
            return ActionResult(message: "Restored \(restore.cardName) benefits.", undo: undo)
        }

        let cardName = try cleanBenefitString(p.cardName, field: "card name", maxLength: 60)
        let issuer = try cleanBenefitString(p.issuer, field: "issuer name", maxLength: 60)
        let template = benefitTemplates.first { $0.id == p.templateID }
        let resolvedPrevious = previous
        let replacing = p.applyTemplateDefaults && !p.isOptedOut && template != nil
        let benefits = replacing ? template?.defaultBenefits : resolvedPrevious?.benefits
        // A copied card is independent of the source after setup.
        let templateID = replacing ? template?.id : resolvedPrevious?.templateID

        var next = CardBenefitProfile(
            accountID: p.accountID,
            templateID: templateID?.hasPrefix("copy:") == true ? nil : templateID,
            cardName: cardName,
            issuer: issuer,
            annualFee: p.annualFee,
            anniversaryMonth: p.anniversaryMonth ?? resolvedPrevious?.anniversaryMonth,
            anniversaryDay: p.anniversaryDay ?? resolvedPrevious?.anniversaryDay,
            renewalDate: p.renewalDate ?? resolvedPrevious?.renewalDate,
            benefits: benefits ?? [],
            isOptedOut: p.isOptedOut,
            updatedAt: now
        )
        if var old = previous, p.isOptedOut || (old.isOptedOut && !replacing) {
            old.isOptedOut = p.isOptedOut
            old.updatedAt = now
            next = old
        }
        upsertProfile(next)

        let undo: AppAction = previous.map {
            .saveCardBenefitProfile(SaveCardBenefitProfile(accountID: $0.accountID, templateID: $0.templateID, cardName: $0.cardName, issuer: $0.issuer, annualFee: $0.annualFee, isOptedOut: $0.isOptedOut, restore: $0))
        } ?? .saveCardBenefitProfile(SaveCardBenefitProfile(accountID: p.accountID, cardName: cardName, issuer: issuer, annualFee: p.annualFee, removesProfile: true))
        let message: String = p.isOptedOut
            ? "Moved \(cardName) to other linked cards."
            : (previous == nil ? "Added \(cardName) with \(next.benefits.count) perks." : "Updated \(cardName) benefit profile.")
        return ActionResult(message: message, undo: undo)
    }

    private mutating func upsertProfile(_ profile: CardBenefitProfile) {
        if let idx = cardBenefitProfiles.firstIndex(where: { $0.accountID == profile.accountID }) {
            cardBenefitProfiles[idx] = profile
        } else {
            cardBenefitProfiles.append(profile)
        }
    }

    private mutating func materializeProfileIndexIfNeeded(for accountID: String) -> Int? {
        if let idx = cardBenefitProfiles.firstIndex(where: { $0.accountID == accountID }) {
            return idx
        }
        if let resolved = resolvedProfile(for: accountID) {
            cardBenefitProfiles.append(resolved.profile)
            return cardBenefitProfiles.count - 1
        }
        return nil
    }

    // MARK: - Save / remove individual card benefit

    func saveCardBenefitPreview(_ p: SaveCardBenefit) throws -> ActionPreview {
        guard let profile = cardBenefitProfiles.first(where: { $0.accountID == p.accountID }) ?? resolvedProfile(for: p.accountID)?.profile else {
            throw BudgetAPIError.rejected("Configure card benefits on this account first.")
        }
        let name = try cleanBenefitString(p.benefit.name, field: "benefit name", maxLength: 80)
        _ = try cleanBenefitString(p.benefit.merchantLabel, field: "merchant or category label", maxLength: 120)
        _ = try cleanOptionalBenefitString(p.benefit.notes, maxLength: 240)
        guard p.benefit.periodAmount.minorUnits >= 0 else {
            throw BudgetAPIError.rejected("Benefit amount cannot be negative.")
        }
        let existing = profile.benefits.contains { $0.id == p.benefit.id }
        return ActionPreview(
            title: existing ? "Update \(name)" : "Add \(name) to \(profile.cardName)",
            detail: "\(p.benefit.cadence.label) · \(p.benefit.mode.label)",
            effects: [Figure(id: "benefit-amount", label: name, detail: p.benefit.cadence.label, value: p.benefit.periodAmount)]
        )
    }

    mutating func performSaveCardBenefit(_ p: SaveCardBenefit) throws -> ActionResult {
        guard let pIndex = materializeProfileIndexIfNeeded(for: p.accountID) else {
            throw BudgetAPIError.rejected("Configure card benefits on this account first.")
        }
        var cleaned = p.benefit
        cleaned.name = try cleanBenefitString(p.benefit.name, field: "benefit name", maxLength: 80)
        cleaned.merchantLabel = try cleanBenefitString(p.benefit.merchantLabel, field: "merchant label", maxLength: 120)
        cleaned.notes = try cleanOptionalBenefitString(p.benefit.notes, maxLength: 240)

        let existingIndex = cardBenefitProfiles[pIndex].benefits.firstIndex(where: { $0.id == cleaned.id })
        let previous = existingIndex.map { cardBenefitProfiles[pIndex].benefits[$0] }
        if let existingIndex {
            // Editing a name or rule from an older client must not roll back issuer readings.
            cleaned.priorReadings = previous?.priorReadings
            cleaned.portalSnapshot = previous?.portalSnapshot
            cleaned.portalKey = previous?.portalKey
            cardBenefitProfiles[pIndex].benefits[existingIndex] = cleaned
        } else {
            cardBenefitProfiles[pIndex].benefits.append(cleaned)
        }
        cardBenefitProfiles[pIndex].updatedAt = now

        let undo: AppAction = previous.map {
            .saveCardBenefit(SaveCardBenefit(accountID: p.accountID, benefit: $0))
        } ?? .removeCardBenefit(RemoveCardBenefit(accountID: p.accountID, benefitID: cleaned.id))
        let msg = existingIndex == nil ? "Added \(cleaned.name) to \(cardBenefitProfiles[pIndex].cardName)." : "Updated \(cleaned.name)."
        return ActionResult(message: msg, undo: undo)
    }

    func removeCardBenefitPreview(_ p: RemoveCardBenefit) throws -> ActionPreview {
        guard let profile = cardBenefitProfiles.first(where: { $0.accountID == p.accountID }) ?? resolvedProfile(for: p.accountID)?.profile,
              let benefit = profile.benefits.first(where: { $0.id == p.benefitID }) else {
            throw BudgetAPIError.notFound
        }
        return ActionPreview(
            title: "Remove \(benefit.name)",
            detail: "Removes it from \(profile.cardName).",
            effects: [Figure(id: "removed", label: benefit.name, detail: benefit.cadence.label, value: benefit.periodAmount)]
        )
    }

    mutating func performRemoveCardBenefit(_ p: RemoveCardBenefit) throws -> ActionResult {
        guard let pIndex = materializeProfileIndexIfNeeded(for: p.accountID),
              let bIndex = cardBenefitProfiles[pIndex].benefits.firstIndex(where: { $0.id == p.benefitID }) else {
            throw BudgetAPIError.notFound
        }
        let removed = cardBenefitProfiles[pIndex].benefits.remove(at: bIndex)
        cardBenefitProfiles[pIndex].updatedAt = now
        return ActionResult(
            message: "Removed \(removed.name) from \(cardBenefitProfiles[pIndex].cardName).",
            undo: .saveCardBenefit(SaveCardBenefit(accountID: p.accountID, benefit: removed))
        )
    }

    // MARK: - Mark / unmark manual redemption

    func markBenefitRedeemedPreview(_ p: MarkBenefitRedeemed) throws -> ActionPreview {
        guard let profile = cardBenefitProfiles.first(where: { $0.accountID == p.accountID }) ?? resolvedProfile(for: p.accountID)?.profile,
              let benefit = profile.benefits.first(where: { $0.id == p.benefitID }) else {
            throw BudgetAPIError.notFound
        }
        _ = try cleanOptionalBenefitString(p.note, maxLength: 140)
        let effectiveAmount = p.amount ?? benefit.periodAmount
        let title: String = {
            if p.clearsMark { return "Clear manual mark on \(benefit.name) (\(p.periodKey))" }
            return p.isRedeemed
                ? "Mark \(benefit.name) used for \(p.periodKey)"
                : "Mark \(benefit.name) unused for \(p.periodKey)"
        }()
        return ActionPreview(
            title: title,
            detail: profile.cardName,
            effects: [Figure(id: "benefit-value", label: benefit.name, detail: p.periodKey, value: effectiveAmount)]
        )
    }

    mutating func performMarkBenefitRedeemed(_ p: MarkBenefitRedeemed) throws -> ActionResult {
        guard let profile = cardBenefitProfiles.first(where: { $0.accountID == p.accountID }) ?? resolvedProfile(for: p.accountID)?.profile,
              let benefit = profile.benefits.first(where: { $0.id == p.benefitID }) else {
            throw BudgetAPIError.notFound
        }
        let note = try cleanOptionalBenefitString(p.note, maxLength: 140)
        let key = BenefitRedemptionMark.makeID(accountID: p.accountID, benefitID: p.benefitID, periodKey: p.periodKey)
        let previous = benefitRedemptionMarks[key]

        if p.clearsMark {
            benefitRedemptionMarks.removeValue(forKey: key)
        } else {
            benefitRedemptionMarks[key] = BenefitRedemptionMark(
                accountID: p.accountID,
                benefitID: p.benefitID,
                periodKey: p.periodKey,
                isRedeemed: p.isRedeemed,
                amount: p.amount,
                note: note,
                markedAt: now
            )
        }

        let undo: AppAction = previous.map {
            .markBenefitRedeemed(MarkBenefitRedeemed(
                accountID: $0.accountID, benefitID: $0.benefitID, periodKey: $0.periodKey,
                isRedeemed: $0.isRedeemed, amount: $0.amount, note: $0.note
            ))
        } ?? .markBenefitRedeemed(MarkBenefitRedeemed(
            accountID: p.accountID, benefitID: p.benefitID, periodKey: p.periodKey,
            isRedeemed: false, clearsMark: true
        ))

        let message: String = {
            if p.clearsMark { return "Cleared manual mark on \(benefit.name) (\(p.periodKey))." }
            return p.isRedeemed
                ? "Marked \(benefit.name) used for \(p.periodKey) on \(profile.cardName)."
                : "Marked \(benefit.name) unused for \(p.periodKey) on \(profile.cardName)."
        }()
        return ActionResult(message: message, undo: undo)
    }

    // MARK: - Save / remove targeted card offer

    func saveCardOfferPreview(_ p: SaveCardOffer) throws -> ActionPreview {
        if let removeID = p.removesOfferID {
            guard let existing = cardOffers.first(where: { $0.id == removeID }) else { throw BudgetAPIError.notFound }
            return ActionPreview(title: "Remove \(existing.merchant) offer", detail: existing.headline)
        }
        if let restore = p.restore {
            return ActionPreview(title: "Restore \(restore.merchant) offer", detail: restore.headline)
        }
        guard accounts.contains(where: { $0.id == p.offer.accountID && $0.kind == .credit }) else {
            throw BudgetAPIError.rejected("Offers must be attached to a credit card account.")
        }
        let merchant = try cleanBenefitString(p.offer.merchant, field: "merchant name", maxLength: 80)
        let headline = try cleanBenefitString(p.offer.headline, field: "offer headline", maxLength: 160)
        _ = try cleanBenefitString(p.offer.title, field: "offer title", maxLength: 140)
        var effects: [Figure] = []
        if let reward = p.offer.maxReward ?? p.offer.rewardAmount {
            effects.append(Figure(id: "reward", label: "Offer reward", detail: merchant, value: reward))
        }
        return ActionPreview(
            title: cardOffers.contains(where: { $0.id == p.offer.id }) ? "Update \(merchant) offer" : "Save \(merchant) offer",
            detail: headline,
            effects: effects
        )
    }

    mutating func performSaveCardOffer(_ p: SaveCardOffer) throws -> ActionResult {
        if let removeID = p.removesOfferID {
            guard let idx = cardOffers.firstIndex(where: { $0.id == removeID }) else { throw BudgetAPIError.notFound }
            let removed = cardOffers.remove(at: idx)
            return ActionResult(
                message: "Removed \(removed.merchant) offer.",
                undo: .saveCardOffer(SaveCardOffer(offer: removed, restore: removed))
            )
        }
        if let restore = p.restore {
            let existing = cardOffers.first(where: { $0.id == restore.id })
            upsertOffer(restore)
            let undo: AppAction = existing.map { .saveCardOffer(SaveCardOffer(offer: $0, restore: $0)) }
                ?? .saveCardOffer(SaveCardOffer(offer: restore, removesOfferID: restore.id))
            return ActionResult(message: "Restored \(restore.merchant) offer.", undo: undo)
        }

        var cleaned = p.offer
        cleaned.merchant = try cleanBenefitString(p.offer.merchant, field: "merchant name", maxLength: 80)
        cleaned.title = try cleanBenefitString(p.offer.title, field: "offer title", maxLength: 140)
        cleaned.headline = try cleanBenefitString(p.offer.headline, field: "offer headline", maxLength: 160)

        let existing = cardOffers.first(where: { $0.id == cleaned.id })
        upsertOffer(cleaned)

        let undo: AppAction = existing.map { .saveCardOffer(SaveCardOffer(offer: $0, restore: $0)) }
            ?? .saveCardOffer(SaveCardOffer(offer: cleaned, removesOfferID: cleaned.id))
        let msg = existing == nil ? "Added \(cleaned.merchant) offer." : "Updated \(cleaned.merchant) offer."
        return ActionResult(message: msg, undo: undo)
    }

    private mutating func upsertOffer(_ offer: CardOffer) {
        if let idx = cardOffers.firstIndex(where: { $0.id == offer.id }) {
            cardOffers[idx] = offer
        } else {
            cardOffers.append(offer)
        }
    }
}
