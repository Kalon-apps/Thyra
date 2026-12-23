# Bundled Lua modules

Each file is named after its command. For example, [macos/ports.lua](macos/ports.lua)
implements the parser and filter for `macos:ports`. Raymarch packages this tree in
`Raymarch.app/Contents/Resources/plugins`. The app uses its embedded Lua 5.4
runtime, so built-ins work without a system Lua installation.

| Modules | Lua handles | Swift handles |
| --- | --- | --- |
| [macOS](macos/) | Process and port parsing and filtering, sleep timing, power events, Trash and caffeine actions | Refresh, PID verification, confirmations, Apple Events and power assertions |
| [Downloads](downloads/) and [PDFs](pdf/) | File selection, deduplication and ordering | Filesystem access, media types, previews, Finder and Locator |
| [Clipboard](clipboard/) and [Spotify](spotify/) | Keystroke planning and playback commands | Grapheme boundaries, Escape, Accessibility and Automation |
| [Wi-Fi](wifi/) and [Bluetooth](bluetooth/) | Device ranking, network selection and battery labels | Hardware access, passwords and connection requests |
| [Words](words/) | Grouping synonyms and removing usage labels | Dictionary access and Unicode matching |
| [Homebrew](brew/) | Command parsing, arguments, progress labels and completion text | Job lifetime, output capture and log views |
| [Steam](steam/) and [Taildrop](taildrop/) | Manifest parsing, launch URLs, target selection and transfer arguments | Icons, search, file picker and subprocesses |
| [Rex](rex/) and [Herdr](herdr/) | Session parsing, agent states and CLI requests | Refresh, previews, messaging UI and subprocesses |

## Editing a built-in

Return a table of named functions. Each takes one value and returns one value.
The Swift adapter calls a function with `LuaPlugin.call` and specifies its expected
result type. For example, this is the input and output of the caffeine toggle.

```lua
local plan = dofile("plugins/macos/caffeinate.lua").run(false)
assert(plan.awake == true)
```

The bridge accepts strings (including NUL), booleans, numbers, arrays and
string-keyed tables. Use dense arrays starting at 1. An empty table becomes an
empty array. Return nil for an absent optional result. Batch a list into one
call, since each invocation gets a fresh state. Available libraries are base,
math, string, table and utf8. Modules have no file, process or network API.
Pass data as values and keep native actions in the adapter.

Register a new ID in [LuaPlugin.swift](../Sources/RaymarchCore/LuaPlugin.swift),
add its command and semantic description, and test its behavior in
[RaymarchCoreTests](../Tests/RaymarchCoreTests/). Run `make test` and `make check`.
After pulling a change to the Lua submodule, run `git submodule update --init`.

## Personalizing a command

A user override is a standalone [Lua command](../docs/reference.md#lua-plugins). It runs
only when invoked and replaces the whole command, including its panel. Use
[the examples](../examples/lua/) for these scripts. The bundled modules above
are internal to Raymarch and run during scans and searches.
