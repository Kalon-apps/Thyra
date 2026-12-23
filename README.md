# Raymarch

Command palette with Lua scripting.

```sh
brew tap sylvanfranklin/raymarch
brew trust sylvanfranklin/raymarch
brew install --cask raymarch
```

Save as `~/.config/raymarch/commands/slug.lua`:

```lua
--[[raymarch
name = "Copy Slug"
argument = "Text"
output = "copy"
]]
return raymarch.query:lower():gsub("[^a-z0-9]+", "-"):gsub("^%-", ""):gsub("%-$", "")
```

Press `⌥Space` and run **Copy Slug**.

[Examples](examples/lua/) · [Built-in modules](plugins/) · [Reference](docs/reference.md)

[MIT](LICENSE)
