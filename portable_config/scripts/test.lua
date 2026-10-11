local mp = require "mp"

local function test()
    -- mp.osd_message("控制台信息")
    -- mp.msg.info("信息")
    -- mp.msg.error("错误")
    -- mp.msg.warn("警告")
    -- string.format("%s %s", name, value)

end

if mp.register_script_message then
    mp.register_script_message("test", test)
end
