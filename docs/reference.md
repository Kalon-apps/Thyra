# Thyra reference

## Extensions

| Extension | Commands or settings | Use |
| --- | --- | --- |
| Symbols | `symbols:emoji`, `symbols:unicode` | Find a character by name or code point. Press `Return` to paste or `⌘C` to copy. |
| Clipboard | `clipboard:history`, `clipboard:typewrite` | Paste an earlier copy or type the clipboard as keystrokes. |
| macOS | `macos:procs`, `macos:ports` | Find a process by CPU use or see which process owns a port. |
| Spotify | `spotify:play_pause` | Toggle playback. |
| Send to Phone | `[extensions.taildrop]` | Select a file or PDF and press `⌘D` to send it to your phone with Taildrop. |
| Devices | `bluetooth:devices`, `wifi:join` | Connect a paired device or join a network. |
| App removal | `[extensions.uninstall]` | Select an app and press `⌘X`. Review its files before removal. For a Homebrew cask, Thyra also runs `brew uninstall --zap --force`. |
| Words | `words:dictionary`, `words:synonym_search` | Look up definitions or synonyms in the macOS dictionaries. Press Enter to copy a result. |
| Semantic search | `[extensions.semantic]` | Find an app or command by meaning with a local embeddings server. |

## Plugins

A plugin is a separate program with its own releases. Thyra contains no plugin code and works without
any plugin. Install one with Homebrew, then turn on its extension. Thyra starts the program and talks to
it through pipes.

| Plugin | Install | Extension | Use |
| --- | --- | --- | --- |
| thyra-vault | `brew install sylvanfranklin/thyra/thyra-vault` | `[extensions.passwords]` | A password manager. It syncs across your tailnet and fills logins in Chromium browsers. |
| [thyra-transcribe](https://github.com/SylvanFranklin/thyra-transcribe) | `brew install sylvanfranklin/thyra/thyra-transcribe` | `[extensions.transcribe]` | Dictation on device. The first model download is about 820 MB. |

### thyra-vault

| Commands | Use |
| --- | --- |
| `passwords:search`, `passwords:username`, `passwords:add` | Paste a password or username, or create a login. |
| `passwords:import`, `passwords:audit`, `passwords:sync`, `passwords:lock` | Import logins, review weak or reused passwords, sync across your tailnet, or lock this device. |
| `passwords:browser_setup`, `passwords:sites` | Set up autofill in a Chromium browser or open a saved site. |

The source of thyra-vault is not public. The Homebrew formula installs a signed binary.

**Browser setup.** Run `passwords:browser_setup`. Open `chrome://extensions`, enable **Developer mode**, select **Load unpacked**, and choose the folder shown in Finder. Press `⌘⇧L` to fill the last login used on a site. Entries match exact origins; choose a login in the popup search to explicitly link another origin.

**Vault security.** The master password is asked once every 7 days (`extensions.passwords.unlock_days`; 0 = until quit). The unlock lasts across sleep, screen lock and restarts: the vault key stays in a keychain item that only Thyra reads without a prompt, and Thyra gives it only to the thyra-vault it came from (checked by code signature). `auto_lock_after` (seconds of inactivity) and `lock_on_sleep` lock sooner; both are off by default. `passwords:lock` locks and removes the kept key. The browser extension fills with ⌘↩ and needs no prompt when a signed Chromium browser started its host; any other caller gets a Touch ID prompt (`browser_confirm = true` prompts for the browser too). For a compromised key, use the vault CLI’s `recover NEW_DIRECTORY` command to create a fresh key and sync identity; changing the master password alone does not revoke a stolen key.

**Audit actions.** On an individual password in `passwords:audit`, open `⌘K` for **Dismiss from Audit** (`⌘⇧D`) or **Set as Guaranteed Current** (`⌘⇧G`). Dismissal keeps the password saved; `passwords:search` offers **Restore to Audit**. Confirmation records your assertion, ranks it before guesses, and leaves weakness/reuse warnings active. Reviews are encrypted and synced, and expire when credentials change.

### thyra-transcribe

| Commands | Use |
| --- | --- |
| `transcribe:record`, `transcribe:history`, `transcribe:models` | Dictate, browse past transcripts, or check model downloads. |

## Configuration

Open `thyra:settings` or edit `$XDG_CONFIG_HOME/thyra/config.toml`. To add a command that speaks the text you enter, add:

```toml
[scripts.say]
name = "Speak text"
run = "say -- {query}"
argument = "text to speak"
```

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
- The optional TOML header starts on the first line. It accepts `name`, `description`, `symbol`, `argument`
  (prompt label), `confirm`, `timeout` (seconds, default 30), `cwd` and `output`.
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
  either text to copy or an HTTP or HTTPS URL to open.

```lua
return {{
    title = "Thyra", symbol = "link",
    actions = {
        {title = "Open Repository", url = "https://github.com/SylvanFranklin/thyra"},
        {title = "Copy Install Command", copy = "brew install --cask thyra"}
    }
}}
```

Only install trusted scripts. They run with your account's access. Keep untrusted
input out of shell commands such as `os.execute`.

## Development

```sh
git clone https://github.com/SylvanFranklin/thyra.git
cd thyra
make setup
make run
```

Run `make setup` in each new worktree to check out the pinned Lua library.
[Plugins](#plugins) are separate programs: the launcher builds and passes its tests without them.

| Command | Use |
| --- | --- |
| `make check` | Validate the config and print its path. |
| `make test`, `make bench` | Run tests or measure launcher performance on your Mac. |
| `make install` | Integrate the current branch into local `main`, build, install, and restart. |
| `make watch` | Reinstall after source changes. |
