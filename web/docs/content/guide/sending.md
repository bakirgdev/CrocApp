---
sidebar_position: 1
title: Send
description: How to send files, folders and text in CrocApp, from the app, a drop, the share sheet or Finder's Share menu.
---

# Send

![The CrocApp Send screen on macOS with three files staged and the Send button ready](../../screenshots/mac/send-files-light.webp#gh-light-mode-only)![The CrocApp Send screen on macOS with three files staged and the Send button ready](../../screenshots/mac/send-files-dark.webp#gh-dark-mode-only)

Open the **Send** tab, or **Send** in the sidebar. The **What to Send** picker switches between **Files** and **Text**. The button that starts the send stays at the bottom of the screen, above the tab bar, and the rest of the screen scrolls above it.

## Files

The **Add** menu under the list has:

- **Files** opens a picker. Select as many files as you like.
- **Folder** picks a whole folder.
- **Photos** (iPhone and iPad) picks photos and videos from your library. They keep their file names, and CrocApp asks for no Photos permission. **Send** stays off until they finish loading.
- Remove an item from the list with its **x** button.

You can also drop or paste an image or text onto the screen. On a Mac, press ⌘V; on an iPad with a keyboard, ⌘V works from iOS 27, and the **Paste** button on the Text tab works everywhere.

On a Mac you can also drag files or folders onto the window at any point: a **Drop to Send** overlay appears. Dropping on the Dock icon, or choosing CrocApp in Finder's **Open With**, starts a send the same way. If a transfer is already running, the files wait, and a count appears on the **Send** button.

## Text

Type or paste into the text box, or tap **Paste** to insert the clipboard. CrocApp never reads the clipboard unless you ask.

## Custom code

Leave the code field empty for a generated code phrase, three words, or three groups of eight letters with **Letter Codes** on in [Settings](settings.md#advanced). To choose your own, type it into the field marked **Custom code (optional)**. It needs at least 6 characters. See [Code phrases and links](code-phrases.md#custom-codes) before you do.

## Start the send

Tap **Send**. The screen shows **Ready to send** with:

- the code phrase and **Copy Code**
- a QR code
- **Share Link**, which shares a `crocapp.dev/r/` link that opens the app on the other device, or a page that explains the options if it is not installed (see [Code phrases and links](code-phrases.md#receiving-a-link))

The screen reads **Waiting for the other device…** until the other device connects. A note appears when a custom relay or **Local Network Only** is on, because receiving in a browser needs the default relays.

If **Compare Verification Words** is on, or the other device asks for them, two words appear before anything else. Compare them with the other person, then tap **They Match** or **They Don't Match** (see [Code phrases and links](code-phrases.md#verification-words)).

If **Confirm on Both Sides** is on, a prompt reading **The other device is connected** appears when it connects, and nothing moves until you tap **Send**. Once the transfer runs, CrocApp shows per-file and overall progress, speed and **Cancel**.

Start the sender before the receiver. A receiver that waits more than 5 seconds for the sender fails. See [Troubleshooting](../troubleshooting.md#the-receiver-started-first).

## One transfer at a time

You cannot start a second send or receive while one is running. Finish or cancel the current one first.

## Other ways to send

- **Finder's Share menu (Mac).** Select files or folders in Finder, choose **Share**, then **CrocApp**. CrocApp opens with the **Shared Files** sheet, where **Send** starts the transfer and **Discard** drops them. If CrocApp is not in the Share menu, turn it on in System Settings, Extensions, Sharing (or **More…** in the Share menu).
- **Share sheet (iOS).** Share files into CrocApp from any app. A **Shared Files** sheet lists what arrived, with **Discard** and **Send**.
- **More than one share.** If you share again before CrocApp opens the first, each share waits its turn in the **Shared Files** sheet. While a transfer runs, **Send** in the sheet is off until it ends. CrocApp deletes its copies of shared files once they are sent, or at once when you choose **Discard**.
- **Shared text and links.** Share selected text or a web link to CrocApp from any app (iOS, or the Share menu on a Mac). CrocApp opens the Send screen with it as text, and nothing is sent until you press **Send**. A link is sent as its full address. Text is limited to 1 MiB. If a share has both files and text, only the files are kept.
- **Mac menu bar.** Send without opening the main window. See [Mac menu bar and keyboard shortcuts](menu-bar.md).
- **Shortcuts and Siri.** See [Shortcuts and Siri](shortcuts.md).
- **Send as Link.** Send files to a link server so the other device can receive later. See [Send as link](send-as-link.md).
