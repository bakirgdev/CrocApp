import CrocKit
import SwiftUI

/// The running transfer: the current file and the whole transfer, each with its
/// bar and byte line.
struct TransferProgressView: View {
    let p: TransferProgress
    @Environment(TransferController.self) private var controller
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The name shown for the file in flight, here and in the menu bar window.
    static func shownName(_ progress: TransferProgress, isText: Bool) -> String {
        isText
            ? String(localized: "Text", comment: "What a text transfer is called.")
            : ReceivedName.shown(progress.fileName)
    }

    private var phaseAnimation: Animation? {
        reduceMotion ? nil : .default
    }

    var body: some View {
        let fileFraction = fraction(p.fileSent, of: p.fileSize)
        let totalDone = p.bytesDone
        let totalFraction = fraction(totalDone, of: p.totalSize)
        let fileNumber = min(p.currentFile + 1, p.totalFiles)
        return VStack(spacing: 16) {
            VStack(alignment: .leading) {
                // The sender's name until the transfer is cancelled, which an
                // auto-accepted blocked name can reach first.
                Text(Self.shownName(p, isText: controller.isTextTransfer))
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                ForwardProgressBar(
                    fraction: fileFraction,
                    resetKey: ProgressScope(file: p.currentFile, size: p.fileSize)
                )
                .accessibilityLabel("Current file progress")
                labelAndValue {
                    // Hidden until the engine reports a count: "File 0 of 0" is wrong.
                    if p.totalFiles > 0 {
                        Text("File \(fileNumber) of \(p.totalFiles)")
                            .contentTransition(numericTransition)
                            .animation(phaseAnimation, value: fileNumber)
                    }
                } value: {
                    Text(
                        // sizeText: the default format renders the first moments
                        // of every transfer as "Zero kB / 41 MB".
                        verbatim:
                            "\(FileRow.sizeText(p.fileSent)) / \(FileRow.sizeText(p.fileSize))"
                    )
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(percent(fileFraction))
            VStack(alignment: .leading) {
                ForwardProgressBar(
                    fraction: totalFraction, resetKey: ProgressScope(file: -1, size: p.totalSize)
                )
                .accessibilityLabel("Overall progress")
                labelAndValue {
                    Text(
                        "Total \(FileRow.sizeText(totalDone)) / \(FileRow.sizeText(p.totalSize))"
                    )
                    .foregroundStyle(.secondary)
                } value: {
                    SpeedText(reduceMotion: reduceMotion)
                }
                .font(.caption)
                .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(percent(totalFraction))
        }
    }

    /// A label and its value side by side, or the label above the value at
    /// accessibility text sizes, where a byte count would otherwise truncate.
    private func labelAndValue(
        @ViewBuilder label: () -> some View, @ViewBuilder value: () -> some View
    ) -> some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout())
        return layout {
            label()
            value().frame(maxWidth: .infinity, alignment: stacked ? .leading : .trailing)
        }
    }

    /// Digits swap instantly under Reduce Motion.
    private var numericTransition: ContentTransition {
        reduceMotion ? .identity : .numericText()
    }

    /// What a progress bar measures. A new scope snaps the bar instead of
    /// letting it run backwards.
    private struct ProgressScope: Hashable {
        let file: Int
        let size: Int64
    }

    private func fraction(_ part: Int64, of whole: Int64) -> Double {
        whole > 0 ? min(1, Double(part) / Double(whole)) : 0
    }

    /// The percentage VoiceOver reads for a combined progress group (on
    /// macOS it lands in `AXValueDescription`, beside the raw fraction).
    private func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// The live speed, refreshed at most once a second (principles.md → Motion: a roll
/// that restarts five times a second reads as a blur). It
/// samples the controller on its own clock instead of observing it, so a
/// progress tick does not redraw it.
private struct SpeedText: View {
    @Environment(TransferController.self) private var controller
    let reduceMotion: Bool
    @State private var bytesPerSecond: Double = 0

    var body: some View {
        Text(text)
            .fontWeight(.medium)
            .foregroundStyle(.primary)
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(
                reduceMotion ? nil : .default, value: bytesPerSecond
            )
            .task {
                while !Task.isCancelled {
                    bytesPerSecond = controller.speedBytesPerSec
                    try? await Task.sleep(for: .seconds(1))
                }
            }
    }

    /// An unknown or zero speed is an em dash, never "0 B/s": a zero reads as
    /// a stall (voice.md → Numbers).
    private var text: String {
        guard bytesPerSecond > 0 else { return "—" }
        let size = Int64(bytesPerSecond).formatted(.byteCount(style: .file))
        return String(
            localized: "\(size)/s",
            comment: "A transfer speed: a file size, such as 3.2 MB, per second.")
    }
}
