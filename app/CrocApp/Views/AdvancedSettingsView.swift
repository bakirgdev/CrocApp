import CrocKit
import SwiftUI

/// Settings > Advanced: croc's network and performance options.
/// The defaults are croc's own and right for most people. Every control shows
/// its default, says which side it affects and whether the other device has to
/// match, and checks its value inline by asking the engine
/// (`AdvancedSettingsValidation.swift`). A page pushed from the iOS settings
/// screen, a tab in the macOS Settings window.
struct AdvancedSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var confirmReset = false

    var body: some View {
        @Bindable var settings = settings

        Form {
            Section {
                AdvancedRow(
                    footnote: "Wins over the HTTP proxy. Your local network skips it.",
                    error: AppSettings.socks5ProxyError(settings.socks5Proxy),
                    notSaved: settings.unsavedSecrets.contains(.socks5Proxy)
                ) {
                    LabeledField("SOCKS5 Proxy") {
                        TextField(
                            "SOCKS5 Proxy", text: $settings.socks5Proxy,
                            prompt: Text("None, or host:port")
                        )
                        .urlEntry()
                    }
                }
                AdvancedRow(
                    footnote: "Used unless a SOCKS5 proxy is set. Your local network skips it.",
                    error: AppSettings.httpProxyError(settings.httpProxy),
                    notSaved: settings.unsavedSecrets.contains(.httpProxy)
                ) {
                    LabeledField("HTTP Proxy") {
                        TextField(
                            "HTTP Proxy", text: $settings.httpProxy,
                            prompt: Text("None, or host:port")
                        )
                        .urlEntry()
                    }
                }
                AdvancedRow(
                    footnote: "Receiving only: connects straight to the sender, skipping relays.",
                    error: AppSettings.senderIPError(settings.peerIP)
                ) {
                    LabeledField("Sender IP") {
                        TextField(
                            "Sender IP", text: $settings.peerIP,
                            prompt: Text("Find the sender automatically")
                        )
                        .addressEntry()
                    }
                }
            } header: {
                Text("Network")
            } footer: {
                Text(
                    "Proxies also carry Send as Link. Their addresses, with any password in them, are saved in the Keychain."
                )
                .foregroundStyle(.secondary)
            }

            Section("Connection") {
                AdvancedRow(
                    footnote: settings.onlyLocal
                        ? "Turn off Local Network Only in Settings to use this."
                        : "Sends and receives through a relay instead of finding the other device on your network."
                ) {
                    Toggle("Skip Local Network", isOn: $settings.disableLocal)
                        .disabled(settings.onlyLocal)
                }
            }

            Section("Code") {
                AdvancedRow(
                    footnote:
                        "Generated codes become three groups of eight letters, harder to read aloud and harder to guess. Sending only."
                ) {
                    Toggle("Letter Codes", isOn: $settings.letterCodes)
                }
            }

            Section("Performance") {
                AdvancedRow(
                    footnote: "The most this device sends per second, such as 500k, 2m or 1g.",
                    error: AppSettings.throttleError(settings.throttleUpload)
                ) {
                    LabeledField("Send Speed Limit") {
                        TextField(
                            "Send Speed Limit", text: $settings.throttleUpload,
                            prompt: Text("No limit")
                        )
                        .addressEntry()
                    }
                }
            }

            Section {
                Button {
                    confirmReset = true
                } label: {
                    Text("Reset to Defaults")
                }
                .disabled(settings.advancedIsDefault)
            } footer: {
                Text("Back to croc's defaults. Also removes the saved proxies.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Advanced")
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .confirmationDialog(
            "Reset all Advanced settings?", isPresented: $confirmReset, titleVisibility: .visible
        ) {
            Button("Reset to Defaults", role: .destructive) { settings.resetAdvancedToDefaults() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This also removes the saved proxies.")
        }
    }
}

/// One setting: the control, its inline error (words and an icon, never colour
/// alone), then a footnote on which side it affects.
private struct AdvancedRow<Content: View>: View {
    let footnote: LocalizedStringKey
    var error: String?
    /// The value's Keychain write failed (`AppSettings.unsavedSecrets`).
    var notSaved = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading) {
            content
                .accessibilityHint(error.map { Text(verbatim: $0) } ?? Text(footnote))
            if let error {
                StatusBanner(kind: .error, title: error)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if notSaved {
                StatusBanner(
                    kind: .error, title: AppSettings.secretNotSavedTitle,
                    detail: AppSettings.secretNotSavedDetail
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(footnote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}

/// A visible label above a text field, stacked so it reads the same at every
/// Dynamic Type size and on both platforms. The field keeps its own title as
/// its accessibility label.
private struct LabeledField<Field: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var field: Field

    init(_ title: LocalizedStringKey, @ViewBuilder field: () -> Field) {
        self.title = title
        self.field = field()
    }

    var body: some View {
        VStack(alignment: .leading) {
            Text(title).accessibilityHidden(true)
            field
                .labelsHidden()
                // `labelsHidden` left the field with no accessibility label: only its prompt showed in the hierarchy.
                .accessibilityLabel(title)
                .autocorrectionDisabled()
                .frame(
                    maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }
}

extension View {
    /// A host or URL field: no autocapitalization or autocorrection, and the
    /// URL keyboard. Shared with the relay and link server fields.
    func urlEntry() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }

    fileprivate func addressEntry() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).keyboardType(.numbersAndPunctuation)
        #else
        self
        #endif
    }
}

#Preview {
    NavigationStack { AdvancedSettingsView() }
        .environment(
            AppSettings(storage: MemorySettingsStorage(), secrets: MemorySecretStore()))
}
