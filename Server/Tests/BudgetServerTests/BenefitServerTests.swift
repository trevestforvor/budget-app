import BudgetKit
@testable import BudgetServerCore
import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import Logging
import NIOCore
import Testing

@Suite("Card benefits server (0.7.0)")
struct BenefitServerTests {
    private static func utcDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 18) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test("GET /v1/benefits, GET /v1/alerts/benefits, and POST /v1/benefits/portal-sync sanitize and update ledger")
    func endpointsAndPortalSync() async throws {
        let now = Date()
        var state = LedgerBudgetAPI.demoState(now: now, calendar: TestServer.config().calendar)
        // Seed a credit card expiring today or pending 14d so /v1/alerts/benefits is always populated regardless of wall-clock day.
        state.transactions.insert(
            LedgerTransaction(
                id: "tx-dunkin-lag",
                accountID: "card",
                postedAt: now.addingTimeInterval(-16 * 86_400),
                merchant: "Dunkin'",
                rawDescription: "DUNKIN TEST",
                amount: Money(-8),
                categorization: nil,
                isPending: false,
                source: .plaid
            ),
            at: 0
        )
        let issuer = try #require(state.accounts.first { $0.id == "card" }?.institution)
        let store = MemoryStore(ledger: state)
        let (service, _) = try await BudgetServerApp.makeService(
            config: TestServer.config(),
            store: store,
            logger: Logger(label: "test-benefits"),
            clock: { now }
        )
        try await BudgetServerApp.prepare(service)
        let app = Application(router: buildRouter(service))

        try await app.test(.router) { client in
            try await client.execute(uri: "/v1/benefits", method: .get, headers: TestServer.auth) { response in
                #expect(response.status == .ok)
                let summary = try RemoteBudgetAPI.decoder.decode(CardBenefitsSummary.self, from: Data(response.body.readableBytesView))
                #expect(!summary.profiles.isEmpty)
                #expect(summary.templates.map(\.id) == [
                    "amex-gold", "amex-platinum", "chase-sapphire-reserve", "united-explorer", "chase-sapphire-preferred",
                ])
            }

            try await client.execute(uri: "/v1/alerts/benefits", method: .get, headers: TestServer.auth) { response in
                #expect(response.status == .ok)
                let alerts = try RemoteBudgetAPI.decoder.decode(BenefitAlerts.self, from: Data(response.body.readableBytesView))
                #expect(!alerts.alerts.isEmpty)
            }

        let label: String = {
            let c = TestServer.config().calendar.dateComponents([.year, .month], from: now)
            return String(format: "%04d-%02d", c.year ?? 2026, c.month ?? 12)
        }()
        let payload = PortalSyncPayload(
                accountID: "card",
                issuer: issuer,
                syncedAt: now,
                benefits: [
                    PortalSyncedBenefit(portalKey: "dunkin", name: "Dunkin' Credit", enrolled: true, used: Money(7), limit: Money(7), periodLabel: label),
                    PortalSyncedBenefit(portalKey: "leak", name: "Card 378282246310005", enrolled: true, used: Money(7), limit: Money(7)),
                ],
                offers: [
                    PortalSyncedOffer(externalID: "amex-uniqlo-1", merchant: "Uniqlo", title: "Uniqlo", headline: "Spend $60, get $12 back", enrolled: true),
                ]
            )
            var conflicting = payload
            conflicting.issuer = "Wrong institution"
            let wrongBody = ByteBuffer(data: try RemoteBudgetAPI.encoder.encode(conflicting))
            try await client.execute(uri: "/v1/benefits/portal-sync", method: .post, headers: TestServer.auth, body: wrongBody) { response in
                #expect(response.status == .unprocessableContent)
            }
            let body = ByteBuffer(data: try RemoteBudgetAPI.encoder.encode(payload))
            try await client.execute(uri: "/v1/benefits/portal-sync", method: .post, headers: TestServer.auth, body: body) { response in
                #expect(response.status == .ok)
                let report = try RemoteBudgetAPI.decoder.decode(PortalSyncReport.self, from: Data(response.body.readableBytesView))
                #expect(report.updatedBenefits == 1)
                #expect(report.createdOffers == 1)
                #expect(report.rejectedStrings == 1)
            }

            // Re-read summary and verify Dunkin is now redeemed via portal snapshot.
            try await client.execute(uri: "/v1/benefits", method: .get, headers: TestServer.auth) { response in
                #expect(response.status == .ok)
                let summary = try RemoteBudgetAPI.decoder.decode(CardBenefitsSummary.self, from: Data(response.body.readableBytesView))
                let dunkin = summary.profiles[0].benefits.first { $0.benefit.id == "amex-gold-dunkin" }
                #expect(dunkin?.state == .redeemed)
            }
        }
    }

    @Test("POST /v1/devices stores benefitAlerts preferences and BenefitAlertSender deduplicates 10d -> 5d -> 24h & all-cadence resets")
    func alertSenderEscalationAndRefreshes() async throws {
        // Use September 21 (10d left), September 26 (5d left), September 30 (last 24h), and October 1 (monthly + quarterly reset!)
        let clock = TestClock(Self.utcDate(2026, 9, 21, 18)) // 11:00 America/Los_Angeles (awake)
        var state = LedgerState.empty
        state.accounts = [Account(id: "c1", name: "Platinum", institution: "American Express", kind: .credit, balance: .zero, source: .plaid)]
        state.cardBenefitProfiles = [
            CardBenefitProfile(
                accountID: "c1",
                templateID: "amex-platinum",
                cardName: "Platinum Card",
                issuer: "American Express",
                annualFee: Money(895),
                benefits: [
                    CardBenefit(id: "b-month", name: "Digital Ent", merchantLabel: "Hulu", cadence: .monthly, periodAmount: Money(25)),
                    CardBenefit(id: "b-quarter", name: "Resy Credit", merchantLabel: "Resy", cadence: .quarterly, periodAmount: Money(100)),
                ],
                updatedAt: Self.utcDate(2026, 9, 1)
            ),
        ]

        let apns = FakeAPNs()
        let store = MemoryStore(ledger: state)
        let (service, _) = try await BudgetServerApp.makeService(
            config: TestServer.config(),
            store: store,
            logger: Logger(label: "test-benefit-alerts"),
            pushTransport: apns,
            clock: { clock.now }
        )
        try await BudgetServerApp.prepare(service)
        let oneLine = PushFixture.key.pemRepresentation.replacingOccurrences(of: "\n", with: "")
        try await service.settings.update([
            "apnsKey": oneLine,
            "apnsKeyID": "ABC123DEFG",
            "apnsTeamID": "TEAMID1234",
            "apnsTopic": "com.example.budget",
        ])

        let app = Application(router: buildRouter(service))
        let deviceBody = TestServer.body(#"""
        {"token":"\#(PushFixture.token)","environment":"sandbox","timeZone":"America/Los_Angeles","enabled":false,"hour":9,"minute":30,"benefitAlerts":{"enabled":true,"expiringAlerts":true,"missingCreditAlerts":true,"cadenceRefreshAlerts":true,"includeDigestRefreshFacts":true,"offerExpiringAlerts":true,"renewalAlerts":true,"mutedBenefitIDs":["b-quarter"]}}
        """#)
        try await app.test(.router) { client in
            try await client.execute(uri: "/v1/devices", method: .post, headers: TestServer.auth, body: deviceBody) { response in
                #expect(response.status == .ok)
                let status = try RemoteBudgetAPI.decoder.decode(DeviceStatus.self, from: Data(response.body.readableBytesView))
                #expect(status.benefitAlerts?.enabled == true)
                #expect(status.benefitAlerts?.mutedBenefitIDs == ["b-quarter"])
            }
        }

        // Day 10 (Sept 21): sends days10 once for b-month (b-quarter is muted!). Second check same day sends nothing.
        await service.benefits.checkNow()
        #expect(apns.sent.count == 1)
        await service.benefits.checkNow()
        #expect(apns.sent.count == 1)

        // Day 5 (Sept 26): escalates to days5 -> sends 1 more.
        clock.set(Self.utcDate(2026, 9, 26, 18))
        await service.benefits.checkNow()
        #expect(apns.sent.count == 2)

        // Last 24h (Sept 30): escalates to hours24 -> sends 1 more.
        clock.set(Self.utcDate(2026, 9, 30, 18))
        await service.benefits.checkNow()
        #expect(apns.sent.count == 3)

        // Night time (03:00 LA = 10:00 UTC on Oct 1) does not wake the user!
        clock.set(Self.utcDate(2026, 10, 1, 10))
        await service.benefits.checkNow()
        #expect(apns.sent.count == 3)

        // Morning (11:00 LA = 18:00 UTC on Oct 1): sends all-cadence reset notification (b-month only, since b-quarter is muted).
        clock.set(Self.utcDate(2026, 10, 1, 18))
        await service.benefits.checkNow()
        #expect(apns.sent.count == 4)
    }

    @Test("Dashboard embeds benefits.js and exposes #/benefits nav link cleanly")
    func dashboardAssetRegistered() throws {
        #expect(DashboardAssets.files["benefits.js"] != nil)
        let page = String(decoding: DashboardAssets.page.bytes, as: UTF8.self)
        #expect(page.contains(##"<a href="#/benefits" data-view="benefits">Benefits</a>"##))
        let js = String(decoding: try #require(DashboardAssets.files["benefits.js"]).bytes, as: UTF8.self)
        #expect(!js.contains("style="))
        #expect(!js.contains("innerHTML"))
        #expect(!js.contains("fetch("))
    }
}
