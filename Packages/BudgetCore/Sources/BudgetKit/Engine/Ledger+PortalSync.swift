import Foundation

extension Ledger {
    /// The user reviews one card at a time. A detected suffix can veto the choice,
    /// never silently redirect a write to another account with the same last four.
    mutating func applyPortalSync(_ payload: PortalSyncPayload) throws -> PortalSyncReport {
        let (clean, rejected) = PortalPayloadSanitizer.sanitize(payload)
        guard let account = accounts.first(where: { $0.kind == .credit && $0.id == clean.accountID }),
              payload.detectedCardMask == nil || clean.detectedCardMask != nil,
              CardIssuerPortal.matches(mask: account.mask, detected: clean.detectedCardMask),
              payload.issuer.isEmpty || (!clean.issuer.isEmpty && CardIssuerPortal.sameIssuer(account.institution, clean.issuer))
        else { throw BudgetAPIError.rejected("Check the issuer and last digits of the selected card.") }
        guard !clean.benefits.isEmpty || !clean.offers.isEmpty else {
            throw BudgetAPIError.rejected("No valid benefits or offers to import.")
        }

        let stored = cardBenefitProfiles.firstIndex { $0.accountID == account.id }
        var profile: CardBenefitProfile
        if let stored {
            profile = cardBenefitProfiles[stored]
            guard !profile.isOptedOut else {
                throw BudgetAPIError.rejected("Restore this card before importing benefits.")
            }
        } else {
            let fee = detectAnnualFeeInfo(in: preparedCardRows(for: account.id))
            profile = CardBenefitProfile(
                accountID: account.id, cardName: clean.detectedCardName ?? account.displayName,
                issuer: account.institution, annualFee: fee?.isRecent == true ? fee?.billedFee ?? .zero : .zero,
                anniversaryMonth: fee?.month, anniversaryDay: fee?.day, updatedAt: clean.syncedAt
            )
        }

        var meters = 0
        for item in clean.benefits {
            let key = item.portalKey.lowercased()
            let exact = profile.benefits.indices.filter { item.matches(profile.benefits[$0]) }
            let keyed = profile.benefits.firstIndex { $0.portalKey?.lowercased() == key }
            if keyed == nil && exact.count > 1 {
                throw BudgetAPIError.rejected("Several benefits have the same name. Rename one before importing.")
            }
            let snapshot = PortalBenefitSnapshot(enrolled: item.enrolled, creditUsed: item.used,
                creditLimit: item.limit, periodLabel: item.periodLabel, sourceLabel: account.institution, syncedAt: clean.syncedAt)
            if let index = keyed ?? exact.first {
                var benefit = profile.benefits[index]
                if let last = benefit.portalSnapshot {
                    guard last.syncedAt <= clean.syncedAt else { continue }
                    let previous = periodWindow(for: benefit, profile: profile, containing: last.syncedAt)
                    if clean.syncedAt >= previous.end {
                        var history = benefit.priorReadings ?? [:]
                        history[previous.key] = last
                        let start = calendar.date(byAdding: .year, value: -1, to: clean.syncedAt) ?? .distantPast
                        benefit.priorReadings = history.filter { $0.value.syncedAt >= start }
                    }
                }
                benefit.portalKey = key
                benefit.portalSnapshot = snapshot
                if let enrolled = item.enrolled {
                    benefit.requiresEnrollment = true
                    benefit.enrollmentState = enrolled ? .enrolled : .requiredUnenrolled
                }
                profile.benefits[index] = benefit
            } else {
                let cadence = item.periodLabel.flatMap(BenefitCadence.init(rawValue:)) ?? .calendarYear
                profile.benefits.append(CardBenefit(
                    id: "portal-\(key)", name: item.name, merchantLabel: item.name,
                    cadence: cadence, periodAmount: item.limit,
                    requiresEnrollment: item.enrolled != nil,
                    enrollmentState: item.enrolled == true ? .enrolled : .notRequired,
                    creditMatches: [RuleMatch(merchantContains: item.name), RuleMatch(descriptorContains: item.name)],
                    portalKey: key, portalSnapshot: snapshot
                ))
            }
            meters += 1
        }
        profile.updatedAt = max(profile.updatedAt, clean.syncedAt)
        if let stored { cardBenefitProfiles[stored] = profile } else { cardBenefitProfiles.append(profile) }

        var created = 0
        var updated = 0
        for item in clean.offers {
            let id = "portal-\(account.id)-\(item.externalID)"
            let expired = item.expiresOn.map { $0 < calendar.startOfDay(for: now) } ?? false
            let status: CardOffer.Status = expired ? .expired : (item.enrolled ? .enrolled : .available)
            if let index = cardOffers.firstIndex(where: {
                $0.accountID == account.id && $0.source == .portalSync && ($0.id == id ||
                    ($0.merchant.caseInsensitiveCompare(item.merchant) == .orderedSame &&
                     $0.headline == item.headline && $0.expiresOn == item.expiresOn))
            }) {
                var offer = cardOffers[index]
                // An absent "Added" label is not evidence of cancellation.
                if offer.status != .used && (status != .available || offer.enrolledAt == nil) { offer.status = status }
                if item.enrolled && offer.enrolledAt == nil { offer.enrolledAt = clean.syncedAt }
                offer.merchant = item.merchant
                offer.title = item.title
                offer.headline = item.headline
                offer.minSpend = item.minSpend ?? offer.minSpend
                offer.rewardAmount = item.rewardAmount ?? offer.rewardAmount
                offer.rewardPercent = item.rewardPercent ?? offer.rewardPercent
                offer.maxReward = item.maxReward ?? offer.maxReward
                offer.expiresOn = item.expiresOn ?? offer.expiresOn
                cardOffers[index] = offer
                updated += 1
            } else {
                cardOffers.append(CardOffer(
                    id: id, accountID: account.id, issuer: account.institution, merchant: item.merchant,
                    title: item.title, headline: item.headline, minSpend: item.minSpend,
                    rewardAmount: item.rewardAmount, rewardPercent: item.rewardPercent, maxReward: item.maxReward,
                    expiresOn: item.expiresOn, source: .portalSync, status: status,
                    enrolledAt: item.enrolled ? clean.syncedAt : nil, addedAt: clean.syncedAt
                ))
                created += 1
            }
        }
        return PortalSyncReport(accountID: account.id, updatedBenefits: meters, createdOffers: created,
            updatedOffers: updated, rejectedStrings: rejected,
            summary: "Synced \(meters) benefits and \(created + updated) offers for \(profile.cardName).")
    }
}
