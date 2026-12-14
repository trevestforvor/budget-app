import Foundation

/// Sanitizes portal sync strings so account numbers, long digit runs, or token fragments never enter storage.
public enum PortalPayloadSanitizer {
    /// Rejects strings containing 6+ consecutive digits or sensitive header/token markers.
    public static func sanitize(_ payload: PortalSyncPayload) -> (cleaned: PortalSyncPayload, rejectedStrings: Int) {
        var rejected = 0

        func clean(_ raw: String, maxLen: Int = 180) -> String? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let lower = trimmed.lowercased()
            if ["bearer ", "cookie=", "set-cookie", "password", "passcode", "username", "token=", "authorization:", "https://", "http://", "@"].contains(where: lower.contains)
                || trimmed.contains(where: { $0.isNewline }) {
                rejected += 1
                return nil
            }
            if trimmed.range(of: #"[0-9]{6,}|(?:[0-9][\s-]*){12,}"#, options: .regularExpression) != nil {
                rejected += 1
                return nil
            }
            return trimmed.count > maxLen ? String(trimmed.prefix(maxLen)) : trimmed
        }

        let cleanedIssuer = clean(payload.issuer, maxLen: 60) ?? ""
        let cleanedMask: String? = payload.detectedCardMask.flatMap { raw in
            let digits = raw
            guard (4...5).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                if !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { rejected += 1 }
                return nil
            }
            return digits
        }
        let cleanedCardName = payload.detectedCardName.flatMap { clean($0, maxLen: 80) }
        var benefitKeys: Set<String> = []
        var offerIDs: Set<String> = []
        let cleanedBenefits: [PortalSyncedBenefit] = payload.benefits.prefix(100).compactMap { b in
            guard let key = clean(b.portalKey, maxLen: 60),
                  let name = clean(b.name, maxLen: 80), name.contains(where: \.isLetter),
                  b.used.currencyCode == "USD", b.limit.currencyCode == "USD",
                  b.used >= .zero, b.used <= b.limit, b.limit > .zero, b.limit <= Money(1_000_000),
                  benefitKeys.insert(key.lowercased()).inserted else { return nil }
            return PortalSyncedBenefit(
                portalKey: key,
                name: name,
                enrolled: b.enrolled,
                used: Money(minorUnits: max(0, b.used.minorUnits)),
                limit: Money(minorUnits: max(0, b.limit.minorUnits)),
                periodLabel: b.periodLabel.flatMap { clean($0, maxLen: 60) }
            )
        }

        let cleanedOffers: [PortalSyncedOffer] = payload.offers.prefix(500).compactMap { o in
            guard let extID = clean(o.externalID, maxLen: 80),
                  let merchant = clean(o.merchant, maxLen: 80),
                  let title = clean(o.title, maxLen: 140),
                  let headline = clean(o.headline, maxLen: 160), merchant.contains(where: \.isLetter),
                  [o.minSpend, o.rewardAmount, o.maxReward].compactMap({ $0 }).allSatisfy({
                      $0.currencyCode == "USD" && $0 >= .zero && $0 <= Money(1_000_000)
                  }), offerIDs.insert(extID).inserted else { return nil }
            return PortalSyncedOffer(
                externalID: extID,
                merchant: merchant,
                title: title,
                headline: headline,
                minSpend: o.minSpend.map { Money(minorUnits: max(0, $0.minorUnits)) },
                rewardAmount: o.rewardAmount.map { Money(minorUnits: max(0, $0.minorUnits)) },
                rewardPercent: o.rewardPercent.map { min(max($0, 0), 100) },
                maxReward: o.maxReward.map { Money(minorUnits: max(0, $0.minorUnits)) },
                expiresOn: o.expiresOn,
                enrolled: o.enrolled
            )
        }

        let out = PortalSyncPayload(
            accountID: payload.accountID,
            issuer: cleanedIssuer,
            detectedCardMask: cleanedMask,
            detectedCardName: cleanedCardName,
            syncedAt: payload.syncedAt,
            benefits: cleanedBenefits,
            offers: cleanedOffers
        )
        return (out, rejected)
    }
}
