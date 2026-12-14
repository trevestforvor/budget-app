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
    @State private var incompleteCredits = false
    @State private var message: String?

    private var issuer: CardIssuerPortal? {
        #if DEBUG && targetEnvironment(simulator)
        if PortalDemo.isEnabled { return PortalDemo.issuer }
        #endif
        return CardIssuerPortal.find(account.institution)
    }
    private var sameBank: [Account] {
        cards.filter { CardIssuerPortal.sameIssuer($0.institution, account.institution) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: DSSpace.sm) {
                if let issuer, !usePaste {
                    PortalBrowser(issuer: issuer, account: account, message: $message, onPaste: {
                        usePaste = true
                        message = nil
                    }, onReview: present)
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
                if let message, issuer == nil || usePaste {
                    Text(message)
                        .dsFont(.callout)
                        .foregroundStyle(Color.ds.ink)
                        .padding(.horizontal, DSSpace.md)
                }
                if issuer != nil && usePaste {
                    Button("Open issuer website") {
                        usePaste = false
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
                PortalReviewSheet(draft: draft, accounts: sameBank, profiles: profiles,
                                  incompleteCredits: incompleteCredits) { report in
                    pastedText = ""
                    message = report.summary
                    onSynced(report)
                }
            }
        }
    }

    private func readPaste() {
        let blocks = pastedText.split(separator: /\r?\n[ \t]*\r?\n/).map(String.init)
        do {
            present(try PortalReader.read(blocks: blocks, accountID: account.id,
                                          issuer: account.institution, now: AppClock.now))
        } catch {
            message = error.localizedDescription
        }
    }

    private func present(_ payload: PortalSyncPayload, incompleteCredits: Bool = false) {
        message = nil
        var draft = payload
        if let mask = draft.detectedCardMask {
            let matching = sameBank.filter { CardIssuerPortal.matches(mask: $0.mask, detected: mask) }
            guard matching.count == 1, let matched = matching.first else {
                message = "The last digits don’t identify a single linked card here. Check your accounts or paste the details for the selected card."
                return
            }
            draft.accountID = matched.id
            draft.issuer = matched.institution
        }
        self.incompleteCredits = incompleteCredits
        review = draft
    }
}
