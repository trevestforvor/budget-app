import BudgetKit
import DesignSystem
import SwiftUI

struct PortalReviewSheet: View {
    private struct Meter: Identifiable {
        var id: String { item.portalKey }
        let item: PortalSyncedBenefit
        let existing: CardBenefit?
        var cadence: BenefitCadence?
        var include = true
    }

    private struct Offer: Identifiable {
        var id: String { item.externalID }
        let item: PortalSyncedOffer
        var include = true
    }

    let draft: PortalSyncPayload
    let accounts: [Account]
    let profiles: [CardBenefitProfile]
    let incompleteCredits: Bool
    let onSaved: (PortalSyncReport) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var accountID: String
    @State private var meters: [Meter]
    @State private var offers: [Offer]
    @State private var saving = false
    @State private var error: String?

    init(draft: PortalSyncPayload, accounts: [Account], profiles: [CardBenefitProfile],
         incompleteCredits: Bool, onSaved: @escaping (PortalSyncReport) -> Void) {
        self.draft = draft
        self.accounts = accounts
        self.profiles = profiles
        self.incompleteCredits = incompleteCredits
        self.onSaved = onSaved
        _accountID = State(initialValue: draft.accountID)
        _meters = State(initialValue: Self.meters(for: draft.accountID, draft: draft, profiles: profiles))
        _offers = State(initialValue: draft.offers.map { Offer(item: $0) })
    }

    private static func meters(for id: String, draft: PortalSyncPayload, profiles: [CardBenefitProfile]) -> [Meter] {
        let existing = profiles.first { $0.accountID == id }?.benefits ?? []
        return draft.benefits.map { item in
            let match = existing.first { item.matches($0) }
            let cadence = match?.cadence ?? item.periodLabel.flatMap(BenefitCadence.init(rawValue:))
            return Meter(item: item, existing: match, cadence: cadence)
        }
    }

    private var count: Int { meters.count(where: \.include) + offers.count(where: \.include) }
    private var needsSchedule: Bool { meters.contains { $0.include && $0.cadence == nil } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if draft.detectedCardMask == nil && accounts.count > 1 {
                        Picker("Save to", selection: $accountID) {
                            ForEach(accounts) { account in
                                Text(account.shortLabel).tag(account.id)
                            }
                        }
                        .onChange(of: accountID) { _, id in
                            meters = Self.meters(for: id, draft: draft, profiles: profiles)
                        }
                    } else {
                        Text(accounts.first(where: { $0.id == accountID })?.shortLabel ?? "Check the selected card")
                            .dsFont(.bodyEmphasis)
                    }
                    if let name = draft.detectedCardName { LabeledContent("Issuer shows", value: name) }
                } header: {
                    Text("Confirm card")
                } footer: {
                    Text("Only the selected details go to your Budget server. Saving doesn’t activate offers or enroll you in perks.")
                }

                if incompleteCredits {
                    Label("Some Amex credits were skipped because the remaining amount for this period was unclear. You can add them manually.", systemImage: "info.circle")
                        .dsFont(.callout)
                }

                if !meters.isEmpty {
                    Section("Benefits") {
                        ForEach($meters) { $meter in
                            VStack(alignment: .leading, spacing: DSSpace.xs) {
                                Toggle(isOn: $meter.include) {
                                    Text(meter.existing?.name ?? meter.item.name)
                                    Text("\((meter.item.limit - meter.item.used).formatted()) left · \(meter.item.used.formatted()) of \(meter.item.limit.formatted()) used")
                                }
                                if let enrolled = meter.item.enrolled {
                                    Text(enrolled ? "Enrolled" : "Enrollment required").dsFont(.caption)
                                }
                                if meter.include {
                                    if let existing = meter.existing {
                                        LabeledContent("Current schedule", value: existing.cadence.label)
                                    } else {
                                        Picker("Resets", selection: $meter.cadence) {
                                            Text("Choose schedule").tag(nil as BenefitCadence?)
                                            ForEach(BenefitCadence.allCases, id: \.self) { cadence in
                                                Text(cadence.label).tag(Optional(cadence))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                if !offers.isEmpty {
                    Section("Offers") {
                        ForEach($offers) { $offer in
                            Toggle(isOn: $offer.include) {
                                Text(offer.item.merchant)
                                Text(offer.item.headline)
                                Text(offer.item.enrolled ? "Added to card" : "Available")
                                if let expiry = offer.item.expiresOn {
                                    Text("Expires \(expiry.formatted(date: .abbreviated, time: .omitted))")
                                }
                            }
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(Color.ds.caution) }
                if needsSchedule { Text("Choose a reset schedule for each new benefit.") }
            }
            .tint(Color.ds.accent)
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .navigationTitle("Review import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save \(count)") { Task { await save() } }
                        .accessibilityIdentifier("saveBenefitImport")
                        .disabled(count == 0 || saving || needsSchedule)
                }
            }
        }
    }

    private func save() async {
        guard let api = app.api as? any CardBenefitsAPI,
              let account = accounts.first(where: { $0.id == accountID }) else {
            error = "Refresh Card benefits to check this account."
            return
        }
        saving = true
        defer { saving = false }
        var payload = draft
        payload.accountID = account.id
        payload.issuer = account.institution
        payload.benefits = meters.filter(\.include).map { meter in
            var item = meter.item
            item.periodLabel = meter.cadence?.rawValue
            return item
        }
        payload.offers = offers.filter(\.include).map(\.item)
        do {
            let report = try await api.applyPortalSync(payload)
            await app.didWrite()
            onSaved(report)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
