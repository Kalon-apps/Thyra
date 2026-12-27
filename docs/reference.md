# Thyra reference

## Extensions

| Extension | Commands or settings | Use |
| --- | --- | --- |
| Symbols | `symbols:emoji`, `symbols:unicode` | Find a character by name or code point. Press `Return` to paste or `⌘C` to copy. |
| Clipboard | `clipboard:history`, `clipboard:typewrite` | Paste an earlier copy or type the clipboard as keystrokes. |
| Drag and drop | Files, folders, apps, clipboard history | Drag a row into another app. It gets a copy, a picture as a file or as the picture itself. |
| macOS | `macos:procs`, `macos:ports` | Find a process by CPU use or see which process owns a port. |
| Spotify | `spotify:play_pause` | Toggle playback. |
| Send to Phone | `[extensions.taildrop]` | Select a file or PDF and press `⌘D` to send it to your phone with Taildrop. |
| Devices | `bluetooth:devices`, `wifi:join` | Connect a paired device or join a network. |
| App removal | `[extensions.uninstall]` | Select an app and press `⌘X`. Or run **Uninstall Applications** to look for one. Review its files before removal: they are kept unless you select them. |
| Storage | `cleaner:storage` | See what takes space and remove what you choose. See [Clean Up Storage](#clean-up-storage). |
| Words | `words:dictionary`, `words:synonym_search` | Look up definitions or synonyms in the macOS dictionaries. Press Enter to copy a result. |
| Semantic search | `[extensions.semantic]` | Find an app or command by meaning with a local embeddings server. |

### Clean Up Storage

Type `clean`. The list shows what can go, the largest first, while the sizes are still being measured. `Return` opens
a kind; there it takes a line out or in, and `⌘Return` shows it in Finder. The first line asks once, with the number
and the size. `Escape` goes a step back, and stops a removal that is under way.

| Kind | How it goes | Chosen for you |
| --- | --- | --- |
| Caches of apps | Well-known ones are deleted, all others go to the Trash. A running app keeps its cache. | Yes, except Spotify's, which may hold downloaded songs |
| Caches of developer tools | With the tool's own command, else deleted. | Yes, except test browsers |
| Versions that Homebrew has replaced | With `brew cleanup`, for good. It also clears its old downloads and logs. | No |
| Logs and crash reports | To the Trash | Yes |
| `node_modules`, `.build` and `target` of projects in which nothing changed for 60 days | To the Trash | No |
| Installers and large files that came to Downloads more than 60 days ago | To the Trash | No |
| Trash | Emptied by Finder, after its own question | No |
| Folders of apps that are gone, iPhone backups | Only shown | |

- Only the places in this table can be cleaned. No setting adds others, and links are never followed.
- Everything is checked again right before it goes. What changed or is in use by then stays, and the result says why.
- A cache that also holds sign-ins, cookies or unsaved work isn't listed.
- "Up to" before a size means that copies elsewhere share the space, so less may come back.
- Every removal is written to `$XDG_DATA_HOME/thyra/cleaner.log` (`~/.local/share` by default), with the full path it had
  and its place in the Trash. Finder's Put Back may be missing there.
- macOS guards Downloads, the Trash and iPhone backups. Without Full Disk Access the list says so and asks for nothing.
- `[extensions.cleaner]` switches kinds off, names your project folders, and lists folders to leave alone, as full paths. While
  one of them is wrong, nothing can be removed, and the list says which line to change.

## What the search lists

Each kind of row has a switch in `config.toml`:

| Row | Switch |
| --- | --- |
| Apps, commands, links, web addresses, fallbacks, labels | `[show]` |
| Commands that belong together | `show.hide`, by the beginning of their ids |
| A single app or command | `[buried]`, or `⌘B` on it |
| Files, calculations, agents, music and other extras | `enabled` under `[extensions.<id>]` |
| System settings | `extensions.system_settings.in_search` |
| The list before you type | `search.expanded` |
| The bar at the bottom | `appearance.footer` |

A command that is left out keeps its hotkey. The search puts names that begin with the text first, then
names with a word that begins with it, then the rest; what you use often comes first within each group.

### Prefixes

A kind of row with a prefix is in the list only after you type the prefix. All prefixes are empty at first,
so everything is in the normal list.

```toml
[prefix]
links = "/"
files = "'"

[prefix.commands]
"script:lua:work-" = ";"
```

| You type | You see |
| --- | --- |
| `wall` | Apps and other commands, but no links, files or work commands |
| `;` | All work commands |
| `; wall` or `;wall` | Work commands that match `wall` |
| `/ git` | Saved links that match `git` |
| `'` | What to type, since files need a part of their name |
| `12 * 8` | 96, because sums have no prefix |

- `[prefix]` has `apps`, `mac_commands`, `launcher_commands`, `own_commands`, `links`, `web_addresses` and
  `fallbacks`, and the extensions `files`, `system_settings`, `calculator`, `natural_calc`, `brew`, `steam`,
  `rex`, `herdr` and `semantic`.
- `[prefix.commands]` is for commands by the beginning of their ids, or for one command by its whole id. The
  longest beginning that fits counts, before the kind of the command. An empty text puts them into the
  normal list.
- Kinds can share a prefix. When several prefixes fit the text, the longest counts. Capital letters don't matter.
- A prefix that ends in a letter or a digit needs a space after it: `b` begins `b wget`, not `brave`.
- A prefix that a sum can begin with, such as `-` or `2`, is refused, and so is one with a space at its
  beginning or end. `thyra --check` says which.
- What `[show]` or an extension's `enabled` turns off isn't behind its prefix either.
- Fallbacks are in the list they belong to: the normal one, or behind their own prefix. They get the text
  without the prefix.
- The right of the search field names what a prefix searches. `thyra:prefixes` lists all of them.

## Configuration

Open `thyra:settings` or edit `$XDG_CONFIG_HOME/thyra/config.toml`. To add a command that speaks the text you enter, add:

```toml
[scripts.say]
name = "Speak text"
run = "say -- {query}"
argument = "text to speak"
```

A command can show the icon of an app instead of a symbol. `app` takes the app's path or its bundle
identifier. If the app isn't on your Mac, the command shows its `symbol`. `words` holds more words that find the
command; they aren't shown:

```toml
[scripts.notes]
name = "New Note"
run = "open notes://"
app = "com.apple.Notes"
symbol = "note.text"
words = "memo write down"
```

A symbol you set under `[commands.symbols]` shows instead of the app's icon. An app you install or remove
counts the next time Thyra looks through your apps.

Programs that write commands for Thyra can find the keys it takes under `ThyraCommandKeys`, and those of a row's action under `ThyraActionKeys`, in the app's
`Info.plist`. A version without that entry doesn't know `app` and `words` and refuses a command that has them.

To group web links under one command, add a table under `[link_groups]`. The example below adds `work:search`, which lists its links. Type to filter them and press `Return` to open one:

```toml
[link_groups.work]
"Issue tracker" = "https://tracker.example.com"
"Build status" = "https://ci.example.com"
```

### Lua plugins

Thyra ships with Lua and [22 built-in modules](../plugins/). To add your own
command, save a Lua file in the `commands` folder next to `config.toml`.
Thyra reads the TOML header to register it and starts a separate Lua
process when you select it.

The [Lua examples](../examples/lua/) are ready to copy into your commands folder.

| Plugin | What it does | Output mode |
| --- | --- | --- |
| [Lua Ports](../examples/lua/ports.lua) | Find the process listening on a TCP port, like `macos:ports`. | `items` |
| [Lua Activity](../examples/lua/activity.lua) | Filter a snapshot of running processes sorted by CPU use, like `macos:procs`. | `show` |
| [Copy Slug](../examples/lua/slug.lua) | Turn “My First Post” into `my-first-post` and copy it. | `copy` |

To try Lua Ports, run these commands from the repository root. Substitute
`activity.lua` or `slug.lua` to install another example.

```sh
dir="${XDG_CONFIG_HOME:-$HOME/.config}/thyra/commands"
mkdir -p "$dir"
cp -i examples/lua/ports.lua "$dir/"
```

Open **Lua Ports** and type a port number, process name or PID. The plugin runs
`lsof` once and returns a row for each listening TCP address and process.
Thyra filters the rows locally. Press Return to copy a row or ⌘K to copy
just the PID or address. Reopen the command to refresh the list.

#### Override a built-in

To replace `macos:ports` while keeping its aliases, usage history and shortcuts,
put a standalone command at `plugins/macos/ports.lua` next to your config.

```sh
dir="${XDG_CONFIG_HOME:-$HOME/.config}/thyra/plugins/macos"
mkdir -p "$dir"
cp -i examples/lua/ports.lua "$dir/ports.lua"
```

This example replaces the live process panel with a read-only snapshot.
Remove the override to restore the original. Only IDs in the [bundled
directory](../plugins/) support overrides. Extension toggles and disabled commands
still apply. An override changes the command itself. Other extension features,
such as Steam results in root search, remain active.

#### Write a command

Save this file as `~/.config/thyra/commands/slug.lua`
(or use `$XDG_CONFIG_HOME/thyra/commands/`). Search for **Copy Slug** and enter some text.

```lua
--[[thyra
name = "Copy Slug"
description = "Turn a title into a lowercase URL slug and copy it to the clipboard."
argument = "Text"
output = "copy"
symbol = "link"
]]
return thyra.query:lower():gsub("[^a-z0-9]+", "-"):gsub("^%-", ""):gsub("%-$", "")
```

Each top-level `.lua` file adds one command. Use letters, digits, hyphens and underscores
in the filename. Its ID is `script:lua:slug` for aliases, hotkeys, symbols and disabling.
Delete the file to remove the command. With `live_reload` on, saves take effect automatically.

- Add a short `description` using words you would search for. With semantic search
  enabled, Thyra sends the command name and description to your configured
  embeddings server. Editing the description updates the index on the next search.
  The same optional field works in `[scripts.<id>]` for shell commands.
- The optional TOML header starts on the first line. It accepts `name`, `description`, `symbol`, `app`
  (the path or bundle identifier of an app whose icon it shows), `words` (hidden words that find it), `argument`
  (prompt label), `confirm`, `timeout` (seconds, default 30), `cwd` and `output`.
- `choices = ["One", "Two"]` shows these texts as a list to choose from by typing a few letters. Nothing runs
  until one is chosen; then `thyra.query` is that text. With `search_choices = true` the root search finds them too.
- `thyra.query` holds the input verbatim or an empty string. `thyra.directory` is
  the commands folder. For shared code, put a module in `commands/lib/text.lua` and
  call `require("lib.text")`. Files in subdirectories never appear as commands.
- Return text, a number or a list of lines. Printed output also counts. The default
  `show` opens a filterable list. Other modes are `copy`, `paste`, `notify` and `silent`.
- Discovery runs in the background. Only invoking a command starts a fresh Lua process.
  To support installed Lua modules, Thyra checks `/opt/homebrew/bin`,
  `/usr/local/bin` and `/opt/local/bin` before using the bundled interpreter.
  For an unbundled development build, install Lua with `brew install lua`.
  Run `thyra --check` to validate headers and compile command files without executing them.

For a filterable list of links, use **items**. The script runs once when opened.
Thyra filters the returned titles and addresses locally.

```lua
--[[thyra
name = "Project Links"
output = "items"
argument = "Filter links"
]]
return {
    {title = "Issues", url = "https://example.org/issues"},
    {title = "Docs", url = "https://example.org/docs"}
}
```

Use **search** for live results. Thyra waits for a 150 ms pause in typing,
runs at most one query at a time per panel, and discards stale results. The argument
sets the search placeholder. Return a list of records with a required title and
optional label, detail text, and HTTP or HTTPS URL. Enter opens the URL or copies
the title. The detail pane appears in search mode. Helpers can write the same
records as one JSON array to stdout. Keep diagnostic messages on stderr.

#### Helpers and actions

- `thyra.exec({"/usr/bin/printf", "%s", thyra.query})` returns stdout.
  Pass each argument separately. On failure it returns `nil`, an error and stdout.
- `thyra.open(target)` opens a file or URL with the default macOS application.
- `thyra.clipboard.read()` and `thyra.clipboard.write(text)` access plain text.
- In `items` or `search`, give each row an optional SF Symbol and a list of actions.
  Return runs the first action. The others appear in ⌘K. Each action takes
  one of text to copy (`copy`), an HTTP or HTTPS URL to open (`url`) or a program to start (`run`). `run` is the
  program's full path and its arguments, such as `{"/usr/bin/open", "-a", "Music"}`. No shell reads them.

```lua
return {{
    title = "Thyra", symbol = "link",
    actions = {
        {title = "Open Repository", url = "https://example.org/thyra"},
        {title = "Copy Install Command", copy = "make install"}
    }
}}
```

Only install trusted scripts. They run with your account's access. Keep untrusted
input out of shell commands such as `os.execute`.

## Development

```sh
make setup
make run
```

Run `make setup` in each new worktree to check out the pinned Lua library.

Only the installed Thyra with the usual folders uses the Keychain. One that still lies in `.build`, or that has
`XDG_CONFIG_HOME` or `XDG_DATA_HOME` elsewhere, forgets copied text and typed passwords when it ends.

| Command | Use |
| --- | --- |
| `make check` | Validate the config and print its path. |
| `make test`, `make bench` | Run tests or measure launcher performance on your Mac. |
| `make install` | Build, install to `/Applications` and restart. |
| `make watch` | Reinstall after source changes. |
