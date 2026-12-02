local manager = require("riftpm")
local configure = manager.setup
manager.name = "riftpm"
manager.api_level = 1
manager.options = {
    plugins = { type = "table", default = {}, desc = "Managed plugin specifications" },
}
manager.setup = function(opts)
    configure(opts)
    manager.register_commands()
end
return manager
