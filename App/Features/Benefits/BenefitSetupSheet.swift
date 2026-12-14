import BudgetKit
import DesignSystem
import SwiftUI

/// Template choices come from the connected ledger, including reusable custom configurations.
struct BenefitProfileSetupSheet: View {
    let account: Account
    let existing: CardBenefitProfile?
    let templates: [CardProductTemplate]
    let suggestedFee: Money?
    let onSaved: (String, AppAction?) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTemplateID: String
    @State private var cardName: String
    @State private var issuer: String
    @State private var annualFeeText: String
    @State private var hasAnniversary: Bool
    @State private var anniversaryMonth: Int
    @State private var anniversaryDay: Int
    @State private var applyTemplateDefaults: Bool
    @State private var saving = false
    @State private var errorMessage: String?

    init(account: Account, existing: CardBenefitProfile?, templates: [CardProductTemplate], suggestedFee: Money?,
         suggestedTemplateID: String?,
         onSaved: @escaping (String, AppAction?) -> Void) {
        self.account = account
        self.existing = existing
        self.templates = templates
        self.suggestedFee = suggestedFee
        self.onSaved = onSaved

        let initialTemplateID = existing?.templateID ?? suggestedTemplateID ?? "custom"
        let template = templates.first { $0.id == initialTemplateID }
        _selectedTemplateID = State(initialValue: initialTemplateID)
        _cardName = State(initialValue: existing?.cardName ?? template?.cardName ?? account.displayName)
        _issuer = State(initialValue: existing?.issuer ?? template?.issuer ?? account.institution)
        let fee = existing?.annualFee ?? suggestedFee ?? template?.annualFee ?? .zero
        _annualFeeText = State(initialValue: String(describing: fee.decimal))
        _hasAnniversary = State(initialValue: existing?.anniversaryMonth != nil)
        _anniversaryMonth = State(initialValue: existing?.anniversaryMonth ?? 1)
        _anniversaryDay = State(initialValue: existing?.anniversaryDay ?? 1)
        _applyTemplateDefaults = State(initialValue: existing == nil)
    }

    private var previewBenefits: [CardBenefit] {
        if applyTemplateDefaults, let selected = templates.first(where: { $0.id == selectedTemplateID }) {
            return selected.defaultBenefits
        }
        return existing?.benefits ?? []
    }

    var body: some View {
        NavigationStack {
            Form {
                if existing == nil || existing?.benefits.isEmpty == true {
                    Section("Start with") {
                        Picker("Card template", selection: $selectedTemplateID) {
                            ForEach(templates) { t in
                                Text(t.id.hasPrefix("copy:") ? "Copy \(t.cardName)" : t.cardName).tag(t.id)
                            }
                            Text("Custom card").tag("custom")
                        }
                        .onChange(of: selectedTemplateID) { _, id in
                            if let t = templates.first(where: { $0.id == id }) {
                                cardName = t.cardName
                                issuer = t.issuer
                                annualFeeText = String(describing: (suggestedFee ?? t.annualFee).decimal)
                                applyTemplateDefaults = true
                            } else {
                                cardName = account.displayName
                                issuer = account.institution
                                annualFeeText = String(describing: (suggestedFee ?? .zero).decimal)
                                applyTemplateDefaults = false
                            }
                        }
                    }
                }

                Section {
                    LabeledContent("Card name") {
                        TextField("Card name", text: $cardName)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Issuer") {
                        TextField("Issuer", text: $issuer)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Annual fee ($)") {
                        TextField("0", text: $annualFeeText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("Card details")
                } footer: {
                    Text("Check the annual fee and any suggested perks against your current card terms. Enrollment is tracked separately for each card.")
                }

                Section {
                    Toggle("Track cardmember anniversary", isOn: $hasAnniversary)
                    if hasAnniversary {
                        Picker("Month", selection: $anniversaryMonth) {
                            ForEach(1...12, id: \.self) { m in
                                Text(Calendar.current.monthSymbols[m - 1]).tag(m)
                            }
                        }
                        Stepper("Day \(anniversaryDay)", value: $anniversaryDay, in: 1...31)
                    }
                } header: {
                    Text("Anniversary reset")
                } footer: {
                    Text("For perks that reset on your card anniversary, enter the opening date or use the date of a posted annual fee.")
                }

                if !previewBenefits.isEmpty {
                    Section("Included perks (\(previewBenefits.count))") {
                        ForEach(previewBenefits) { perk in
                            HStack {
                                Text(perk.name)
                                    .dsFont(.body)
                                    .foregroundStyle(Color.ds.ink)
                                Spacer()
                                Text("\(perk.periodAmount.formatted(fractionDigits: 0)) / \(perk.cadence.shortLabel)")
                                    .dsFont(.mono)
                                    .foregroundStyle(Color.ds.inkSecondary)
                            }
                        }
                    }
                }

                if existing?.benefits.isEmpty == false && selectedTemplateID != "custom" {
                    Section {
                        Toggle("Reset perks to template defaults", isOn: $applyTemplateDefaults)
                    } footer: {
                        Text("Replaces custom edits on this card with the built-in template perk list.")
                    }
                }

                if existing != nil {
                    Section {
                        Button("Hide from Card Benefits", role: .destructive) {
                            Task { await optOut() }
                        }
                    } footer: {
                        Text("Moves this card into Other linked cards. Earned card offers on it still track automatically.")
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Color.ds.caution)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreenBackground()
            .navigationTitle(existing == nil ? "Customize card" : "Card settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(saving)
                }
            }
        }
    }

    private func optOut() async {
        saving = true
        defer { saving = false }
        let action = AppAction.saveCardBenefitProfile(SaveCardBenefitProfile(
            accountID: account.id,
            cardName: cardName,
            issuer: issuer,
            annualFee: existing?.annualFee ?? .zero,
            applyTemplateDefaults: false,
            isOptedOut: true
        ))
        do {
            let result = try await app.api.perform(action)
            await app.didWrite()
            onSaved(result.message, result.undo)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() async {
        guard let dec = Decimal(string: annualFeeText.trimmingCharacters(in: .whitespacesAndNewlines)), dec >= 0 else {
            errorMessage = "Enter a valid non-negative annual fee."
            return
        }
        saving = true
        defer { saving = false }
        let action = AppAction.saveCardBenefitProfile(SaveCardBenefitProfile(
            accountID: account.id,
            templateID: selectedTemplateID == "custom" ? nil : selectedTemplateID,
            cardName: cardName,
            issuer: issuer,
            annualFee: Money(dec),
            anniversaryMonth: hasAnniversary ? anniversaryMonth : nil,
            anniversaryDay: hasAnniversary ? anniversaryDay : nil,
            applyTemplateDefaults: applyTemplateDefaults
        ))
        do {
            let result = try await app.api.perform(action)
            await app.didWrite()
            onSaved(result.message, result.undo)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Adds, edits, toggles, or deletes an individual `CardBenefit` on a card profile.
struct BenefitItemEditorSheet: View {
    let accountID: String
    let benefit: CardBenefit?
    let onSaved: (String, AppAction?) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var merchantLabel: String
    @State private var cadence: BenefitCadence
    @State private var mode: RedemptionMode
    @State private var amountText: String
    @State private var requiresEnrollment: Bool
    @State private var isEnrolled: Bool
    @State private var isEnabled: Bool
    @State private var isSituational: Bool
    @State private var keywordText: String
    @State private var notes: String
    @State private var saving = false
    @State private var errorMessage: String?

    init(accountID: String, benefit: CardBenefit?, onSaved: @escaping (String, AppAction?) -> Void) {
        self.accountID = accountID
        self.benefit = benefit
        self.onSaved = onSaved

        _name = State(initialValue: benefit?.name ?? "")
        _merchantLabel = State(initialValue: benefit?.merchantLabel ?? "")
        _cadence = State(initialValue: benefit?.cadence ?? .monthly)
        _mode = State(initialValue: benefit?.mode ?? .statementCredit)
        _amountText = State(initialValue: benefit.map { String(describing: $0.periodAmount.decimal) } ?? "10")
        _requiresEnrollment = State(initialValue: benefit?.requiresEnrollment ?? false)
        _isEnrolled = State(initialValue: benefit?.enrollmentState == .enrolled)
        _isEnabled = State(initialValue: benefit?.isEnabled ?? true)
        _isSituational = State(initialValue: benefit?.isSituational ?? false)
        let firstKw = benefit?.spendMatches.first?.merchantContains ?? benefit?.creditMatches.first?.descriptorContains ?? ""
        _keywordText = State(initialValue: firstKw)
        _notes = State(initialValue: benefit?.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Perk details") {
                    TextField("Benefit name (e.g. Dining Credit)", text: $name)
                    TextField("Where to use it (e.g. Grubhub, Resy)", text: $merchantLabel)
                    Picker("Reset schedule", selection: $cadence) {
                        ForEach(BenefitCadence.allCases, id: \.self) { c in
                            Text(c.label).tag(c)
                        }
                    }
                    Picker("Delivery", selection: $mode) {
                        ForEach(RedemptionMode.allCases, id: \.self) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    HStack {
                        Text("Amount per period ($)")
                        Spacer()
                        TextField("10", text: $amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                }

                Section("Matching & state") {
                    TextField("Merchant or statement keyword", text: $keywordText)
                    Toggle("Requires enrollment", isOn: $requiresEnrollment)
                    if requiresEnrollment {
                        Toggle("Enrolled", isOn: $isEnrolled)
                    }
                    Toggle("Track in ROI & alerts", isOn: $isEnabled)
                    Toggle("Situational perk", isOn: $isSituational)
                }

                Section("Notes") {
                    TextField("Optional reminder", text: $notes, axis: .vertical)
                }

                if benefit != nil {
                    Section {
                        Button("Remove benefit", role: .destructive) { Task { await remove() } }
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Color.ds.caution)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreenBackground()
            .navigationTitle(benefit == nil ? "Add benefit" : "Edit benefit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(saving)
                }
            }
        }
    }

    private func save() async {
        guard let dec = Decimal(string: amountText.trimmingCharacters(in: .whitespacesAndNewlines)), dec >= 0 else {
            errorMessage = "Enter a valid amount."
            return
        }
        saving = true
        defer { saving = false }

        let kw = keywordText.trimmingCharacters(in: .whitespacesAndNewlines)
        let creditMatches: [RuleMatch]
        let spendMatches: [RuleMatch]
        if kw.isEmpty {
            creditMatches = benefit?.creditMatches ?? []
            spendMatches = benefit?.spendMatches ?? []
        } else if let existing = benefit,
                  existing.spendMatches.first?.merchantContains?.caseInsensitiveCompare(kw) == .orderedSame {
            creditMatches = existing.creditMatches
            spendMatches = existing.spendMatches
        } else {
            creditMatches = [RuleMatch(merchantContains: kw), RuleMatch(descriptorContains: kw)]
            spendMatches = [RuleMatch(merchantContains: kw, direction: .moneyOut), RuleMatch(descriptorContains: kw, direction: .moneyOut)]
        }

        let item = CardBenefit(
            id: benefit?.id ?? "custom-\(UUID().uuidString.prefix(8).lowercased())",
            name: name,
            merchantLabel: merchantLabel.isEmpty ? name : merchantLabel,
            notes: notes.isEmpty ? nil : notes,
            cadence: cadence,
            periodAmount: Money(dec),
            decemberBonus: benefit?.decemberBonus,
            usesPerPeriod: benefit?.usesPerPeriod,
            perUseCap: benefit?.perUseCap,
            periodYears: benefit?.periodYears,
            mode: mode,
            requiresEnrollment: requiresEnrollment,
            enrollmentState: requiresEnrollment ? (isEnrolled ? .enrolled : .requiredUnenrolled) : .notRequired,
            selectedChoice: benefit?.selectedChoice,
            creditMatches: creditMatches,
            spendMatches: spendMatches,
            isEnabled: isEnabled,
            isSituational: isSituational,
            portalKey: benefit?.portalKey,
            portalSnapshot: benefit?.portalSnapshot
        )
        do {
            let result = try await app.api.perform(.saveCardBenefit(SaveCardBenefit(accountID: accountID, benefit: item)))
            await app.didWrite()
            onSaved(result.message, result.undo)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remove() async {
        guard let benefit else { return }
        saving = true
        defer { saving = false }
        do {
            let result = try await app.api.perform(.removeCardBenefit(RemoveCardBenefit(accountID: accountID, benefitID: benefit.id)))
            await app.didWrite()
            onSaved(result.message, result.undo)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Adds a targeted merchant offer manually to a credit card.
struct CardOfferEditorSheet: View {
    let accountID: String
    let issuer: String
    let onSaved: (String, AppAction?) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var merchant = ""
    @State private var headline = ""
    @State private var rewardText = "15"
    @State private var hasExpiry = true
    @State private var expiresOn = Calendar.current.date(byAdding: .day, value: 30, to: AppClock.now) ?? AppClock.now
    @State private var saving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Offer details") {
                    TextField("Merchant (e.g. Whole Foods Market)", text: $merchant)
                    TextField("Headline (e.g. Spend $75, get $15)", text: $headline)
                    HStack {
                        Text("Max reward ($)")
                        Spacer()
                        TextField("15", text: $rewardText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    Toggle("Track expiration date", isOn: $hasExpiry)
                    if hasExpiry {
                        DatePicker("Expires on", selection: $expiresOn, displayedComponents: .date)
                    }
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Color.ds.caution) }
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreenBackground()
            .navigationTitle("Add card offer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(saving)
                }
            }
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let reward = Decimal(string: rewardText.trimmingCharacters(in: .whitespacesAndNewlines)).map { Money($0) }
        let offer = CardOffer(
            id: "offer-\(UUID().uuidString.prefix(8).lowercased())",
            accountID: accountID,
            issuer: issuer,
            merchant: merchant,
            title: merchant,
            headline: headline,
            rewardAmount: reward,
            maxReward: reward,
            expiresOn: hasExpiry ? expiresOn : nil,
            source: .manual,
            status: .enrolled,
            enrolledAt: AppClock.now,
            addedAt: AppClock.now
        )
        do {
            let result = try await app.api.perform(.saveCardOffer(SaveCardOffer(offer: offer)))
            await app.didWrite()
            onSaved(result.message, result.undo)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
