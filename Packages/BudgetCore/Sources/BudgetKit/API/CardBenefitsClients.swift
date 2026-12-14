import Foundation

extension RemoteBudgetAPI: CardBenefitsAPI {
    /// Reads all configured card benefit profiles, cycle status, and targeted offers (`GET /v1/benefits`).
    public func cardBenefitsSummary() async throws -> CardBenefitsSummary {
        try await get("v1/benefits")
    }

    /// Evaluates current benefit alerts (`GET /v1/alerts/benefits`).
    public func benefitAlerts() async throws -> BenefitAlerts {
        try await get("v1/alerts/benefits")
    }

    /// Uploads sanitized benefit tracker snapshots and offers from the on-device portal sync (`POST /v1/benefits/portal-sync`).
    public func applyPortalSync(_ payload: PortalSyncPayload) async throws -> PortalSyncReport {
        try await send("POST", "v1/benefits/portal-sync", body: payload)
    }
}

extension CachingBudgetAPI: CardBenefitsAPI {
    /// Reads card benefits with offline fallback to the last cached response.
    public func cardBenefitsSummary() async throws -> CardBenefitsSummary {
        guard let api = upstream as? any CardBenefitsAPI else { throw BudgetAPIError.notFound }
        return try await read(.cardBenefits) { try await api.cardBenefitsSummary() }
    }

    /// Benefit alerts are evaluated live on the server at read time.
    public func benefitAlerts() async throws -> BenefitAlerts {
        guard let api = upstream as? any CardBenefitsAPI else { throw BudgetAPIError.notFound }
        return try await api.benefitAlerts()
    }

    /// Portal sync is a write: forwards upstream and invalidates the cached card benefits snapshot.
    public func applyPortalSync(_ payload: PortalSyncPayload) async throws -> PortalSyncReport {
        guard let api = upstream as? any CardBenefitsAPI else { throw BudgetAPIError.notFound }
        let report = try await api.applyPortalSync(payload)
        await cache.remove(SavedRead.cardBenefits.key)
        await cache.remove(SavedRead.checkup.key)
        return report
    }
}
