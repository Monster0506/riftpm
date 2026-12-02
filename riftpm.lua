local M = {}
local plugins = {}
local busy = {}
local windows = package.config:sub(1, 1) == "\\"

local function join(a, b)
    if a == "" then return b end
    return a:gsub("[\\/]+$", "") .. "/" .. b
end

local function config_dir()
    if windows then return join(os.getenv("APPDATA") or ".", "rift") end
    return join(os.getenv("XDG_CONFIG_HOME") or join(os.getenv("HOME") or "", ".config"), "rift")
end

local root = join(config_dir(), "plugins")

local function notify(message, level)
    rift.notify("[riftpm] " .. message, level or "info")
end

local function valid_name(name)
    if type(name) ~= "string" or not name:match("^[%w_%-][%w_.%-]*$") or name:match("[.]$") then return false end
    local stem = name:match("^[^.]+") or name
    stem = stem:upper()
    return not (stem == "CON" or stem == "PRN" or stem == "AUX" or stem == "NUL" or stem:match("^COM[1-9]$") or stem:match("^LPT[1-9]$"))
end

local function exists(path)
    return rift.fs.stat(path) ~= nil
end

local function normalize(raw, index)
    if type(raw) ~= "table" then return nil, "entry " .. index .. " must be a table" end
    local source = raw.source
    local url, dir, branch, tag, commit
    if source ~= nil then
        if type(source) ~= "table" then return nil, "entry " .. index .. ": source must be a table" end
        for key in pairs(source) do
            if key ~= "type" and key ~= "url" and key ~= "path" and key ~= "branch" and key ~= "tag" and key ~= "commit" then
                return nil, "entry " .. index .. ": unsupported source field " .. tostring(key)
            end
        end
        if raw[1] ~= nil or raw.url ~= nil or raw.dir ~= nil or raw.branch ~= nil or raw.tag ~= nil or raw.commit ~= nil then
            return nil, "entry " .. index .. ": source cannot be combined with top-level source or pin fields"
        end
        if source.type == "git" and source.path ~= nil then return nil, "entry " .. index .. ": git source cannot have a path" end
        if source.type == "local" and (source.url ~= nil or source.branch ~= nil or source.tag ~= nil or source.commit ~= nil) then
            return nil, "entry " .. index .. ": local source cannot have git fields"
        end
        if source.type == "git" then
            url, branch, tag, commit = source.url, source.branch, source.tag, source.commit
        elseif source.type == "local" then
            dir = source.path
        else
            return nil, "entry " .. index .. ": unsupported source type " .. tostring(source.type)
        end
    elseif raw.dir ~= nil then
        dir = raw.dir
    elseif raw.url ~= nil then
        url, branch, tag, commit = raw.url, raw.branch, raw.tag, raw.commit
    elseif type(raw[1]) == "string" then
        if not raw[1]:match("^[%w_.%-]+/[%w_.%-]+$") then return nil, "entry " .. index .. ": expected owner/repository" end
        url, branch, tag, commit = "https://github.com/" .. raw[1]:gsub("%.git$", "") .. ".git", raw.branch, raw.tag, raw.commit
    else
        return nil, "entry " .. index .. ": missing git source or local directory"
    end
    if dir ~= nil and (type(dir) ~= "string" or dir == "") then return nil, "entry " .. index .. ": invalid local directory" end
    if dir and dir:match("^~[/\\]") then
        local home = os.getenv(windows and "USERPROFILE" or "HOME")
        if not home then return nil, "entry " .. index .. ": cannot expand home directory" end
        dir = join(home, dir:sub(3))
    end
    if not dir and (type(url) ~= "string" or url == "" or url:match("^%-") or url:find("[%c]")) then return nil, "entry " .. index .. ": invalid git URL" end
    local base = (dir or url):gsub("[\\/]+$", ""):match("[^/\\:]+$") or ""
    local name = raw.name or base:gsub("%.git$", "")
    if not valid_name(name) then return nil, "entry " .. index .. ": invalid plugin name " .. tostring(name) end
    local pins = 0
    for _, value in ipairs({ branch or false, tag or false, commit or false }) do
        if value then
            pins = pins + 1
            if type(value) ~= "string" or value == "" or value:match("^%-") or value:find("[%c]") then return nil, name .. ": invalid git ref" end
        end
    end
    if pins > 1 then return nil, name .. ": specify only one of branch, tag or commit" end
    local known = { [1] = true, source = true, dir = true, url = true, name = true, branch = true, tag = true, commit = true }
    for key in pairs(raw) do
        if not known[key] then return nil, name .. ": unsupported field " .. tostring(key) end
    end
    return { name = name, url = url, dir = dir or join(root, name), branch = branch, tag = tag, commit = commit }
end

local function get(name)
    local p = plugins[name]
    if not p then notify("unknown plugin: " .. tostring(name), "error") end
    return p
end

local function run(p, args, done)
    local cmd = { "git" }
    for _, arg in ipairs(args) do cmd[#cmd + 1] = arg end
    local ok, err = pcall(rift.job.run, cmd, function(joberr, result)
        if joberr or not result or result.code ~= 0 then
            busy[p.name] = nil
            local detail = joberr or (result and (result.stderr ~= "" and result.stderr or result.stdout)) or "no job result"
            notify(p.name .. ": git failed" .. (result and " (exit " .. tostring(result.code) .. ")" or "") .. ": " .. tostring(detail), "error")
            return
        end
        done()
    end)
    if not ok then busy[p.name] = nil; notify(p.name .. ": could not start git: " .. tostring(err), "error") end
end

local function completed(p, action, dir)
    busy[p.name] = nil
    if not exists(join(dir, "init.lua")) then
        notify(p.name .. ": " .. action .. ", but " .. dir .. "/init.lua is missing; Rift cannot discover this checkout. A native Rift plugin with a root init.lua is required", "error")
    else
        notify(p.name .. ": " .. action .. "; restart Rift to discover or apply plugin changes")
    end
end

function M.setup(opts)
    opts = opts or {}
    if type(opts.plugins or {}) ~= "table" then error("riftpm: plugins must be a list") end
    local next_plugins = {}
    local count = 0
    for key in pairs(opts.plugins or {}) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then error("riftpm: plugins must be a sequential list") end
        count = count + 1
    end
    if count ~= #(opts.plugins or {}) then error("riftpm: plugins must be a sequential list without gaps") end
    for i, raw in ipairs(opts.plugins or {}) do
        local p, err = normalize(raw, i)
        if not p then error("riftpm: " .. err) end
        if next_plugins[p.name] then error("riftpm: duplicate plugin name " .. p.name) end
        next_plugins[p.name] = p
    end
    plugins = next_plugins
end

function M.install(name)
    local p = get(name)
    if not p then return end
    if busy[name] then notify(name .. ": another git operation is running", "warn"); return end
    if not p.url then notify(name .. ": local source is not installed by riftpm", "warn"); return end
    if exists(p.dir) then
        notify(name .. ": checkout already exists at " .. p.dir .. "; it will not be overwritten", "warn")
        return
    end
    local args = { "clone" }
    if p.branch or p.tag then args[#args + 1] = "--branch"; args[#args + 1] = p.branch or p.tag end
    args[#args + 1] = "--"
    args[#args + 1] = p.url
    args[#args + 1] = p.dir
    busy[name] = true
    run(p, args, function()
        if p.commit then
            run(p, { "-C", p.dir, "checkout", "--detach", p.commit, "--" }, function() completed(p, "installed", p.dir) end)
        else
            completed(p, "installed", p.dir)
        end
    end)
end

function M.update(name)
    local p = get(name)
    if not p then return end
    if busy[name] then notify(name .. ": another git operation is running", "warn"); return end
    if not p.url then notify(name .. ": local source is not updated by riftpm", "warn"); return end
    local dir = p.dir
    if not exists(dir) then notify(name .. ": no checkout; run :PluginInstall " .. name, "error"); return end
    busy[name] = true
    run(p, { "-C", dir, "fetch", "--tags", "origin" }, function()
        if p.commit or p.tag then
            run(p, { "-C", dir, "checkout", "--detach", p.commit or ("refs/tags/" .. p.tag), "--" }, function() completed(p, "updated", dir) end)
        elseif p.branch then
            run(p, { "-C", dir, "checkout", p.branch, "--" }, function()
                run(p, { "-C", dir, "merge", "--ff-only", "refs/remotes/origin/" .. p.branch }, function() completed(p, "updated", dir) end)
            end)
        else
            run(p, { "-C", dir, "pull", "--ff-only" }, function() completed(p, "updated", dir) end)
        end
    end)
end

local function names()
    local result = {}
    for name in pairs(plugins) do result[#result + 1] = name end
    table.sort(result)
    return result
end

function M.sync()
    for _, name in ipairs(names()) do
        local p = plugins[name]
        if p.url and not exists(p.dir) then M.install(name) end
    end
end

function M.unload(name)
    return rift.plugin.unload(name)
end

function M.reload(name)
    return rift.plugin.reload(name)
end

function M.status()
    local lines = {}
    for _, name in ipairs(names()) do
        local p = plugins[name]
        local dir = exists(p.dir) and p.dir or nil
        local status
        if busy[name] then status = "git operation in progress"
        elseif not dir then status = "missing"
        elseif not exists(join(dir, "init.lua")) then status = "not discoverable: missing root init.lua"
        else
            local ok, info = pcall(rift.plugin.info, name)
            if not ok then status = "on disk; restart required for discovery"
            elseif info.ready then status = "native setup complete"
            elseif info.lazy then status = "native lazy or pending setup"
            else status = "native setup pending or failed" end
        end
        lines[#lines + 1] = name .. "  " .. status
    end
    if #lines == 0 then lines[1] = "No plugins configured." end
    rift.ui.float({ title = "Plugins", lines = lines })
end

function M.register_commands()
    rift.cmd.register("Plugins", function() M.status() end, { desc = "Show configured plugin status" })
    rift.cmd.register("PluginInstall", function(ctx)
        if ctx.args[1] then M.install(ctx.args[1]) else for _, name in ipairs(names()) do M.install(name) end end
    end, { desc = "Install a plugin or all missing plugins" })
    rift.cmd.register("PluginUpdate", function(ctx)
        if ctx.args[1] then M.update(ctx.args[1]) else for _, name in ipairs(names()) do M.update(name) end end
    end, { desc = "Update a plugin or all configured plugins" })
    rift.cmd.register("PluginSync", function() M.sync() end, { desc = "Install missing plugins" })
end

return M
