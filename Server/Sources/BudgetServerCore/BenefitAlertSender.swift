import BudgetKit
import Foundation
import Logging

/// Sends card benefit notifications during each device's waking hours (09:00–21:00 local time):
/// - All-cadence resets (monthly 1st, quarterly Jan/Apr/Jul/Oct 1, semi-annual Jan/Jul 1, calendar year Jan 1, anniversary year, multi-year)
/// - Expiring perks at 10 days, 5 days, and 24 hours remaining
/// - Missing statement credits 14+ days after qualifying spend
/// - Enrolled offers expiring within 3 days and card annual fee renewals within 30 days
public actor BenefitAlertSender {
    private let api: LedgerBudgetAPI
    private let store: any ServerStore
    private let morning: MorningSummary
    private let push: PushSender
    private let logger: Logger
    private let clock: @Sendable () -> Date

    static let checkInterval: Duration = .seconds(15 * 60)
    static let perCheck = 4
    static let sentKey = "benefitAlertsSent"

    public init(api: LedgerBudgetAPI, store: any ServerStore, morning: MorningSummary, push: PushSender,
                logger: Logger, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.api = api
        self.store = store
        self.morning = morning
        self.push = push
        self.logger = logger
        self.clock = clock
    }

    /// Periodic scheduler loop started by `BudgetServerApp.run`.
    public func runScheduler() async {
        while !Task.isCancelled {
            await sendDue()
            try? await Task.sleep(for: Self.checkInterval)
        }
    }

    /// Evaluates and dispatches any newly due benefit alerts immediately.
    public func checkNow() async {
        await sendDue()
    }

    /// Filters evaluated alerts against a phone's preferences and already-sent ranks.
    static func due(_ report: BenefitAlerts, preferences: BenefitAlertPreferences, sent: [String: Int]) -> [BenefitAlert] {
        guard preferences.enabled else { return [] }
        return report.alerts.filter { alert in
            guard !preferences.mutedBenefitIDs.contains(alert.benefitID) else { return false }
            let enabledForKind: Bool = switch alert.kind {
            case .refreshed: preferences.cadenceRefreshAlerts
            case .expiring: preferences.expiringAlerts
            case .missingCredit: preferences.missingCreditAlerts
            case .offerExpiring: preferences.offerExpiringAlerts
            case .renewalSoon: preferences.renewalAlerts
            }
            guard enabledForKind else { return false }
            let key = dedupeKey(for: alert)
            let prevRank = sent[key] ?? 0
            return alert.threshold.rank > prevRank
        }
    }

    /// Deduplication key shared across escalating thresholds (10d -> 5d -> 24h) for `.expiring`.
    static func dedupeKey(for alert: BenefitAlert) -> String {
        switch alert.kind {
        case .expiring:
            return "expiring|\(alert.accountID)|\(alert.benefitID)|\(alert.periodKey)"
        case .refreshed:
            return "refreshed|\(alert.accountID)|\(alert.cadence?.rawValue ?? "none")|\(alert.periodKey)"
        case .missingCredit:
            return "missing|\(alert.accountID)|\(alert.benefitID)|\(alert.periodKey)"
        case .offerExpiring:
            return "offer|\(alert.accountID)|\(alert.benefitID)|\(alert.periodKey)"
        case .renewalSoon:
            return "renewal|\(alert.accountID)|\(alert.periodKey)"
        }
    }

    /// Builds an APNs notification opening directly into the Benefits screen.
    static func notification(_ alert: BenefitAlert, now: Date) -> APNsClient.Alert {
        let info: [String: String] = [
            "kind": "benefits",
            "accountID": alert.accountID,
            "benefitID": alert.benefitID,
            "to": "benefits",
        ]
        let collapse = PaceAlertSender.utf8Prefix(
            "benefit-\(alert.accountID)-\(alert.benefitID)-\(alert.periodKey)",
            maxBytes: 64
        )
        return APNsClient.Alert(
            title: alert.title,
            body: alert.message,
            collapseID: collapse,
            threadID: "card-benefits",
            userInfo: info,
            expiration: now.addingTimeInterval(18 * 3600)
        )
    }

    func sendDue() async {
        let now = clock()
        guard let devices = try? await morning.devices() else { return }
        let listening = devices.filter { ($0.benefitAlerts?.enabled ?? false) && PaceAlertSender.awake($0, now: now) }
        guard !listening.isEmpty, await push.credentials() != nil else { return }

        let report: BenefitAlerts
        do { report = try await api.benefitAlerts(asOf: now) } catch {
            logger.error("benefit alerts: couldn't evaluate ledger: \(error)")
            return
        }

        var sent = await sentLog()
        let activeTokens = Set(devices.map(\.token))
        for token in Array(sent.keys) where !activeTokens.contains(token) {
            sent.removeValue(forKey: token)
        }
        var saved = sent

        for device in listening {
            guard let prefs = device.benefitAlerts else { continue }
            var map = sent[device.token] ?? [:]
            for alert in Self.due(report, preferences: prefs, sent: map).prefix(Self.perCheck) {
                let (outcome, environment) = await push.send(
                    Self.notification(alert, now: now),
                    to: device.token,
                    environment: device.environment,
                    now: now
                )
                if case .sent = outcome {
                    map[Self.dedupeKey(for: alert)] = alert.threshold.rank
                    logger.info("benefit alert sent: \(alert.kind.rawValue) \(alert.threshold.rawValue)")
                    if let environment, environment != device.environment {
                        _ = try? await morning.update(device.token) { $0.environment = environment }
                    }
                    continue
                }
                if case let .badToken(reason) = outcome {
                    logger.warning("benefit alerts: dropped dead device token (\(reason))")
                    _ = try? await morning.update(device.token) { d in
                        d.enabled = false
                        d.paceAlerts = nil
                        d.benefitAlerts = nil
                        d.lastError = "APNs no longer accepts this phone's token (\(reason))."
                    }
                } else if case let .failed(message) = outcome {
                    logger.error("benefit alert failed: \(message)")
                }
                break
            }
            sent[device.token] = map.isEmpty ? nil : map
            if sent != saved, await save(sent) { saved = sent }
        }
        if sent != saved { _ = await save(sent) }
    }

    private func save(_ log: [String: [String: Int]]) async -> Bool {
        do {
            try await store.saveSetting(Self.sentKey, HTTP.encoder.encode(log))
            return true
        } catch {
            logger.error("benefit alerts: couldn't save sent log: \(error)")
            return false
        }
    }

    func sentLog() async -> [String: [String: Int]] {
        (try? await store.setting(Self.sentKey)).flatMap { try? HTTP.decoder.decode([String: [String: Int]].self, from: $0) } ?? [:]
    }
}
