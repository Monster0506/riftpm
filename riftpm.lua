if package.loaded["riftpm"] then return package.loaded["riftpm"] end

local M = {}

local _plugins = {}

local _real_on = rift.on

local _windows = package.config:sub(1, 1) == "\\"

local function norm(p)
    return (p or ""):gsub("\\", "/"):gsub("/+$", "")
end

local function expand(p)
    p = norm(p)
    if p:sub(1, 1) == "~" then
        local home = _windows
            and (os.getenv("USERPROFILE") or "")
            or  (os.getenv("HOME") or "")
        p = norm(home) .. p:sub(2)
    end
    return p
end

local function join(a, b)
    return norm(a) .. "/" .. (norm(b):gsub("^/+", ""))
end

local function installed_dir()
    if _windows then
        return join(norm(os.getenv("LOCALAPPDATA") or os.getenv("APPDATA") or "."), "rift/plugins")
    end
    local xdg = os.getenv("XDG_DATA_HOME")
    if xdg and xdg ~= "" then return join(norm(xdg), "rift/plugins") end
    return join(norm(os.getenv("HOME") or "."), ".local/share/rift/plugins")
end

local function this_dir()
    local src = _rift_current_plugin_file
        or debug.getinfo(1, "S").source:gsub("^@", "")
    return norm(src):match("^(.*/)") or "./"
end

local function user_config_dir()
    if _windows then
        return join(norm(os.getenv("APPDATA") or "."), "rift")
    end
    local xdg = os.getenv("XDG_CONFIG_HOME")
    if xdg and xdg ~= "" then return join(norm(xdg), "rift") end
    return join(norm(os.getenv("HOME") or "."), ".config/rift")
end

local function add_lua_path(plugin_dir)
    local pat = norm(plugin_dir) .. "/lua/?.lua"
    if not package.path:find(pat, 1, true) then
        package.path = package.path .. ";" .. pat
    end
end

local function glob_match(pattern, str)
    if not pattern then return true end
    local lp = pattern
        :gsub("([%.%+%-%^%$%(%)%[%]%{%}%%])", "%%%1")
        :gsub("%*", "[^/]*")
        :gsub("%?", "[^/]")
    return (str or ""):match("^" .. lp .. "$") ~= nil
end

local function ext_match(exts, path)
    if not path then return false end
    local e = path:match("%.([%w]+)$")
    if not e then return false end
    e = e:lower()
    for _, x in ipairs(exts) do
        if tostring(x):lower() == e then return true end
    end
    return false
end

local function repo_name(s)
    return s:match("[^/]+$") or s
end

local function normalize_source(raw)
    if type(raw.source) == "table" then
        local src = raw.source
        if src.type == "git" then
            local name = src.url:match("/([^/.]+)%.git$")
                      or src.url:match("[^/]+$")
                      or src.url
            name = raw.name or name
            return {
                type   = "git",
                url    = src.url,
                branch = src.branch,
                tag    = src.tag,
                commit = src.commit,
            }, name, join(installed_dir(), name)
        elseif src.type == "local" then
            local path = expand(src.path or "")
            local name = raw.name or (path:match("[^/]+$") or path)
            return { type = "local", path = path }, name, path
        end
        return nil, nil, nil
    end

    if type(raw[1]) == "string" then
        local s    = raw[1]
        local name = raw.name or repo_name(s)
        return {
            type   = "git",
            url    = "https://github.com/" .. s .. ".git",
            branch = raw.branch,
            tag    = raw.tag,
            commit = raw.commit,
        }, name, join(installed_dir(), name)
    end

    if raw.url then
        local name = raw.name
                  or raw.url:match("/([^/.]+)%.git$")
                  or raw.url:match("[^/]+$")
                  or raw.url
        return {
            type   = "git",
            url    = raw.url,
            branch = raw.branch,
            tag    = raw.tag,
            commit = raw.commit,
        }, name, join(installed_dir(), name)
    end

    if raw.dir then
        local path = expand(raw.dir)
        local name = raw.name or (path:match("[^/]+$") or path)
        return { type = "local", path = path }, name, path
    end

    return nil, nil, nil
end

local function normalize_trigger(t)
    if type(t) == "function" then
        return { type = "fn", fn = t }
    end
    if type(t) ~= "table" then return nil end

    if t.event then
        return { type = "event", event = t.event, pattern = t.pattern, when = t.when }
    end
    if t.ft then
        local ft = t.ft
        return {
            type  = "event",
            event = "BufOpen",
            when  = function(ev) return ev.filetype == ft end,
        }
    end
    if t.ext then
        local exts = type(t.ext) == "table" and t.ext or { t.ext }
        return {
            type  = "event",
            event = "BufOpen",
            when  = function(ev) return ext_match(exts, ev.path) end,
        }
    end
    if t.cmd then
        return { type = "cmd", cmd = t.cmd }
    end
    if t.keys or t[1] then
        local lhs  = t.keys or t[1]
        local mode = t.mode or "n"
        return { type = "keys", lhs = lhs, mode = mode }
    end

    return nil
end

local function normalize_triggers(raw)
    local triggers = {}

    local function push(t)
        local nt = normalize_trigger(t)
        if nt then triggers[#triggers+1] = nt end
    end

    if raw.trigger then
        local t = raw.trigger
        if type(t) == "function" then
            push(t)
        elseif type(t) == "table" then
            if t[1] and type(t[1]) == "table" then
                for _, trig in ipairs(t) do push(trig) end
            else
                push(t)
            end
        end
    end

    if raw.event then
        local evs = type(raw.event) == "table" and raw.event or { raw.event }
        for _, ev in ipairs(evs) do push({ event = ev }) end
    end
    if raw.ft then
        local fts = type(raw.ft) == "table" and raw.ft or { raw.ft }
        for _, ft in ipairs(fts) do push({ ft = ft }) end
    end
    if raw.ext then
        local exts = type(raw.ext) == "table" and raw.ext or { raw.ext }
        push({ ext = exts })
    end
    if raw.cmd then
        local cmds = type(raw.cmd) == "table" and raw.cmd or { raw.cmd }
        for _, cmd in ipairs(cmds) do push({ cmd = cmd }) end
    end
    if raw.keys then
        local ks = type(raw.keys) == "table" and raw.keys or { raw.keys }
        for _, k in ipairs(ks) do
            push(type(k) == "string" and { keys = k } or k)
        end
    end

    return triggers
end

local function normalize(raw)
    if type(raw) ~= "table" then return nil end

    local source, name, dir = normalize_source(raw)
    if not source then return nil end

    local triggers = normalize_triggers(raw)

    return {
        name     = name,
        source   = source,
        dir      = dir,
        main     = raw.main,
        requires = raw.requires,
        enabled  = raw.enabled ~= false,
        cond     = raw.cond,
        priority = raw.priority or 50,
        refire   = raw.refire ~= false,
        opts   = raw.opts or {},
        init   = raw.init,
        config = raw.config,
        triggers = triggers,
        lazy     = #triggers > 0,
        loaded  = false,
        failed  = false,
        load_ms = nil,
        error   = nil,
        _module = nil,
    }
end

local function eligible(p)
    if not p.enabled then return false end
    if type(p.cond) == "function" then
        local ok, result = pcall(p.cond)
        return ok and result == true
    end
    return true
end

local load_with_deps

local function load_plugin(p)
    if p.loaded or p.failed then return end

    add_lua_path(p.dir)

    p._slots = p._slots or {}
    rift.on = function(ev, fn)
        local slot = _real_on(ev, fn)
        p._slots[#p._slots + 1] = { slot = slot, event = ev, fn = fn }
        return slot
    end

    local t0 = os.clock()
    local ok, result

    if p.main then
        ok, result = pcall(require, p.main)
    else
        ok, result = pcall(dofile, p.dir .. "/init.lua")
    end

    rift.on = _real_on

    p.load_ms = math.floor((os.clock() - t0) * 1000)

    if not ok then
        p.failed = true
        p.error  = tostring(result)
        rift.notify("error", "[riftpm] " .. p.name .. ": " .. p.error)
        return
    end

    p.loaded  = true
    p._module = result

    if type(result) == "table" and type(result.setup) == "function" then
        local ok2, err2 = pcall(result.setup, p.opts)
        if not ok2 then
            rift.notify("error", "[riftpm] " .. p.name .. " setup(): " .. tostring(err2))
        end
    end

    if type(p.config) == "function" then
        local ok3, err3 = pcall(p.config, result)
        if not ok3 then
            rift.notify("error", "[riftpm] " .. p.name .. " config(): " .. tostring(err3))
        end
    end
end

load_with_deps = function(p, stack)
    if p.loaded or p.failed then return end
    if not eligible(p) then return end

    if stack[p.name] then
        p.failed = true
        p.error  = "dependency cycle"
        rift.notify("error", "[riftpm] dependency cycle at: " .. p.name)
        return
    end

    stack[p.name] = true

    if p.requires then
        local deps = type(p.requires) == "table" and p.requires or { p.requires }
        for _, dep_spec in ipairs(deps) do
            local n   = repo_name(dep_spec)
            local dep = _plugins[n]
            if dep then
                load_with_deps(dep, stack)
            else
                rift.notify("warn",
                    "[riftpm] " .. p.name .. ": unregistered dependency '" .. dep_spec .. "'")
            end
        end
    end

    stack[p.name] = nil

    if type(p.init) == "function" then pcall(p.init) end

    load_plugin(p)
end

local function register_trigger(p, trig)
    if trig.type == "event" then
        local slot
        slot = rift.on(trig.event, function(ev)
            if p.loaded then rift.off(slot); return end
            if trig.pattern then
                local filename = (ev.path or ""):match("[^/\\]+$") or ""
                if not glob_match(trig.pattern, filename) then return end
            end
            if type(trig.when) == "function" then
                local ok, result = pcall(trig.when, ev)
                if not (ok and result) then return end
            end
            load_with_deps(p, {})
            if p.refire then
                for _, h in ipairs(p._slots or {}) do
                    if h.event == trig.event then pcall(h.fn, ev) end
                end
            end
            rift.off(slot)
        end)

    elseif trig.type == "cmd" then
        local cmd = trig.cmd
        rift.register_command(cmd, function(args)
            local was_loaded = p.loaded
            if not p.loaded then load_with_deps(p, {}) end
            if p.loaded and not was_loaded then
                local entry = _rift_commands and _rift_commands[cmd]
                if type(entry) == "table" and type(entry.fn) == "function" then
                    entry.fn(args)
                end
            end
        end, "Loading " .. p.name .. "...")

    elseif trig.type == "keys" then
        local action_id = "riftpm.lazy." .. p.name .. "." .. trig.lhs
        rift.register_action(action_id, function()
            load_with_deps(p, {})
        end)
        rift.map(trig.mode, trig.lhs, action_id)

    elseif trig.type == "fn" then
        local function check(ev)
            if p.loaded then return true end
            local ctx = {
                buf        = ev.buf or 0,
                filetype   = ev.filetype or rift.get_filetype() or "",
                path       = ev.path or rift.get_filepath() or "",
                line_count = ev.line_count,
            }
            local ok, result = pcall(trig.fn, ctx)
            if ok and result then load_with_deps(p, {}); return true end
            return false
        end
        local s1, s2
        s1 = rift.on("BufOpen",  function(ev) if check(ev) then rift.off(s1); rift.off(s2) end end)
        s2 = rift.on("BufEnter", function(ev) if check(ev) then rift.off(s1); rift.off(s2) end end)
    end
end

local function register(p)
    _plugins[p.name] = p
    for _, trig in ipairs(p.triggers) do
        register_trigger(p, trig)
    end
end

function M.setup(opts)
    opts = opts or {}

    for _, raw in ipairs(opts.plugins or {}) do
        local p = normalize(raw)
        if p then register(p) end
    end

    local eager = {}
    for _, p in pairs(_plugins) do
        if not p.lazy and eligible(p) then eager[#eager+1] = p end
    end
    table.sort(eager, function(a, b) return a.priority > b.priority end)

    local stack = {}
    for _, p in ipairs(eager) do
        load_with_deps(p, stack)
    end

    for _, p in pairs(_plugins) do
        if p.lazy and eligible(p) and type(p.init) == "function" then
            pcall(p.init)
        end
    end
end

function M.load(name)
    local p = _plugins[name]
    if not p then rift.notify("warn", "[riftpm] unknown plugin: " .. tostring(name)); return end
    load_with_deps(p, {})
end

function M.unload(name)
    local p = _plugins[name]
    if p then
        if p._slots then
            for _, h in ipairs(p._slots) do
                pcall(rift.off, h.slot)
            end
            p._slots = {}
        end
        p.loaded  = false
        p.failed  = false
        p.load_ms = nil
        p.error   = nil
        p._module = nil
        if p.main then package.loaded[p.main] = nil end
    end
end

function M.reload(name)  M.unload(name); M.load(name) end

local function on_disk(p)
    for _, sentinel in ipairs({ "plugin.toml", "init.lua" }) do
        local f = io.open(p.dir .. "/" .. sentinel, "r")
        if f then f:close(); return true end
    end
    if p.main then
        local f = io.open(p.dir .. "/" .. p.main .. ".lua", "r")
        if f then f:close(); return true end
        f = io.open(p.dir .. "/lua/" .. p.main .. "/init.lua", "r")
        if f then f:close(); return true end
    end
    return false
end

local function clone_args(p)
    local args = { "clone", "--depth=1" }
    if p.source.branch then
        args[#args + 1] = "--branch"
        args[#args + 1] = p.source.branch
    elseif p.source.tag then
        args[#args + 1] = "--branch"
        args[#args + 1] = p.source.tag
    end
    args[#args + 1] = p.source.url
    args[#args + 1] = p.dir
    return args
end

function M.install(name)
    local p = _plugins[name]
    if not p then
        rift.notify("warn", "[riftpm] unknown plugin: " .. tostring(name))
        return
    end
    if p.source.type ~= "git" then
        rift.notify("info", "[riftpm] " .. name .. " is a local plugin; nothing to install")
        return
    end
    if on_disk(p) then
        rift.notify("info", "[riftpm] " .. name .. " already installed")
        return
    end

    rift.notify("info", "[riftpm] cloning " .. name .. "...")
    local tag = "riftpm:install:" .. name
    rift.spawn("git", clone_args(p), tag)

    local slot
    slot = rift.on("UserEvent", function(ev)
        if ev.name ~= "ShellDone" or ev.tag ~= tag then return end
        rift.off(slot)
        if not ev.success then
            rift.notify("error", "[riftpm] clone failed for " .. name .. ": " .. ev.output)
            return
        end
        if p.source.commit then
            local ctag = "riftpm:checkout:" .. name
            local cslot
            cslot = rift.on("UserEvent", function(cev)
                if cev.name ~= "ShellDone" or cev.tag ~= ctag then return end
                rift.off(cslot)
                if cev.success then
                    rift.notify("info", "[riftpm] installed " .. name)
                else
                    rift.notify("error", "[riftpm] checkout failed for " .. name .. ": " .. cev.output)
                end
            end)
            rift.spawn("git", { "-C", p.dir, "checkout", p.source.commit }, ctag)
        else
            rift.notify("info", "[riftpm] installed " .. name)
        end
    end)
end

function M.update(name)
    local p = _plugins[name]
    if not p then
        rift.notify("warn", "[riftpm] unknown plugin: " .. tostring(name))
        return
    end
    if p.source.type ~= "git" then
        rift.notify("info", "[riftpm] " .. name .. " is a local plugin; nothing to update")
        return
    end
    if not on_disk(p) then
        rift.notify("warn", "[riftpm] " .. name .. " not installed; run :PluginInstall " .. name)
        return
    end

    rift.notify("info", "[riftpm] updating " .. name .. "...")
    local tag = "riftpm:update:" .. name
    rift.spawn("git", { "-C", p.dir, "pull", "--ff-only" }, tag)

    local slot
    slot = rift.on("UserEvent", function(ev)
        if ev.name ~= "ShellDone" or ev.tag ~= tag then return end
        rift.off(slot)
        if ev.success then
            rift.notify("info", "[riftpm] updated " .. name .. "; reloading...")
            M.reload(name)
        else
            rift.notify("error", "[riftpm] update failed for " .. name .. ": " .. ev.output)
        end
    end)
end

function M.sync()
    local missing = {}
    for name, p in pairs(_plugins) do
        if p.source.type == "git" and not on_disk(p) then
            missing[#missing + 1] = name
        end
    end
    table.sort(missing)
    if #missing == 0 then
        rift.notify("info", "[riftpm] all plugins up to date")
        return
    end
    rift.notify("info", "[riftpm] installing " .. #missing .. " missing plugin(s)...")
    for _, name in ipairs(missing) do M.install(name) end
end

rift.register_command("Plugins", function(_)
    local names = {}
    for name in pairs(_plugins) do names[#names+1] = name end
    table.sort(names)

    local lines = {}
    for _, name in ipairs(names) do
        local p = _plugins[name]
        local status

        if not eligible(p) then
            status = "[off]  disabled"
        elseif p.failed then
            status = "[err]  " .. (p.error or "error")
        elseif p.loaded then
            status = string.format("[ok]   loaded  (%d ms)", p.load_ms or 0)
        elseif p.lazy then
            local t = {}
            for _, trig in ipairs(p.triggers) do
                if trig.type == "event" then
                    local s = "event=" .. trig.event
                    if trig.pattern then s = s .. "(" .. trig.pattern .. ")" end
                    t[#t+1] = s
                elseif trig.type == "cmd"  then t[#t+1] = "cmd="  .. trig.cmd
                elseif trig.type == "keys" then t[#t+1] = "keys=" .. trig.lhs
                elseif trig.type == "fn"   then t[#t+1] = "fn"
                end
            end
            status = "[lazy] lazy    (" .. table.concat(t, ", ") .. ")"
        else
            status = "[...] pending"
        end

        lines[#lines+1] = string.format("  %-28s  %s", name, status)
    end

    if #lines == 0 then
        lines = { "  No plugins registered.", "  Call require('riftpm').setup() from init.lua." }
    end

    rift.open_float("Plugins (" .. #names .. ")", lines)
end, "Show plugin status (loaded, lazy, disabled, failed, timing)")

rift.register_command("PluginInstall", function(args)
    if args[1] then M.install(args[1])
    else for name in pairs(_plugins) do M.install(name) end
    end
end, "Install a plugin (or all missing plugins)", "string?")

rift.register_command("PluginUpdate", function(args)
    if args[1] then M.update(args[1])
    else for name in pairs(_plugins) do M.update(name) end
    end
end, "Update a plugin (or all installed plugins)", "string?")

rift.register_command("PluginSync", function(_)
    M.sync()
end, "Install all plugins missing from disk")

rift.register_command("PluginReload", function(args)
    if args[1] then
        M.reload(args[1])
    else
        rift.notify("warn", "[riftpm] Usage: :PluginReload <name>")
    end
end, "Unload and reload a plugin by name", "string")

do
    local here = this_dir():gsub("/$", "")
    local here_pat = here .. "/?.lua"
    if not package.path:find(here_pat, 1, true) then
        package.path = package.path .. ";" .. here_pat
    end
    local cfg = user_config_dir()
    local cfg_pat = cfg .. "/?.lua"
    if not package.path:find(cfg_pat, 1, true) then
        package.path = package.path .. ";" .. cfg_pat
    end
end

package.loaded["riftpm"] = M
rift.pm = M
