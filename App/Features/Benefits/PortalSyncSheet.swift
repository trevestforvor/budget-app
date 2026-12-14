import BudgetKit
import DesignSystem
import SwiftUI

/// One short-lived session per issuer. A scan only opens a local review, never a write.
struct PortalSyncSheet: View {
    let account: Account
    let cards: [Account]
    let profiles: [CardBenefitProfile]
    let onSynced: (PortalSyncReport) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pastedText = ""
    @State private var usePaste = false
    @State private var review: PortalSyncPayload?
    @State private var message: String?

    private var issuer: CardIssuerPortal? { CardIssuerPortal.find(account.institution) }
    private var sameBank: [Account] {
        cards.filter { CardIssuerPortal.sameIssuer($0.institution, account.institution) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: DSSpace.sm) {
                if let issuer, !usePaste {
                    PortalBrowser(issuer: issuer, onRead: read, onFailure: { message = $0 })
                } else {
                    Form {
                        Section {
                            TextField("Bike credit\n$5 of $20 used this month", text: $pastedText, axis: .vertical)
                                .lineLimit(5...12)
                                .autocorrectionDisabled()
                                .accessibilityLabel("Benefit or offer text")
                                .accessibilityIdentifier("benefitImportText")
                        } header: {
                            Text(account.shortLabel)
                        } footer: {
                            Text("Paste the name on its own line, then the credit meter or offer terms. Leave a blank line between items. Leave out account numbers and sign-in details.")
                        }
                        Button("Review items", action: readPaste)
                            .disabled(pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .scrollContentBackground(.hidden)
                }
                if let message {
                    Text(message)
                        .dsFont(.callout)
                        .foregroundStyle(Color.ds.ink)
                        .padding(.horizontal, DSSpace.md)
                }
                if issuer != nil {
                    Button(usePaste ? "Open issuer website" : "Paste details instead") {
                        usePaste.toggle()
                        message = nil
                    }
                    .buttonStyle(.ds(.quiet))
                }
            }
            .dsScreenBackground()
            .navigationTitle(account.shortLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $review) { draft in
                PortalReviewSheet(draft: draft, accounts: sameBank, profiles: profiles) { report in
                    pastedText = ""
                    message = report.summary
                    onSynced(report)
                }
            }
        }
    }

    private func readPaste() {
        let blocks = pastedText.split(separator: /\r?\n[ \t]*\r?\n/).map(String.init)
        read([], blocks)
    }

    private func read(_ headers: [String], _ blocks: [String]) {
        message = nil
        do {
            var draft = try PortalReader.read(headers: headers, blocks: blocks, accountID: account.id,
                                              issuer: account.institution, now: AppClock.now)
            if let mask = draft.detectedCardMask {
                let matching = sameBank.filter { CardIssuerPortal.matches(mask: $0.mask, detected: mask) }
                guard matching.count == 1, let matched = matching.first else {
                    message = "The last digits don’t identify a single linked card here. Check your accounts or paste the details for the selected card."
                    return
                }
                draft.accountID = matched.id
                draft.issuer = matched.institution
            }
            review = draft
        } catch {
            message = error.localizedDescription
        }
    }
}
