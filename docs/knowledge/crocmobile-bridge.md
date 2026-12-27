# crocmobile / CrocKit engine bridge

The engine contract between Go and Swift, and the croc behaviours it has to work around. UI side: `app-ui-architecture.md`. Terms: `../GLOSSARY.md`.

## Layers

```
croc 11 (go.mod pin) → crocmobile/ (Go wrapper) → gomobile bind →
CrocKit/Croc.xcframework (gitignored, scripts/build-xcframework.sh) →
CrocKit Swift package (CrocEngine actor, AsyncStream<TransferEvent>) → app
```

The app sees `CrocEngine` through the `TransferEngine` protocol (`CrocKit/Sources/CrocKit/CrocEngine.swift`), so its tests can drive `TransferController` with a fake. A fake has to keep the part of the contract the controller relies on, which the protocol's doc comment lists.

## gobind surface (naming)

- The xcframework is `Croc.xcframework`. The framework module is `Croc` (from the `-o` basename), so Swift writes `import Croc`.
- The ObjC symbol prefix is `Crocmobile` (from the Go package name): `CrocmobileOptions`, `CrocmobileTransfer`, `CrocmobileStartSend` and `CrocmobileStartReceive` (both take an `NSError**`). The protocol `CrocmobileDelegate` becomes `CrocmobileDelegateProtocol` in Swift.
- gobind type rules: no `[]string`, no unsigned types, no struct slices. Paths are newline-joined, ports are comma-joined, structured payloads are JSON strings.
- Delegate callbacks arrive on Go threads. `DelegateBridge` only yields into the `AsyncStream`; consumers hop to the main actor.

## Event and JSON contract

Go side: `crocmobile/session.go`. Swift side: `CrocKit/Sources/CrocKit/Models.swift`.

| Event | Payload |
|---|---|
| fileList | `{"files":[{"name","size"}],"emptyFolders","totalSize","text"}` |
| verify | `{"words":["w1","w2"]}` (see "Verification words") |
| progress | `{"currentFile","totalFiles","fileName","fileSent","fileSize","bytesFinished","totalSize","step"}` |
| summary (`done`) | `{"success","files","totalSize"}` |
| error | `{"code","message"}` (see "Failure codes") |
| stored receipt | `{"id","origin","uploadToken","link","expiresAt","downloads"}` (see "Stored transfers") |

Rules that follow from the payloads:

- `step` is `waiting`, `connected` or `transferring`. A stored upload also reports `preparing` while it hashes files.
- `fileSent` counts bytes of the current file only, because croc resets `TotalSent` for each single file. During a bundle the current file is inferred from the byte count (see "Small-file bundles").
- `bytesFinished + fileSent` never passes `totalSize`.
- An undecodable `done` summary becomes a `.failed` event (code `other`, message `malformed done payload`) and finishes the stream.
- `text` is true for a text transfer. Its one file is croc's `croc-stdin-*` placeholder, which croc creates empty in the receive folder before the offer reaches the app (`processSenderInfo`, `utils.RandomFileName`), so it is no name to show or to scan for a conflict. croc sets `SendingText` a moment after it fills the list, so a receiver's list waits for croc's accept question, which croc asks after setting it (and asks under AutoAccept too, because `Prompt` is set): `prompt` records the flag there and `poll` sends the list only then. The file name is never consulted, so a real file named `croc-stdin-*` stays a file. A stored list always sends `false`.
- An undecodable `verify` payload, or one without two words, becomes a `.failed` event (code `other`) and finishes the stream, like a `fileList`: nobody could answer it.
- An undecodable `progress` payload is dropped silently. Progress is advisory and the next tick retries.
- A transfer under about 100 ms can deliver `done` with no `connected`, `progress` or `fileList` event. The UI keys off `done` and `failed` only.

### Progress cadence

- `poll()` samples at 10 Hz but emits only when a field changed. Idle stretches stay quiet, notably an unanswered accept question where nothing moves.
- The schema is unchanged, and no consumer may treat a tick as a heartbeat.
- A tick must never overwrite a consumer's prompt state: croc waits in `Options.Prompt` until `Respond`.

### Respond

`Respond(accept bool, policy string)` records the user's answer and returns at once.

- `policy` is `PolicyKeepBoth` (`"keepBoth"`) or `PolicyReplace` (`"replace"`). It is read only on a receive accept. Swift mirrors the strings as `FilePolicy` (a CrocKit test pins them to the generated `CrocmobilePolicyKeepBoth` and `CrocmobilePolicyReplace`) and `CrocEngine.respond(_:accept:policy:)`, which takes the transfer's ID and ignores a stale one, as `cancel(_:)` does.
- Only the first answer counts (`session.answered`); a second, such as a double tap, is dropped. It may come before croc asks: the app shows the send confirm on `connected`, ahead of croc's question.
- croc asks through `Options.Prompt` (`session.prompt`), which waits for that answer or the end of the transfer's context. With it set, croc reads no stdin. "Ask (both sides confirm)" and "File policy" say how each question is answered.

### Verification words

`Options.Confirm` maps to croc's `Options.Confirm` (`--confirm`). `newSession` always sets croc's `VerifySAS` to `session.verifySAS`, whatever `Confirm` is: a peer's `--confirm` asks this side too, and croc refuses a transfer when no verifier is set (`what-is-croc.md`, "Verification words (SAS)").

- `verifySAS` sends `OnVerify` with the two words and waits for `Transfer.Verify(match)` or the end of croc's context (`false, ctx.Err()`). `AutoAccept` never answers it: croc's `NoPrompt` is file consent only.
- Each call is its own comparison with its own answer channel (`session.verifyAnswer`), apart from `Respond`'s single-shot answer, which the sender's Ask already uses. croc asks again with new words after a reconnect. A `Verify` with no comparison pending is dropped, so a late tap never answers the next one.
- A delegate that panics in `OnVerify` refuses the comparison: nobody saw the words.
- Stored transfers ignore `Confirm` (croc refuses `--confirm` for them). `Options.Letters` makes a generated send code three groups of eight letters (`codephrase.GenerateLetters`, or `GenerateLettersForRelay` on the public pool); a custom code and stored transfers ignore it.

## Failure codes

`OnError` receives `{"code","message"}` JSON (`crocmobile/errors.go`). `StartSend` and `StartReceive` errors carry the same JSON as their text, because gobind exposes only the text (as `NSError.localizedDescription`). CrocKit decodes both into `EngineFailure`.

- `code` is one of `peerVersion`, `relayUnreachable`, `noPublicRelay`, `declined`, `refused`, `roomFull`, `badPassword`, `wrongCode`, `cancelled`, `connectionLost`, `storeLimit`, `storeExpired`, `invalidSetting`, `transferActive`, `engineStuck`, `joinedEarly`, `textTooLong`, `nothingToSend`, `verifyRefused`, `verifyDeclined`, `verifyUnsupported`, `verifyFailed`, `other`. `TestFailureCodesMatchSwift` reads `EngineFailure.Code` from `Models.swift` and fails when the two sets differ (`invalidFileName` is Swift-only).
- An unknown code, or a payload that is not JSON, decodes as `other` with the raw text.
- `message` is croc's text and is for logs only. The UI maps wording from the code.
- A recovered panic reports `other`, except one in `Cancel`, `Respond` or `Verify`: the transfer still runs and `run` owns its single final event, so that panic is only logged (`logRecovered`).
- `invalidFileName` is set by CrocKit, never by the engine: `CrocEngine` refuses a send path with a line break before the start, because the Go side splits the path list on `\n`.

How `classify` picks a code:

| Code | Trigger |
|---|---|
| `peerVersion` | text `unsupported PAKE protocol version`. A receive gets it only on a custom relay or with a sender IP: on the public pool a croc v10 sender hangs up on the receive's candidate probe, the same EOF as a sender with another code, so it reports `wrongCode` (croc 11.7 has no way to tell them apart; `verify-interop.sh` scenario 10 gives the receiver the relay as a custom one) |
| `declined` | the peer's `peer error: refusing files`. A peer's cancel looks the same on the wire. |
| `refused` | this side's `refused files` (the accept question answered no) before the user accepted |
| `cancelled` | `errors.Is(err, context.Canceled)`. croc returns the context error unwrapped. |
| `roomFull` | `room full`, and the control connection's `relay admission rejected` |
| `badPassword` | the relay rejected the relay password (`bad password`), not the code phrase |
| `wrongCode` | peers met with different codes: `password mismatch` (sender), `could not secure channel` (receiver), `pake not successful`, `message authentication failed`. croc 11.6.8 reports the receiver's side as `transfer disconnected` (its control reader cancels the attempt before the loop maps the error), so `run` maps a disconnect before the channel was secured back to `wrongCode` (`unsecuredDrop`). After verification words were shown it maps to `verifyDeclined` instead. With LAN on, a receiver that meets the sender through the relay sends an address request encrypted with its code; a sender with another code cannot decrypt it and closes the connection, so the receiver reads `local discovery failed: EOF`, which `classify` maps here (`errors_test.go`, "wrong code in the same room, LAN on"). On the public pool a receive that tries relay candidates reports `could not authenticate a sender` with `io.EOF` (a sender with another code closed the connection) as `wrongCode` |
| `verifyRefused` | this side said the verification words differ: `SAS verification refused` |
| `verifyDeclined` | the peer said they differ: `peer refused SAS verification`, or the connection closed while the words were shown and before the channel was secured: over a real relay the close can arrive before croc's refusal message, as `transfer disconnected` on a receiver and a bare `EOF` on a sender (`unsecuredDrop`). Matched before `verifyRefused` and before `cancelled` |
| `verifyUnsupported` | this side asked and the peer's croc cannot compare words: `--confirm requires SAS support` |
| `verifyFailed` | the exchange broke: `SAS commitment mismatch`, `SAS initialization/reveal timed out`, an unexpected or out-of-order SAS message, or an `OnVerify` delegate panic |
| `relayUnreachable` | `croc.ErrRelayConnection`, `croc.ErrDERPConnection`, `tcp.ErrAdmissionLimited`, rate limiting, dial and DNS failures |
| `connectionLost` | unexpected EOF, reset, broken pipe, `transfer disconnected`, and this side's `refused files` after the user accepted (see "File policy") |
| `joinedEarly` | text `local discovery failed` with `i/o timeout`: a receiver that waited 5 s for the sender (see "Start order: sender first"). It is matched before the plain `i/o timeout` of `relayUnreachable`. On the public pool the text is `could not authenticate a sender` with `net.ErrClosed`: the code's relay had no sender for 3 s and no other candidate had one either |
| `textTooLong` | receiver only: croc's `text transfer size must be between 1 byte and 1 MiB` (`validateSendingTextOffer`, limit `maxTextTransferBytes`). The sender's croc reports `refusing files`, so it shows `declined` |
| `noPublicRelay` | this package's own `codedError`, raised by `generatePublicCode`. A start cancelled during the probe reports `cancelled` instead |
| `transferActive` | this package's own `codedError`: a start while another transfer holds `activeMu`. CrocKit throws `CrocEngineError.transferActive` for it |
| `engineStuck` | this package's own `codedError`: the cancel watchdog's terminal event, and every start while a stuck session holds `activeMu` (see "Cancel and teardown") |
| `storeLimit`, `storeExpired` | stored-transfer HTTP refusals (see "Stored transfers") |
| `invalidSetting` | an Advanced option failed validation, or `ValidateSetting` refused a link server (see "Validating a setting") |

Notes:

- Order matters in `classify`: a peer's refusal also cancels croc's context, and a bad relay password is reported as `could not connect to`.
- croc exports sentinels for relay failures only, so the rest is matched on croc 11 text. `errors_test.go` pins the live ones against real croc clients and an in-process relay.
- A local `Cancel()` during the accept question cancels the context `session.prompt` waits on, and croc returns that context error (`processSenderInfo` in `croc.go`). By reading the source that failure is `cancelled`, not `refused`. Not verified live.

## Stored transfers

Code: `crocmobile/store.go`. They wrap croc v11's `storeclient`.

- API: `StartStoreSend(paths, *StoreOptions, Delegate)`, `StartStoreReceive(link, outDir, *StoreOptions, Delegate)` and the blocking `RevokeStored(origin, id, token, *StoreOptions)`. For receive and revoke, `StoreOptions` carries only the proxies.
- A stored transfer uses the same `Transfer` handle and `activeMu` as a live one, but no cwd or stdout.
- A send ends with `OnStored(receiptJSON)` then `OnDone`. The receipt is the only copy of the revoke token and of the key inside `link`, so the app keeps it in the Keychain. `expiresAt` is RFC 3339 UTC.
- A receive reads the manifest without claiming it, raises `OnFileList` (same payload as a live receive) and waits for `Respond`. A decline ends with `refused` and leaves the transfer unclaimed.
- `RevokeStored` takes no lock and treats HTTP 404 and 410 as success. It passes a zero key: `storeclient` validates a whole share, and revoke authenticates by token only (the croc CLI does the same).
- `storeclient`'s callbacks run on its worker goroutines, so each is wrapped in a recover.

Conflicts on receive:

- The receive passes `storeclient.ReceiveOptions{Overwrite: true}`, so each file goes in with a rename that replaces whatever exists, and Replace needs no work. Without it, croc refuses an existing name and installs a new file with a hard link (`receivefs.PublishNew`), which exFAT and FAT volumes refuse (`operation not supported`; croc 11.7.4 and later fall back to an exclusive rename or a copy on macOS, so the rename install stays the one that is the same everywhere).
- Keep Both is settled before the download, by renaming manifest entries to `name (1).ext` (`keepBothNames`). The names are local: the server and the chunk encryption never see them. A name this transfer already installed in an interrupted download (`storeclient.InstalledFiles`) keeps its name, so the download resumes.
- A failed or cancelled receive leaves `storeclient`'s resume state (`.croc-store-<id>.json` and `.<name>.croc-<id>.part`) in `outDir`. That is the only way back in within the server's 30-minute claim lock.
- `InstalledFiles` reads the resume state only for an unchanged manifest. So when the first attempt's Keep Both renamed a file, the resume starts fresh state and a new claim, and the lock refuses it until it expires. `TestStoreReceiveKeepBothResumes` covers the unrenamed case.

Limits and error mapping:

- `StartStoreSend` refuses more than 100 files or more than 1 GiB before hashing (`storeLimit`). These match croc's store defaults, so a server with lower limits still refuses at upload time.
- It also refuses more than 100 downloads. That cap is crocmobile's own: the croc store default is 1 download.
- Server refusals map in `storeHTTPCode`: 404 and 410 give `storeExpired`; 413, 429, 507 and 400 with "declaration" in the message give `storeLimit`.
- Network failures reuse `relayUnreachable`, so the app words that copy by context.

## Engine behavior invariants

- One transfer at a time. A start while another transfer holds `activeMu` fails with `transferActive`, and CrocKit throws `CrocEngineError.transferActive`.
- A start made once the previous transfer's terminal event has arrived succeeds, with no retry:
  - Go frees `activeMu` after it restores every process global and before `OnDone` or `OnError` (`run` in `session.go`, `runStore` in `store.go`). Each transfer has its own delegate, so the last event of one cannot reach the next.
  - `DelegateBridge` records the terminal call (`hasEnded`). `CrocEngine` frees its slot on it instead of waiting for `onTermination`'s task. A stream finished early on a malformed payload does not count, because its Go session still runs.
  - `TestStartFromTheTerminalEventGetsTheEngine` (a start from inside `OnError`) and `crockit-verify twice` prove it.
- A receiver must set `outDir`, and the receive runs with the cwd changed into it. croc's `Options.OutDir` (11.6.7) does not replace that `os.Chdir`: a text receive reserves its file name with `utils.RandomFileName`, which creates an empty `croc-stdin-*` in the process cwd, not in `OutDir`. Without the `chdir` that leaks a file per text receive, and on iOS (cwd `/`) fails it. A sender sets `workDir` to a writable temp directory (the Go side reads it only on a send): its text and zip temp files go there (the iOS cwd is `/`), and the app points `$TMPDIR` at the same directory once at launch for croc's bundle spool (see "Small-file bundles").
- `os.Chdir` restore failures are logged (`restoreWD` in `session.go`), and an `os.Getwd` failure fails the start.
- `Quiet` stays false, because `Quiet = true` replaces `os.Stderr` process-wide with `/dev/null`. croc's progress bar noise on stderr is accepted.

### Cancel and teardown

- Abandoning the event stream cancels the Go session (`onTermination`).
- `Cancel()` cancels the context, which also ends a question `session.prompt` is waiting on.

A start is cancellable before it returns:

- `startSession` creates the session's context before its slow setup, and `CancelStart()` (`CrocmobileCancelStart`) cancels it while `StartSend` or `StartReceive` has not returned. The same context then carries the transfer, so a cancel that lands late in setup is not lost.
- The setup step that matters is the generated-code relay probe: `generatePublicCode` runs on that context, so a cancel ends it at once and the start fails with `cancelled` instead of waiting up to 1 s (`publicrelay.ProbeTimeout`).
- `CancelStart` is process-wide, not tied to a transfer, because there is no `Transfer` yet. CrocKit calls it from the task-cancellation handler of its start, which runs one at a time on the `CrocEngine` actor. `TransferController` cancels the task awaiting the start when **Cancel** is tapped before it has an ID.

The cancel watchdog (`watchCancel`, `session.go`):

- A cancel arms it. If croc's call has not returned 15 s later (`stuckAfter`), the delegate gets `engineStuck` as its terminal event and the session is marked stuck. Every later start then fails at once with `engineStuck`.
- The lock stays held. Forcing it open would let a new session change the cwd and stdout under a croc that still runs. Only a relaunch frees it.
- A session sends one terminal event (`session.terminal`). If croc returns after all, `run` clears the mark and frees the lock without a second event.
- Why 15 s: croc 11's dials and reads follow its context, its reconnect backoff is capped at 5 s, and `run`'s own teardown wait (the poller join) is bounded at 2 s.

### Ask (both sides confirm)

- `Options.Ask` is exposed. croc asks a sender with Ask (`QuestionSend`) on every file request; it turns small-file bundles off under Ask, so that is once per file.
- The first question waits for `Respond`. Later ones from the same receiver (`Question.Name`, its machine ID), after a reconnect too, get the same answer; another machine gets no.
- A decline answers no, and croc sends the receiver `refusing files`.

### File policy

What a receive does with a file whose name is taken: `keepBoth` or `replace` (`filePolicy`, `session.go`).

- `buildCrocOptions` always hands croc exactly one of `Rename` and `Overwrite`. Neither set, both set, or an unknown policy string all mean keep both (Rename wins).
- croc's third state (both false) is never passed: croc would ask about each existing file.
- A file that already exists with identical content is left as is under either policy (croc counts it unchanged).
- Keep Both names come from `utils.UnusedFilename`: `name (1).ext`, `name (2).ext`.

How `session.prompt` answers a receive:

- On accept it sets the policy on the live `croc.Client` before it answers yes, because croc reads `Rename` and `Overwrite` only once the accept question has its answer.
- croc asks `QuestionOverwrite` where it ignores both flags: once per existing member when it unzips a zipped-folder receive, and before an empty folder replaces a non-empty one. The policy answers each (Replace yes, Keep Both no), however many there are. So Replace also replaces existing files inside a received zipped folder, members the receive sheet never listed (it shows only the `.zip`), and Keep Both keeps them (croc skips the member). `verify-interop.sh` scenario 12 covers both.
- Under `AutoAccept` croc asks the accept question without requiring an answer (`Question.Required` false), and the answer is yes. When the remote sender ran `--ask`, croc requires an answer. Nobody is shown the offer under `AutoAccept`, so it is no, and the app explains why (`app-ui-architecture.md`, "Code `refused` under auto-accept is not a peer decline"). `verify-interop.sh` scenario 12 checks the refusal.

Reconnects after an accept (#226):

- croc v11 asks the accept question again after each reconnect, on the file list the sender offers again. After a manual accept the answer is yes only for the accepted offer (`sameOffer`): the same sender machine and empty-folder count, and per file the same folder, name, size, mode, symlink target and archive flag (`TempFile`, which makes croc extract it), and the same hash when both carry one (the sender may still have been hashing at the first ask).
- Under Keep Both, a file croc finished under a Keep Both name comes back under that name (`restoreBundleDestinations` in `bundle.go`), so `name (2).ext` matches `name.ext` (`keptName`). Under Replace croc renames nothing, so the names must be equal: a `(n)` name there is another file, which Replace would overwrite.
- A changed offer gets no: croc refuses the files and the peer gets `refusing files`. On a receive, `run` reports that as `connectionLost`, not `refused`, because the user accepted (`session.offer`), so the refusal came from a reconnect. A sender keeps its refusal codes (`TestRunRefusalAfterAccept`).
- A text receive never resumes: croc gives the text file a new random name on every offer (`processSenderInfo` in `croc.go`) before it asks, so the re-ask never matches and the receive ends as `connectionLost`.
- `TestReconnectAfterAccept` (`reconnect_test.go`) drops the receiver's relay control connection mid-transfer, after a manual accept and under `AutoAccept`. Both resume and complete with identical bytes.

### Options that Swift wires

- `crocOptions(from:)` sets every `crocmobile.Options` field. `Rename` and `Overwrite` both come from the one knob `EngineOptions.whenFileExists` (`FilePolicy`, default `.keepBoth`).
- Advanced options (throttle, sender IP, proxies, `DisableLocal`) are the ones the app sets. See "Advanced options on the wire". `buildCrocOptions` fixes the rest to what the croc CLI defaults to (`cli.go`), because the library does not default them itself: curve `p384` (`pakekey.DefaultCurve`), the multicast group `239.255.255.250`, local relay ports 9009 to 9013 (`crocMulticastAddress`, `crocBasePort`, `crocTransfers` in `network.go`). The hash is left empty, so croc picks xxhash (`sendCollectFiles` in `croc.go`).
- `croctest` can set the same fields from the command line.

### Transport

There is no transport option. The engine is built with croc's `croc_no_tailcat` tag, so `Options` carries no `Transport` and `buildCrocOptions` leaves croc's at the default `auto`. Under the tag `auto` uses the relay and the LAN, never Tailcat. "Transport and Tailcat" has the details and the checks.

### Relay values

Swift passes the relay settings as stored. `crocmobile/relay.go` resolves them for send and receive alike, mirroring the v11 CLI (`cli.go`: `usesPublicRelay`, `assignPublicRelayForCode`, `selectPublicRelay`).

- A relay setting that is blank or equals `models.DEFAULT_RELAY` or `DEFAULT_RELAY6` (`croc.schollz.com:9009`, `croc6.schollz.com:9009`) is not custom (`customRelays`). `models` no longer resolves relay DNS at import, so those are plain strings.
- With no custom relay and **Local Network Only** off, the relay is `pool[codephrase.RelayIndex(code, len(pool))]` (`relaycache.ForCode`), with v6 blanked and `PublicRelay` set. The pool is croc's relay directory, resolved by `relaycache.Resolve`: the TXT record at `relays.getcroc.com`, or croc's frozen four (`1.getcroc.com` to `4.getcroc.com`) when the lookup fails. croc 11.7.0 removed the built-in `publicrelay.Relays()`, so the pool size is not a constant any more (`what-is-croc.md`, "Rendezvous").
- `startSession` resolves the directory once per start, only when `usesPublicRelay(o)` (no custom relay, **Local Network Only** off, no sender IP), and after `setNetworkGlobals`, because the lookup follows the proxy: the system resolver, or with a SOCKS5 or HTTP proxy set, DNS over TCP through the proxy to 18 public DNS servers from five providers (Cloudflare, Google, Quad9, Comodo and Cisco OpenDNS; `publicDNS` in croc's `src/models/constants.go`, `src/models/txt.go`), one after another, 500 ms each. The lookup times out after 3 s. An error from `Resolve` ends the start; a lookup failure is not one, it falls back to the frozen four.
- The last directory is kept in `relay-directory.json` under `Library/Caches/croc/` in the app's sandbox container (`os.UserCacheDir`), only so addresses later dropped from DNS stay receive candidates.
- A public-pool receive sets `RelayCandidates` (`pool.Candidates(code)`): the code's relay, the relay the code mapped to in each smaller pool (newest first: five relays, then four), the rest, then earlier addresses, 3 s each, one at a time. A relay is chosen only once a sender there answers the receiver's encrypted probe.
- A custom relay is passed as set and the other side is blanked. A custom pair keeps both.
- A blank password means croc's default.
- `croctest relay CODE` prints the code's pool relay (`internal/relaycache.ForCode`), which is not in the gobind API.

Generated codes on the public pool:

- The code is drawn with `codephrase.GenerateForRelay` for the first relay to answer a ping. The choice is cached in memory as an address, so it survives the pool growing and is picked again when the address leaves the directory. It is forgotten after a send fails with `croc.ErrRelayConnection`.
- If no relay answers, the send fails like the CLI, with `noPublicRelay`. The app shows its own copy pointing to **Local Network Only**.
- The probe runs on the session's context, so `CancelStart` ends it at once (see "Cancel and teardown").
- There is deliberately no "draw a code anyway" fallback. After the relay dial fails, croc waits only about 10 s for a LAN peer (`defaultAlternateSenderRouteTimeout`), so a code shown offline would expire before the receiver could type it.

## croc 11 gotchas (verified against source)

### Rooms and codes

- How a code selects the room, and when two codes collide: `what-is-croc.md`, "Rendezvous". In the bridge, `codephrase.Parse` does the split, and the legacy split makes `code[5:]` the PAKE passphrase.
- Custom codes and test scripts must vary the selector.

### Transport and Tailcat

How Tailcat works, its 128 MiB threshold and the servers it contacts: `what-is-croc.md`, "Transport". CrocApp ships without it.

- `scripts/build-xcframework.sh` passes `-tags croc_no_tailcat` to `gomobile bind`. The tag swaps croc's `tailcattransport` for a stub (`src/tailcattransport/transport_unsupported.go` in croc; `Available()` is false), which drops Tailscale's WireGuard, gVisor and DERP from the binary. `go list -tags croc_no_tailcat -deps` in `crocmobile/` finds 0 gVisor packages and 0 `wireguard-go` packages (42 gVisor packages without the tag).
- Every other Go build of `crocmobile/` carries the same tag, so tests match what ships (`BUILDING.md`, "What build-xcframework.sh does"). `TestBuildIsRelayOnly` fails a test run without it by checking `tailcattransport.Available()`.
- Size: the shipped executable halves (`BUILDING.md`; measured sizes are in `BUILDING.md`, "Build settings that must not change casually").
- Effect on a transfer, observed with the stock croc 11 CLI (`verify-interop.sh` scenario 13):
  - A CLI on its default `--transport auto` still logs `Tailcat bootstrap region prepared` and `auto transport size decision: ... selected=derp` for a send of 128 MiB or more, because it prepares Tailcat before it knows the peer. Neither line means Tailcat carried data.
  - The peer does not advertise Tailcat, so the CLI logs the plain line `selected croc relay data transport` and sends no `tailcat-offer`. Against a Tailcat-capable CLI the same send logs `tailcat-offer`, `starting Tailcat server` and `selected staged croc relay data transport` or `... after Tailcat fallback`.
  - With `tailcat.dev` unreachable (a dead proxy in the CLI's environment) the transfer still completes over the relay, in the same time.
- A CLI sender with `--transport derp` (Tailcat only, no relay fallback) cannot send to this build. The CLI fails with `--transport derp requires a Tailcat-capable peer` and exits 1. A CrocApp receiver fails within seconds with `EVENT error {"code":"other","message":"peer requires Tailcat, but Tailcat is disabled or unavailable locally"}` (`activateSecureChannel` in `tailcat_negotiation.go`). It does not hang. The code is `other`: `classify` in `errors.go` has no case for it. `--transport` exists only on a send, so the wrapper cannot be the `derp` side.
- A receive from a CLI sender on `auto` or `relay` works as before.

### CLI behaviour that bites scripts

- Custom codes need `CROC_SECRET=...` in the environment on both send and receive. On Unix, `send --code X` without it prints instructions and exits 0 without sending. A receive code given as an argument without it prints a message and returns. `croc --classic` lifts both.
- A non-tty CLI run needs the global `--ignore-stdin` before the subcommand. Otherwise a piped stdin is read as the thing to send.

### LAN discovery

- UDP multicast peer discovery can be dead on a LAN and return zero peers. It was seen on a Wi-Fi network with client isolation, with the previous croc pin, and not re-tested on v11. Root cause not isolated.
- Fallbacks: the relay (automatic: the receiver races discovery against the relay dial) or `--ip` for a direct connection.
- Physical iOS devices also need the restricted multicast entitlement (`apple-platform-constraints.md`, "Hard constraints", item on multicast).

### Reconnects

croc retries a dropped transfer up to 10 times (backoff from 100 ms, doubling, capped at 5 s). Only then it fails with `transfer disconnected after 10 reconnect attempts`. Peer death therefore surfaces slowly, and scripts must bound their waits with timeouts.

A dropped relay connection after the transfer started counts as a disconnect (`transfer` in `croc.go`). Each attempt resets the session (`resetForReconnectAttempt`), and the sender offers its file list again, which asks the receiver's accept question again (see "File policy").

### Start order: sender first

- On joining the room, a receiver with LAN on (`DisableLocal` false) sends a `pake1` local probe and waits for the sender to answer it. It reads for up to 5 s (`localProbeReadTimeout`, `receiveControlFrame` in `croc.go`). An answer later than 500 ms (`localProbeResponseTimeout`) is read in full, then dropped, and the receiver carries on over the relay.
- A sender that joins inside those 5 s completes the transfer. `errors_test.go`, "sender inside the receiver's probe window", runs one 1.5 s late against an in-process relay.
- On the public pool the sender has about 3 s to be in the room on the code's relay. The receiver then tries each other candidate for 3 s, one at a time, and fails after roughly 3 s times the number of listed relays (about 27 s with nine), later than the 5 s probe below, with `could not authenticate a sender` and `net.ErrClosed`, which `classify` reports as `joinedEarly` too. The 5 s probe below applies to the other routes (custom relay, **Local Network Only**, sender IP).
- With no answer after 5 s the receive fails with `local discovery failed: read tcp ...: i/o timeout`, and `classify` reports `joinedEarly`. `errors_test.go`, "receiver joined before the sender", reproduces it. A receiver that fails with `local discovery failed` and `EOF` instead met a sender with another code, and `classify` reports `wrongCode`.
- A receiver with LAN off sends no probe, so the window does not apply to it.
- A sender that arrives after the receiver failed finds an empty room and waits for a new receiver (inferred from the source, not verified live).
- Generated-code GUI flows are sender-first. Custom codes are not: a receiver who types an agreed code more than 3 s (public pool) or 5 s (other routes) before the sender taps Send, or an app receiver waiting on a CLI sender using `CROC_SECRET`, hits it.
- Harnesses start the receiver only after the sender is in its room: `scripts/lib.sh` `await_sender` does this.

### Small-file bundles

Since croc v11.6, a receiver asks for a run of four or more small files as one bundle when both peers advertise `small-file-bundles-v1` (`pakeFeatures` in `tailcat_negotiation.go`, `requestNextBundleUnit` in `bundle.go`). Two native croc 11.6 peers allow up to 1024 files of up to 32 MiB each, within a 32 MiB payload per bundle (`src/bundle/bundle.go`).

- During a bundle croc never sets `Step3RecipientRequestFile` or moves `FilesToTransferCurrentNum`. Both sides add every bundle chunk to `TotalSent` (the receiver in `processBundleMessage` in `bundle.go`, the sender in its chunk loop in `croc.go`), and only the next single file resets it. So `TotalSent` holds the bytes of the file at `FilesToTransferCurrentNum` (when one was sent) plus every bundle since.
- A bundle is a run of the files after that one, in list order, its payload their contents end to end (`bundle.Next`). `progressSnapshot` (`session.go`) therefore walks `TotalSent` past each file it covers and reports the file it lands in as the current one. The bytes are exact. The file name and index are inferred: chunks may arrive out of order, and a file skipped inside a bundle (already present) takes bytes of the files after it.
- croc sets `FilesToTransferCurrentNum` for the next single file a moment before it resets `TotalSent`, so a tick in between counts the old bytes twice. The cap at `totalSize` bounds it; the app's bars never move back (`ForwardProgressBar`), but a byte count can step back once.
- croc offers no option to turn bundles off. Every client advertises them, and a receiver takes the hash algorithm, one of the eligibility checks (`bundleTransferEligible`), from the sender.
- Each side spools a bundle with `os.CreateTemp("", ...)` (`bundle.go`), so in `$TMPDIR`. The sandboxed Mac app inherits the user's `/var/folders/.../T/` there, which its sandbox denies (`deny file-write-create`), and the transfer fails. `CrocAppApp.init` therefore calls `CrocEngine.setTemporaryDirectory` with `FileManager.default.temporaryDirectory`, the app's own temporary directory, once at launch, before any transfer. It reaches Go's `SetTempDir`, because Go reads `$TMPDIR` from its own copy of the environment, which Swift's `setenv` does not update (a launch-time `setenv` in Swift failed the Mac harness's bundle receive). Nothing sets `$TMPDIR` per transfer: `os.Setenv` also calls libc `setenv`, which is not proven safe against a `getenv` on another thread of the host process, and the directory is the same for every transfer.

### Zipped-folder sends

- A zipped-folder send writes `<folder>.zip` into the send cwd (`Options.WorkDir`) and marks it with `utils.MarkFileForRemoval`.
- The library deletes it itself only after a successful send. The CLI's `main.go` sweeps the rest with `utils.RemoveMarkedFiles()` on exit.
- crocmobile calls `RemoveMarkedFiles` after every send (success, failure, cancel) and when session setup fails after the zip was made.

## Advanced options on the wire

`Options.PeerIP`, `Socks5Proxy` and `HTTPProxy` map one to one onto croc's flags of the same name (`buildCrocOptions` and `network.go`). `croctest` takes `-ip -socks5 -connect`, plus `-no-local`. The app sets `DisableLocal` from Advanced settings too (also from the harness's `--disable-local`).

`validateNetworkOptions` also refuses `OnlyLocal` together with `DisableLocal`, which would leave a transfer with no route.

The curve, hash, multicast group, base port and transfers are not options. The multicast group stays croc's default because both ends of a LAN transfer must use the same one. croc settles the curve and hash between the peers itself: a sender adopts the receiver's curve (`c.pakeCurve = string(m.Bytes2)` in `croc.go`, "initialize curve based on the recipient's choice") and a receiver adopts the sender's hash (receiver `--debug`: `using hash algorithm: md5`), so two devices never need to match. The ports matter only to a receiver that dials the sender by `PeerIP`, which a CrocApp sender serves on 9009. A busy port is skipped and the next free ones bind, scanning at most 200 ports (`reserveLocalRelayListeners` in `local_relay.go`, read from source, not observed), so the announced port can differ. If croc cannot bind them all, the send fails at start with `start local relay: not enough open ports to run local relay: reserved N of M` (code `other`).

`verify-interop.sh` scenario 15 runs each against the croc 11 CLI. The table records what that scenario observed, with the croc source (`src/croc/croc.go`, `comm/comm.go`) read for the reason.

| Option | Which side it matters on | Peer must match? | Mismatch |
|---|---|---|---|
| PeerIP | **Receiver** only (`--ip host:port`). It connects straight to the sender's local relay and skips the public relay and discovery. It works only with a sender whose local relay is on (not `NoLocal`) and reachable. | The sender must listen there. | Nothing listening: it fails at once with `relayUnreachable` (`could not connect to 127.0.0.1:<port>: ... connection refused`), with no fallback to a relay. |
| SOCKS5, HTTP proxy | The local side's own dials only (CONNECT; SOCKS5 before HTTP). Invisible to the peer. | No | croc bypasses the proxy for local addresses (`utils.IsLocalIP`: loopback, link-local with or without an IPv6 zone since croc 11.7.3, private ranges). A proxy therefore affects only a public relay dial, or a relay given by name: the check runs on the address as written, so `localhost:PORT` is not local to it and does go through the proxy (the `verify-interop.sh` proxy cases rely on that). With a local relay given as an IP or a LAN transfer it is never used, with no error. Observed: with the public pool, connections went through a `croctest` proxy on both send and receive. |

Two limits of the harness:

- The proxy cases run on the local relay, which they dial as `localhost:PORT`. croc's dialer skips the proxy when `utils.IsLocalIP` accepts the address, and that function never resolves a name: `127.0.0.1:PORT` is local, `localhost:PORT` is not. The tunnel count each case asserts is what proves the proxy carried the connection. If a croc release resolves names first, those cases fail with "tunnelled no connection" and belong back on the public pool.
- `ThrottleUpload` is sender-side only. It is not a mismatch case; scenarios 6 and 7 use it.
- The sender-IP case needs ports 9009 to 9013 free on the host, because a wrapper sender no longer takes a different base port. The harness waits up to 30 s for them and then fails.

### Validating a setting

`ValidateSetting(field, value string) error` in `network.go` is how the app's settings form asks the engine whether a value is valid, so the form keeps no copy of the rules.

- **One code path.** `settingChecks` maps each field name to its check. `validateNetworkOptions` (run by `startSession` before it takes the lock) loops over it for the four network fields, and `ValidateSetting` looks the field up in the same map. `TestValidateSettingMatchesTransferStart` checks that the two accept and refuse alike.
- **Fields**, as constants: `SettingSocks5Proxy`, `SettingHTTPProxy`, `SettingThrottleUpload`, `SettingPeerIP` (the `Options` field names) and `SettingStoreServer` (`StoreOptions.Server`). CrocKit's `EngineSetting` reads them through gobind.
- **Result.** `nil`, or the `startError` JSON payload. A refused value has code `invalidSetting`; an unknown field name has code `other`. The call takes no lock, so it works during a transfer.
- **Normalization.** Each check trims the value the way the engine does: `buildCrocOptions` trims the upload limit and sender IP, `proxyURL` and `setNetworkGlobals` trim the proxies, and croc's `normalizeOrigin` trims the server. The app passes the text as typed. Blank is valid for every field except `SettingStoreServer`, which needs an origin.
- **Proxy errors never quote the value**, which can carry credentials. `TestValidateSettingNeverQuotesAProxy` includes refusals that come from `url.Parse`.
- **`SettingStoreServer` wraps `validateStoreOrigin`**, the check `StartStoreSend` runs, in code `invalidSetting`. `StartStoreSend` keeps the plain error, so a refused server there still has code `other`.
- **The rules are the engine's, not a mirror of them.** Checked on Go 1.27.3 and croc 11: `normalizeOrigin` compares the loopback host case-sensitively (`http://LOCALHOST` is refused) and accepts an empty query or fragment (`https://host?`) and an empty host name before a port (`https://:8080`), which `validateStoreOrigin` refuses on top. `net/url` refuses an unbracketed colon in a host for `http` and `https` only and allows a non-ASCII space in any host, so `proxyURL` refuses both for every scheme (`::1:1080`, `socks5://host:1080:2`, a no-break space in the host).

## Toolchain

- Go: `crocmobile/go.mod` pins `go 1.27.5` (install with Homebrew). The build script builds gomobile and gobind from the `tool` block in `crocmobile/go.mod`.
- Xcode 27.2 binds cleanly.
- The macOS slice is arm64 only (golang/go#73119).
- gomobile still writes `MinimumOSVersion = 100.0` into the iOS framework. App Store Connect accepted it on upload validation. The iOS device layout issue golang/go#66500 is closed.
- A fresh clone must run `scripts/build-xcframework.sh` before any Swift build, because the `binaryTarget` points at the gitignored artifact.
- The transfer verify scripts need a v11 `croc` binary (`CROC`), and `SIM` for the simulator one. They start a local relay and need no outbound network, except with `PUBLIC_POOL=1`.
