import SwiftUI

/// The two verification words croc asks both people to compare
/// (design/components.md → VerificationWords). Mono, large and one per line, so
/// two people can read them to each other. They are data, never localized.
struct VerificationWords: View {
    let words: [String]
    /// The 300-wide menu bar window.
    var compact = false

    static let instruction = String(
        localized:
            "Compare these words with the other person, on a call or in person. Do both match?",
        comment: "Shown under two words. The person answers with They Match or They Don't Match.")

    var body: some View {
        GroupBox {
            VStack {
                // croc draws the two words from separate lists, so they never repeat.
                ForEach(words, id: \.self) { word in
                    // A word up to 11 letters shrinks to fit at large text sizes
                    // instead of breaking across lines.
                    Text(verbatim: word).lineLimit(1).minimumScaleFactor(0.4)
                }
            }
            .font((compact ? Font.title2 : .largeTitle).monospaced().weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .accessibilityElement(children: .ignore)
        // Without a role, macOS exposes the element as unknown and drops its value, the words.
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("Verification words")
        .accessibilityValue(words.joined(separator: ", "))
    }
}

#Preview("Longest words, largest text") {
    VStack {
        VerificationWords(words: ["stethoscope", "performance"])
        Text(VerificationWords.instruction).multilineTextAlignment(.center)
    }
    .padding()
    .dynamicTypeSize(.accessibility5)
}
