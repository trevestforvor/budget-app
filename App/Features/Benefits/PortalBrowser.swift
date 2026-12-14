import BudgetKit
import DesignSystem
import SwiftUI
import WebKit

struct PortalBrowser: View {
    let issuer: CardIssuerPortal
    let account: Account
    @Binding var message: String?
    let onPaste: () -> Void
    let onReview: (PortalSyncPayload, _ incompleteCredits: Bool) -> Void

    @State private var page: WebPage?
    @State private var search: UUID?
    @State private var timeoutMessage = ""
    @State private var keyboardVisible = false
    @State private var creditsOnly = false

    private var guidance: String {
        if issuer.benefitsDashboard != nil {
            return "Sign in and choose your card. Find Amex credits opens View Benefits Activity. You’ll review before saving."
        }
        return "Sign in and select a card. Sync looks for its offers and benefits on this site. You’ll review before saving."
    }

    private struct Navigation: WebPage.NavigationDeciding {
        let issuer: CardIssuerPortal

        func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
            guard !action.shouldPerformDownload, action.target != nil,
                  issuer.allows(action.request.url) else { return .cancel }
            return .allow
        }

        func decidePolicy(for response: WebPage.NavigationResponse) async -> WKNavigationResponsePolicy {
            response.canShowMimeType && issuer.allows(response.response.url) ? .allow : .cancel
        }
    }

    var body: some View {
        if let page {
            HStack {
                Button("Back", systemImage: "chevron.backward") {
                    stop()
                    if let previous = page.backForwardList.backList.last { page.load(previous) }
                }
                .disabled(page.backForwardList.backList.isEmpty)
                Spacer()
                Label(page.url?.host() ?? issuer.domain, systemImage: "lock")
                    .labelStyle(.titleAndIcon)
                    .dsFont(.caption)
                Spacer()
                Button("Home", systemImage: "house") {
                    stop()
                    openHome(page)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.ds(.quiet))
            .padding(.horizontal, DSSpace.md)
            WebView(page)
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                    keyboardVisible = true
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                    keyboardVisible = false
                }
                .task(id: search) { [search] in
                    if let search { await scan(page, id: search) }
                }
                .task(id: search) { [search] in
                    // Independent of the JavaScript call, even if WebKit stops responding.
                    guard let search else { return }
                    do { try await Task.sleep(for: .seconds(18)) } catch { return }
                    guard self.search == search else { return }
                    stop(timeoutMessage)
                }
            if !keyboardVisible {
                HStack {
                    if search != nil { ProgressView().controlSize(.small) }
                    Text(message ?? guidance)
                        .dsFont(.caption)
                        .foregroundStyle(Color.ds.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("portalStatus")
                }
                .padding(.horizontal, DSSpace.md)
                HStack {
                    if search == nil, let dashboard = issuer.benefitsDashboard {
                        Button("Find Amex credits") { findCredits(page, dashboard: dashboard) }
                            .accessibilityIdentifier("findAmexCredits")
                    }
                    Button(search != nil ? "Stop looking" : issuer.benefitsDashboard == nil ? "Sync offers and benefits" : "Scan page",
                           action: toggleSearch)
                        .accessibilityIdentifier("portalSync")
                }
                .buttonStyle(.ds(.tinted, fullWidth: true))
                .padding(.horizontal, DSSpace.md)
                Button("Paste details instead", action: onPaste)
                    .buttonStyle(.ds(.quiet))
            }
        } else {
            ProgressView().task { open() }
        }
    }

    private func open() {
        var configuration = WebPage.Configuration()
        configuration.websiteDataStore = .nonPersistent()
        let session = WebPage(configuration: configuration, navigationDecider: Navigation(issuer: issuer))
        page = session
        #if DEBUG && targetEnvironment(simulator)
        if PortalDemo.isEnabled {
            PortalDemo.load(session)
            return
        }
        #endif
        if let dashboard = issuer.benefitsDashboard {
            session.load(dashboard)
        } else {
            openHome(session)
        }
    }

    private func openHome(_ page: WebPage) {
        #if DEBUG && targetEnvironment(simulator)
        if PortalDemo.isEnabled {
            PortalDemo.load(page)
            return
        }
        #endif
        page.load(issuer.home)
    }

    private func toggleSearch() {
        if search != nil {
            stop("Search stopped. No changes saved.")
            return
        }
        creditsOnly = false
        timeoutMessage = "The bank page didn’t respond. Try again after it loads or use Paste details."
        message = "Looking for offers and benefits…"
        search = UUID()
    }

    private func findCredits(_ page: WebPage, dashboard: URL) {
        guard issuer.allows(dashboard) else { return }
        creditsOnly = true
        timeoutMessage = "Open Rewards & Benefits → Benefits, expand a credit and tap Scan page."
        if page.url?.pathComponents.contains("card-benefits") == true {
            message = "Looking for credit amounts on this card…"
        } else {
            message = "Opening Amex Benefits. Select the card you want to check."
            page.load(dashboard)
        }
        search = UUID()
    }

    private func stop(_ reason: String? = nil) {
        search = nil
        message = reason
    }

    private func scan(_ page: WebPage, id: UUID) async {
        var openedList: URL?
        var activityURL: URL?
        var sourceHeaders: [String] = []
        var previous: PortalPageReader.Tiles?
        var previousURL: URL?
        var checked = false
        while search == id && !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard search == id, let url = page.url, issuer.allows(url) else { continue }
            let snapshot: PortalPageReader.Tiles?
            do {
                snapshot = try await PortalPageReader.scan(page, domain: issuer.domain,
                    findList: openedList == nil && issuer.benefitsDashboard == nil,
                    openActivity: creditsOnly && activityURL == nil)
            } catch {
                // Navigation may have replaced the document mid-read.
                guard search == id, !Task.isCancelled else { return }
                previous = nil
                message = "Waiting for the bank page to load…"
                continue
            }
            guard search == id, !Task.isCancelled else { return }
            guard let tiles = snapshot else {
                guard page.url == url else { previous = nil; continue }
                stop("Finish signing in and verifying your identity, then try again.")
                return
            }
            if tiles.signals.openedActivity {
                activityURL = url
                sourceHeaders = tiles.headers
                message = "Reading View Benefits Activity…"
                previous = nil
                continue
            }
            guard page.url == url else { previous = nil; continue }
            if !tiles.hasSameContent(as: previous) || previousURL != url {
                previous = tiles
                previousURL = url
                checked = false
                continue
            }
            guard !checked else { continue }
            checked = true
            if issuer.benefitsDashboard != nil, tiles.signals.rewardsActivity && !tiles.signals.benefits {
                timeoutMessage = "Rewards Activity shows points. Tap Find Amex credits to check your statement credits."
                message = timeoutMessage
                if !creditsOnly { stop(timeoutMessage); return }
                continue
            }
            if creditsOnly && !tiles.signals.benefits {
                message = "Waiting for Amex Benefits. If needed, open Rewards & Benefits → Benefits."
                continue
            }
            do {
                let now = AppClock.now
                // A list can omit the selected card. Keep its dashboard identity
                // for this exact automatic hop and reject conflicting digits.
                let switchedTab = activityURL?.host() == url.host() && activityURL?.path == url.path
                let headers = url == openedList || switchedTab ? tiles.headers + sourceHeaders : tiles.headers
                let draft = try await Task.detached(priority: .userInitiated) { [account] in
                    try PortalReader.preview(headers: headers, blocks: tiles.blocks, accountID: account.id,
                                             issuer: account.institution, now: now)
                }.value
                guard search == id, !Task.isCancelled, page.url == url else { continue }
                // A dashboard carousel may already have a few offers. Prefer an
                // explicit full list, but never move away from a credit meter.
                if openedList == nil, draft == nil || (tiles.expandsOffers && draft?.benefits.isEmpty == true),
                   let list = tiles.listURL, issuer.allows(list), list.host() == url.host() {
                    openedList = list
                    sourceHeaders = tiles.headers
                    previous = nil
                    message = "Opening the bank’s list…"
                    page.load(list)
                    continue
                }
                if var draft, !creditsOnly || !draft.benefits.isEmpty {
                    if creditsOnly { draft.offers = [] }
                    stop()
                    onReview(draft, tiles.signals.creditRows > draft.benefits.count)
                    return
                }
                if issuer.benefitsDashboard != nil {
                    if tiles.signals.activityTab && tiles.signals.progressBars == 0 {
                        message = "Tap View Benefits Activity beside Browse Benefits. The search will continue."
                        timeoutMessage = "Open View Benefits Activity near the top of the page, then tap Scan page."
                    } else if tiles.signals.benefits {
                        message = "No credit amounts matched yet. Expand one credit under Benefits Activity."
                        timeoutMessage = "Found \(tiles.signals.progressBars) progress bars and \(tiles.blocks.count) possible items. No clear credit amount. Expand one benefit and tap Scan page."
                    } else {
                        message = "To check recurring credits, open Rewards & Benefits → Benefits."
                        timeoutMessage = "Tap Find Amex credits to open the Benefits dashboard."
                    }
                } else if let label = tiles.listLabel {
                    message = "Tap “\(label)” on the bank page. The search will continue as the list loads."
                    timeoutMessage = "Open “\(label)” on the bank page, then tap Sync again."
                } else if !tiles.blocks.isEmpty {
                    message = "The amounts aren’t clear yet. Expand an offer or credit to show the details."
                    timeoutMessage = "Couldn’t read the terms. Expand one offer and try again, or paste its details."
                } else {
                    message = "Still looking. Open one card’s offers or benefits on the bank page."
                    timeoutMessage = "No offers or credit meters found. Open a card’s full list and try again, or paste the details."
                }
            } catch {
                if search == id && !Task.isCancelled { stop(error.localizedDescription) }
                return
            }
        }
    }
}
