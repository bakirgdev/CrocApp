# Threat model and assurance case

Why CrocApp's security requirements are met, for a reviewer who wants to check. Scope: CrocApp on iOS, iPadOS and macOS, the `crocmobile/` Go bridge, the `CrocKit` package, the share extension, and the release pipeline. The transfer protocol belongs to [croc](https://github.com/schollz/croc) 11 (pinned in `crocmobile/go.mod`); this document says what CrocApp relies on there and what it adds. To report a vulnerability, see [`SECURITY.md`](../SECURITY.md).

**No third-party security audit of croc or CrocApp has been done.** Everything below is the maintainer's own analysis, backed by the code and tests it names. Where a claim is read from croc's source and not run here, it says so.

## Security requirements

The user-facing claims are the approved list in `design/voice.md` ("Claims"). Each row names the mechanism that meets it and the section that argues it.

| Requirement (as published) | Met by | Argued in |
|---|---|---|
| **End-to-end encryption**: Transfers are end-to-end encrypted. | PAKE-derived transfer key, AES-256-GCM, in croc; CrocApp implements no cryptography | Key agreement |
| **Authenticated devices**: The code phrase authenticates both devices (PAKE). | PAKE2 (or, with a croc 11.7 peer, the hybrid in Key agreement) plus HMAC-SHA256 key confirmation, in croc | Key agreement |
| **Relay sees ciphertext**: The relay only ever sees ciphertext. | Relay forwards the encrypted stream; the relay password admits a device to the relay, and the relay itself is not authenticated | Relay and local network |
| **Send as Link encryption**: Send as Link: files are encrypted on your device before they reach the link server, and the key travels in the link's `#` fragment, which browsers never send to a server. | croc `storecrypto` (croc-store-v1) | Send as Link |
| **Local network stays local**: When the two devices connect over the local network, the data stays on that network. | croc's local connection; Local Network Only setting | Relay and local network |
| **No tracking**: No accounts, analytics, ads or tracking; history stays on the device. | No such code or endpoints; local SwiftData history | Privacy |
| **Developer's relay keeps no logs**: `relay.crocapp.dev`, the developer's relay, keeps no logs. | `relay/compose.yml`: croc runs without `--debug`, and the container's logging driver is `none`, because croc logs some admission errors with the client address even at the default level. The `status` service's byte counter matches ports only | Privacy |

Requirements CrocApp adds on top of the protocol, because the app is where files meet the user's disk:

| Requirement |
|---|
| **Safe received names**: A received file name cannot write outside the chosen output folder or inject extra paths. |
| **No unconsented writes**: Nothing is written for a transfer the user declines, and receive does not overwrite existing files unless the user chooses Replace. |
| **Secrets out of preferences**: Secrets the user enters (relay password, proxy credentials, Send as Link receipts) are not stored in plaintext preferences. |
| **Verifiable releases**: A release that fails signature, notarization or update-signing checks does not ship; a user can verify what they run. |

### Non-goals

CrocApp does not defend against, and does not claim to:

- **A compromised device.** Malware or a debugger on either device sees the files and the code phrase.
- **Someone who has the code phrase.** Whoever holds it can complete the exchange. Share it over a channel you trust. The optional **Compare Verification Words** setting (croc `--confirm`) lets the two people check that nobody sits between them (Verification words). **Copy Code** leaves the code on the pasteboard for 5 minutes, and on Universal Clipboard, because copying on a Mac and pasting on an iPhone is a core use. Until it expires, any app that reads the pasteboard can read it. Expiry works as for the link under Send as Link, and whether it also expires on the other device is not verified. A receive shows the file list and waits for the user to accept (auto-accept is off by default), and the optional both-sides-confirm setting (croc `--ask`) adds a confirmation on the sender.
- **Metadata visible to the network and the relay.** IP addresses, timing and the volume of data are visible to the relay operator and on-path observers. Whether the relay also sees anything derived from the code phrase (croc picks the relay room from the first word of the code phrase, in `codephrase.Parse` in croc's `src/codephrase/codephrase.go`, read from source) is not analysed here. Unknown.
- **Anonymity.** No claim is made.
- **A weak custom code phrase.** The app accepts any code of at least 6 bytes (`MinCodeLength`, `crocmobile/crocmobile.go`). A code that is easy to guess is easy to guess online. The entropy of generated codes is croc's and is not assessed here.
- **A malicious or compromised link server's availability.** It holds ciphertext and can delete it or refuse service.
- **The browser receive path.** "Receive in Your Browser" opens croc's own web app at `getcroc.com`, which serves the JavaScript that decrypts the file and receives the code in the query string. It is outside the claims (see `web/docs/content/security-and-privacy.md`).

## Assets

| Asset | Where it lives | Why it matters |
|---|---|---|
| File and text contents | Sender and receiver devices; ciphertext in transit | Confidentiality, integrity |
| Code phrase | Screen, QR and `https://crocapp.dev/r/#<code>` link; never stored in full in History (first word or two characters only) | Whoever has it can join the transfer |
| Saved codes | Keychain, on this device only (`SavedCodes`, item `savedCodes`): never synced, never in `UserDefaults`, History, logs or notifications. Only a user's own **Add Saved Code** writes one | Whoever has a saved code can join the next transfer that uses it (Saved codes) |
| Transfer key | Memory of the Go engine, one session | Decrypts the transfer |
| Send as Link key | The link's `#` fragment; the receipt in the Keychain, on this device only | Anyone with the whole link decrypts the files |
| Relay password, proxy credentials | Keychain, on this device only (`app/CrocApp/Support/KeychainStore.swift`): never synced, and not restored to another device from a backup. An item written by an earlier build takes this class on its next write | Access to the user's own relay or proxy |
| Received files on disk | The output folder the user chose. The result list offers Quick Look, sharing and drag-out of a file under the name the sender gave it, which passed `ReceivedName.isUnsafe` before it was saved | Must not be written outside it; a name that reads as another one never reaches Quick Look, Share or a drag |
| App binary and updates | GitHub releases, App Store | Integrity of what users run |
| Signing identities and keys | GitHub `release` environment secrets | Control over what ships as CrocApp |

## Actors and threats

| Actor | Capability assumed | Threat | Response |
|---|---|---|---|
| Network attacker (on path) | Reads, drops, modifies traffic | Read or alter a transfer; learn metadata | Encrypted and authenticated end to end (Key agreement). Metadata exposure accepted (non-goals). |
| Relay operator (public pool or custom) | Sees everything the relay sees; can drop or delay | Read data; impersonate a device | Sees ciphertext only. The relay is not trusted for confidentiality or for who the other device is (Relay and local network). Can refuse service. croc's public pool is the TXT record at `relays.getcroc.com`, unsigned and read without a DNSSEC check, so the croc project (and anyone on the lookup path) decides which relays it lists; CrocApp does not choose them. On 27 December 2026 it lists the croc project's `1.getcroc.com` to `4.getcroc.com`, one run by Fyra Stack, a hosting company (`croc.fyrastack.com`), one run by a volunteer in Brazil (`croc1.neveda.com.br`), two run by hashpwn, an online community, in the USA (`croc.hashpwn.net`, `croc2.hashpwn.net`), and one run by CrocApp's developer (`relay.crocapp.dev`, `relay/compose.yml`), which users may also choose as a custom relay. It has the same capabilities and the same trust as any other operator, and runs without `--debug` and with container logging off, so no client IPs are logged. A forged or hijacked record can steer devices to relays its author runs: the capabilities in this row, and nothing more, because the relay stays untrusted. |
| Link server operator | Stores ciphertext and metadata it is given | Read files; serve altered files | Key is not sent to it (Send as Link). Files and manifest are authenticated by AES-GCM; the link server cannot forge a valid chunk without the key (croc `storecrypto`, not re-derived here). |
| Someone who has the code phrase and sits between the devices | Runs a separate exchange with each device | Read and alter the transfer without either person knowing | Only if the people use **Compare Verification Words** and compare the words over a channel the attacker does not control (Verification words). Off by default. |
| Someone guessing the code phrase | Can contact the relay and try codes | Join a transfer | PAKE lets one run test one guess and a wrong guess fails the exchange (Key agreement). Captured traffic gives no offline guessing material (property of PAKE, strong inference). A public relay limits admission to 30 connections a minute per address, which is relay policy, not an app control. |
| The other device, malicious | Completed the exchange legitimately | Send hostile names, huge sizes, a changed list; abuse prompts | The first six rows of Common weaknesses countered (path traversal, injection, overflow, time-of-check, authentication, resource use). |
| Malicious files received | Opened later by the user | Content-level attacks (malware, parser bugs in other apps) | Out of scope: CrocApp never opens or executes received files. |
| Someone who can use the Mac or iPhone (Shortcuts) | Runs a shortcut on the unlocked device | Learn which files the user sent or received | Names reach Shortcuts only while **Save Transfer History** is on; never a code or code hint (Privacy). Accepted: any shortcut the user runs sees them. |
| Other apps and users on the device | Same user account, or a different app | Read secrets or staged files | Sandbox, Keychain, App Group scoping (App sandbox and entitlements; cleartext credentials in Common weaknesses countered). |
| Supply chain / update channel attacker | Compromise a dependency, a CI runner, a release asset or the feed | Ship a modified app | Build, update and release; update integrity and outdated components in Common weaknesses countered. |

## Trust boundaries

```
 Device A (sandboxed app)                                   Device B
 +----------------------------------------------+          +--------------+
 | SwiftUI app  ------>  CrocKit  ------>  Go    |          |  CrocApp or  |
 | (TransferController)  (actor)   crocmobile    |          |  croc CLI    |
 |        ^                         + croc 11     |          +------^-------+
 |        |                            |         |                 |
 | Share extension (App Group)         |         |                 | (PAKE + AES-GCM,
 +--------|-----------------------------|---------+                 |     end to end)
          |                             v                           |
   other apps / Files          Relay (pool or own) <----------------+
                               Link server (Send as Link)
 Update channel: GitHub releases + appcast.xml  ------>  Direct (DMG) build only
 CI: GitHub Actions `release` environment  ------>  signed, notarized, attested assets
```

| Boundary | Crosses | What is trusted on the far side | Control |
|---|---|---|---|
| **SwiftUI to `CrocKit`** | Typed Swift calls | Nothing from the network; the layer above is the user | `CrocEngine` is the single caller of Go; `TransferController` the single caller of `CrocEngine` (`ARCHITECTURE.md`, "Layer diagram") |
| **`CrocKit` to Go (gomobile)** | Scalars and strings; file lists and progress as JSON; paths joined by `\n` | Go side trusts the joined path list | `CrocEngine.joinedPaths` refuses line breaks; Go `splitPaths` keeps names exact; malformed JSON becomes a failure (`DelegateBridge`) |
| **App to share extension, via App Group** | Staged files and `manifest.json`, which carries shared text or links in its `text` field. That text sits in the App Group container, unencrypted beyond the device's file protection, until the app offers it, on its next foreground or once no transfer is running and any older share is sent or discarded (the app deletes the batch then, before the user presses Send), so shared text can be a secret the user did not mean to keep on disk | The manifest is data, not trusted | `ShareInbox.refresh` re-checks the text cap (`ShareHandoff.maxTextBytes`, 1 MiB, also enforced by `ShareStager`) and never logs the text; it reads only directories named `batch-` and a UUID (`ShareHandoff.isValidBatchName`) and filters file names with `ReceivedName.isUnsafe`; the extension has only the App Group entitlement (and the sandbox on macOS) and no network |
| **Go engine to the network and filesystem** | Sockets, files, process-global `Chdir` | Everything on the wire | Common weaknesses countered |
| **Device to the other device** | Encrypted stream, direct or via relay | Only a device that proved knowledge of the code phrase; still treated as untrusted for names and sizes | PAKE, key confirmation, per-message AES-GCM; names and sizes validated on receipt (path traversal, injection, overflow and time-of-check rows of Common weaknesses countered) |
| **Device to relay or link server** | Ciphertext, plus metadata | Neither is trusted with plaintext | Relay password admission (the relay itself is not authenticated); link server gets ciphertext only (Relay and local network, Send as Link) |
| **Update channel** | `appcast.xml` and update archives | Not trusted until the EdDSA signature matches the key in the app | Sparkle 2, `SUPublicEDKey` (Build, update and release) |
| **CI to published assets** | Build, sign, notarize, attest | Runner is trusted only inside an approved `release` run | Build, update and release |

### Key agreement

Facts verified against the pinned croc 11 (exact version in `knowledge/what-is-croc.md`) and pake v3.2.2 source:

- **Key agreement:** PAKE2 (Boneh and Shoup) from `schollz/pake` v3.2.2, with fresh random secrets per session drawn uniformly from `crypto/rand`. CrocApp uses croc's default curve, P-384 (`crocCurve`, set to `pakekey.DefaultCurve` in `crocmobile/network.go`), and has no curve setting. A sender adopts the curve its receiver announces (`croc.go`), so a CLI receiver can still pick another curve that pake offers, including `siec`.
- **Post-quantum exchange:** croc 11.7.0 made `--pake auto` the default. The receiver offers SPAKE2 plus PQ support, and when both sides support it the sender selects a hybrid of CPace on P-384 and ML-KEM-1024 (`github.com/schollz/pqpake` v0.1.0, an implementation of IETF draft draft-vos-cfrg-pqpake-04 that calls itself experimental and unaudited). Otherwise both run SPAKE2 as above. When both sides support it, the hybrid replaces the SPAKE2 exchange (the receiver discards its SPAKE2 state, `src/pakekey/PQ.md`), and its classical half, CPace, runs inside the same pqpake library, so the whole key exchange then rests on that unaudited library, which its README calls research software with no constant-time guarantee. The code phrase still authenticates it. CrocApp uses `auto` and has no setting, and it cannot show which exchange ran (croc does not export it). `auto` is opportunistic by croc's design: an active attacker who controls the relay or the network can strip the PQ offer, and both sides fall back to SPAKE2, still authenticated by the code phrase. A passive recorder cannot force the fallback. Relays need no change for it.
- **Transfer key:** HKDF-SHA256 over the PAKE secret, the transcript and a fresh salt (`src/pakekey/pakekey.go:110`). Key confirmation uses HMAC-SHA256 compared with `hmac.Equal`. A device that does not know the code phrase fails here.
- **Data:** AES-256-GCM with a random nonce per message (`src/crypt/crypt.go`).
- **File-integrity hash:** `xxhash`, croc's default, which CrocApp does not let the user change. A receiver adopts the sender's hash, so a CLI sender can use md5, imohash or highway. It is an integrity check on the file, not a security control.

CrocApp implements none of this. It passes the code phrase and options to croc and shows the result.

### Relay and local network

The relay hop has its own handshake, separate from the end-to-end exchange. It is a PAKE keyed with a fixed public value (`weakKey` in croc's `src/tcp/tcp.go`, croc 11), not with the relay password. The client then sends the relay password (an outbound credential) encrypted under that session key, and the relay decrypts it and compares it. So the PAKE authenticates neither side, and any relay the device dials, including one at a spoofed address, learns the password. The relay sees the transfer's ciphertext only. The default relay password is croc's built-in value, which is public in croc's source and provides no secrecy; it gates the relay, not the data. With a custom relay, the user sets the password in Settings and it is held in the Keychain.

Local Network Only (`OnlyLocal`) keeps the connection on the local network. The engine is croc's relay-only build (`croc_no_tailcat`, set in `scripts/build-xcframework.sh`), so the relay and the LAN are the only data paths. There is no Tailcat, DERP or `tailcat.dev` path in the shipped binary, and no setting to turn one on. The trust badge names the configured route, not the path that carried the data.

### The local relay

Unless **Skip Local Network** is on, every send starts croc's own relay in the app's process, on ports 9009 to 9013 on every interface, so a receiver on the same network can connect directly. It lives only for that send, and it is the only time CrocApp accepts inbound connections. It is croc's relay code and sees ciphertext only, as any croc relay does (Relay and local network).
- croc runs each connection on goroutines it starts itself, which crocmobile's `recover` cannot reach, so a panic there quits the app. Before pake v3.2.1, a first handshake frame without curve points did that, before any password check, for anyone on the network who could reach the port. The pinned croc rejects the frame.
- Admission is the relay password in Settings, or croc's public default when none is set, so with the default anyone on the network can use it. The data stays end-to-end encrypted.

### App sandbox and entitlements

| Target | Entitlements | Why |
|---|---|---|
| macOS app (`app/CrocApp/CrocApp.entitlements`) | `app-sandbox`, `network.client`, `network.server`, `files.user-selected.read-write`, `files.downloads.read-write`, associated domain `applinks:crocapp.dev` | `network.server` is only for croc's per-send local relay listener; `downloads.read-write` is for the default output folder `~/Downloads/CrocApp` |
| iOS app (`app/CrocApp/CrocApp-iOS.entitlements`) | App Group `group.com.bakirgdev.CrocApp`, associated domain, multicast networking | Share extension handoff; universal links; local-network discovery |
| Direct (DMG) build (`app/CrocAppDirect/CrocAppDirect.entitlements`) | The macOS set plus two `temporary-exception.mach-lookup.global-name` entries for Sparkle's installer services (`-spks`, `-spki`) | Sandboxed Sparkle updates |
| Share extension, iOS (`app/CrocShare/CrocShare.entitlements`) | App Group only | Copies files into the group container; no network |
| Widgets extension (`app/CrocWidgets/*.entitlements`, copies of the share extension's) | App Group; `app-sandbox` on the Mac | Reads `last-transfer.json`: direction, outcome, item count, date and, only with the user's switch, one file name. Never a code phrase, link or key. The app deletes the file when Save Transfer History is off. No network |
| Share extension, macOS (`CrocShare-macOS.entitlements`, `CrocShareDirect.entitlements`) | `app-sandbox` and the team-prefixed App Group (macOS app and Direct carry the same group) | Copies the files and folders Finder shares into the group container; no network, no file entitlement (the system grants access to the shared items). On macOS, any process signed by team `HBSU359M33` can read the group container, so a staged file is as exposed as any file of the user until the app consumes it |

`ENABLE_APP_SANDBOX` and `ENABLE_HARDENED_RUNTIME` are set to `YES` on the app targets in `app/CrocApp.xcodeproj/project.pbxproj`. User-picked URLs are accessed through security-scoped bookmarks and released at the end of the transfer (`ARCHITECTURE.md`, "Platform split").

### Send as Link

- `crocmobile/store.go` uses croc's `storecrypto` (croc-store-v1): a 32-byte random key, HKDF subkeys, AES-GCM-encrypted chunks and manifest.
- The link server receives ciphertext and the transfer ID; the key stays in the link's `#` fragment.
- The link server origin must be `https`, or `http` on loopback only: enforced in Go (`validateStoreOrigin`, `store.go`), because App Transport Security does not cover Go sockets. The settings field asks that same check (`AppSettings.storedServerError` calls `EngineSetting.storeServer`), and `TransferLink` checks a received link again at parse time.
- **Copy Link** asks the system to keep the link on this device, off Universal Clipboard, and to drop it from the pasteboard after 5 minutes. On macOS the app does the dropping, so it only happens while the app is running and only if nothing else was copied since. How each platform does it: `knowledge/app-ui-architecture.md`, "Support helpers". Verified on hardware for 1.3.0 (#124): the link staying off Universal Clipboard and the iOS expiry. Not verified: clipboard managers skipping the copy (`knowledge/device-test-checklist.md`, "Clipboard").
- A receipt in the Keychain lets the sender revoke the link; anyone holding the whole link can decrypt until it expires or is revoked.

### Saved codes

A generated code lives for one transfer. A saved code is reused, so it is a standing secret, and the single-use property that limits a leaked code is gone. CrocApp offers saved codes anyway, because people who exchange files with the same peer often want a code they can reuse, and it makes the cost visible where the code is saved.

- **Exposure.** Anyone who learns a saved code, and connects to the relay before the intended peer, receives the next transfer sent under it (or sends to a receiver waiting on it). PAKE still stops anyone who lacks the code. It does not help against someone who has it. croc shows no peer identity beyond "someone knew the code". **Confirm on Both Sides** (`--ask`) makes a sender confirm each connection before files go, which is the mitigation for the sending direction. Receiving, **Auto-Accept Transfers** off keeps the preview, which the user can decline.
- **Control.** The warning is shown where a code is saved: in the editor and in the Settings section footer. Nothing is saved unless the user adds it. Every saved code is listed by name, and can be renamed or deleted, in Settings.
- **At rest.** The Keychain item uses `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and is not synchronizable (see Assets). Codes are drawn in the app's own window only (the editor), never in notifications, widgets, Live Activities, or the App Group. A transfer sent with a custom code, or received with a saved one, leaves no code hint in History at all (`HistoryDraft`, `TransferController`), not even the first word a generated code keeps.
- **Load failure.** If the Keychain cannot be read (for example before first unlock), `SavedCodes` reports the failure and blocks writes until a read succeeds, so a save cannot replace the stored list with an incomplete one.
- **Residual.** A saved code is readable by anyone using the unlocked app. The Keychain item is not behind a biometric prompt, for the same reason as the relay password: background transfers need it.

### Verification words

**Compare Verification Words** (`AppSettings.compareVerificationWords`, off by default) passes croc's `--confirm` (`EngineOptions.confirm`). Either side asking is enough, so a CLI peer's `--confirm` asks CrocApp too, whatever the setting says (`session.verifySAS` always supplies the callback). The mechanism is croc's, read from its source and run only by `scripts/verify-interop.sh` (scenario 17) and `scripts/verify-app-mac.sh` (scenario 14): two words, one even and one odd from the PGP word list, derived from the PAKE transcript and a fresh nonce from each side that each commits to before either reveals (`knowledge/what-is-croc.md`, "Verification words (SAS)").

- **What it does.** Both people see two words before any file metadata or data moves. Someone who knows the code and sits between the two devices (relay operator, on-path attacker, or a person who learned the code) runs one exchange with each device. The two sessions derive different words, so the people see different ones, unless the attacker's guess lands: **16 bits per attempt**, about 1 in 65,536, and each failed attempt is a transfer the two people see end in a mismatch. It is the one control that addresses the non-goal "someone who has the code phrase", for a person who really compares.
- **What it does not do.** It proves nothing about who the person is, only that the two devices ran one exchange. It protects nothing if the people compare the words over a channel the attacker controls (the transfer itself, or a chat the attacker reads and edits), or skip the comparison. A compromised device sees the words and the files. It is off by default, so a user who never turns it on, and a peer who never asks, gets none of it.
- **No trust is cached.** CrocApp stores no "verified peer". A reconnect derives new keys and asks again with new words (`TransferController` replaces `.verify(words)` with the new ones), and a saved code is not trusted any more for having been verified once.
- **Nothing answers it for the user.** Auto-Accept Transfers is croc's `NoPrompt`, which is file consent only, and `session.verifySAS` ignores it. The controller has no timer and no default. The words are never in a notification, the Dock badge, a widget or the Live Activity. The menu bar window, which is not glanceable, shows them to answer inline.
- **A mismatch ends the transfer** with `verifyRefused` here and `verifyDeclined` on the other device, before any file moved, and the app says someone else may have had the code and to start again with a new code. The copy for `verifyDeclined` claims nothing about what the other person said, because a cancel or a dropped connection while the words are shown produces it too.
- **Stored transfers are excluded.** A **Send as Link** upload has no second person to compare with, and croc refuses `--confirm` for it, so `EngineStart` never passes the option there.
- **A peer without support.** If this side asks and the peer's croc predates 11.6.8, the transfer fails with `verifyUnsupported` and the app offers to turn the setting off. A peer without `--confirm` and an old croc keeps working, and a CrocApp that does not ask shows the words only when the peer asks.

### Build, update and release

- **Signing:** the DMG app is signed with a Developer ID certificate, hardened runtime and timestamp; the app and the DMG are notarized and stapled (`.github/workflows/release.yml`, `web/docs/content/getting-started/verify-downloads.md`). App Store builds go through Apple's signing and review.
- **Updates (Direct build only):** Sparkle 2 over HTTPS (`SPARKLE_FEED_URL` build setting in `app/CrocApp.xcodeproj/project.pbxproj`, read by `SUFeedURL`). The app carries the EdDSA public key (`SUPublicEDKey`) and installs an update only if the signature matches. `release.yml` fails the run if the appcast entry lacks `sparkle:edSignature` (step "Write the signed appcast"). `SUEnableSystemProfiling` is `false` (`app/Config/CrocApp-Direct-Info.plist`). App Store builds contain no updater.
- **Provenance:** a GitHub build provenance attestation covers the DMG, the engine archive and `appcast.xml`, made after stapling (`actions/attest-build-provenance` in `release.yml`). Verification commands are in `web/docs/content/getting-started/verify-downloads.md`.
- **Pipeline hygiene:** third-party actions are pinned to commit SHAs; checkouts set `persist-credentials: false`; the release job runs in the `release` environment, which needs maintainer approval and allows only `main` and `v*` tags, and a `gate` job before it refuses a tag whose commit is not on `main` or has no successful `ci pass` check run; the signing material is removed from the runner at the end of the job. Dependabot covers GitHub Actions, Go modules and Swift packages (`.github/dependabot.yml`).

## Privacy

CrocApp has no account system and no analytics or advertising code. History is a local SwiftData store (`TransferRecord`, `app/CrocApp/Models/TransferHistory.swift`) holding up to 20 file names per record, counts, sizes, a code hint and status, never the full code phrase or file contents (`web/docs/content/guide/history.md`). The **Save Transfer History** setting (on by default) stops new records. Transfer names leave the History screen one way: Shortcuts and Siri can read them through the Find Transfers action (`HistoryEntityQuery`), which answers only while **Save Transfer History** is on; any shortcut the user runs, and anything it passes on, sees them. CrocApp adds nothing to the system search index. The action never carries a code phrase or code hint (`HistoryEntity`). The same holds for every glanceable surface (notifications, widgets, controls, the Live Activity, the menu bar and the Dock, Handoff): none shows a code phrase, a link (its `#` fragment is the key) or file contents, and a local notification (`TransferNotifier`) says only "Transfer complete", "Transfer failed" or that files wait for an answer, with the failure's title (which names no file). A notification can be read from a locked screen or by someone beside the Mac, so file names appear only after the user turns on **Show File Names in Notifications** (off by default), and then only the one name of a single file or a count, and the system hides the body when the user hides previews. The Dock badge shows a percent or "1". Notifications are posted to the system on the same device and go nowhere else (`knowledge/app-ui-architecture.md`, "System surfaces"). The Mac Services item **Send with CrocApp** reads only the selection the user hands it, stages it, and starts nothing; it takes at most 1 MiB of text. The servers the app can contact are listed in the [privacy policy](https://crocapp.dev/privacy/). The developer's relay (`relay.crocapp.dev`) is one of them when the user enters it as the custom relay, and as one of the relays croc's public pool lists. When the public pool is in use, the app also looks up that pool's DNS record once per transfer start (`relays.getcroc.com`), through the system resolver or, with a proxy set, through the proxy to the public DNS servers of Cloudflare, Google, Quad9, Comodo and Cisco OpenDNS. The developer's relay runs croc without `--debug` and with the container's logging driver set to `none` (`relay/compose.yml`), because croc (11.6.8 included) logs a failed admission reply at the default level, with an error that can name the client's address; client addresses stay in memory while a connection lasts. A second service beside it (`relay/status/`) counts the bytes the relay sends with an nftables counter that matches ports only, keeps one total per hour for 30 days and shows the sums on the status page; it never sees an address. Its HetrixTools API key can list, add and delete uptime monitors (any in the account, not only the status page's) and set the status page's monitors and text; it cannot change alerts, contact lists or account settings. The link page at `crocapp.dev/r/` makes no network request and sets a `no-referrer` policy. Every landing page (`web/landing/`) ships a `<meta http-equiv>` Content-Security-Policy with `default-src 'self'` and `connect-src 'self'`, so a page cannot call a third party even if script were injected (`knowledge/landing-page.md`, "Content-Security-Policy"). The pages load only their own files and keep only the theme choice in local storage. The linked status page (`status.crocapp.dev`) is the exception: HetrixTools runs it, so it sets its own session cookie and loads its own scripts, outside these controls.

## Design principles applied

Saltzer and Schroeder, with the evidence for each.

| Principle | How it shows up |
|---|---|
| Economy of mechanism | CrocApp implements no cryptography and does not fork croc. One bridge (`crocmobile/`), one Swift caller (`CrocEngine`), one state machine (`TransferController`). |
| Fail-safe defaults | Auto-accept off. Receive defaults to Keep Both; an unknown policy string never overwrites (`PolicyKeepBoth`, `parsePolicy`). A question croc asks after an accept gets yes only for the offer the user accepted (`session.prompt`, `crocmobile/session.go`). Link server must be `https`. |
| Complete mediation | Every incoming file list is checked on arrival (`ReceivedName.isUnsafe` in `TransferController`); Accept is disabled when a name is blocked (`IncomingRequestView`), and under auto-accept the transfer is cancelled. The share extension manifest is re-validated on read: the batch name by `ShareHandoff.isValidBatchName`, each file name by `ReceivedName.isUnsafe`. |
| Open design | croc and CrocApp are open source; no secret algorithm. The only secrets are keys and passwords. |
| Separation of privilege | Releases need a maintainer approval of the `release` environment. Update signing (Sparkle EdDSA key) and app signing (Developer ID identity) are separate keys. |
| Least privilege | App sandbox; only the file-access and network entitlements listed in "App sandbox and entitlements"; share extension has no network; secrets in the data-protection Keychain (`kSecUseDataProtectionKeychain`, so macOS too) with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and never synchronizable, not in `UserDefaults`; workflow `permissions` scoped per job. |
| Least common mechanism | One transfer at a time (`activeMu`), because croc mutates process-global state (`Chdir` and stdout). Network globals are restored on error and panic (`TestNetworkGlobalsRestoredAfterPanic`). |
| Psychological acceptability | A receive shows the file list and waits for the user. The trust badge names the route. Blocked names show a reason instead of failing silently. |
| Compromise recording | Build provenance attestations, notarization, signed updates; Send as Link receipts allow revoke. |

## Common weaknesses countered

| Weakness (CWE) | Countermeasure | Where | Pinned by |
|---|---|---|---|
| **Path traversal in received names** (CWE-22) | Names with an absolute path, `..` component, backslash, NUL or control character block the transfer. The check reads Unicode scalars, so a combining mark after `/` or `\` cannot hide the separator. croc applies its own receive-path policy as well (it refuses, for example, a name with a trailing space) | `app/Shared/ReceivedName.swift`, `TransferController` | `ReceivedNameTests` |
| **Spoofed names in the accept sheet** (CWE-451) | Names with a bidirectional control (U+202E turns `invoice<U+202E>fdp.exe` into what reads as `invoiceexe.pdf`) or a line or paragraph separator block the transfer, like an unsafe path. Every bidi control is blocked, including the LRM, RLM and ALM marks (deliberate: a leading RLM makes `pdf.exe` read as `exe.pdf`). Other format characters stay allowed because real names need them (the joiner in emoji sequences, the non-joiner in Persian and Indic names, tag characters in subdivision flags). A name is drawn and recorded in its shown form: each such scalar is written as its code point (`ReceivedName.shown`), in the accept sheet, the progress line (main screen and menu bar), the result list, the history record and the Find Transfers action. The Live Activity shows no unsafe name at all (the file name is blanked), because Auto-Accept can start progress ticks before the cancel lands. A record an earlier build wrote still holds the raw name | `app/Shared/ReceivedName.swift`, `TransferController` | `ReceivedNameTests` |
| **Argument and command injection through names** (CWE-88, CWE-74) | A name with a line break cannot become extra send paths: refused in Swift before the join and split exactly in Go. `*` in a name is escaped so croc's glob sends only that file | `CrocEngine.joinedPaths`; `splitPaths`, `sendFilesInfo` in `crocmobile/` | `SendPathValidationTests`, `TestSplitPathsKeepsNamesExact`, `TestSendFilesInfoTakesPathsLiterally`, `FuzzSplitPaths` |
| **Integer overflow and wraparound** (CWE-190) | Declared sizes and sums are clamped to 1 PiB before they reach Swift; `relayPorts` checks the range without overflow | `addReported`, `maxReportedBytes` in `session.go`; `relayPorts` in `network.go` | `TestProgressSnapshotCapsDeclaredSizes`, `TestFileListJSONCapsDeclaredSizes`, the `relayPorts` tests in `network_test.go` |
| **Time-of-check changes after consent** (CWE-367 style) | After an accepted receive, a reconnecting sender cannot get a new file list accepted: croc asks again, and only the accepted offer (same names, sizes, modes, symlink targets, archive flags and known hashes; a Keep Both rename only under Keep Both) gets yes; any other ends the receive. Auto-accept never answers yes to a sender's `--ask`. Replace also replaces existing files inside a received zipped folder, whose members the receive sheet does not list | `prompt`, `sameOffer` in `session.go` | `TestPromptReaskAfterReconnect`, `TestPromptAutoAccept`, `TestReconnectAfterAccept` |
| **Missing authentication** (CWE-306) | The code phrase gates the exchange (PAKE); the relay password admits a device to the relay (the relay itself is not authenticated); the receiver confirms the file list | croc (Key agreement, Relay and local network); `IncomingRequestView` | Interop harnesses (`scripts/verify-interop.sh`) |
| **Unrestricted resource use** (CWE-400) | One transfer at a time; stored sends capped by file count and size before anything is sent; reported sizes clamped; History capped per record and in total (`knowledge/app-ui-architecture.md`, "History"); the share extension activates for at most 25 files, images or movies of each type. No cap on total received size is added by CrocApp | `store.go` limits; `TransferHistory.swift`; `app/Config/CrocShare-Info.plist` | `TestStoreSendLimitsFailBeforeUpload`, `TestStoreSendOversizeFailsBeforeHashing` |
| **Cleartext storage and exposure of credentials** (CWE-312, CWE-532) | Relay password, proxy credentials and Send as Link receipts live in the Keychain, on this device only (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, never synchronizable), so a backup restored to another device does not carry them (an item an earlier build wrote keeps its old class until its next write); Keychain failures log the `OSStatus` only; a Keychain read that fails (before first unlock) blocks writes to the saved codes and the Send as Link receipts instead of reading as empty, so it never overwrites them; a relay password or proxy whose Keychain write fails shows an error under its field instead of seeming saved, and the error never names the value; proxy validation errors never quote the value; History keeps a code hint, never the full code. | `KeychainStore.swift`, `AppSettings.swift`, `StoredTransferVault.swift`, `network.go` | `AppSettingsPersistenceTests`, `AppSettingsAdvancedTests`, `StoredTransferVaultTests`, `FuzzProxyURL`. The accessibility class is not pinned: a real Keychain needs a signed build, and CI builds unsigned |
| **Weak or broken cryptography** (CWE-327) | No custom cryptography. AES-256-GCM, HKDF-SHA256, HMAC-SHA256 and PAKE2 come from croc and pake; `crypto/rand` for secrets. The integrity hash is not used for security | croc 11, pake v3.2.2 | Not tested by CrocApp; relies on upstream |
| **Insecure transport for link server** (CWE-319) | `https` required, `http` allowed on loopback only; checked in Go (the settings field asks it) and again in Swift for a received link | `validateStoreOrigin`; `TransferLink`; `AppSettings.storedServerError` | `TestValidateSetting`, `SettingsValidationTests`, `TransferLinkTests`, `TestStoreReceiveRejectsBadLinks` |
| **Panic or crash from untrusted input** (CWE-248, CWE-476) | Exported Go entry points recover and report an error; delegate callbacks survive a panicking delegate; malformed JSON from the bridge becomes a failure event. Goroutines croc starts are out of reach and rely on croc: the per-send local relay's handshake rejects malformed frames in the pinned croc 11 (The local relay) | `crocmobile.go`, `store.go`, `DelegateBridge.swift` | `TestStoreCallbacksSurviveAPanickingDelegate`, `TestReportPanicPayloadIsOther`, `TestNetworkGlobalsRestoredAfterPanic`, `DelegateBridgeTests` |
| **Update fetched without integrity check** (CWE-494) | Sparkle EdDSA verification over an HTTPS feed; release job fails without `sparkle:edSignature`; notarization; attestations | Build, update and release | `verify-downloads` steps; CI release rehearsal |
| **Vulnerable and outdated components** (CWE-1104) | `govulncheck`, `go vet`, `go test -race`, `golangci-lint` on every Go change (`.github/workflows/reusable-go.yml`); weekly 30 s run of each Go fuzz target (`go-weekly.yml`); CodeQL default setup; secret scanning with push protection; Dependabot | `.github/` | CI |
| **Unsafe handling of untrusted staged files** (CWE-73) | Share extension copies files with a unique batch directory per share (`batch-` and a UUID, from `ShareHandoff.makeBatchName`) and never reads payload into memory. The app reads only real directories whose name passes `ShareHandoff.isValidBatchName` (a symlinked batch directory is skipped) and re-validates each file name with `ReceivedName.isUnsafe`. The extension stages a file whose name `ReceivedName` rejects as `shared-file` (`ShareHandoff.stagedName`) | `ShareStager.swift`, `ShareInbox.swift`, `app/Shared/ShareHandoff.swift` | `ShareInboxTests`, `ShareStagingRulesTests` |

The path traversal, injection, overflow and time-of-check rows cover glob `*` in names, line breaks and text-direction controls in names, trailing-space names, a reconnect swapping the file list after accept, and impossible declared sizes. Receive does not overwrite existing files by default.

### Send staging

Photos, dropped and pasted images are copied into `SendStaging` under the temporary directory (`app-ui-architecture.md`, "Support helpers"). The folder is deleted by path, so the delete is the sensitive step. `SendStaging.discard` resolves the staging root once and builds the delete target from it plus the one slot name the caller's path carries, never from the caller's path. It refuses a symlink in the slot's place, and it needs a slot with an item below it, so a path that merely looks staged cannot remove the root, a sibling folder or a symlink's target. The check and the delete share one function, so what passes the check is exactly what is deleted. `SendStagingTests` covers a symlinked slot, a path outside the root, `..` segments and the root itself.

## Residual risks and accepted issues

| Risk | Status |
|---|---|
| No third-party audit of croc or CrocApp | Open. Stated on every surface that discusses security at length. |
| Protocol-level weaknesses in croc, PAKE or the relay design | Upstream scope (`SECURITY.md`). CrocApp tracks croc releases (`knowledge/croc-upgrade-playbook.md`). |
| croc prints the code phrase, and a non-default relay password, to stderr on every send | Accepted. Nothing in the app captures stderr; a Finder, Dock or Home Screen launch connects it to `/dev/null` (strong inference, not measured on a device). A harness or Xcode debug session does capture it. |
| `release.yml` passes the signing `.p12` and keychain passwords on `security` argv | Accepted for a single-tenant runner. Do not run on a shared runner. |
| Secrets that earlier Mac builds wrote to the login keychain are no longer read or deleted by CrocApp | Accepted, no migration (no release had shipped when this was decided). Not a new exposure: the items keep the access control they were created with. Removal by hand: Keychain Access, search for `com.bakirgdev.CrocApp` (`web/docs/content/uninstall.md`). |
| One maintainer approves releases, so there is no second reviewer on the `release` environment | Accepted. Disclosed in `SECURITY.md`, and `RELEASING.md` describes the approval gate. |
| Compromise of the Sparkle EdDSA private key or the `release` secrets | Would allow signed malicious updates or releases. Mitigation is limited to approval gating and attestation, which a compromised pipeline could also satisfy. |
| A sender can offer a very large total size; CrocApp adds no disk quota | The accept sheet shows the file list; the user decides. |
| `poll()` reads croc client fields without synchronization | Worst case is a wrong progress number; bounds-checked. Fixed only when croc exports a synchronized progress snapshot (`knowledge/croc-upgrade-playbook.md`, "Waiting on croc"). |
| The relay pool is an unsigned DNS record, and the lookup tells the DNS resolver (or the proxy, and the public DNS servers of Cloudflare, Google, Quad9, Comodo and Cisco OpenDNS, when a SOCKS5 or HTTP proxy is set) that the device is about to use croc's public relays | Accepted. It runs only when the public pool is in use, and not for a custom relay, **Local Network Only** or a sender IP. A forged answer can steer a transfer to a relay the attacker runs, which sees only what any relay sees (Relay operator row); a lookup failure falls back to croc's frozen four. croc validates the record's format only. croc keeps every address it has ever seen (up to 128) in `relay-directory.json`, never expires them, and keeps them on the fallback path too, so one forged answer (a hostile Wi-Fi network's DNS, say) leaves the attacker's `host:port` addresses as receive candidates for later transfers. Any host is accepted, a LAN or loopback address included. Each is contacted with the device's IP address and the room hash, and adds 3 s to a failing receive. Authentication still needs the code phrase, so such a relay can delay or drop a transfer, not read it. |
| An active attacker strips croc 11.7's post-quantum offer, so both sides run SPAKE2 | Accepted; it is croc's `auto` design. The exchange is still authenticated by the code phrase. |
| `golang.org/x/crypto` GO-2026-5932 (`openpgp`) with no fixed version | Not imported or called (`govulncheck`); `crocmobile/osv-scanner.toml` holds the reason. |
| Metadata (IP, timing, volume) visible to relay and network | Accepted (Non-goals). |
| The trust badge names the configured route, not the path used | Accepted; the claim that the relay sees ciphertext holds on every path. |
| Entitlement exceptions: `network.server`, Sparkle mach-lookup (Direct build) | Each has a stated reason (App sandbox and entitlements). |

## Keeping this current

Follow `AGENTS.md`. Update this file in the same pull request when any of these change:

- the croc or pake version, curve defaults, or the Send as Link format;
- an entitlement, the App Group, the share extension's inputs, or the sandbox settings;
- where secrets are stored;
- the release workflow: signing, notarization, attestation, Sparkle keys or feed;
- a new weakness class gets a fix: add a row to Common weaknesses countered with its test.

Docs rules are in [`AGENTS.md`](AGENTS.md). Related: [`SECURITY.md`](../SECURITY.md), [`ARCHITECTURE.md`](ARCHITECTURE.md), `web/docs/content/security-and-privacy.md`, `web/docs/content/getting-started/verify-downloads.md`.
