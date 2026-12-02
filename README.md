# riftpm

The Rift plugin manager. riftpm installs and updates Git-hosted Rift plugins.

## Installation

The Rift configuration directory is `%APPDATA%\rift` on Windows and `$XDG_CONFIG_HOME/rift` on Unix. When `XDG_CONFIG_HOME` is unset, the Unix default is `~/.config/rift`.

Place riftpm in the configuration directory's `plugins/riftpm` folder. The folder must contain `init.lua` and `riftpm.lua`. Rift discovers the folder through `init.lua`; it does not use `plugin.toml` to find the entrypoint.

Create `plugins.lua` in the configuration directory:

```lua
return {
    { "owner/plugin-name" },
    { url = "https://example.com/owner/another-plugin.git", branch = "main" },
}
```

Add the following to the configuration directory's `init.lua`:

```lua
local cfg = (_rift_current_plugin_file or ""):gsub("\\", "/"):match("^(.*/)") or "./"
rift.plugin.config("riftpm", {
    plugins = dofile(cfg .. "plugins.lua"),
})
```

Start Rift and run `:PluginSync` to install missing Git plugins. Restart Rift after installation or update so Rift can discover or reload the checkouts. Each plugin must have a root `init.lua` compatible with the current Rift plugin API.

## Plugin specifications

| Field | Meaning |
| --- | --- |
| `[1]` | GitHub shorthand, `"owner/repository"`. |
| `url` | Git remote URL. |
| `dir` | Local plugin directory. A leading `~/` is expanded. |
| `source` | `{ type = "git", url = ... }` or `{ type = "local", path = ... }`. Git sources can also contain `branch`, `tag`, or `commit`. |
| `name` | Override the plugin name derived from the repository or directory. |
| `branch`, `tag`, `commit` | Git ref to track or pin. Specify at most one. |

For top-level Git specifications, put the ref beside `url` or `[1]`. For a `source` table, put the ref inside `source`. Do not combine a `source` table with top-level source or ref fields. Names must be unique.

riftpm does not install or update local `dir` sources. A local plugin must be in a directory Rift discovers to load automatically.

## Commands

| Command | Effect |
| --- | --- |
| `:Plugins` | Show the status of configured plugins. |
| `:PluginSync` | Install missing Git plugins. |
| `:PluginInstall [name]` | Install one plugin, or attempt every configured plugin when no name is given. |
| `:PluginUpdate [name]` | Update one Git checkout, or attempt every configured plugin when no name is given. |

Installation and update run Git jobs asynchronously. An existing checkout is not overwritten. Updates fetch tags, then use the configured branch, tag, or commit. Without a ref, riftpm runs a fast-forward-only pull.

`:PluginReload` is not registered by riftpm itself. To register it from the user's `init.lua`, after the configuration above, add:

```lua
local manager = rift.plugin.require("riftpm")
rift.cmd.register("PluginReload", function(ctx)
    local name = ctx.args[1]
    if not name then
        rift.notify("Usage: :PluginReload <name>", "warn")
        return
    end
    local ok, result, err = pcall(manager.reload, name)
    if not ok then
        rift.notify(tostring(result), "error")
    elseif not result then
        rift.notify(tostring(err), "error")
    end
end, { desc = "Reload a discovered plugin" })
```

The command reloads an already-discovered plugin. It does not discover a newly installed checkout.

## Checkout locations

New Git checkouts go in the configuration directory's `plugins` folder: `%APPDATA%\rift\plugins` on Windows or `$XDG_CONFIG_HOME/rift/plugins` on Unix, with `~/.config/rift/plugins` as the Unix default.

## Lua API

After Rift discovers riftpm, user code can access the manager with:

```lua
local pm = rift.plugin.require("riftpm")
pm.install("plugin-name")
pm.update("plugin-name")
pm.sync()
pm.reload("plugin-name")
pm.unload("plugin-name")
```

`reload` and `unload` call Rift's native lifecycle APIs. Those APIs are user-only and require an already-discovered plugin. Plugin-owned code cannot use `reload` or `unload` to control another plugin.
