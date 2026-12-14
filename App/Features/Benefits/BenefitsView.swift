import BudgetKit
import DesignSystem
import SwiftUI

/// Linked cards, issuer imports, fee comparisons and the credits that need attention.
struct BenefitsView: View {
    @Environment(AppModel.self) private var app
    @State private var state: LoadState<CardBenefitsSummary> = .loading
    @State private var toast: DSToastMessage?
    @State private var setupAccount: Account?
    @State private var editingProfile: CardBenefitProfile?
    @State private var addingBenefitForProfile: CardBenefitProfile?
    @State private var editingBenefit: EditingBenefit?
    @State private var addingOfferForProfile: CardBenefitProfile?
    @State private var importAccount: Account?
    @State private var showsAlertSettings = false
    @State private var showOtherCards = false

    private struct EditingBenefit: Identifiable {
        let accountID: String
        let benefit: CardBenefit
        var id: String { "\(accountID):\(benefit.id)" }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSSpace.xl) {
                switch state {
                case .loading:
                    LoadingPlaceholder(text: "Evaluating card benefits…")
                case let .failed(message):
                    DSStateView(systemImage: "creditcard", title: "Can't load card benefits", message: message, actionTitle: "Try again") {
                        Task { await load() }
                    }
                case let .loaded(summary):
                    content(summary)
                }
            }
            .padding(.horizontal, DSSpace.gutter)
            .padding(.top, DSSpace.sm)
            .padding(.bottom, DSSpace.xxl)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .dsScreenBackground()
        .navigationTitle("Card benefits")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { showsAlertSettings = true } label: {
                        Label("Notification settings", systemImage: "bell.badge")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Card benefits options")
            }
        }
        .navigationDestination(isPresented: $showsAlertSettings) {
            BenefitAlertsView()
        }
        .reloadable { await load() }
        .dsToast($toast)
        .task(id: app.revision) { await load() }
        .sheet(item: $setupAccount) { account in
            BenefitProfileSetupSheet(
                account: account,
                existing: nil,
                templates: state.value?.templates ?? [],
                suggestedFee: state.value?.suggestedFees[account.id],
                suggestedTemplateID: state.value?.suggestedTemplates[account.id]
            ) { resultMessage, undo in
                showActionResult(resultMessage, undo: undo)
            }
        }
        .sheet(item: $editingProfile) { profile in
            let account = app.account(profile.accountID) ?? Account(
                id: profile.accountID, name: profile.cardName, institution: profile.issuer,
                kind: .credit, balance: .zero, source: .plaid
            )
            BenefitProfileSetupSheet(
                account: account,
                existing: profile,
                templates: state.value?.templates ?? [],
                suggestedFee: nil,
                suggestedTemplateID: profile.templateID
            ) { resultMessage, undo in
                showActionResult(resultMessage, undo: undo)
            }
        }
        .sheet(item: $addingBenefitForProfile) { profile in
            BenefitItemEditorSheet(accountID: profile.accountID, benefit: nil) { msg, undo in
                showActionResult(msg, undo: undo)
            }
        }
        .sheet(item: $editingBenefit) { item in
            BenefitItemEditorSheet(accountID: item.accountID, benefit: item.benefit) { msg, undo in
                showActionResult(msg, undo: undo)
            }
        }
        .sheet(item: $addingOfferForProfile) { profile in
            CardOfferEditorSheet(accountID: profile.accountID, issuer: profile.issuer) { msg, undo in
                showActionResult(msg, undo: undo)
            }
        }
        .sheet(item: $importAccount) { account in
            PortalSyncSheet(account: account, cards: linkedCards, profiles: state.value?.profiles.map(\.profile) ?? []) { report in
                toast = DSToastMessage(report.summary)
            }
        }
    }

    private var linkedCards: [Account] {
        guard let summary = state.value else { return [] }
        return summary.ambiguousCreditCards + summary.profiles.compactMap { app.account($0.id) }
    }

    @ViewBuilder
    private func content(_ summary: CardBenefitsSummary) -> some View {
        if !summary.profiles.isEmpty || !summary.offers.isEmpty { roiHero(summary) }

        if !linkedCards.isEmpty {
            Menu("Import benefits and offers", systemImage: "square.and.arrow.down") {
                ForEach(linkedCards) { card in
                    Button(card.shortLabel) { importAccount = card }
                }
            }
            .buttonStyle(.ds(.tinted, fullWidth: true))
            .accessibilityIdentifier("benefitsImport")
        }

        if !summary.refreshedToday.isEmpty {
            refreshedBanner(summary.refreshedToday)
        }

        if !summary.missingCredits.isEmpty {
            missingCreditsBanner(summary.missingCredits)
        }

        if !summary.expiringSoon.isEmpty {
            expiringBanner(summary.expiringSoon)
        }

        if !summary.ambiguousCreditCards.isEmpty {
            ambiguousCardsSection(summary)
        }

        if summary.profiles.isEmpty {
            if summary.ambiguousCreditCards.isEmpty && summary.otherCreditCards.isEmpty {
                DSStateView(
                    systemImage: "creditcard",
                    title: "No credit cards yet",
                    message: "Link a credit card under Accounts to track its benefits and offers."
                )
            }
        } else {
            ForEach(summary.profiles) { card in
                cardSection(card)
            }
        }

        offersSection(summary)

        if !summary.otherCreditCards.isEmpty {
            otherCardsSection(summary)
        }
    }

    private func roiHero(_ summary: CardBenefitsSummary) -> some View {
        let netYTD = summary.totalRedeemedThisYear - summary.totalAnnualFees
        let netColor: Color = netYTD.minorUnits >= 0 ? Color.ds.inflow : Color.ds.amber
        return DSCard {
            VStack(alignment: .leading, spacing: DSSpace.md) {
                HStack(alignment: .center) {
                    DSEyebrow("Annual fee ROI")
                    Spacer()
                    DSTag(
                        netYTD.minorUnits >= 0 ? "Net +\(netYTD.formatted(fractionDigits: 0))" : "\(netYTD.formatted(fractionDigits: 0)) net",
                        systemImage: netYTD.minorUnits >= 0 ? "checkmark.circle" : "clock",
                        tint: netColor
                    )
                }
                DSHeroAmount(
                    label: "Redeemed this year",
                    value: summary.totalRedeemedThisYear.decimal,
                    currencyCode: summary.totalRedeemedThisYear.currencyCode,
                    caption: "vs \(summary.totalAnnualFees.formatted(fractionDigits: 0)) annual fees · \(summary.totalAnnualizedAvailable.formatted(fractionDigits: 0)) annual potential",
                    captionTint: Color.ds.inkSecondary
                )
                DSDivider()
                HStack(spacing: DSSpace.md) {
                    DSStatBlock(
                        label: "Active left now",
                        value: summary.totalRemainingThisCycle.decimal,
                        currencyCode: summary.totalRemainingThisCycle.currencyCode,
                        tint: Color.ds.accent
                    )
                    DSStatBlock(
                        label: "Offers earned",
                        value: summary.totalOffersSaved.decimal,
                        currencyCode: summary.totalOffersSaved.currencyCode,
                        tint: Color.ds.iris
                    )
                }
            }
        }
    }

    private func refreshedBanner(_ statuses: [CardBenefitStatus]) -> some View {
        let total = statuses.map(\.remaining).sum()
        let cadences = Set(statuses.map { $0.benefit.cadence.label.lowercased() }).sorted().joined(separator: ", ")
        let preview = statuses.prefix(3).map { "\($0.benefit.name) (\($0.remaining.formatted(fractionDigits: 0)))" }.joined(separator: ", ")
        return DSCard(tone: .cyan) {
            VStack(alignment: .leading, spacing: DSSpace.xs) {
                HStack {
                    DSEyebrow("Refreshed today", dot: Color.ds.accent)
                    Spacer()
                    DSTag(cadences, systemImage: "arrow.clockwise", tint: Color.ds.accent)
                }
                Text("\(total.formatted(fractionDigits: 0)) across \(statuses.count) perk\(statuses.count == 1 ? "" : "s") reset today")
                    .dsFont(.headline)
                    .foregroundStyle(Color.ds.ink)
                Text(preview)
                    .dsFont(.caption)
                    .foregroundStyle(Color.ds.inkSecondary)
            }
        }
    }

    private func missingCreditsBanner(_ statuses: [CardBenefitStatus]) -> some View {
        let first = statuses[0]
        return DSNoticeCard(
            "\(statuses.count) statement credit\(statuses.count == 1 ? "" : "s") missing after 14+ days",
            message: "\(first.benefit.name) on \(first.cardName) has \(first.qualifyingSpend.formatted()) in qualifying spend with no posted credit yet.",
            systemImage: "exclamationmark.triangle",
            tint: Color.ds.caution
        )
    }

    private func expiringBanner(_ statuses: [CardBenefitStatus]) -> some View {
        let total = statuses.map(\.remaining).sum()
        let soonest = statuses[0]
        return DSNoticeCard(
            "\(total.formatted(fractionDigits: 0)) expiring within 10 days",
            message: "\(soonest.benefit.name) on \(soonest.cardName): \(soonest.remaining.formatted(fractionDigits: 0)) left with \(soonest.daysLeft) day\(soonest.daysLeft == 1 ? "" : "s") remaining.",
            systemImage: soonest.daysLeft <= 1 ? "bolt.circle" : "clock.badge.exclamationmark",
            tint: soonest.daysLeft <= 1 ? Color.ds.caution : Color.ds.amber
        )
    }

    private func ambiguousCardsSection(_ summary: CardBenefitsSummary) -> some View {
        VStack(alignment: .leading, spacing: DSSpace.sm) {
            DSSectionHeader("Set up a card")
            DSCard {
                VStack(alignment: .leading, spacing: DSSpace.md) {
                    Text("Import from your issuer, copy perks from another card, or add your own.")
                        .dsFont(.caption)
                        .foregroundStyle(Color.ds.inkSecondary)
                    ForEach(summary.ambiguousCreditCards.enumerated(), id: \.element.id) { idx, card in
                        if idx > 0 { DSDivider() }
                        VStack(alignment: .leading, spacing: DSSpace.xs) {
                            Text(card.shortLabel).dsFont(.bodyEmphasis)
                            Text(card.institution).dsFont(.caption).foregroundStyle(Color.ds.inkSecondary)
                            DSFlowLayout(spacing: DSSpace.sm, lineSpacing: DSSpace.xs) {
                                Button("Import") { importAccount = card }
                                    .buttonStyle(.ds(.tinted, size: .compact))
                                Button("Set up manually") { setupAccount = card }
                                    .buttonStyle(.ds(.secondary, size: .compact))
                                Button("Hide") { Task { await setHidden(true, card: card) } }
                                    .buttonStyle(.ds(.quiet))
                            }
                        }
                    }
                }
            }
        }
    }

    private func cardSection(_ card: CardProfileSummary) -> some View {
        VStack(alignment: .leading, spacing: DSSpace.sm) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: DSSpace.xxs) {
                    Text(card.mask.map { "\(card.accountName) ••\($0)" } ?? card.accountName)
                        .dsFont(.headline)
                        .foregroundStyle(Color.ds.ink)
                    let feeLine = "\(card.redeemedThisYear.formatted(fractionDigits: 0)) redeemed vs \(card.annualFee.formatted(fractionDigits: 0)) annual fee"
                    let renewalPart = card.nextRenewalDate.map { " · Renews \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? ""
                    Text(feeLine + renewalPart)
                        .dsFont(.caption)
                        .foregroundStyle(Color.ds.inkSecondary)
                    if let note = card.detectionNote {
                        Text(note)
                            .dsFont(.caption)
                            .foregroundStyle(Color.ds.inkTertiary)
                    }
                }
                Spacer()
                if let account = app.account(card.id) {
                    Button("Import") { importAccount = account }
                        .buttonStyle(.ds(.quiet))
                        .accessibilityLabel("Import for \(card.accountName)")
                }
                Menu {
                    Button { editingProfile = card.profile } label: {
                        Label("Card settings & fee", systemImage: "slider.horizontal.3")
                    }
                    Button { addingBenefitForProfile = card.profile } label: {
                        Label("Add custom benefit", systemImage: "plus.circle")
                    }
                    Button { addingOfferForProfile = card.profile } label: {
                        Label("Add card offer", systemImage: "tag")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: DSIconSize.md))
                        .foregroundStyle(Color.ds.inkSecondary)
                        .frame(width: DSSize.hitTarget, height: DSSize.hitTarget)
                }
            }

            DSCard(padding: 0) {
                VStack(spacing: 0) {
                    if card.benefits.isEmpty {
                        Button("Add a benefit", systemImage: "plus") { addingBenefitForProfile = card.profile }
                            .buttonStyle(.ds(.quiet))
                    }
                    ForEach(card.benefits.enumerated(), id: \.element.id) { idx, status in
                        if idx > 0 { DSDivider() }
                        benefitRow(status)
                    }
                }
                .padding(.horizontal, DSSpace.md)
            }
        }
    }

    private func benefitRow(_ status: CardBenefitStatus) -> some View {
        let b = status.benefit
        let tone = statusTint(status)
        let fraction = status.expectedAmount.minorUnits > 0
            ? Double(status.usedPercent) / 100.0
            : 0

        return VStack(alignment: .leading, spacing: DSSpace.xs) {
            HStack(alignment: .top, spacing: DSSpace.sm) {
                Button {
                    editingBenefit = EditingBenefit(accountID: status.accountID, benefit: b)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: DSSpace.xs) {
                            Text(b.name)
                                .dsFont(.bodyEmphasis)
                                .foregroundStyle(b.isEnabled ? Color.ds.ink : Color.ds.inkTertiary)
                            if b.isSituational {
                                DSTag("Situational")
                            }
                        }
                        Text(b.name == b.merchantLabel ? b.cadence.label : "\(b.cadence.label) · \(b.merchantLabel)")
                            .dsFont(.caption)
                            .foregroundStyle(Color.ds.inkSecondary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                VStack(alignment: .trailing, spacing: 4) {
                    Text(status.remaining.minorUnits > 0
                        ? "\(status.remaining.formatted(fractionDigits: 0)) left"
                        : status.expectedAmount.formatted(fractionDigits: 0))
                        .dsFont(.mono)
                        .foregroundStyle(tone)
                    statusBadge(status)
                }
            }

            if b.isEnabled {
                DSProgressBar(fraction: fraction, tint: tone)
            }

            HStack {
                Text(cycleSubtitle(status))
                    .dsFont(.caption)
                    .foregroundStyle(Color.ds.inkTertiary)
                Spacer()
                if status.state != .paused {
                    if let mark = status.manualMark {
                        Button {
                            Task { await toggleManualMark(status, markRedeemed: false, clearsMark: true) }
                        } label: {
                            Text(mark.isRedeemed ? "Clear mark" : "Restore auto")
                                .dsFont(.caption)
                                .foregroundStyle(Color.ds.accent)
                        }
                        .buttonStyle(.plain)
                    } else {
                        let marksUnused = status.state == .redeemed || (status.benefit.mode == .walletCredit && status.state == .partial)
                        Button {
                            Task { await toggleManualMark(status, markRedeemed: !marksUnused, clearsMark: false) }
                        } label: {
                            Text(marksUnused ? "Mark unused" : "Mark used")
                                .dsFont(.caption)
                                .foregroundStyle(Color.ds.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, DSSpace.sm)
    }

    @ViewBuilder
    private func offersSection(_ summary: CardBenefitsSummary) -> some View {
        VStack(alignment: .leading, spacing: DSSpace.sm) {
            HStack {
                DSSectionHeader("Targeted card offers")
                Spacer()
                if !summary.profiles.isEmpty {
                    Menu("Add offer") {
                        ForEach(summary.profiles) { card in
                            Button(app.account(card.id)?.shortLabel ?? card.accountName) { addingOfferForProfile = card.profile }
                        }
                    }
                        .buttonStyle(.ds(.quiet))
                }
            }
            if summary.offers.isEmpty {
                DSCard {
                    Text("Import offers from your issuer or add one from a card’s menu. Activate offers with the issuer before using them.")
                        .dsFont(.caption)
                        .foregroundStyle(Color.ds.inkSecondary)
                }
            } else {
                DSCard(padding: 0) {
                    LazyVStack(spacing: 0) {
                        ForEach(summary.offers.enumerated(), id: \.element.id) { idx, item in
                            if idx > 0 { DSDivider() }
                            offerRow(item)
                        }
                    }
                    .padding(.horizontal, DSSpace.md)
                }
            }
        }
    }

    private func otherCardsSection(_ summary: CardBenefitsSummary) -> some View {
        DSCard {
            DisclosureGroup("Other linked cards (\(summary.otherCreditCards.count))", isExpanded: $showOtherCards) {
                VStack(alignment: .leading, spacing: DSSpace.sm) {
                    Text("You hid these cards. Their earned offers still appear.")
                        .dsFont(.caption)
                        .foregroundStyle(Color.ds.inkSecondary)
                        .padding(.top, DSSpace.xs)

                    ForEach(Array(summary.otherCreditCards.enumerated()), id: \.element.id) { idx, card in
                        if idx > 0 { DSDivider() }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(card.shortLabel)
                                    .dsFont(.body)
                                    .foregroundStyle(Color.ds.ink)
                                Text(card.institution)
                                    .dsFont(.caption)
                                    .foregroundStyle(Color.ds.inkSecondary)
                            }
                            Spacer()
                            Button("Restore") { Task { await setHidden(false, card: card) } }
                                .buttonStyle(.ds(.quiet))
                        }
                    }
                }
            }
            .tint(Color.ds.inkSecondary)
            .dsFont(.bodyEmphasis)
        }
    }

    private func offerRow(_ item: CardOfferProgress) -> some View {
        let offer = item.offer
        let badgeTint: Color = switch offer.status {
        case .used: Color.ds.inflow
        case .enrolled: (item.daysUntilExpiry ?? 99) <= 3 ? Color.ds.amber : Color.ds.iris
        case .available: Color.ds.inkSecondary
        case .expired: Color.ds.caution
        }
        return HStack(spacing: DSSpace.sm) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: DSSpace.xs) {
                    Text(offer.merchant)
                        .dsFont(.bodyEmphasis)
                        .foregroundStyle(Color.ds.ink)
                    DSTag(offer.status.label, tint: badgeTint)
                }
                Text("\(item.cardName) · \(offer.headline)")
                    .dsFont(.caption)
                    .foregroundStyle(Color.ds.inkSecondary)
                if let days = item.daysUntilExpiry, days >= 0, offer.status != .used {
                    Text(days == 0 ? "Expires today" : "Expires in \(days)d")
                        .dsFont(.caption)
                        .foregroundStyle(days <= 3 ? Color.ds.amber : Color.ds.inkTertiary)
                }
            }
            Spacer()
            if item.earnedCredit.minorUnits > 0 {
                Text("+\(item.earnedCredit.formatted(fractionDigits: 0))")
                    .dsFont(.mono)
                    .foregroundStyle(Color.ds.inflow)
            } else if item.spentTowardOffer.minorUnits > 0 {
                Text("\(item.spentTowardOffer.formatted(fractionDigits: 0)) spent")
                    .dsFont(.mono)
                    .foregroundStyle(Color.ds.inkSecondary)
            }
        }
        .padding(.vertical, DSSpace.sm)
    }

    // MARK: Helpers & Actions

    private func statusTint(_ status: CardBenefitStatus) -> Color {
        switch status.state {
        case .redeemed: Color.ds.inflow
        case .pendingCredit: Color.ds.amber
        case .needsEnrollment: Color.ds.caution
        case .partial: Color.ds.accent
        case .unused: status.daysLeft <= 1 ? Color.ds.caution : (status.daysLeft <= 10 ? Color.ds.amber : Color.ds.inkSecondary)
        case .paused: Color.ds.inkTertiary
        }
    }

    private func statusBadge(_ status: CardBenefitStatus) -> some View {
        let icon: String? = switch status.state {
        case .redeemed: "checkmark"
        case .pendingCredit: "hourglass"
        case .needsEnrollment: "exclamationmark.circle"
        case .partial: "circle.lefthalf.filled"
        case .unused: status.daysLeft <= 10 ? "clock" : nil
        case .paused: "pause"
        }
        return DSTag(status.state.label, systemImage: icon, tint: statusTint(status))
    }

    private func setHidden(_ hidden: Bool, card: Account) async {
        let action = AppAction.saveCardBenefitProfile(SaveCardBenefitProfile(
            accountID: card.id,
            cardName: card.displayName,
            issuer: card.institution.isEmpty ? "Issuer" : card.institution,
            annualFee: .zero,
            applyTemplateDefaults: false,
            isOptedOut: hidden
        ))
        do {
            let result = try await app.api.perform(action)
            await app.didWrite()
            showActionResult(result.message, undo: result.undo)
        } catch {
            toast = DSToastMessage(error.localizedDescription)
        }
    }

    private func cycleSubtitle(_ status: CardBenefitStatus) -> String {
        var parts: [String] = []
        if status.benefit.cadence != .oneTime {
            parts.append("\(status.daysLeft)d left")
        }
        if let expectedUses = status.usesExpected, expectedUses > 1 {
            parts.append("\(status.usesCount)/\(expectedUses) uses")
        }
        if status.postedCredit.minorUnits > 0 {
            parts.append("\(status.postedCredit.formatted(fractionDigits: 0)) posted")
        } else if status.benefit.mode == .walletCredit && status.state == .unused {
            parts.append("in-app credit")
        } else if status.qualifyingSpend.minorUnits > 0 {
            parts.append("\(status.qualifyingSpend.formatted()) spend matched")
        }
        if let synced = status.portalSnapshot {
            parts.append("portal \(synced.syncedAt.ledgerDay)")
        }
        return parts.isEmpty ? status.periodKey : parts.joined(separator: " · ")
    }

    private func toggleManualMark(_ status: CardBenefitStatus, markRedeemed: Bool, clearsMark: Bool = false) async {
        let action = AppAction.markBenefitRedeemed(MarkBenefitRedeemed(
            accountID: status.accountID,
            benefitID: status.benefit.id,
            periodKey: status.periodKey,
            isRedeemed: markRedeemed,
            clearsMark: clearsMark
        ))
        do {
            let result = try await app.api.perform(action)
            await app.didWrite()
            showActionResult(result.message, undo: result.undo)
        } catch {
            toast = DSToastMessage(error.localizedDescription)
        }
    }

    private func showActionResult(_ message: String, undo: AppAction?) {
        if let undo {
            toast = DSToastMessage.undo(message) {
                Task {
                    try? await app.perform(undo)
                }
            }
        } else {
            toast = DSToastMessage(message)
        }
    }

    @discardableResult
    private func load() async -> String? {
        guard let api = app.api as? any CardBenefitsAPI else {
            let message = "Connect to Budget Server 0.7.0 or later for card benefits."
            state = .failed(message)
            return message
        }
        do {
            state = .loaded(try await api.cardBenefitsSummary())
            return nil
        } catch {
            if !Task.isCancelled && state.value == nil {
                state = .failed(error.localizedDescription)
            }
            return error.localizedDescription
        }
    }
}
