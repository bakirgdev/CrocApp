import SwiftUI

/// Monospaced entry for the `word-word-word` code phrase, with the system
/// `PasteButton` trailing. The paste affordance lives here rather than beside
/// the field at call sites.
struct CodeField: View {
    let placeholder: LocalizedStringKey
    @Binding var text: String
    /// Receives the pasted string on the main actor; the call site decides
    /// what counts as a valid paste (e.g. ReceiveView's deeplink parsing).
    var onPaste: (String) -> Void
    /// Return was pressed. The field has already marked a wrong value as wrong.
    var onSubmit: (() -> Void)?
    var submitLabel: SubmitLabel = .done
    /// Puts the caret here when the field appears (`HardwareKeyboard.isExpected`).
    var focusesOnAppear = false
    /// False where the caller says what is wrong itself: the menu bar window
    /// shows its own notice, and two messages for one mistake is one too many.
    var explainsShortCode = true

    @FocusState private var isFocused: Bool
    /// The user has said they are done with a value that is wrong: Return, or
    /// leaving the field. Until then a short code is just unfinished, so the
    /// field stays calm while it is typed.
    @State private var hasSettled = false

    /// What the field says for a code shorter than the engine accepts.
    static var tooShortMessage: String {
        inflected(
            AttributedString(
                localized:
                    "A code phrase needs at least ^[\(EngineConstraints.minCodeLength) character](inflect: true).",
                comment: "The placeholder is the minimum number of characters a code needs."))
    }

    // Callers trim before they use the code, so the rule judges the same value.
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isInvalid: Bool { !trimmed.isEmpty && !EngineConstraints.isValidCode(trimmed) }
    private var showsInvalid: Bool { explainsShortCode && isInvalid && hasSettled }

    var body: some View {
        VStack(alignment: .leading) {
            field
            if showsInvalid {
                Label {
                    Text(Self.tooShortMessage).foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
                }
                .font(.footnote)
            }
        }
        // A fixed value is right again at once, so the next mistake starts calm.
        .onChange(of: isInvalid) { _, invalid in
            if !invalid { hasSettled = false }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused, isInvalid { hasSettled = true }
        }
        .task {
            guard focusesOnAppear else { return }
            isFocused = true
        }
    }

    private var field: some View {
        HStack {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                // The system's secondary color adapts to Increase Contrast.
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(isFocused ? Color.accentColor : Color.secondary)
                }
                .contentShape(.rect)
                .onTapGesture { isFocused = true }
                // A 26-character generated code fits an iPhone-width field.
                .font(.body.monospaced())
                .tracking(0.5)
                .focused($isFocused)
                .submitLabel(submitLabel)
                .onSubmit {
                    if isInvalid { hasSettled = true }
                    onSubmit?()
                }
                // A plain-style field's only text is its prompt, which goes once the field is filled.
                .accessibilityLabel(placeholder)
                .accessibilityHint(showsInvalid ? Self.tooShortMessage : "")
                .autocorrectionDisabled()
                #if os(iOS)
            .textInputAutocapitalization(.never)
                #endif

            PasteButton(payloadType: String.self) { strings in
                guard let pasted = strings.first else { return }
                Task { @MainActor in onPaste(pasted) }
            }
            .labelStyle(.iconOnly)
            // Send has a second PasteButton, and the system names both "Paste".
            .accessibilityLabel("Paste code")
            .accessibilityInputLabels(["Paste code"])
        }
        .controlSize(.large)
    }
}
