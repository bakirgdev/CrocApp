---
sidebar_position: 5
title: Settings
description: Every CrocApp setting in the order the app lists them, with defaults, what each one affects and whether the other device has to match.
---

# Settings

![CrocApp Settings on macOS, General tab, showing the Transfer, Exclude from sends, Confirmation and About sections](../../screenshots/mac/settings-light.webp#gh-light-mode-only)![CrocApp Settings on macOS, General tab, showing the Transfer, Exclude from sends, Confirmation and About sections](../../screenshots/mac/settings-dark.webp#gh-dark-mode-only)

On a Mac, open Settings with ⌘, and use the **General** and **Advanced** tabs. On iPhone and iPad, open the **Settings** tab or choose **Settings** in the sidebar. **Advanced** is a row at the bottom of that screen, and **How It Works** is the first row under About.

Settings stay on the device. There is no sync and no account. Defaults suit most people.

## Receive and Menu bar (Mac)

The **Receive** section shows **Save Received Files To**, with **Change…**, **Reset** and **Show in Finder**. If the folder you chose moves or its drive mounts again, CrocApp keeps it. If CrocApp can no longer open it at all, files go to Downloads/CrocApp and the section says your receive folder was reset. If you pick a folder CrocApp can't use, the section says so and keeps the current one. On iOS, change the destination from the **Receive** screen instead.

The **Menu bar** section has **Show in Menu Bar** (on by default), **Show Progress in the Dock** (on by default) and **Open at Login** (off by default). **Show Progress in the Dock** puts the percent on the Dock icon while a transfer moves, and a badge while a request waits for you; it shows no names. **Open at Login** follows what macOS reports, so a change in System Settings > General > Login Items shows up here. If macOS needs your approval, an **Open Settings** button takes you to Login Items. See [Mac menu bar and keyboard shortcuts](menu-bar.md).

## Updates (Mac disk image build)

**Check for Updates Automatically** (General tab, off until you answer the question CrocApp asks on its second launch): about once a day CrocApp asks github.com for a newer version. It sends no system profile. **Check for Updates** in the CrocApp menu checks once. The App Store builds have neither.

## Notifications

- **Notifications** (on by default): when CrocApp is in the background, a transfer that finishes, fails or needs your answer sends a notification, and a tap opens that transfer. Cancelling or declining yourself sends nothing. CrocApp asks the system for permission when you start your first transfer, or when you turn the switch on. If you said no, allow CrocApp in System Settings > Notifications.
- **Show File Names in Notifications** (off by default): the notification says "Transfer complete" unless you turn this on, because notifications can be read on a locked screen. With it on, a received file's name or the number of files is added. Notifications never show a code phrase or a link.
- **Show File Names on the Lock Screen and in Widgets** (off by default): the Last Transfer widget and the iPhone Live Activity say only whether a transfer is sending or receiving. With it on, a single file's name is added. The widget shows your last transfer only while **Save Transfer History** is on, and neither shows a code phrase or a link. Add the widget from the Home Screen or desktop, and the **Send** and **Receive** controls from Control Center.

## History and haptics

- **Save Transfer History** (on by default): finished transfers are listed in [History](history.md), which stays on this device. Turn it off and new transfers are no longer recorded. What is already in History stays until you delete it, and the History screen says "History is off" while it is empty. A [Send as link](send-as-link.md) upload sent while this is off leaves no row, so you cannot revoke that link later. It stops working when it expires.
- **Haptics** (iPhone only, on by default): a short tap when you copy or scan a code, and when a transfer finishes, fails or needs your answer. Turn it off to silence all of them. Each event still shows on screen.

## Saved codes

Keep a custom code phrase for a person under their name, and pick it in one tap on Send and Receive. **Add Saved Code** opens an editor with the name and the code; tap a name to change it or delete it. A saved code is no longer single-use, which the editor says: anyone who learns it and connects first can receive your next transfer. Codes are stored in this device's Keychain and never synced. See [Code phrases and links](code-phrases.md#saved-codes).

## Relay

By default CrocApp uses croc's public relay pool, the same one the croc command line uses. The pool is a list that croc's project publishes in DNS, and CrocApp looks it up once when a transfer with a code starts. **Address** and **IPv6 Address** show "Public relay pool" when empty, and **Password** shows "Default".

To use your own relay, run `croc relay` on a machine you control and enter its address, and its password if you set one. The other device must use the same relay. Reasons to run your own: your transfers route through infrastructure you control, or you would rather not depend on an external service.

CrocApp's developer also runs a relay you can use: tap **Use CrocApp's Relay**. It sets **Address** to `relay.crocapp.dev:9009` and clears **IPv6 Address** and **Password**. Without that tap, CrocApp can still reach it, because croc's public relay pool lists it along with croc's own relays; the tap makes both devices use it for every code. **Use Public Relay Pool** appears while a relay is set and clears all three fields. The other device needs the same setting in CrocApp, or `--relay relay.crocapp.dev:9009` on the croc command line. It keeps no logs ([what it can see](https://crocapp.dev/privacy/#relay)), and [status.crocapp.dev](https://status.crocapp.dev/) shows whether it is up and how much data it relayed. It runs on a best-effort basis, with no uptime guarantee. Before it shuts down, the status page and the [changelog](https://github.com/bakirgdev/CrocApp/blob/main/CHANGELOG.md) say so at least 30 days ahead, unless something outside the developer's control forces it sooner.

## Send as link

**Link Server** holds the server for [Send as link](send-as-link.md). The default is `https://getcroc.com`, run by croc's author, not by CrocApp. **Reset to https://getcroc.com** appears once you change it.

The address is checked as you type. It must use `https` (plain `http` is allowed only for `localhost`), and it can have nothing after the host name: no path, query or fragment. The server must speak croc's stored-transfer protocol.

## Transfer

- **Local Network Only**: transfers never use a relay on the internet. If a direct local connection cannot be made, the transfer fails instead of falling back.
- **Disable Compression**: sends file data uncompressed.
- **Zip Folders Before Sending**: packs a folder into one archive before sending.

## Exclude from sends

Type patterns in **Patterns, one per line** to skip matching files when you send a folder. **Respect .gitignore** also skips whatever your `.gitignore` would. Paths you had under **Exact Paths** in an earlier version were added to the patterns when you updated.

## Confirmation

- **Confirm on Both Sides**: the sender also approves each transfer, through the prompt **The other device is connected**, on top of the other device's accept step. It overrides **Auto-Accept Transfers**.
- **Compare Verification Words**: off by default. Both devices show the same two words before anything moves, and you compare them with the other person on a call or in person. It applies to sending and receiving, and not to [Send as link](send-as-link.md). The other device needs croc 11.6.8 or later, or CrocApp's current version, and CrocApp says so if it cannot compare. The words also appear when the other device asks for them, with this setting off. See [Verification words](code-phrases.md#verification-words).
- **Auto-Accept Transfers**: off by default. When on, files from anyone who has your code are saved without a preview. Turn it on only for senders you fully trust. **When a File Already Exists** then decides between **Keep Both** (the default) and **Replace**. Unsafe file names still cancel the transfer. It never answers the verification words: they always wait for you.

## Advanced

![CrocApp Settings on macOS showing the Advanced tab with the proxy fields](../../screenshots/mac/settings-advanced-light.webp#gh-light-mode-only)![CrocApp Settings on macOS showing the Advanced tab with the proxy fields](../../screenshots/mac/settings-advanced-dark.webp#gh-dark-mode-only)

**Advanced** holds croc options most people never need. Every default is croc's own. Each field checks what you type and shows a message under it. If a saved value is not usable, a transfer fails with "An Advanced setting can't be used" instead of falling back to something else. **Reset to Defaults** at the bottom puts every setting back after a confirmation and removes the saved proxies.

| Setting | Default | Affects | Does the other device have to match? |
|---|---|---|---|
| SOCKS5 Proxy | None | This device | No |
| HTTP Proxy | None | This device | No |
| Sender IP | None | Receiving | No, but it must be the sender's address and port |
| Skip Local Network | Off | Both | No |
| Letter Codes | Off | Sending | No |
| Send Speed Limit | No limit | Sending | No |

**Network.**

- **SOCKS5 Proxy** and **HTTP Proxy** send this device's connections through a proxy. Enter `host:port` or an address such as `socks5://user:password@host:1080` (SOCKS5 takes `socks5://` or `socks5h://`, HTTP takes `http://` or `https://`). If both are set, SOCKS5 wins. Connections to your local network skip the proxy. They also apply to [Send as link](send-as-link.md). A proxy address can contain a password, so CrocApp keeps both in the Keychain, never in the settings file or an error message.
- **Sender IP** is for receiving. Enter the sender's address and port, such as `192.168.1.20:9009` or `[fe80::1]:9009`, and CrocApp connects straight to it, skipping relays and discovery. A CrocApp sender listens on port 9009 and the four ports after it. If something else on the sender's device uses 9009, croc takes the next free ports, so the port you need can be higher. If nothing answers, the receive fails at once. It does not fall back to a relay.

**Connection.**

- **Skip Local Network** (off by default) stops CrocApp from looking for the other device on your local network, so a transfer goes through a relay. It applies to sending and receiving. It cannot be on together with **Local Network Only**: each switch is disabled while the other is on. A sender with it on cannot be reached by **Sender IP**.

**Code.**

- **Letter Codes** (off by default) makes a generated code phrase three groups of eight letters, such as `abcdefgh-ijklmnop-qrstuvwx`, instead of three words. It is harder to read aloud and harder to guess. A code you type yourself is unchanged, and so is Send as link. The other device just types the code.

**Performance.**

- **Send Speed Limit** caps this device's sending speed in bytes per second: digits with an optional `k`, `m` or `g`, such as `500k` or `2m`.

## The trust badge

**How It Works** shows **End-to-end encrypted** with one line naming the route you configured (open it from the first row of **About** in Settings, or from the Help menu on a Mac):

- "Local network only: nothing leaves your network"
- "Via custom relay `<address>`, which sees only encrypted data"
- "Via the public croc relay, which sees only encrypted data"
- "Straight to the sender, no relay in between" (a receive with **Sender IP** set)

The badge reads your settings. It does not report which path carried the data. A transfer that croc moved over the local network can still say "Via the public croc relay". The statement that the server sees only encrypted data holds on every path.

## About

**About** shows the app version, a **How It Works** row (on iPhone and iPad, the first row) and links to the privacy policy, the support page and croc's license. The App Store builds add **Rate CrocApp**, which opens the review page; they also ask for a rating once after a transfer succeeds, from the third success on, at most once per version, and the system decides whether the prompt shows. The disk image build adds **Support CrocApp**, which opens the sponsor options on crocapp.dev. CrocApp is built on croc by Zack Scholl (MIT), and is unofficial and not affiliated with croc.

## What is stored

Settings are stored on the device. The relay password, the two proxies, saved codes and Send as link receipts are in the Keychain. If the relay password or a proxy cannot be saved there, its field shows "Couldn't save to the Keychain": the new value works until you quit CrocApp, so edit the field to try again. Nothing in Settings, no transfer content and no code phrase is sent anywhere except as part of a transfer you start. See [Uninstall and data](../uninstall.md) for where it all lives.
