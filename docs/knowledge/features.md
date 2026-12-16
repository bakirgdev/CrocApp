# Features

What CrocApp does, what it deliberately skips, and which croc option each feature maps to. Plans are GitHub issues.

Status is checked against the code, not against intent. **Shipped** means the feature exists and works in the app. It does not mean it was tested on physical hardware (`device-test-checklist.md`) or that it has no open defects (issues labelled `known`).

Statuses: **shipped** (in the code) and **skipped** (deliberately not offered).

## Core

| Feature | croc option or origin | Platform | Status |
|---|---|---|---|
| Send files (several at once) | positional; drag and drop plus file picker | all | shipped |
| Send folders | positional | all | shipped |
| Send text or clipboard | `--text` | all | shipped |
| Receive with a code | positional | all | shipped |
| Custom code phrase (at least 6 characters) | `--code` | all | shipped |
| Saved codes: a custom code kept per peer name in the Keychain, picked in one tap on Send and Receive, managed in Settings. Nothing is saved except by the user's own **Add Saved Code**, and the editor warns that a reused code is no longer single-use | `--code` | all | shipped |
| QR code on send, QR scan on receive | `--qrcode` plus app-native scanner | all; scanning is iOS and iPadOS only | shipped |
| Choose the output folder (iOS default is the Files-visible app folder) | `--out` | all | shipped |
| Keep Both or Replace on receive, answered on the incoming sheet; Replace resumes a partial file | `--rename`, `--overwrite`, resume | all | shipped |
| Incoming file list preview with Accept and Decline | croc's interactive prompt | all | shipped |
| Progress, speed and Cancel; system Live Activity while backgrounded (direction and progress; file name only with **Show File Names on the Lock Screen and in Widgets**) | engine progress events | Live Activity on iOS and iPadOS | shipped; the Live Activity verified on a device for 1.3.0 (#124) |
| **Last Transfer** widget (state and date, Send and Receive buttons) and Send and Receive Control Center controls | app-native | all | shipped |
| LAN and relay race | croc default | all | shipped |
| Transfer history (local only), with a **Save Transfer History** setting (on by default; off records nothing new and keeps what is there) | app-native | all | shipped |

## Power options

| Feature | croc option | Platform | Status |
|---|---|---|---|
| Custom relay, relay password, IPv6 relay | `--relay`, `--relay6`, `--pass` | all | shipped |
| Local Network Only | `--local` | all | shipped |
| Disable Compression | `--no-compress` | all | shipped |
| Zip folders before sending | `--zip` | all | shipped |
| Exclude patterns, respect `.gitignore` | `--exclude`, `--git` | all | shipped |
| Skip Local Network (Settings > Advanced; refused together with Local Network Only) | `--no-local` | all | shipped |
| Auto-Accept Transfers (off by default, warning shown) | `--yes` | all | shipped |
| Confirm on Both Sides | `--ask` | all | shipped |
| Compare Verification Words (off by default): both people compare two words before any file moves. A peer's own `--confirm` asks this side too, and Auto-Accept never answers them | `--confirm` | all | shipped |
| Letter Codes (Settings > Advanced, off by default): a generated code is three groups of eight letters; send only | `--letters` | all | shipped |
| SOCKS5 proxy (Settings > Advanced) | `--socks5` | all | shipped |
| HTTP proxy | `--connect` | all | shipped |
| Upload speed limit (sender side) | `--throttleUpload` | all | shipped |
| Sender IP, direct connect (receive side) | `--ip` | all | shipped |

## App-native features

| Feature | Platform | Status |
|---|---|---|
| Share extension (send from any app) | iOS and iPadOS | shipped |
| Share extension accepts shared text and web links (sent as a text transfer from the Send screen; files win in a mixed share; capped at 1 MiB) | iOS, iPadOS and macOS | shipped; through a real share sheet verified on a device for 1.3.0 (#124) |
| Share extension (send from Finder's Share menu) | macOS | shipped; the system's Share menu on a real Finder selection verified for 1.3.0 (#124) |
| The Photos item of the Add menu, paste and drop of images and text on Send. Photos keep their names, ask no library permission, and stage in a folder that is deleted with the row or the screen | iOS and iPadOS (Photos), all (paste, drop). Paste from a hardware keyboard on iPad needs iOS 27 | shipped |
| Receive links: `crocapp://receive?code=`, `https://crocapp.dev/r/#<code>` (universal link), and `https://getcroc.com/?code=`. One parser, `TransferLink`. Opening a link prefills Receive and never connects. | all | shipped |
| Trust UI: "How It Works" with the encryption badge and the relay in use | all | shipped |
| Failure screen: what happened, what to do, and **Try Again** or **Open Settings** when one can help | all | shipped |
| Waiting-screen QR and **Share Link** encode `https://crocapp.dev/r/#<code>` (see below) | all | shipped |
| Send as Link (stored transfers; see below) | all | shipped |
| **Rate CrocApp** link in About, and a review request through `requestReview` after a successful transfer (3rd success on, once per app version, never after a failure) | all, App Store builds only | shipped; the owner saw the prompt in a live App Store build (TestFlight never shows it) |
| **Support CrocApp** link in About, to the landing page's sponsor section | macOS, disk image build only | shipped |
| **Haptics** setting (on by default): a short tap for a copied or scanned code and for a transfer that finishes, fails or needs your answer | iPhone only | shipped |
| Menu bar quick send and receive, with an icon that shows the transfer state (see below) | macOS only | shipped |
| **Notifications** and **Show File Names in Notifications** settings: a local notification when a transfer finishes, fails or needs your answer while the app is in the background (see below) | all | shipped, verified on a device for 1.3.0 (#124) |
| Dock tile: the percent while bytes move, a badge while a request waits for an answer; **Show Progress in the Dock** turns it off | macOS only | shipped, not verified by eye |
| Shortcuts and Siri actions (see below) | all | shipped |
| Past transfers as Shortcuts entities (Find Transfers, **Open Transfer**) | all | shipped, verified in the system UI for 1.3.0 (#124) |
| **Send with CrocApp** in the Services menu (selected files and text) | macOS | shipped |
| **Show Receive Folder in Finder** (macOS) or **Show Receive Folder in Files** (iPadOS) in the File menu | iPadOS (Files) and macOS (Finder) | shipped |
| Tab navigation: **Send**, **Receive**, **History** and **Settings** as a tab bar on iPhone and a sidebar on iPad and Mac (the Mac keeps its Settings window). What you staged or typed is kept when you switch tabs | all | shipped |
| Menu bar commands for everything a toolbar button does, with shortcuts (see below) | macOS; iPad with a hardware keyboard | shipped |

Details:

- **Advanced connection options.**
  - **Skip Local Network** (`--no-local`, `disableLocal`) drops LAN discovery and the local relay for sends and receives. It and **Local Network Only** (`--local`) cancel each other: each switch is disabled while the other is on, and the engine refuses both (`invalidSetting`). A CrocApp sender with it on cannot be reached by **Sender IP**, because that connects to the sender's local relay.

- **Saved codes.**
  - `SavedCodes` (`Models/SavedCodes.swift`) keeps every saved code, with its peer name, as one JSON array in the Keychain item `savedCodes` (this device only, not synced, as `KeychainStore` stores everything). Never in `UserDefaults`, the App Group, History, logs or notifications. Entries are sorted by name. A transfer that used a custom or saved code leaves no code hint in History.
  - **Settings > Saved codes** lists names only. A row opens the editor (name, code, **Save**, **Delete Saved Code**); a swipe deletes at once, and the context menu's **Delete** asks first. **Add Saved Code** opens the same editor. The editor and the section footer say that a saved code is no longer single-use: anyone who learns it and connects first can receive the next transfer (`THREAT-MODEL.md`, "Saved codes").
  - Send (custom code) and Receive show one button per saved code under the code field. A tap fills the field and never starts a transfer. With none saved the row is absent. The buttons scroll sideways, and stack in a column at accessibility text sizes so none sits off-screen.
  - Not offered: saving a code from the Send or Receive field, and the menu bar window. Both would save without the Settings editor's warning in front of the user.

- **Link page.** The `web/landing/r/` page reads the code from the URL fragment, so no request carries it. It offers **Open in CrocApp**, **Get CrocApp** (the download section of the landing page), **Mac Disk Image**, and **Receive in Your Browser**. The last one goes through croc's own web app at getcroc.com and needs the default relays.
- **Send as Link.**
  - Maps to `croc store` (or `--store` on `croc send`): the link lifetime is `--store-expiration`, the download count `--store-downloads`, and **Revoke Link** is `--revoke`.
  - Files only, up to 100 files and 1 GiB.
  - The link lasts 1 hour, 1 day or 7 days, with 1 to 100 downloads, on the server set in Settings (`https://getcroc.com` by default).
  - The result screen shows the link and a QR code, and offers **Revoke Link**, which works with Save Transfer History off. It warns when this device could not save the receipt to the Keychain, because revoke then works only until the app quits. Receiving from a pasted or scanned link goes through the normal incoming preview.
  - History shows the expiry and offers **Revoke Link** (context menu, detail) and **Revoke** (swipe on iOS). Deleting a row whose link still works asks whether to revoke it first.
  - Device checks are in `device-test-checklist.md`, "Stored transfers".
- **Received files list.**
  - A finished receive lists the top-level files and folders it wrote, with sizes. A Keep Both copy shows under its new name.
  - Tap for Quick Look, share, reveal in Finder or Files, and drag out on Mac and iPad. Names are drawn in their shown form.
  - A transfer croc did not mark successful reads as a failure, and the user's own Cancel or Decline and a revoked link read as neutral (`StatusBlock` kinds).
- **Menu bar quick send.**
  - A `MenuBarExtra` window with a drop zone, **Choose Files…** and **Send Clipboard Text**, then the code, QR and progress of the one shared transfer. Codes are always generated.
  - **Receive**: a code field and a **Receive** button start a receive into the configured folder. A code or any link CrocApp opens is accepted. An incoming file list is answered in the main window: the window offers **Open CrocApp to Accept**.
  - The icon follows the phase (`MenuBarIcon`): idle, active with the percent beside it, waiting, needs your answer, done, failed. The accessibility label names the state.
  - A drop on the icon itself is not possible.
  - The **Show in Menu Bar** setting is on by default and **Open at Login** (`SMAppService`) is off by default.
  - Covered by unit tests and by `scripts/verify-app-mac.sh` (menu-bar send, clipboard send, Open at Login). The checks that need a real Mac are in `device-test-checklist.md`, "Menu bar on a Mac".
- **Notifications and the Dock.**
  - `TransferNotifier` watches the controller from outside and posts a local notification for a finished, failed or waiting-for-answer transfer, only while the app is not active (Mac: not frontmost; iOS: not in the foreground). The user's own cancel or decline posts nothing.
  - **Notifications** is on by default. The system permission prompt comes when the first transfer starts or when the switch is turned on, not at launch. **Show File Names in Notifications** is off by default, so the text is "Transfer complete"; with it on, a receive names its file, or counts several.
  - A notification never carries a code phrase or link. The category supplies a generic body for when the user hides previews on the lock screen. A tap opens the Send or Receive screen of that transfer (on a Mac it also reopens a closed window).
  - The Mac Dock tile shows the percent while bytes move and "1" while a request waits. **Show Progress in the Dock** (`showDockBadge`, on by default) turns it off. It shows no names, and it is not a notification, so **Notifications** does not govern it.
  - Delivery, the permission prompt and the tap were verified on a device for 1.3.0 (#124). The Dock tile is not verified by eye.
- **Shortcuts and Siri.** **Send Files with CrocApp**, **Send Text with CrocApp** and **Receive with CrocApp** (App Intents), also offered as App Shortcuts. They run in the foreground. The send actions return the code and Receive returns the files. Verified on a device for 1.3.0, Siri phrases included (#124). That the Finder Quick Action works is inferred, not tested (`device-test-checklist.md`, "Shortcuts actions").
- **History in Shortcuts.** A transfer is an entity with a name, direction, status, date, file names and size, never a code or its hint. Shortcuts gets Find Transfers (filters: date, direction, status, name) and **Open Transfer**, which opens that transfer's detail in History. Both answer with nothing while **Save Transfer History** is off. CrocApp adds nothing to the system search index. The entities are covered by unit tests and were verified on a device for 1.3.0 (#124).
- **Send with CrocApp (Mac Services menu).** Selected files in Finder, or selected text in any app, stage in Send and bring CrocApp forward. Never starts a transfer. Text over 1 MiB is refused. Listed in the system's Services after a registration refresh.
- **Tab navigation.**
  - One tab view: a tab bar on iPhone, a sidebar on iPad (the default in landscape, a floating tab bar in portrait, and the sidebar button switches between them) and Mac. The Mac keeps its Settings window instead of a Settings tab. **How It Works** is the first row of the About section in Settings, and the Help menu on the Mac.
  - Files, text, codes and the link options stay in place when you switch tabs. They are not kept across a relaunch.
  - While a transfer runs, its tab says **Connecting**, **Waiting**, **Sending** or **Receiving**. When a request waits for an answer its tab comes forward and carries a **Review** badge.
  - There is no Home screen and no recent-transfers list: History is a tab.
  - Design: `design/principles.md`, "Platform adaptation". Code and measurements: `app-ui-architecture.md`, "Layout and navigation".
- **Menu bar commands.** **Send…** (⌘1), **Send Clipboard Text…** (⌥⌘1), **Receive…** (⌘2), **Paste Code…** (⌥⌘2), **History** (⌘3), **Clear History…** (enabled while History is open and not empty; the owner confirmed it is greyed out on the other screens), **Show Receive Folder in Finder** or **Show Receive Folder in Files** (⇧⌘R), **Cancel Transfer** (⌘.), **Copy Code** (⇧⌘C), **How It Works** (⌘?), and **Settings…** (⌘,) on iPad. The two clipboard commands only fill in Send and Receive, and a transfer starts when you tap the button. iPad has them in the hardware-keyboard menu bar, not verified on a device.
- **File menu item.** On iPadOS the hand-off to the Files app is not verified on a device. A user-picked provider folder is expected to do nothing there.

## Skipped

| Feature | Reason |
|---|---|
| `--stdout` piping | CLI-only concept |
| `--classic` mode | insecure by design |
| `--remember` | app settings persist anyway |
| `--curve` | Not a choice for the user: a sender adopts the receiver's curve, so the two devices never need to match (`crocmobile-bridge.md`, "Advanced options on the wire"). The engine fixes it at croc's default `p384` |
| `--hash` | Left at croc's default (xxhash). A receiver adopts the sender's hash, so the choice would not need to match and gives a user nothing to decide |
| `--multicast`, `--internal-dns`, `--no-multi`, `--exclude-file` | Removed in 1.3.0 to keep Advanced to what people need: they were rare, and `--internal-dns` sends a relay's name to 18 public DNS servers in plain text. The engine uses croc's default for each (`buildCrocOptions` sets the multicast group `239.255.255.250`, as the CLI does). **Exclude from sends** in Settings still matches substrings (`--exclude`) |
| `--port`, `--transfers` | The base port and the number of transfer ports matter only to a peer that dials this device directly, and the engine fixes them at croc's defaults (9009 and 4). A receiver reaches a CrocApp sender with **Sender IP** on 9009 |
| `--debug`, `--quiet`, `--testing` | Developer output. `--debug` would put more into croc's stderr, and `--quiet` silences stderr for the whole process (`session.go`, `Quiet`) |
| Symlink options | croc 11.6.8 sends a symlink whose target stays inside the sent folder as a link, and skips one with an absolute target (`what-is-croc.md`, "Feature surface"). CrocApp has no setting for it and lists whatever croc offers |
| `--pake` | Left at croc's default (`auto`): a post-quantum exchange when both sides support it, SPAKE2 otherwise. `pq` would only fail transfers with older peers, and `spake2` would give up the post-quantum protection (`what-is-croc.md`, "PAKE") |
| `--web-url` | The origin of the CLI's receive QR code. CrocApp's QR and **Share Link** use its own `https://crocapp.dev/r/#<code>` page instead, which links to getcroc.com's browser receive |
| `--no-update-check` | CLI only: the engine runs no croc update check |
| `--ignore-stdin`, `--disable-clipboard`, `--extended-clipboard` | The engine always sets the first two (no stdin, and the app has its own **Copy Code** with a clipboard expiry). The extended clipboard command is CLI only |
| `croc ssh` | A shared terminal. It has no meaning in a file-transfer app |
| `croc relay` | A relay server. CrocApp is a client: it uses a relay's address and password from Settings, and a relay is run with the croc CLI |
| `croc update` | Updates come from the App Store or CrocApp's own update check (Direct build: **Check for Updates Automatically**) |
| Handoff (`NSUserActivity` to continue a transfer on another device) | A transfer is a live session on one device: the engine, the relay room and the code belong to that process, so another device could only restart it with a code the activity must not carry (`design/principles.md`, "Bans", 5). Nothing a second device could pick up |
| A Focus filter (`SetFocusFilterIntent`) | There is nothing to filter. Notifications already follow the system Focus, and the Dock badge, widget and Live Activity show no names unless the user opts in. A filter would add a setting that duplicates the system's |
| Tailcat, `--transport` | The engine is croc's relay-only build (`croc_no_tailcat`). It halves the app, and the relay and the LAN carry every transfer, so there is no Connection setting. See `crocmobile-bridge.md`, "Transport" |

