import SwiftUI
import KSeFAppSupport
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

/// Opt-in support bundle: generate → review text → share/export (design §29.5).
struct SupportBundleReviewView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var reviewText: String?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Text(
                    "Support bundles include app/OS versions, safe error codes, sync cursor metadata, schema version, and model IDs/hashes. They never include tokens, invoice XML, bank titles, NIP, IBAN, amounts, or prompts."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                Button("Generate reviewable bundle") {
                    generate()
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }

            if let reviewText {
                Section("Review before sharing") {
                    Text(reviewText)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Section {
                    ShareLink(item: reviewText) {
                        Label("Share bundle", systemImage: "square.and.arrow.up")
                    }
                    Button("Copy to clipboard") {
                        copyToClipboard(reviewText)
                    }
                }
            }
        }
        .navigationTitle("Support Bundle")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func generate() {
        errorMessage = nil
        do {
            let input = environment.makeSupportBundleInput()
            let bundle = try SupportBundleBuilder.build(input)
            reviewText = try bundle.reviewText()
        } catch {
            reviewText = nil
            errorMessage = String(localized:
                "Support bundle was blocked because it may contain sensitive information.")
        }
    }

    private func copyToClipboard(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
