import Croc
import Foundation

public enum CrocEngineError: Error, Sendable {
    case transferActive
    case startFailed(EngineFailure)
}

/// Identifies one started transfer, so a late `cancel` aimed at a finished
/// transfer cannot reach the next one.
public struct TransferID: Hashable, Sendable {
    private let value = UUID()

    /// A new ID, unequal to every other.
    public init() {}
}

/// A started transfer: its ID and its event stream.
public struct EngineTransfer: Sendable {
    public let id: TransferID
    public let events: AsyncStream<TransferEvent>

    public init(id: TransferID, events: AsyncStream<TransferEvent>) {
        self.id = id
        self.events = events
    }
}

/// What the app needs from a transfer engine: `CrocEngine` in the app, a fake
/// in the app's tests. The contract is `CrocEngine`'s: one transfer at a time,
/// a start throws `CrocEngineError`, the stream ends after `.done` or
/// `.failed`, a start made once either has arrived succeeds, cancelling the
/// task that awaits a start cancels that start, and `cancel` ignores an ID
/// that is no longer active.
public protocol TransferEngine: Sendable {
    func startSend(
        paths: [String], text: String?, options: EngineOptions
    ) async throws -> EngineTransfer

    func startReceive(code: String, options: EngineOptions) async throws -> EngineTransfer

    func startStoreSend(
        paths: [String], options: StoredSendOptions
    ) async throws -> EngineTransfer

    func startStoreReceive(
        link: String, outDir: String, proxy: ProxySettings
    ) async throws -> EngineTransfer

    func respond(_ id: TransferID, accept: Bool, policy: FilePolicy) async

    func verify(_ id: TransferID, match: Bool) async

    func cancel(_ id: TransferID) async

    func revokeStored(_ receipt: StoredReceipt, proxy: ProxySettings) async throws
}

extension CrocEngine: TransferEngine {}

/// Wraps the gomobile croc bridge. One transfer at a time (crocmobile
/// serializes on process-global cwd/stdout).
public actor CrocEngine {
    public init() {}

    private var activeTransfer: CrocmobileTransfer?
    private var activeID: TransferID?
    private var bridge: DelegateBridge?

    public func startSend(
        paths: [String], text: String?, options: EngineOptions
    ) async throws -> EngineTransfer {
        let opts = try Self.crocOptions(from: options)
        let joined = try Self.joinedPaths(paths)
        return try await start { bridge, error in
            CrocmobileStartSend(joined, text ?? "", opts, bridge, error)
        }
    }

    public func startReceive(
        code: String, options: EngineOptions
    ) async throws -> EngineTransfer {
        let opts = try Self.crocOptions(from: options)
        return try await start { bridge, error in
            CrocmobileStartReceive(code, opts, bridge, error)
        }
    }

    /// Uploads `paths` (regular files) encrypted to `options.server`. Events:
    /// `.progress`, then `.stored(receipt)` and `.done`.
    public func startStoreSend(
        paths: [String], options: StoredSendOptions
    ) async throws -> EngineTransfer {
        let opts = CrocmobileStoreOptions()
        opts.server = options.server
        opts.downloads = options.downloads
        opts.lifetimeSeconds = options.lifetimeSeconds
        opts.socks5Proxy = options.proxy.socks5
        opts.httpProxy = options.proxy.http
        let joined = try Self.joinedPaths(paths)
        return try await start { bridge, error in
            CrocmobileStartStoreSend(joined, opts, bridge, error)
        }
    }

    /// Opens a stored-transfer link: `.fileList` first, then wait for
    /// `respond(_:accept:policy:)`; on accept the files land in `outDir`.
    public func startStoreReceive(
        link: String, outDir: String, proxy: ProxySettings
    ) async throws -> EngineTransfer {
        let opts = Self.storeOptions(proxy: proxy)
        return try await start { bridge, error in
            CrocmobileStartStoreReceive(link, outDir, opts, bridge, error)
        }
    }

    /// Deletes a stored upload from its server; a transfer the server no longer
    /// has counts as revoked. Throws `EngineFailure`. Blocks up to 30 seconds on
    /// the network, on a dispatch thread rather than a Swift concurrency one,
    /// so a slow server ties up neither the caller's actor nor the cooperative
    /// pool. Needs no running transfer, so it works
    /// while another one is active.
    public nonisolated func revokeStored(
        _ receipt: StoredReceipt, proxy: ProxySettings
    ) async throws {
        // Built inside the closure: the bridge options object is not Sendable.
        let failure = await withCheckedContinuation {
            (cont: CheckedContinuation<EngineFailure?, Never>) in
            DispatchQueue.global().async {
                var error: NSError?
                let opts = Self.storeOptions(proxy: proxy)
                let revoked = CrocmobileRevokeStored(
                    receipt.origin, receipt.id, receipt.uploadToken, opts, &error)
                cont.resume(
                    returning: revoked ? nil : EngineFailure(payload: error?.localizedDescription))
            }
        }
        if let failure { throw failure }
    }

    /// Answer the accept/decline request raised by a `.fileList` event of the
    /// transfer `id`; a stale ID is ignored, so a late answer cannot reach the
    /// next transfer. On accept, `policy` decides what happens to files that
    /// already exist; senders ignore it.
    public func respond(_ id: TransferID, accept: Bool, policy: FilePolicy) {
        guard id == activeID else { return }
        activeTransfer?.respond(accept, policy: policy.rawValue)
    }

    /// Answers the `.verify` event of the transfer `id`: `match` only when the
    /// user said both words match. A stale ID is ignored.
    public func verify(_ id: TransferID, match: Bool) {
        guard id == activeID else { return }
        activeTransfer?.verify(match)
    }

    /// Cancels the transfer `id` if it is still the active one; a stale ID is
    /// ignored.
    public func cancel(_ id: TransferID) {
        guard id == activeID else { return }
        activeTransfer?.cancel()
    }

    func isActive(_ id: TransferID) -> Bool { id == activeID }

    /// Cancelling the calling task while a start runs cancels that start
    /// (`CrocmobileCancelStart`). The start runs synchronously on this actor,
    /// so `cancel(_:)` cannot reach it, and a generated-code send can spend up
    /// to a second probing the public relays before Go returns a transfer.
    private func start(
        launch: (DelegateBridge, NSErrorPointer) -> CrocmobileTransfer?
    ) async throws -> EngineTransfer {
        try await withTaskCancellationHandler {
            try startNow(launch: launch)
        } onCancel: {
            CrocmobileCancelStart()
        }
    }

    private func startNow(
        launch: (DelegateBridge, NSErrorPointer) -> CrocmobileTransfer?
    ) throws -> EngineTransfer {
        if activeTransfer != nil {
            // Go sends OnDone or OnError only after freeing its lock, so a
            // transfer whose bridge has seen either is over, even before
            // onTermination's task gets here to clear it.
            guard bridge?.hasEnded == true else { throw CrocEngineError.transferActive }
            activeTransfer = nil
            activeID = nil
        }
        // A cancel that came before Go registered the start would be lost.
        if Task.isCancelled {
            throw CrocEngineError.startFailed(
                EngineFailure(code: .cancelled, message: "start cancelled"))
        }

        let (stream, continuation) = AsyncStream.makeStream(of: TransferEvent.self)
        let bridge = DelegateBridge(continuation: continuation)
        self.bridge = bridge

        var error: NSError?
        guard let transfer = launch(bridge, &error) else {
            self.bridge = nil
            // gobind passes only the Go error's text, which carries the same
            // payload as OnError.
            let failure = EngineFailure(payload: error?.localizedDescription)
            // Go refuses on its own while a session it still runs holds the
            // lock, for example one whose stream was abandoned.
            if failure.code == .transferActive { throw CrocEngineError.transferActive }
            throw CrocEngineError.startFailed(failure)
        }
        let id = TransferID()
        activeTransfer = transfer
        activeID = id
        continuation.onTermination = { _ in
            // Stream termination (done, failed, the consumer task cancelled,
            // or the malformed-fileList path in DelegateBridge finishing
            // early) must not merely forget the transfer -- the Go session
            // would keep running forever with activeMu held, bricking the
            // engine for any future transfer. cancel() is a Go context
            // cancel: thread-safe and idempotent even if the transfer already
            // finished on its own. CrocmobileTransfer isn't Sendable, so the
            // closure carries only the ID and the actor looks the transfer up.
            Task { await self.cancelAndClear(id) }
        }
        return EngineTransfer(id: id, events: stream)
    }

    private func cancelAndClear(_ id: TransferID) {
        guard id == activeID else { return }
        activeTransfer?.cancel()
        activeTransfer = nil
        activeID = nil
        bridge = nil
    }

    /// Points croc's small-file bundle spool (`$TMPDIR` in Go's own environment copy,
    /// which Swift's `setenv` does not reach) at `path`. Call it once at launch, before
    /// any transfer, because the Go side must not change it while threads run.
    public static func setTemporaryDirectory(_ path: String) {
        CrocmobileSetTempDir(path)
    }

    /// The Go side splits the list on "\n", so a path holding a line break would
    /// turn into several send paths (`a.jpg\n..` sends the parent folder).
    /// Every newline character is refused, not only "\n": a croc receiver refuses
    /// a name with a non-printable character such as "\r", and the sender then
    /// sees only a cancel.
    private static func joinedPaths(_ paths: [String]) throws -> String {
        if paths.contains(where: { $0.contains(where: \.isNewline) }) {
            throw CrocEngineError.startFailed(
                EngineFailure(code: .invalidFileName, message: "a file name contains a line break"))
        }
        return paths.joined(separator: "\n")
    }

    private static func storeOptions(proxy: ProxySettings) -> CrocmobileStoreOptions {
        let opts = CrocmobileStoreOptions()
        opts.socks5Proxy = proxy.socks5
        opts.httpProxy = proxy.http
        return opts
    }

    static func crocOptions(from o: EngineOptions) throws -> CrocmobileOptions {
        guard let opts = CrocmobileNewOptionsDefault() else {
            throw CrocEngineError.startFailed(
                EngineFailure(code: .other, message: "options init failed"))
        }
        opts.relayAddress = o.relayAddress
        opts.relayAddress6 = o.relayAddress6
        opts.relayPassword = o.relayPassword
        opts.code = o.customCode
        opts.outDir = o.outDir
        opts.workDir = o.workDir
        opts.disableLocal = o.disableLocal
        opts.onlyLocal = o.onlyLocal
        opts.autoAccept = o.autoAccept
        opts.overwrite = o.whenFileExists == .replace
        opts.rename = o.whenFileExists == .keepBoth
        opts.noCompress = o.noCompress
        opts.zipFolder = o.zipFolder
        opts.gitIgnore = o.gitIgnore
        opts.exclude = o.exclude.joined(separator: "\n")
        opts.ask = o.ask
        opts.confirm = o.confirm
        opts.letters = o.letters
        opts.throttleUpload = o.throttleUpload
        opts.peerIP = o.peerIP
        opts.socks5Proxy = o.socks5Proxy
        opts.httpProxy = o.httpProxy
        return opts
    }
}
