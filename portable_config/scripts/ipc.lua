local mp = require "mp"
mp.options = require "mp.options"
local options = {
    switch = true,
}
mp.options.read_options(options)
if options.switch == false then return end
local pid = mp.get_property("pid")
if pid then
    local pipe_name = string.format([[\\.\pipe\mpv_%s]], pid)
    mp.set_property("input-ipc-server", pipe_name)
    mp.msg.info("input-ipc-server: " .. pipe_name)
end
