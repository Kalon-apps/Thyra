<img src="docs/icon.png" width="128" alt="A winged sandal steps over the threshold of an open door">

# Thyra

A small launcher for the Mac. Press Option + Space, type a few letters, press Return. *Thyra* (θύρα) is Greek for door.

<img src="docs/screenshot.jpg" width="820" alt="Three letters typed into Thyra, and Theke is the first answer">

- Knows what you meant: `actmon` is Activity Monitor
- Answers sums while you type; dates and units with one switch
- Remembers what you copied, encrypted on your disk
- Removes an app together with the files it left behind, after showing you the list
- Your own command is one small Lua file

## Install

You need a Mac with Apple Silicon and macOS 13 or later.

```sh
brew install --cask kalon-apps/tap/thyra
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
