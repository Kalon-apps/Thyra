<img src="docs/icon.png" width="128" alt="A winged sandal steps over the threshold of an open door">

# Thyra

A small launcher for the Mac. Press Option + Space, type a few letters, press Return. *Thyra* (θύρα) is Greek for door.

<table>
<tr><td width="50%"><img src="docs/pictures/app.jpg" alt="A few letters are enough"><br>A few letters are enough</td><td width="50%"><img src="docs/pictures/actions.jpg" alt="Everything you can do with it"><br>Everything you can do with it</td></tr>
<tr><td width="50%"><img src="docs/pictures/dates.jpg" alt="Sums and dates"><br>Sums and dates</td><td width="50%"><img src="docs/pictures/with-kalon.jpg" alt="Controls Kalon too"><br>Controls Kalon too</td></tr>
</table>

## Features

- **App launcher** with fuzzy search
- **File search**
- **Semantic search** through a local embeddings server
- **Clipboard history**, encrypted
- **Drag and drop** of files, pictures and copied text into other apps
- **App uninstaller** that finds leftover files
- **Homebrew:** install, uninstall and upgrade packages
- **Storage cleaner:** caches, logs, build folders, old downloads
- **Calculator**, with dates, units and currencies
- **Emoji and Unicode picker**
- **Screenshots and OCR**
- **Color picker** with history
- **Dictionary and thesaurus**
- **Process and port manager:** find and kill
- **System commands:** sleep, restart, shut down, empty Trash, keep awake
- **System Settings search**
- **Menu bar search** in the app in front
- **Ask AI** with a local model
- **Wi-Fi and Bluetooth** with battery levels
- **AirDrop and Taildrop**
- **Quicklinks, aliases, hotkeys and prefixes**
- **Extensions:** KeePassXC, Spotify, Steam, PDF, coding agents, each with its own switch
- **Custom commands** in Lua or shell

## Install

You need a Mac with Apple Silicon and macOS 13 or later.

```sh
brew tap kalon-apps/tap
brew trust kalon-apps/tap
brew install --cask thyra
```

Or take the disk image from the [releases](https://github.com/Kalon-apps/Thyra/releases) and drag the app into Applications.

macOS stops it the first time, because it is not registered with Apple. Open it once, then go to System Settings, Privacy & Security, and click **Open Anyway**.

Pasting for you and reading menus need the Accessibility permission. The rest works without.

To build it yourself, see the [guide](docs/guide.md).

## Where it comes from

Thyra is based on [raymarch](https://github.com/SylvanFranklin/raymarch) by Sylvan Franklin, and most of the code comes from there. Thank you. Sylvan Franklin did not make this version and does not support it, so please send questions about Thyra here. What was changed is in the [guide](docs/guide.md#where-it-comes-from).

## Family

Works alone. Better together.

<table><tr><td align="center"><a href="https://github.com/Kalon-apps/Kalon"><img src="docs/family/kalon.png" width="56" alt=""><br>Kalon</a><br><sub>the bar</sub></td><td align="center"><a href="https://github.com/Kalon-apps/Thyra"><img src="docs/family/thyra.png" width="56" alt=""><br>Thyra</a><br><sub>the launcher</sub></td><td align="center"><a href="https://github.com/Kalon-apps/Theke"><img src="docs/family/theke.png" width="56" alt=""><br>Theke</a><br><sub>the file manager</sub></td><td align="center"><a href="https://github.com/Kalon-apps/Galene"><img src="docs/family/galene.png" width="56" alt=""><br>Galene</a><br><sub>the window manager</sub></td></tr></table>

## Licence

[MIT](LICENSE), © 2026 Sylvan Franklin and Swarnim114. [Lua](assets/Lua-LICENSE.txt) and [Unicode](assets/Unicode-LICENSE.txt) have their own.
