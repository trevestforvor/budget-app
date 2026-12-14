import Foundation

extension LedgerBudgetAPI: CardBenefitsAPI {
    /// Returns card benefit profiles, active cycle progress, expiring perks, missing credits, and targeted offers.
    public func cardBenefitsSummary() async throws -> CardBenefitsSummary {
        tick()
        return ledger.cardBenefitsSummary()
    }

    /// Evaluates active benefit alerts: all-cadence resets today, 10d/5d/24h expiry, 14d missing credits,
    /// 3d offer expiry, and 30d card renewal.
    /// Evaluates active benefit alerts as of `asOf` (used by the server's notification scheduler).
    public func benefitAlerts(asOf: Date?) async throws -> BenefitAlerts {
        tick()
        guard let asOf else { return ledger.benefitAlerts() }
        var at = ledger
        at.now = asOf
        return at.benefitAlerts()
    }

    public func benefitAlerts() async throws -> BenefitAlerts {
        try await benefitAlerts(asOf: nil)
    }

    /// Applies sanitized benefit meter snapshots and offers uploaded by the in-app portal sync sheet.
    public func applyPortalSync(_ payload: PortalSyncPayload) async throws -> PortalSyncReport {
        tick()
        return try await write { try ledger.applyPortalSync(payload) }
    }
}
