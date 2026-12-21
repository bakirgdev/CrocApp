---
sidebar_position: 1
title: Troubleshooting
description: "Fixes for common CrocApp problems: a transfer that never connects, a rejected code, permission prompts, interrupted transfers and missing files."
---

# Troubleshooting

## The transfer never connects

CrocApp tries the local network and the relay at once and uses whichever connects first. Finding devices on the local network uses UDP multicast, which some networks block, such as guest Wi-Fi with client isolation. The relay path still works there, so:

- Check that both devices have internet access.
- Check the [local network permission](#local-network-access-is-off).
- Start the sender first, then the receiver (see below).
- Check that the other device runs croc 11.7 or later, or a CrocApp newer than 1.4.1 ([older croc](#the-other-device-uses-an-older-croc)).
- If you see "This is taking longer than usual", double-check the code and make sure the other device is ready.

## Check the relay

If a transfer says "Couldn't reach the relay" or "The relay rejected its password", check your internet connection. If you set a custom relay in [Settings](guide/settings.md#relay), check its address, port and password, or clear the fields to use croc's public relays.

## The receiver started first

On the public relays, the sender has about 3 seconds to be in the room on the code's relay. The receiver then tries each of the other relays for 3 seconds, so a send started later can still be found, and the receive fails only after roughly 3 seconds times the number of listed relays (about 24 seconds with eight). With a custom relay, **Local Network Only** or a sender IP, the wait is 5 seconds. A receive that gives up shows "The other device wasn't ready" and "Start the send there first, or use a faster connection, then enter the code again." This hits custom codes, and the croc command line sending with a fixed code. Start the send first, then the receive.

## This text is too long

CrocApp receives text up to 1 MB, the limit croc itself sets. A longer text from another device, for example the croc command line with `--text`, fails with "This text is too long" before anything is sent. Ask the sender to save it to a file and send the file. On the sending device it looks like a decline.

## A file name can't be sent

CrocApp refuses a file whose name contains a line break, because the list of files to send cannot carry one. Rename the file so its name has no line break, then send it again.

A file whose name ends in a space can't be sent to a device running croc 11 either: the receiving croc refuses it ("Windows-trimmed trailing character") and the send ends as cancelled. Rename the file to drop the trailing space.

## A received file name is blocked

When a file name contains a text-direction control character, the accept sheet disables **Accept** (with **Auto-Accept Transfers** on, the transfer is cancelled). This includes the invisible left-to-right, right-to-left and Arabic letter marks that some Hebrew and Arabic names contain. The block is deliberate: a leading right-to-left mark makes `pdf.exe` read as `exe.pdf`. CrocApp shows the character as its code point, such as `\u{200F}`. Ask the sender to rename the file.

## No internet

With no connection, a send with a generated code fails before a code appears, with "No public relay answered". Reconnect and tap **Try Again**, or turn on **Local Network Only** in [Settings](guide/settings.md#transfer) when both devices share a network.

[status.crocapp.dev](https://status.crocapp.dev/) shows whether croc's public relays are up. If they are and only your network cannot reach them, set a [custom relay](guide/settings.md#relay), or use **Local Network Only**.

## The code is rejected, or Receive stays disabled

- A code needs at least 6 characters. **Receive** stays disabled until it has them.
- A wrong code fails at once with "The code phrases don't match".
- "That code is already in use" means another transfer holds that custom code. Pick another.
- Codes that start with the same word can land in the same relay room. Generated codes rarely collide.

## A link or QR code does not open CrocApp

- A link only fills in the code. Tap **Receive** to connect. If a transfer is already running, CrocApp keeps the link and stays on that transfer.
- If the phone camera opens `crocapp.dev/r/` in the browser, CrocApp is not installed or iOS did not hand the link over. Tap **Open in CrocApp** on that page, or copy the link into the **Receive** field.
- On a Mac the link may open in the browser. **Open in CrocApp** on the page still works.
- **Receive in Your Browser** fails when the sender uses a custom relay or **Local Network Only**. The browser client knows only the default relays.
- A [Send as link](guide/send-as-link.md) QR code does not open CrocApp from the Camera app. Use **Scan QR Code** inside CrocApp.

## The other device uses an older croc

The other device needs croc 11 or newer. When both sides reach the same relay, CrocApp says "The other device's croc is outdated". Often it does not: with a generated code, or when the two use different relays, the app keeps waiting. If a transfer with a croc 10 user never connects, ask them to upgrade.

On croc's public relays, a code phrase picks its relay from the number of relays in croc's list, and croc has added relays before. This version receives from croc 11.6.x and CrocApp 1.4.1 and older, which use a shorter list. Sending to them is different: an older device usually does not find this one (about 1 typed code in 8 works, a generated code works only now and then, and never one made for a relay the older device does not list, such as `relay.crocapp.dev`, `croc1.neveda.com.br` or `croc.hashpwn.net`). It keeps waiting instead, and trying again does not help. Update the other device to croc 11.7 or later, or to a CrocApp newer than 1.4.1, or set the same custom relay on both devices.

CrocApp 1.4.1 and older also fail to receive from a croc 11.7 sender most of the time. Update it.

## Local network access is off

The first time CrocApp needs the local network, the system asks for permission. If you refuse it, or the permission seems stuck (an iOS quirk where a granted permission does not work until you toggle it or restart), CrocApp falls back to the relay and shows **Local network access is off**. Tap **Open Settings** and turn on CrocApp under Privacy & Security > Local Network. This applies on iOS and on Mac.

## Scan QR Code does not work

On iOS, scanning needs camera access. If you refused it, CrocApp shows "Camera access denied". Tap **Open Settings** and allow it. If it says "Camera access restricted", a parental control or device policy blocks it, and Settings cannot change that. Type or paste the code instead.

## A transfer stopped in the background

On iOS, a transfer keeps running when you leave the app and shows a Live Activity, but iOS can stop it, more likely for a transfer with little progress. Keep CrocApp in the foreground for a transfer you do not want interrupted.

To resume, tap **Try Again** or start the same transfer again, and choose **Replace** for the partly received files. **Keep Both** saves a new copy instead of resuming.

## Received files are not where I expect

- On iOS, files land in the app's Documents folder, visible in the Files app.
- **Open in Files** appears only when the destination is that default folder. For a folder you picked, such as one in cloud storage, open it from the Files app.
- On a Mac, the default is `Downloads/CrocApp`. **Show in Finder** or ⇧⌘R opens it.

## Auto-accept and a sender who confirms

With **Auto-Accept Transfers** on and a sender using croc's `--ask` option, the transfer fails, and CrocApp says "Auto-accept can't answer this sender". Tap **Open Settings** and turn off **Auto-Accept Transfers**, or ask the sender to send without `--ask`.

## A cancelled transfer does not stop

If CrocApp says "The cancelled transfer didn't stop", the transfer engine kept running after you cancelled, and CrocApp cannot start another transfer until it restarts. Quit CrocApp and open it again.

## Still stuck

Ask on [GitHub Discussions](https://github.com/bakirgdev/CrocApp/discussions), or see [Support](https://crocapp.dev/support/).
