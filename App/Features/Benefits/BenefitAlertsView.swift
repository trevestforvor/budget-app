import BudgetKit
import DesignSystem
import SwiftUI

/// Settings -> Notifications -> Benefit alerts: configures push preferences for
/// 10d/5d/24h expiry reminders, 14d missing statement credits, and all-cadence reset updates
/// (monthly, quarterly, semi-annual, calendar year, anniversary year, multi-year),
/// plus previews currently triggered alerts from `GET /v1/alerts/benefits`.
struct BenefitAlertsView: View {
    @Environment(AppModel.self) private var app
    @State private var state: LoadState<BenefitAlerts> = .loading
    @State private var tooOld = false
    @State private var pending: BenefitAlertPreferences?

    private var morning: MorningSummaryModel { .shared }
    private var currentPrefs: BenefitAlertPreferences { pending ?? morning.benefitAlerts }

    var body: some View {
        List {
            SettingsCaption("Heads-ups at 10 days, 5 days, and 24 hours before a benefit expires, 14 days after qualifying spend with no posted credit, and on reset day across monthly, quarterly, semi-annual, annual, and anniversary cycles.")
            scheduleToggles
            dueNowSection
        }
        .dsGroupedList()
        .dsScreenBackground()
        .navigationTitle("Card benefit alerts")
        .navigationBarTitleDisplayMode(.inline)
        .announcesProblem(morning.problem)
        .task(id: app.revision) { await load() }
        .reloadable(button: false) { await load() }
    }

    private var scheduleToggles: some View {
        DSListSection("Send me", footer: footerText) {
            DSToggleRow("Card benefit notifications", detail: "Daytime pushes between 9 am and 9 pm",
                        systemImage: "bell.badge", tone: .cyan,
                        isOn: toggleBinding(\.enabled))
            if currentPrefs.enabled {
                DSToggleRow("Expiring benefits (10d, 5d, 24h)",
                            detail: "10 days, 5 days, and 24 hours before a cycle ends",
                            systemImage: "clock.badge.exclamationmark", tone: .amber,
                            isOn: toggleBinding(\.expiringAlerts))
                DSToggleRow("Missing credit (14d)",
                            detail: "Qualifying purchase 14+ days ago with no statement credit",
                            systemImage: "exclamationmark.triangle", tone: .orchid,
                            isOn: toggleBinding(\.missingCreditAlerts))
                DSToggleRow("All-cadence reset updates",
                            detail: "1st of month, quarterly, 6-month, yearly & anniversary resets",
                            systemImage: "arrow.clockwise", tone: .cyan,
                            isOn: toggleBinding(\.cadenceRefreshAlerts))
                DSToggleRow("Morning summary reset notes",
                            detail: "Include refreshed perks in yesterday's morning digest",
                            systemImage: "sun.horizon", tone: .amber,
                            isOn: toggleBinding(\.includeDigestRefreshFacts))
                DSToggleRow("Offer expiry (3d)",
                            detail: "3 days before an added merchant offer expires",
                            systemImage: "tag", tone: .iris,
                            isOn: toggleBinding(\.offerExpiringAlerts))
                DSToggleRow("Annual fee renewals (30d)",
                            detail: "30 days before your card renewal with YTD value check",
                            systemImage: "calendar", tone: .teal,
                            isOn: toggleBinding(\.renewalAlerts))
            }
        }
        .disabled(!canChoose)
    }

    @ViewBuilder
    private var dueNowSection: some View {
        switch state {
        case .loading:
            Section {
                LoadingPlaceholder(text: "Checking active card benefit alerts…")
            }
        case let .failed(msg):
            Section("Right now") {
                Text(msg).dsFont(.caption).foregroundStyle(Color.ds.inkSecondary)
            }
        case let .loaded(report):
            DSListSection("Right now") {
                if report.alerts.isEmpty {
                    DSListRow("All caught up", detail: "Nothing expiring, missing, or resetting today.",
                              systemImage: "checkmark.circle", tone: .cyan)
                } else {
                    ForEach(report.alerts) { alert in
                        DSListRow(
                            alert.title,
                            detail: alert.message,
                            systemImage: icon(for: alert.kind),
                            tone: tone(for: alert.kind)
                        )
                    }
                }
            }
        }
    }

    private var canChoose: Bool { morning.available && !tooOld && !morning.benefitAlertsUnsupported && !morning.working }

    private var footerText: String? {
        if !morning.available, morning.freeTeamBuild, !app.isDemo {
            return MorningSummaryModel.freeTeamNote + " Below is what alerts would fire today."
        }
        if !morning.available {
            return "The demo has no push server. Below is what would fire against your demo ledger today."
        }
        if tooOld || morning.benefitAlertsUnsupported {
            return "Your server needs version 0.7.0 or later to save benefit notification preferences."
        }
        return morning.problem
    }

    private func toggleBinding(_ keyPath: WritableKeyPath<BenefitAlertPreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { currentPrefs[keyPath: keyPath] },
            set: { newValue in
                var next = currentPrefs
                next[keyPath: keyPath] = newValue
                pending = next
                Task {
                    await morning.setBenefitAlerts(next)
                    pending = nil
                }
            }
        )
    }

    private func icon(for kind: BenefitAlert.Kind) -> String {
        switch kind {
        case .refreshed: "arrow.clockwise"
        case .expiring: "clock.badge.exclamationmark"
        case .missingCredit: "exclamationmark.triangle"
        case .offerExpiring: "tag"
        case .renewalSoon: "calendar"
        }
    }

    private func tone(for kind: BenefitAlert.Kind) -> DSTone {
        switch kind {
        case .refreshed: .cyan
        case .expiring: .amber
        case .missingCredit: .orchid
        case .offerExpiring: .iris
        case .renewalSoon: .teal
        }
    }

    @discardableResult
    private func load() async -> String? {
        guard let api = app.api as? any CardBenefitsAPI else {
            tooOld = true
            state = .failed("Card benefit alerts require Server 0.7.0 or later.")
            return nil
        }
        if let version = await app.knownServerVersion(),
           !ServerStatus.version(version, isAtLeast: ServerStatus.cardBenefitsSince) {
            tooOld = true
            state = .failed("Update your server to \(ServerStatus.cardBenefitsSince) or later for benefit alerts.")
            return nil
        }
        do {
            state = .loaded(try await api.benefitAlerts())
            tooOld = false
            return nil
        } catch BudgetAPIError.notFound {
            tooOld = true
            state = .failed("Update your server to \(ServerStatus.cardBenefitsSince) or later for benefit alerts.")
            return nil
        } catch {
            if !Task.isCancelled && state.value == nil {
                state = .failed(error.localizedDescription)
            }
            return error.localizedDescription
        }
    }
}
