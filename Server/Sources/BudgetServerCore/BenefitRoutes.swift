import BudgetKit
import Foundation
import Hummingbird

/// Card benefits & offers endpoints (server 0.7.0).
func addBenefitRoutes(_ router: Router<BasicRequestContext>, _ service: BudgetService) {
    /// Configured card profiles, annual-fee ROI, active/expiring/refreshed perks, and targeted card offers.
    router.get("/v1/benefits") { _, _ in
        try HTTP.json(try await service.api.cardBenefitsSummary())
    }

    /// Evaluated benefit notifications: all-cadence resets today, 10d/5d/24h expiry, 14d missing credits,
    /// 3d offer expiry, and 30d card renewal.
    router.get("/v1/alerts/benefits") { _, _ in
        try HTTP.json(try await service.api.benefitAlerts())
    }

    /// Receives sanitized benefit trackers and offers captured on-device by the in-app WKWebView sheet.
    router.post("/v1/benefits/portal-sync") { request, _ in
        let payload = try await HTTP.body(PortalSyncPayload.self, request)
        let report = try await service.api.applyPortalSync(payload)
        Task { await service.benefits.checkNow() }
        return try HTTP.json(report)
    }
}
