import CrocKit
import SwiftUI

/// Power-option form sections, shared by the macOS Settings scene
/// and the iOS settings screen. Empty relay fields mean croc's defaults: with
/// no custom relay, the public relay pool.
struct PowerSettingsSections: View {
    @Environment(AppSettings.self) private var settings

    /// An iOS form shows a field's prompt in place of its label, which left the
    /// three relay rows unnamed. macOS draws the label itself.
    @ViewBuilder private func labeled(
        _ title: LocalizedStringKey, @ViewBuilder field: () -> some View
    ) -> some View {
        #if os(iOS)
        LabeledContent(title) { field().multilineTextAlignment(.trailing) }
        #else
        field()
        #endif
    }

    var body: some View {
        @Bindable var settings = settings

        Section {
            labeled("Address") {
                TextField(
                    "Address", text: $settings.relayAddress,
                    prompt: Text("Public relay pool")
                )
                .urlEntry()
            }
            labeled("IPv6 Address") {
                TextField(
                    "IPv6 Address", text: $settings.relayAddress6,
                    prompt: Text("Public relay pool")
                )
                .urlEntry()
            }
            labeled("Password") {
                SecureField(
                    "Password", text: $settings.relayPassword,
                    prompt: Text("Default")
                )
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
            }
            if settings.unsavedSecrets.contains(.relayPassword) {
                StatusBanner(
                    kind: .error, title: AppSettings.secretNotSavedTitle,
                    detail: AppSettings.secretNotSavedDetail)
            }
            if settings.relayAddress != RelayDefaults.crocAppAddress {
                Button("Use CrocApp's Relay") { settings.useCrocAppRelay() }
            }
            if settings.hasCustomRelay {
                Button("Use Public Relay Pool") { settings.usePublicRelayPool() }
            }
        } header: {
            Text("Relay")
        } footer: {
            Text(
                "The other device needs the same relay, set in CrocApp or with `--relay \(RelayDefaults.crocAppAddress)` in croc. [How the relay is used](https://crocapp.dev/privacy/#relay)"
            )
            .foregroundStyle(.secondary)
        }

        Section {
            TextField(
                "Link Server", text: $settings.storedServer,
                prompt: Text(AppSettings.defaultStoredServer)
            )
            .urlEntry()
            .accessibilityHint(AppSettings.storedServerError(settings.storedServer) ?? "")
            if let error = AppSettings.storedServerError(settings.storedServer) {
                StatusBanner(kind: .error, title: error)
            }
            if settings.storedServer != AppSettings.defaultStoredServer {
                Button {
                    settings.storedServer = AppSettings.defaultStoredServer
                } label: {
                    Text("Reset to \(AppSettings.defaultStoredServer)")
                }
            }
        } header: {
            Text("Send as link")
        } footer: {
            Text(
                "Send as Link uploads files, encrypted on your device, to this server. It cannot read them, because the key is in the link."
            )
            .foregroundStyle(.secondary)
        }

        Section {
            Toggle("Local Network Only", isOn: $settings.onlyLocal)
                .disabled(settings.disableLocal)
            Toggle("Disable Compression", isOn: $settings.noCompress)
            Toggle("Zip Folders Before Sending", isOn: $settings.zipFolder)
        } header: {
            Text("Transfer")
        } footer: {
            Text(
                settings.disableLocal
                    ? "Turn off Skip Local Network in Advanced to use Local Network Only."
                    : "Local-only transfers never touch a relay on the internet."
            )
            .foregroundStyle(.secondary)
        }

        Section {
            TextField("Patterns, one per line", text: $settings.excludePatterns, axis: .vertical)
                .lineLimit(3...6)
                .autocorrectionDisabled()
                #if os(iOS)
            .textInputAutocapitalization(.never)
                #endif
            Toggle("Respect .gitignore", isOn: $settings.useGitIgnore)
        } header: {
            Text("Exclude from sends")
        }

        Section {
            Toggle("Confirm on Both Sides", isOn: $settings.bothSidesConfirm)
            Toggle("Compare Verification Words", isOn: $settings.compareVerificationWords)
            Toggle("Auto-Accept Transfers", isOn: $settings.autoAccept)
            if settings.autoAccept {
                Picker("When a File Already Exists", selection: $settings.whenFileExists) {
                    Text("Keep Both").tag(FilePolicy.keepBoth)
                    Text("Replace").tag(FilePolicy.replace)
                }
            }
        } header: {
            Text("Confirmation")
        } footer: {
            // A Section footer is not a StatusBanner surface, so a status
            // color here would tint body text.
            VStack(alignment: .leading, spacing: 8) {
                Text(
                    "Both devices show two words before anything moves, and you compare them with the other person. Send as Link does not use them."
                )
                if settings.autoAccept {
                    Text(
                        "Files from anyone who has your code are saved without a preview, unless Confirm on Both Sides is on. Replace overwrites existing files, and unsafe file names still cancel the transfer."
                    )
                } else {
                    Text(
                        "Auto-Accept Transfers saves files without a preview, so leave it off unless you fully trust the sender."
                    )
                }
            }
            .foregroundStyle(.secondary)
        }
    }
}
