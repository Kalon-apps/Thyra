# Thyra, the whole guide

A small, quick launcher for macOS that you use from the keyboard. Press `⌥Space`, type a few letters,
press `Return`. *Thyra* (θύρα) is Greek for door.

- **Opens** apps, web addresses, saved links, system settings and files.
- **Runs** commands: sleep, empty the Trash, screenshots, text from the screen, colour picker, emoji.
- **Remembers** what you copied, encrypted on disk.
- **Drag and drop**: pull a file or something you copied out of the list and drop it in another app.
- **Answers** sums and looks up words; with one switch also dates, units and currencies.
- **Removes** apps together with the files they leave behind, after you have seen the list.
- **Cleans up** caches, logs, old builds and downloads: you see the sizes, choose, and are asked once.
- **Grows** with your own commands: one Lua file or one line of shell each.

It finds what you meant: `actmon` is Activity Monitor, and `teams` doesn't bring up everything that
happens to have those letters somewhere.

## Install

You need macOS 13 or later and Apple's Command Line Tools (`xcode-select --install`).

```sh
git clone --recurse-submodules https://github.com/Kalon-apps/Thyra.git
cd Thyra
make install
```

This builds the app, puts it into `/Applications` and starts it. The first build makes a self-signed
certificate in a keychain of its own, so that macOS keeps Thyra's permissions when you update.
`make app` only builds it, and `make uninstall` removes it.

Pasting and reading menus need the Accessibility permission. **Thyra Accessibility** in the launcher
shows whether Thyra has it and opens the right page.

## Settings

Everything is in `~/.config/thyra/config.toml`, which explains each setting and is applied when you save
it. **Settings** and **Keybinds** in the launcher change the same file.

A mistake in the file is the first thing the launcher shows, with its line, and Return opens the file. Until
it is gone the settings from before stay in use. If Thyra was started with the mistake, there are none, and
only apps can be found.

What the list shows is up to you, one switch for each kind of row:

```toml
[show]
launcher_commands = false       # not the launcher's own commands
labels = false                  # no "Application" and "Command" on the right
hide = ["script:lua:work-"]     # nor any command whose id begins like this
```

A kind of row can also wait behind a prefix, so that it's there when you want it and out of the way when
you don't:

```toml
[prefix]
links = "/"                     # `/ git` finds saved links, `/` alone lists all of them

[prefix.commands]
"script:lua:work-" = ";"        # `;` for the commands whose id begins like this
```

`git` alone then finds neither. **Prefixes** in the launcher lists the ones you have.

Things that need another program or an account, such as Spotify, Steam or running coding agents, are off
until you switch on their extension.

## Your own commands

Save this as `~/.config/thyra/commands/slug.lua`, and **Copy Slug** is in the list:

```lua
--[[thyra
name = "Copy Slug"
argument = "Text"
output = "copy"
]]
return thyra.query:lower():gsub("[^a-z0-9]+", "-"):gsub("^%-", ""):gsub("%-$", "")
```

There are [more examples](../examples/lua/), the [built-in modules](../plugins/), and a
[reference](reference.md) with everything a command can do.

## Family

Thyra works alone, and together with [Kalon](https://github.com/Kalon-apps/Kalon), the status bar,
[Galene](https://github.com/Kalon-apps/Galene), the window manager, and
[Theke](https://github.com/Kalon-apps/Theke), the file manager.

## Where it comes from

Thyra is based on [raymarch](https://github.com/SylvanFranklin/raymarch) by Sylvan Franklin, and most of
the code comes from there. Sylvan Franklin did not make this version and does not support it, so please
don't send questions or bugs about Thyra there.

The changes: a stricter search, a switch for every kind of row, Homebrew suggestions while you type,
files of a removed app that are kept unless you select them, and a new icon. Dictation, the password
manager and the parts that update or change the app by itself are not included.

## Licence

[MIT](../LICENSE), © 2026 Sylvan Franklin and Swarnim114. The licences of
[Lua](../assets/Lua-LICENSE.txt) and [Unicode](../assets/Unicode-LICENSE.txt) are included.
