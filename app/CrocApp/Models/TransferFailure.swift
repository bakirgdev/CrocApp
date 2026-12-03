import CrocKit
import Foundation

/// Why a transfer ended without its result: the words the failure screen
/// shows (design/voice.md → Errors) and the action it offers
/// (design/components.md → StatusBlock). All failure copy lives in this file.
/// The words are resolved `String`s (`String(localized:)`) because their
/// consumers need one: VoiceOver announcements, Shortcuts errors, the harness.
struct TransferFailure: Equatable {
    enum Remedy: Equatable {
        /// The same inputs could now succeed: Try Again, then Done.
        case tryAgain
        /// A setting is the cause: Open Settings, then Done.
        case openSettings(SettingsPlace)
    }

    /// What happened: sentence case, six words at most, no period.
    let title: String
    /// What to do, one sentence. nil for the user's own cancel or decline,
    /// which is not a failure.
    let detail: String?
    /// nil when retrying would not help: the user must change something, or
    /// the other device said no. Done alone.
    let remedy: Remedy?
    /// The user's own Cancel or Decline ended the transfer, so it ends
    /// silently (design/principles.md → Haptics). A background expiry or
    /// the auto-accept block also cancels, but the user tapped nothing.
    var endedByUser = false

    /// Title and detail on one line, for a surface that takes one string
    /// (Shortcuts, the verify harness).
    var text: String {
        guard let detail else { return title }
        return "\(title). \(detail)"
    }

    /// What to tell the user when revoking a stored link threw `error`.
    static func revokeText(for error: any Error) -> String {
        guard let failure = error as? EngineFailure else {
            return String(localized: "Try again in a moment.")
        }
        return TransferFailure(failure, situation: .init(isStored: true)).text
    }
}

/// Where the fix for a failure lives.
enum SettingsPlace: Equatable {
    /// CrocApp's Settings: the relay, Local Network Only, Auto-Accept Transfers.
    case general
    case advanced
    /// The system's Local Network permission for CrocApp.
    case localNetworkAccess
}

extension TransferFailure {
    /// What the controller knew when the transfer ended. The end reason
    /// outranks the engine's code.
    struct Situation {
        var direction: TransferController.Direction = .send
        var isStored = false
        var endReason: TransferController.EndReason?
        var autoAcceptActive = false
        /// Payload bytes moved, so starting again can resume.
        var bytesMoved = false
    }

    /// Precedence, highest first: a stuck engine, the auto-accept block, a
    /// background expiry, auto-accept meeting a sender's `--ask`, the user's
    /// own cancel, their decline, then the engine's code.
    ///
    /// Never echoes `failure.message`: croc adds new error text every release,
    /// and a recovered Go panic arrives with a full stack trace attached.
    init(_ failure: EngineFailure, situation s: Situation) {
        if failure.code == .engineStuck {
            // Only a relaunch frees the engine, so this outranks every other
            // reason, a Cancel tap included.
            self = .engineStuck
        } else if s.endReason == .unsafeName {
            self = .blockedAutoAccept
        } else if s.endReason == .backgroundExpired {
            self = .backgroundExpired(stored: s.isStored, direction: s.direction)
        } else if s.autoAcceptActive, s.endReason != .cancelled, failure.code == .refused {
            // This side's prompt refused without anyone answering it. croc
            // forces the receiver prompt whenever the remote sender ran
            // --ask, regardless of NoPrompt, and engine auto-accept answers
            // it "no" because nobody is shown the offer. While
            // autoAcceptActive is true respond() is never called, so the
            // transfer was not declined, and the condition excludes a cancel --
            // what is left can only be this.
            self = .autoAcceptCannotConfirm
        } else if s.endReason == .cancelled {
            self = .cancelledByUser
        } else if s.endReason == .declined {
            self = .declinedByUser
        } else {
            let copy = Self.copy(for: failure.code, stored: s.isStored, direction: s.direction)
            // A stored transfer cannot resume; it starts over.
            if s.bytesMoved && !s.isStored {
                self = TransferFailure(
                    title: copy.title, detail: Self.resumeHint, remedy: copy.remedy)
            } else {
                self = copy
            }
        }
    }

    static let cancelledByUser = TransferFailure(
        title: String(localized: "Transfer cancelled"), detail: nil, remedy: nil,
        endedByUser: true)

    static let declinedByUser = TransferFailure(
        title: String(localized: "You declined the transfer"), detail: nil, remedy: nil,
        endedByUser: true)

    /// The engine kept a cancelled transfer running and refuses every start
    /// until the app is relaunched.
    static let engineStuck = TransferFailure(
        title: String(localized: "The cancelled transfer didn't stop"),
        detail: String(localized: "Quit and reopen CrocApp to transfer again."), remedy: nil)

    /// Used from both `.done` and `.failed`: a blocked transfer can terminate
    /// either way depending on whether the cancel beat the last event.
    static let blockedAutoAccept = TransferFailure(
        title: String(localized: "Unsafe file names were blocked"),
        detail: String(
            localized:
                "Auto-accept cancelled the transfer, so ask the sender to rename the files."),
        remedy: nil)

    static let autoAcceptCannotConfirm = TransferFailure(
        title: String(localized: "Auto-accept can't answer this sender"),
        detail: String(
            localized:
                "Turn off Auto-Accept Transfers in Settings and try again, or ask the sender to resend without their confirmation option.",
            comment: "Auto-Accept Transfers is the label of a switch in Settings."),
        remedy: .openSettings(.general))

    /// The transfer ran to its end, but croc did not mark it successful, so
    /// some files may be missing or incomplete.
    static func finishedWithProblems(direction: TransferController.Direction) -> TransferFailure {
        TransferFailure(
            title: String(localized: "Transfer finished with problems"),
            detail: direction == .receive
                ? String(
                    localized: "Check the files, and ask the sender to send any missing ones again."
                )
                : String(localized: "Check with the other device that every file arrived."),
            remedy: nil)
    }

    /// This side found the words different, so the code may not be private any
    /// more. Nothing moved. A send starts again with a new code
    /// (Try Again makes one unless the code was typed); a receive cannot, so
    /// it asks the other device.
    private static func wordsDiffer(
        direction: TransferController.Direction
    ) -> TransferFailure {
        let title = String(localized: "You said the words differ")
        return switch direction {
        case .send:
            TransferFailure(
                title: title,
                detail: String(
                    localized:
                        "Nothing was sent, and someone else may have had the code, so start again with a new code."
                ),
                remedy: .tryAgain)
        case .receive:
            TransferFailure(
                title: title,
                detail: String(
                    localized:
                        "Nothing was received, and someone else may have had the code, so ask them to send again with a new code."
                ),
                remedy: nil)
        }
    }

    /// The other device ended the comparison: it may have said the words
    /// differ, or cancelled, or dropped. The copy claims none of them.
    private static func comparisonEnded(
        direction: TransferController.Direction
    ) -> TransferFailure {
        let title = String(localized: "The other device ended the comparison")
        return switch direction {
        case .send:
            TransferFailure(
                title: title,
                detail: String(
                    localized:
                        "Nothing was sent, and they may have said the words differ, so start again with a new code."
                ),
                remedy: .tryAgain)
        case .receive:
            TransferFailure(
                title: title,
                detail: String(
                    localized:
                        "Nothing was received, and they may have said the words differ, so ask them to send again with a new code."
                ),
                remedy: nil)
        }
    }

    private static func askAgain(_ direction: TransferController.Direction) -> String {
        direction == .receive
            ? String(localized: "Ask them to send it again.")
            : String(localized: "Check with them before you send it again.")
    }

    /// Keep Both saves a partly received file as a new copy, so only Replace
    /// resumes it.
    static let resumeHint = String(
        localized: "Start the same transfer again; replacing the partly received files resumes it.",
        comment: "Replace is the label of a button in the incoming-files prompt.")

    /// A stored transfer cannot resume (concern 4), so it says to start over.
    static func backgroundExpired(
        stored: Bool, direction: TransferController.Direction
    ) -> TransferFailure {
        switch (stored, direction) {
        case (false, _):
            TransferFailure(
                title: String(localized: "iOS paused the transfer"), detail: resumeHint,
                remedy: .tryAgain)
        case (true, .send):
            TransferFailure(
                title: String(localized: "Sending was interrupted"),
                detail: String(
                    localized:
                        "iOS stopped it in the background, so keep CrocApp open and try again."),
                remedy: .tryAgain)
        case (true, .receive):
            TransferFailure(
                title: String(localized: "Receiving was interrupted"),
                detail: String(
                    localized:
                        "iOS stopped it in the background, so keep CrocApp open and open the link again."
                ),
                remedy: .tryAgain)
        }
    }

    /// `stored` words network failures for the link server (a store call
    /// reports them as `relayUnreachable` or `connectionLost`) instead of a
    /// relay or the other device.
    private static func copy(
        for code: EngineFailure.Code, stored: Bool, direction: TransferController.Direction
    ) -> TransferFailure {
        if stored, code == .relayUnreachable || code == .connectionLost {
            return TransferFailure(
                title: String(localized: "Couldn't reach the link server"),
                detail: String(localized: "Check your internet connection and try again."),
                remedy: .tryAgain)
        }
        switch code {
        case .peerVersion:
            return TransferFailure(
                title: String(localized: "The other device's croc is outdated"),
                detail: String(
                    localized: "Both sides need croc 11 or newer, so update croc there.",
                    comment: "croc is the name of the file-transfer tool and stays untranslated."),
                remedy: nil)
        case .relayUnreachable:
            return TransferFailure(
                title: String(localized: "Couldn't reach the relay"),
                detail: String(localized: "Check your internet connection."),
                remedy: .tryAgain)
        case .noPublicRelay:
            return TransferFailure(
                title: String(localized: "No public relay answered"),
                detail: String(
                    localized:
                        "Check your internet connection, or turn on Local Network Only in Settings if both devices are on the same network.",
                    comment: "Local Network Only is the label of a switch in Settings."),
                remedy: .tryAgain)
        case .declined:
            // A peer's cancel arrives the same way.
            return TransferFailure(
                title: String(localized: "The other device declined or cancelled"),
                detail: askAgain(direction), remedy: nil)
        case .refused:
            // This side's own prompt said no without a Decline tap (an EOF).
            return TransferFailure(
                title: String(localized: "You declined the transfer"),
                detail: askAgain(direction), remedy: nil)
        case .roomFull:
            return TransferFailure(
                title: String(localized: "That code is already in use"),
                detail: String(localized: "Try a different code."),
                remedy: nil)
        case .badPassword:
            return TransferFailure(
                title: String(localized: "The relay rejected its password"),
                detail: String(localized: "Check the relay password in Settings."),
                remedy: .openSettings(.general))
        case .wrongCode:
            return TransferFailure(
                title: String(localized: "The code phrases don't match"),
                detail: String(localized: "Check the code phrase on both devices."),
                remedy: nil)
        case .cancelled:
            // Every cancel this device makes has its own case in init, so
            // this one came from the other side, as when a croc receiver
            // refuses a name.
            return TransferFailure(
                title: String(localized: "Transfer cancelled"), detail: askAgain(direction),
                remedy: nil)
        case .connectionLost:
            return TransferFailure(
                title: String(localized: "Lost connection to the other device"),
                detail: String(localized: "Check your internet connection."),
                remedy: .tryAgain)
        case .storeLimit:
            // Over the server's size, file count or download limit, or too
            // many sends made recently.
            return TransferFailure(
                title: String(localized: "The link server refused this send"),
                detail: String(
                    localized:
                        "Send fewer or smaller files, allow fewer downloads, or wait a while before sending again."
                ),
                remedy: nil)
        case .storeExpired:
            // scripts/verify-app-mac.sh matches this title.
            return TransferFailure(
                title: String(localized: "This link no longer works"),
                detail: String(
                    localized:
                        "It expired, was revoked or has no downloads left, so ask the sender for a new link."
                ),
                remedy: nil)
        case .invalidSetting:
            return TransferFailure(
                title: String(localized: "An Advanced setting can't be used"),
                detail: String(
                    localized:
                        "Check the proxies, addresses, ports and send speed limit in Settings > Advanced.",
                    comment: "Advanced is the title of a page in Settings."),
                remedy: .openSettings(.advanced))
        case .transferActive:
            return TransferFailure(
                title: String(localized: "Another transfer is still running"),
                detail: String(localized: "Wait for it to end, then try again."),
                remedy: .tryAgain)
        case .engineStuck:
            return .engineStuck
        case .joinedEarly:
            // The receiver joined first, or a slow link made croc's probe reply
            // late. The sender has failed too by then, and a generated code
            // changes when it starts again, so the same code may not work.
            return TransferFailure(
                title: String(localized: "The other device wasn't ready"),
                detail: String(
                    localized:
                        "Start the send there first, or use a faster connection, then enter the code again."
                ),
                remedy: nil)
        case .textTooLong:
            // croc's own limit is 1 MiB (maxTextTransferBytes); the sender's
            // croc reports a decline, so only this side can say why.
            return TransferFailure(
                title: String(localized: "This text is too long"),
                detail: String(
                    localized:
                        "CrocApp receives text up to 1 MB, so ask the other device to send it as a file."
                ),
                remedy: nil)
        case .nothingToSend:
            return TransferFailure(
                title: String(localized: "Nothing left to send"),
                detail: String(
                    localized:
                        "Every file in the folders you picked matches a pattern under Exclude from sends in Settings."
                ),
                remedy: .openSettings(.general))
        case .invalidFileName:
            return TransferFailure(
                title: String(localized: "A file name can't be sent"),
                detail: String(
                    localized: "Rename the file so its name has no line break, then send it again."),
                remedy: nil)
        case .verifyRefused:
            // This side tapped "Don't Match". Not endedByUser: a mismatch is a
            // security signal, so it reads as a failure, not a neutral decline.
            return Self.wordsDiffer(direction: direction)
        case .verifyDeclined:
            // Also what a peer's cancel, or a connection that drops while the
            // words are on screen, looks like: never say what they said.
            return Self.comparisonEnded(direction: direction)
        case .verifyUnsupported:
            return TransferFailure(
                title: String(localized: "The other device can't compare words"),
                detail: String(
                    localized:
                        "Update croc there to 11.6.8 or later, or turn off Compare Verification Words in Settings.",
                    comment:
                        "croc is the name of the file-transfer tool and stays untranslated. Compare Verification Words is the label of a switch in Settings."
                ),
                remedy: .openSettings(.general))
        case .verifyFailed:
            return TransferFailure(
                title: String(localized: "The word comparison failed"),
                detail: String(localized: "Check your connection and try again."),
                remedy: .tryAgain)
        case .other:
            return TransferFailure(
                title: String(localized: "The transfer failed"),
                detail: String(localized: "Check your connection and try again."),
                remedy: .tryAgain)
        }
    }
}
