# riftpm

The Rift plugin manager. Registers plugins from a spec list, resolves dependencies, loads them eagerly or lazily (on filetype, extension, event,
command, key, or a predicate), and clones/updates git-hosted plugins on demand.

A standalone project, distributed from [Monster0506/riftpm](https://github.com/Monster0506/riftpm). The steps below drop it into any [rift](https://github.com/Monster0506/rift) install.

## Contents

```
riftpm/
  plugin.toml    # manifest (name, version, entry = "riftpm.lua")
  riftpm.lua     # the manager; registers require("riftpm") and rift.pm
  README.md
```

## How Rift loads plugins

Rift's core loader reads only top-level `.lua` files in the plugins directory (sorted, at startup). It does not recurse into subfolders and does not read `plugin.toml`, so a plugin sitting in a subfolder is never loaded by the core on its own.

For each plugin in your spec riftpm `dofile`s that plugin's `init.lua` (cloning the repo first, for git sources). That is how subfolder plugins load, and why they can load lazily on a trigger instead of eagerly at startup.

riftpm itself lives in the `riftpm/` subfolder, so the core never auto-loads it. Rift runs your config `init.lua` last, so it must put `plugins/riftpm/` on `package.path`, `require` riftpm, and hand it your spec.

## Recommended install

Layout (config dir: `%APPDATA%\rift\` on Windows, `~/.config/rift/` on Linux/Mac):

```
<config>/
  init.lua                # bootstrap
  plugins/
    plugins.lua           # your spec list
    riftpm/               # this package
      riftpm.lua  plugin.toml  README.md
    <other plugin folders>/
```

1. Clone riftpm into a `riftpm/` subfolder of your plugins directory:

   ```sh
   git clone https://github.com/Monster0506/riftpm ~/.config/rift/plugins/riftpm
   ```

   ```powershell
   # Windows (PowerShell)
   git clone https://github.com/Monster0506/riftpm "$env:APPDATA\rift\plugins\riftpm"
   ```

2. Create the config `init.lua` (`~/.config/rift/init.lua` or `%APPDATA%\rift\init.lua`). Rift runs it last, so it is the place to wire up riftpm

   ```lua
   -- <config>/init.lua
   local cfg = (_rift_current_plugin_file or ""):gsub("\\", "/"):match("^(.*/)") or "./"
   package.path = package.path
       .. ";" .. cfg .. "plugins/riftpm/?.lua"   -- require("riftpm")
       .. ";" .. cfg .. "plugins/?.lua"          -- require("plugins")

   require("riftpm").setup({
       plugins = require("plugins"),
   })
   ```

3. Create `plugins/plugins.lua` with your spec. Git plugins need a name. Local plugins take an absolute or `~`-prefixed path:

   ```lua
   -- <config>/plugins/plugins.lua
   return {
       { "Monster0506/rift-rust-analyzer", ft = "rust" },
       {
           source = { type = "local", path = "~/.config/rift/plugins/rift-markdown" },
           name   = "rift-markdown",
           ext    = { "md", "markdown" },
           ft     = "markdown",
       },
   }
   ```

4. Start Rift and run `:PluginSync` to clone any git plugins that are missing.

Git-hosted plugins are cloned into the install-data directory (`%LOCALAPPDATA%\rift\plugins\` on Windows, `~/.local/share/rift/plugins/` on Linux/Mac). riftpm bundles no plugins by default.

## Spec fields

| Field     | Type          | Meaning                                              |
| --------- | ------------- | ---------------------------------------------------- |
| `[1]`     | string        | `"author/repo"` GitHub shorthand                     |
| `source`  | table         | `{ type="git", url=... }` or `{ type="local", path=... }` |
| `url`     | string        | Explicit git remote URL                              |
| `dir`     | string        | Local path (absolute or `~/...`)                     |
| `name`    | string        | Override the canonical plugin name                   |
| `branch` / `tag` / `commit` | string | Git ref to check out / pin                  |
| `event`   | string / list | Lazy: load when this editor event fires              |
| `ft`      | string / list | Lazy: load when a buffer of this filetype opens      |
| `ext`     | string / list | Lazy: load when a file with this extension opens     |
| `cmd`     | string / list | Lazy: register a stub command; load on first call    |
| `keys`    | string / list | Lazy: register stub keymaps; load on first press     |
| `trigger` | table / fn    | Explicit lazy trigger(s); see below                  |
| `requires`| string / list | Dependencies, loaded first                           |
| `priority`| number        | Eager load order, higher first (default 50)          |
| `enabled` | boolean       | Set `false` to skip the plugin                       |
| `cond`    | function      | Load only if it returns `true`                       |
| `refire`  | boolean       | Re-fire the triggering event after load (default true) |
| `opts`    | table         | Passed verbatim to the plugin's `M.setup(opts)`      |
| `init`    | function      | Runs at startup, before load (even when lazy)        |
| `config`  | function      | Runs after load, receives the plugin module          |

A spec with no lazy trigger loads eagerly at startup.

## Lazy triggers and event re-fire

Lazy plugins load the first time a trigger matches. `ft`, `ext`, and `event`
triggers all watch `BufOpen`; combine them to load on whichever fires first, 
e.g. a markdown plugin that should load on the extension or the detected
filetype:

```lua
{ "monster0506/rift-markdown", ext = { "md", "markdown" }, ft = "markdown" }
```

riftpm re-fires the triggering event into the handlers the plugin registers
during load (on by default; set `refire = false` to avoid this behavior), so the buffer that
caused the load is handled without the plugin special-casing it. Every later
matching buffer is served by the plugin's own persistent handler, so it needs
just one thin, filtered handler:

```lua
function M.setup(opts)
    rift.on("BufOpen", function(ev)
        if ev.filetype == "markdown" or (ev.path or ""):match("%.md$") then
            render()
        end
    end)
end
return M
```

## Commands

| Command                  | What it does                                  |
| ------------------------ | --------------------------------------------- |
| `:Plugins`                 | Status of every registered plugin             |
| `:PluginSync`              | Install all plugins missing from disk         |
| `:PluginInstall [name]`    | Install one plugin (or all missing)           |
| `:PluginUpdate [name]`     | `git pull` one plugin (or all) and reload       |
| `:PluginReload <name>`     | Unload then reload a plugin                   |

## Public API

```lua
local pm = require("riftpm")

pm.setup({ plugins = {...} })
pm.load("name")
pm.unload("name")
pm.reload("name")
pm.install("name")
pm.update("name")
pm.sync()
```
