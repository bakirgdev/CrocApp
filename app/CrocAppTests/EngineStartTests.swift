import CrocKit
import Foundation
import Testing

@testable import CrocApp

/// What a request hands the engine, built from the settings with no engine
/// involved.
@MainActor @Suite struct EngineStartTests {
    private let settings: AppSettings
    private let file = URL(filePath: "/CrocAppTests.missing/notes.txt")
    private let folder = URL(filePath: "/CrocAppTests.missing/inbox")

    init() {
        settings = AppSettings(storage: MemorySettingsStorage(), secrets: FakeSecretStore())
    }

    @Test func aFileSendCarriesEverySendSetting() {
        settings.relayAddress = "relay.example:9009"
        settings.relayPassword = "relay-pass"
        settings.noCompress = true
        settings.zipFolder = true
        settings.useGitIgnore = true
        settings.excludePatterns = "node_modules\n  .DS_Store  \n"
        settings.bothSidesConfirm = true
        settings.throttleUpload = "500k"
        settings.socks5Proxy = "socks5://user:secret@proxy.example:1080"
        settings.httpProxy = "http://proxy.example:8080"
        settings.disableLocal = true
        let start = EngineStart(
            .sendFiles(urls: [file], code: "custom-code-word"), settings: settings)
        guard case .send(let paths, let text, let o) = start else {
            Issue.record("built \(start), not a send")
            return
        }
        #expect(paths == [file.path])
        #expect(text == nil)
        #expect(o.customCode == "custom-code-word")
        #expect(o.relayAddress == "relay.example:9009")
        #expect(o.relayPassword == "relay-pass")
        #expect(o.noCompress)
        #expect(o.zipFolder)
        #expect(o.gitIgnore)
        #expect(o.exclude == ["node_modules", ".DS_Store"])
        #expect(o.ask)
        #expect(o.throttleUpload == "500k")
        #expect(o.socks5Proxy == "socks5://user:secret@proxy.example:1080")
        #expect(o.httpProxy == "http://proxy.example:8080")
        #expect(o.disableLocal)
        #expect(o.workDir == FileManager.default.temporaryDirectory.path)
        #expect(o.outDir.isEmpty)
        #expect(!o.autoAccept)
        #expect(!start.autoAccept)
    }

    @Test func aTextSendLeavesTheFileOptionsOff() {
        settings.zipFolder = true
        settings.useGitIgnore = true
        settings.excludePatterns = "node_modules"
        let start = EngineStart(.sendText(text: "hello", code: ""), settings: settings)
        guard case .send(let paths, let text, let o) = start else {
            Issue.record("built \(start), not a send")
            return
        }
        #expect(paths.isEmpty)
        #expect(text == "hello")
        #expect(o.customCode.isEmpty)
        #expect(!o.zipFolder)
        #expect(!o.gitIgnore)
        #expect(o.exclude.isEmpty)
        #expect(!o.disableLocal, "Skip Local Network is off unless the user turns it on")
    }

    @Test func aReceiveCarriesTheFolderSenderIPAndPolicy() {
        settings.peerIP = "192.0.2.7:9009"
        settings.whenFileExists = .replace
        settings.onlyLocal = true
        let start = EngineStart(
            .receive(code: "wiry-alpha-bravo", folder: folder, folderIsScoped: true),
            settings: settings)
        guard case .receive(let code, let o) = start else {
            Issue.record("built \(start), not a receive")
            return
        }
        #expect(code == "wiry-alpha-bravo")
        #expect(o.outDir == folder.path)
        #expect(o.workDir.isEmpty, "a receive writes to outDir, so it has no send cwd")
        #expect(o.peerIP == "192.0.2.7:9009")
        #expect(o.whenFileExists == .replace)
        #expect(o.onlyLocal)
        #expect(o.customCode.isEmpty)
    }

    /// Ask forces croc's prompt, which engine auto-accept would answer with a
    /// decline, so confirmation wins.
    @Test(arguments: [(false, false, false), (true, false, true), (true, true, false)])
    func receiveAutoAcceptYieldsToConfirmation(
        autoAccept: Bool, bothSidesConfirm: Bool, expected: Bool
    ) {
        settings.autoAccept = autoAccept
        settings.bothSidesConfirm = bothSidesConfirm
        let start = EngineStart(
            .receive(code: "wiry-alpha-bravo", folder: folder, folderIsScoped: false),
            settings: settings)
        guard case .receive(_, let o) = start else {
            Issue.record("built \(start), not a receive")
            return
        }
        #expect(o.autoAccept == expected)
        #expect(o.ask == bothSidesConfirm)
        #expect(start.autoAccept == expected)
    }

    /// Words are compared by both people, so both directions carry the option;
    /// letters make a generated code, so only a send does.
    @Test func verificationWordsReachASendAndAReceiveAndLettersOnlyASend() {
        settings.compareVerificationWords = true
        settings.letterCodes = true
        guard
            case .send(_, _, let send) = EngineStart(
                .sendText(text: "hi", code: ""), settings: settings),
            case .receive(_, let receive) = EngineStart(
                .receive(code: "wiry-alpha-bravo", folder: folder, folderIsScoped: false),
                settings: settings),
            case .send(_, _, let files) = EngineStart(
                .sendFiles(urls: [file], code: ""), settings: settings)
        else {
            Issue.record("built the wrong kind of start")
            return
        }
        #expect(send.confirm && receive.confirm && files.confirm)
        #expect(send.letters && files.letters)
        #expect(!receive.letters, "a receive makes no code")
    }

    @Test func bothAreOffByDefault() {
        guard
            case .send(_, _, let send) = EngineStart(
                .sendText(text: "hi", code: ""), settings: settings),
            case .receive(_, let receive) = EngineStart(
                .receive(code: "wiry-alpha-bravo", folder: folder, folderIsScoped: false),
                settings: settings)
        else {
            Issue.record("built the wrong kind of start")
            return
        }
        #expect(!send.confirm && !send.letters && !receive.confirm)
    }

    /// A stored transfer has no second person and no generated code: neither
    /// setting changes its call, and the engine ignores both anyway.
    @Test func storedTransfersCarryNeither() throws {
        settings.compareVerificationWords = true
        settings.letterCodes = true
        let link = try #require(URL(string: "https://store.example/s/up1#v1.key"))
        let sends = EngineStart(
            .storedSend(urls: [file], downloads: 1, lifetimeSeconds: 3600), settings: settings)
        let receives = EngineStart(
            .storedReceive(link: link, folder: folder, folderIsScoped: false), settings: settings)
        guard case .storeSend(_, let options) = sends, case .storeReceive = receives else {
            Issue.record("built the wrong kind of start")
            return
        }
        // StoredSendOptions has no confirm or letters member to set.
        #expect(options.downloads == 1)
    }

    @Test func aStoredSendGoesToTheTrimmedServer() {
        settings.storedServer = " https://store.example "
        settings.socks5Proxy = "socks5://proxy.example:1080"
        settings.autoAccept = true
        let start = EngineStart(
            .storedSend(urls: [file], downloads: 3, lifetimeSeconds: 3600), settings: settings)
        guard case .storeSend(let paths, let o) = start else {
            Issue.record("built \(start), not a stored send")
            return
        }
        #expect(paths == [file.path])
        #expect(o.server == "https://store.example")
        #expect(o.downloads == 3)
        #expect(o.lifetimeSeconds == 3600)
        #expect(o.proxy == ProxySettings(socks5: "socks5://proxy.example:1080"))
        #expect(!start.autoAccept)
    }

    @Test func aStoredReceiveCarriesTheLinkFolderAndProxy() throws {
        settings.httpProxy = "http://proxy.example:8080"
        settings.autoAccept = true
        let link = try #require(URL(string: "https://store.example/s/up1#v1.key"))
        let start = EngineStart(
            .storedReceive(link: link, folder: folder, folderIsScoped: false), settings: settings)
        guard case .storeReceive(let linkText, let outDir, let proxy) = start else {
            Issue.record("built \(start), not a stored receive")
            return
        }
        #expect(linkText == "https://store.example/s/up1#v1.key")
        #expect(outDir == folder.path)
        #expect(proxy == ProxySettings(http: "http://proxy.example:8080"))
        #expect(!start.autoAccept, "auto-accept never applies to a stored link")
    }
}
