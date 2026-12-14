import BudgetKit
import DesignSystem
import SwiftUI
import WebKit

struct PortalBrowser: View {
    let issuer: CardIssuerPortal
    let onRead: ([String], [String]) -> Void
    let onFailure: (String) -> Void

    @State private var page: WebPage?
    @State private var reading = false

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
                Label(page.url?.host() ?? issuer.domain, systemImage: "lock")
                    .dsFont(.caption)
                Spacer()
                Button("Home", systemImage: "house") { page.load(issuer.home) }
                    .labelStyle(.iconOnly)
                    .frame(width: DSSize.hitTarget, height: DSSize.hitTarget)
            }
            .padding(.horizontal, DSSpace.md)
            WebView(page)
            Text("Sign in with your bank and open one card’s benefits or offers. Budget reads visible items when you tap Review. Activate offers on the bank’s site.")
                .dsFont(.caption)
                .foregroundStyle(Color.ds.inkSecondary)
                .padding(.horizontal, DSSpace.md)
            Button("Review visible items", systemImage: "square.and.arrow.down") {
                Task { await scan(page) }
            }
            .buttonStyle(.ds(.tinted, fullWidth: true, isLoading: reading))
            .disabled(page.isLoading || reading || !issuer.allows(page.url))
            .padding(.horizontal, DSSpace.md)
        } else {
            ProgressView().task { await open() }
        }
    }

    private func open() async {
        var configuration = WebPage.Configuration()
        configuration.websiteDataStore = .nonPersistent()
        let session = WebPage(configuration: configuration, navigationDecider: Navigation(issuer: issuer))
        page = session
        session.load(issuer.home)
    }

    private func scan(_ page: WebPage) async {
        guard let url = page.url, issuer.allows(url), !page.isLoading else { return }
        reading = true
        defer { reading = false }
        do {
            guard let tiles = try await PortalPageReader.scan(page, domain: issuer.domain), page.url == url else {
                onFailure("Finish signing in and open a single card’s benefits or offers.")
                return
            }
            onRead(tiles.headers, tiles.blocks)
        } catch {
            onFailure("Couldn’t read this page. Open the offers list or paste the details instead.")
        }
    }
}
