import BudgetKit
import DesignSystem
import SwiftUI
import WebKit

struct PortalBrowser: View {
    let issuer: CardIssuerPortal
    let account: Account
    @Binding var message: String?
    let onReview: (PortalSyncPayload) -> Void

    @State private var page: WebPage?
    @State private var search: UUID?
    @State private var timeoutMessage = ""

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
            HStack {
                if search != nil { ProgressView().controlSize(.small) }
                Text(message ?? "Sign in and select a card. Sync looks for its offers and benefits on this site. You’ll review before saving.")
                    .dsFont(.caption)
                    .foregroundStyle(Color.ds.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("portalStatus")
            }
            .padding(.horizontal, DSSpace.md)
            Button(search == nil ? "Sync offers and benefits" : "Stop looking",
                   systemImage: search == nil ? "arrow.triangle.2.circlepath" : "stop.fill", action: toggleSearch)
                .buttonStyle(.ds(.tinted, fullWidth: true))
                .accessibilityIdentifier("portalSync")
                .padding(.horizontal, DSSpace.md)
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
        } else {
            ProgressView().task { open() }
        }
    }

    private func open() {
        var configuration = WebPage.Configuration()
        configuration.websiteDataStore = .nonPersistent()
        let session = WebPage(configuration: configuration, navigationDecider: Navigation(issuer: issuer))
        page = session
        openHome(session)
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
        timeoutMessage = "The bank page didn’t respond. Try again after it loads or use Paste details."
        message = "Looking for offers and benefits…"
        search = UUID()
    }

    private func stop(_ reason: String? = nil) {
        search = nil
        message = reason
    }

    private func scan(_ page: WebPage, id: UUID) async {
        var openedList: URL?
        var sourceHeaders: [String] = []
        var previous: PortalPageReader.Tiles?
        var previousURL: URL?
        var checked = false
        while search == id && !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard search == id, let url = page.url, issuer.allows(url) else { continue }
            let snapshot: PortalPageReader.Tiles?
            do {
                snapshot = try await PortalPageReader.scan(page, domain: issuer.domain, findList: openedList == nil)
            } catch {
                // Navigation may have replaced the document mid-read.
                guard search == id, !Task.isCancelled else { return }
                previous = nil
                message = "Waiting for the bank page to load…"
                continue
            }
            guard search == id, !Task.isCancelled else { return }
            guard page.url == url else { previous = nil; continue }
            guard let tiles = snapshot else {
                stop("Finish signing in and verifying your identity, then tap Sync again.")
                return
            }
            if tiles != previous || previousURL != url {
                previous = tiles
                previousURL = url
                checked = false
                continue
            }
            guard !checked else { continue }
            checked = true
            do {
                let now = AppClock.now
                // A list can omit the selected card. Keep its dashboard identity
                // for this exact automatic hop and reject conflicting digits.
                let headers = url == openedList ? tiles.headers + sourceHeaders : tiles.headers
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
                if let draft {
                    stop()
                    onReview(draft)
                    return
                }
                if let label = tiles.listLabel {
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
