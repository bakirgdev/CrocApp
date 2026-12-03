import Foundation
import Testing

@testable import CrocKit

/// Feeds Go-shaped payloads through the bridge and collects what reaches the stream.
private func events(_ drive: (DelegateBridge) -> Void) async -> [TransferEvent] {
    let (stream, continuation) = AsyncStream.makeStream(of: TransferEvent.self)
    let bridge = DelegateBridge(continuation: continuation)
    drive(bridge)
    continuation.finish()
    var out: [TransferEvent] = []
    for await event in stream { out.append(event) }
    return out
}

@Suite struct DelegateBridgeTests {
    @Test func decodesFileList() async throws {
        let got = await events {
            $0.onFileList(
                #"{"files":[{"name":"dir/a.txt","size":3},{"name":"b","size":5}],"emptyFolders":1,"totalSize":8}"#
            )
        }
        guard case .fileList(let list) = try #require(got.first) else {
            Issue.record("expected .fileList, got \(got)")
            return
        }
        #expect(list.files.map(\.name) == ["dir/a.txt", "b"])
        #expect(list.files.map(\.size) == [3, 5])
        #expect(list.emptyFolders == 1)
        #expect(list.totalSize == 8)
        #expect(!list.isText, "a payload without text is not a text offer")
    }

    @Test func decodesTextOffer() async throws {
        let got = await events {
            $0.onFileList(
                #"{"emptyFolders":0,"files":[{"name":"croc-stdin-123","size":5}],"totalSize":5,"text":true}"#
            )
        }
        guard case .fileList(let list) = try #require(got.first) else {
            Issue.record("expected .fileList, got \(got)")
            return
        }
        #expect(list.isText)
    }

    @Test func decodesVerify() async throws {
        let got = await events { $0.onVerify(#"{"words":["aimless","istanbul"]}"#) }
        guard case .verify(let words) = try #require(got.first) else {
            Issue.record("expected .verify, got \(got)")
            return
        }
        #expect(words == ["aimless", "istanbul"])
    }

    /// Nobody could answer a comparison without its words, and croc would wait.
    @Test(arguments: ["not json", #"{"words":["one"]}"#])
    func malformedVerifyFailsAndFinishes(_ payload: String) async throws {
        let got = await events {
            $0.onVerify(payload)
            $0.onConnected()  // after finish: never reaches the stream
        }
        #expect(got.count == 1)
        guard case .failed(let failure) = try #require(got.first) else {
            Issue.record("expected .failed, got \(got)")
            return
        }
        #expect(failure.code == .other)
    }

    @Test func decodesProgress() async throws {
        let got = await events {
            $0.onProgress(
                #"{"currentFile":1,"totalFiles":2,"fileName":"b","fileSent":4,"fileSize":5,"bytesFinished":3,"totalSize":8,"step":"transferring"}"#
            )
        }
        guard case .progress(let p) = try #require(got.first) else {
            Issue.record("expected .progress, got \(got)")
            return
        }
        #expect(p.currentFile == 1)
        #expect(p.totalFiles == 2)
        #expect(p.fileName == "b")
        #expect(p.fileSent == 4)
        #expect(p.fileSize == 5)
        #expect(p.bytesFinished == 3)
        #expect(p.totalSize == 8)
        #expect(p.step == "transferring")
    }

    @Test func percentIsTheWholeTransfersClampedInteger() throws {
        func progress(finished: Int, sent: Int, total: Int) throws -> TransferProgress {
            let json = """
                {"currentFile":0,"totalFiles":1,"fileName":"a","fileSent":\(sent),"fileSize":\(total),\
                "bytesFinished":\(finished),"totalSize":\(total),"step":"transferring"}
                """
            return try JSONDecoder().decode(TransferProgress.self, from: Data(json.utf8))
        }
        let half = try progress(finished: 30, sent: 20, total: 100)
        #expect(half.bytesDone == 50)
        #expect(half.percent == 50)
        #expect(try progress(finished: 0, sent: 1, total: 3).percent == 33)
        #expect(try progress(finished: 90, sent: 40, total: 100).percent == 100, "never past 100")
        #expect(try progress(finished: 0, sent: 5, total: 0).percent == nil)
    }

    @Test func decodesDoneAndFinishesStream() async throws {
        let got = await events {
            $0.onDone(#"{"success":true,"files":2,"totalSize":8}"#)
            $0.onConnected()
        }
        #expect(got.count == 1, "nothing may follow a terminal event")
        guard case .done(let s) = try #require(got.first) else {
            Issue.record("expected .done, got \(got)")
            return
        }
        #expect(s.success)
        #expect(s.files == 2)
        #expect(s.totalSize == 8)
    }

    @Test func passesThroughSimpleEvents() async {
        let got = await events {
            $0.onCodeReady("1234-some-code")
            $0.onConnected()
            $0.onText("hello")
            $0.onCodeReady(nil)
        }
        #expect(got.count == 4)
        if case .codeReady(let code) = got[0] {
            #expect(code == "1234-some-code")
        } else {
            Issue.record("\(got[0])")
        }
        if case .connected = got[1] {} else { Issue.record("\(got[1])") }
        if case .text(let text) = got[2] {
            #expect(text == "hello")
        } else {
            Issue.record("\(got[2])")
        }
        if case .codeReady(let code) = got[3] {
            #expect(code == "")
        } else {
            Issue.record("\(got[3])")
        }
    }

    @Test func errorFailsAndFinishesStream() async {
        let got = await events {
            $0.onError(#"{"code":"roomFull","message":"relay admission rejected"}"#)
            $0.onConnected()
        }
        #expect(got.count == 1)
        if case .failed(let f) = got.first {
            #expect(f == EngineFailure(code: .roomFull, message: "relay admission rejected"))
        } else {
            Issue.record("\(got)")
        }

        let unknown = await events { $0.onError(nil) }
        if case .failed(let f) = unknown.first {
            #expect(f == EngineFailure(code: .other, message: "unknown error"))
        } else {
            Issue.record("\(unknown)")
        }
    }

    /// Go sends its terminal call after freeing its lock, so only that call
    /// lets `CrocEngine` start the next transfer at once. A stream finished
    /// early on a malformed payload leaves the Go session running.
    @Test func onlyTheTerminalCallEndsTheSession() {
        let (_, continuation) = AsyncStream.makeStream(of: TransferEvent.self)
        let done = DelegateBridge(continuation: continuation)
        done.onProgress(#"{"currentFile":0}"#)
        done.onFileList("not json")
        #expect(!done.hasEnded)
        done.onDone("not json")
        #expect(done.hasEnded)

        let failed = DelegateBridge(continuation: continuation)
        failed.onError(#"{"code":"engineStuck","message":"x"}"#)
        #expect(failed.hasEnded)
    }

    @Test(arguments: [
        nil, "", "not json", #"{"files":[{"name":"a"}],"emptyFolders":0,"totalSize":1}"#,
    ])
    func malformedFileListFailsAndFinishes(payload: String?) async {
        let got = await events {
            $0.onFileList(payload)
            $0.onConnected()
        }
        #expect(got.count == 1)
        if case .failed(let f) = got.first {
            #expect(f == EngineFailure(code: .other, message: "malformed fileList payload"))
        } else {
            Issue.record("\(got)")
        }
    }

    @Test func decodesStoredReceiptThenDone() async throws {
        let got = await events {
            $0.onStored(
                #"{"id":"AAAAAAAAAAAAAAAAAAAAAA","origin":"https://store.test","uploadToken":"tok","link":"https://store.test/s/AAAAAAAAAAAAAAAAAAAAAA#v1.KEY","expiresAt":"2026-10-15T12:30:00Z","downloads":3}"#
            )
            $0.onDone(#"{"success":true,"files":1,"totalSize":5}"#)
        }
        #expect(got.count == 2)
        guard case .stored(let receipt) = try #require(got.first) else {
            Issue.record("expected .stored, got \(got)")
            return
        }
        #expect(receipt.id == "AAAAAAAAAAAAAAAAAAAAAA")
        #expect(receipt.origin == "https://store.test")
        #expect(receipt.uploadToken == "tok")
        #expect(receipt.link == "https://store.test/s/AAAAAAAAAAAAAAAAAAAAAA#v1.KEY")
        #expect(receipt.expiresAt == Date(timeIntervalSince1970: 1_792_067_400))
        #expect(receipt.downloads == 3)
        if case .done = got[1] {} else { Issue.record("expected .done, got \(got[1])") }
    }

    @Test(arguments: [
        nil, "", "not json", #"{"id":"x"}"#,
        #"{"id":"x","origin":"o","uploadToken":"t","link":"l","expiresAt":"tomorrow","downloads":1}"#,
    ])
    func malformedStoredReceiptFailsAndFinishes(payload: String?) async {
        let got = await events {
            $0.onStored(payload)
            $0.onDone(#"{"success":true,"files":1,"totalSize":5}"#)
        }
        #expect(got.count == 1)
        if case .failed(let f) = got.first {
            #expect(f == EngineFailure(code: .other, message: "malformed storedReceipt payload"))
        } else {
            Issue.record("\(got)")
        }
    }

    @Test func receiptDescriptionHidesSecrets() {
        let receipt = StoredReceipt(
            id: "id1", origin: "https://store.test", uploadToken: "SECRET-TOKEN",
            link: "https://store.test/s/id1#v1.SECRET-KEY", expiresAt: .now, downloads: 1)
        for text in ["\(receipt)", "\(String(reflecting: receipt))"] {
            #expect(!text.contains("SECRET"))
            #expect(text.contains("id1"))
        }
    }

    @Test(arguments: [nil, "", "{}", #"{"success":"yes","files":1,"totalSize":1}"#])
    func malformedDoneFailsAndFinishes(payload: String?) async {
        let got = await events {
            $0.onDone(payload)
            $0.onConnected()
        }
        #expect(got.count == 1)
        if case .failed(let f) = got.first {
            #expect(f == EngineFailure(code: .other, message: "malformed done payload"))
        } else {
            Issue.record("\(got)")
        }
    }

    @Test(arguments: [nil, "", "[]", #"{"currentFile":0}"#])
    func malformedProgressIsDropped(payload: String?) async {
        let got = await events {
            $0.onProgress(payload)
            $0.onConnected()
        }
        #expect(
            got.count == 1, "progress is advisory: a bad tick is skipped, the stream stays open")
        if case .connected = got.first {} else { Issue.record("\(got)") }
    }
}
