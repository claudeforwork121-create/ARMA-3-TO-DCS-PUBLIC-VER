-- Phase 0 / Test 1: which Lua state reaches the mission scripting environment,
-- does a global survive between calls (outbox pattern), and does LuaSocket load in hooks?
--
-- Install: copy to  %USERPROFILE%\Saved Games\DCS\Scripts\Hooks\ArmaBridge_Test1_State.lua
-- Run:     start ANY mission (single player is fine). Results appear on screen after ~5 s
--          and in  Saved Games\DCS\Logs\dcs.log  (search for ARMABRIDGE).
-- Remove the file when the test is done.

local TAG = "ARMABRIDGE"
local done = false

local function logi(msg)
    log.write(TAG, log.INFO, msg)
end

local function try(stateName, code)
    local ok, res, res2 = pcall(net.dostring_in, stateName, code)
    local line = string.format("[%s] pcall=%s result=%s second=%s :: %s",
        stateName, tostring(ok), tostring(res), tostring(res2), code)
    logi(line)
    return ok, res
end

local function runTests()
    logi("===== Test 1 start =====")

    -- A. Does the 'server' state see mission scripting globals?
    try("server", "return tostring(trigger ~= nil and coalition ~= nil and world ~= nil)")

    -- B. Does the 'mission' state have a_do_script (the other common route)?
    try("mission", "return tostring(a_do_script ~= nil)")

    -- C. Run visible code each way so you can SEE which one works.
    try("server", "trigger.action.outText('ARMABRIDGE: hello via server state', 20) return 'sent'")
    try("mission", "a_do_script(\"trigger.action.outText('ARMABRIDGE: hello via mission/a_do_script', 20)\") return 'sent'")

    -- D. Outbox pattern: set a global, read it back on a second call.
    try("server", "ArmaBridgeOutbox = {'msg1','msg2','msg3'} return 'set'")
    local _, back = try("server", "return table.concat(ArmaBridgeOutbox or {}, '|')")
    logi("Outbox read-back: " .. tostring(back) .. "  (want msg1|msg2|msg3)")

    -- E. Does a global set via mission/a_do_script land in the same place?
    try("mission", "a_do_script(\"ArmaBridgeViaMission = 'yes'\") return 'set'")
    local _, cross = try("server", "return tostring(ArmaBridgeViaMission)")
    logi("Global set via a_do_script, read via server: " .. tostring(cross) .. "  (yes = same env)")

    -- F. LuaSocket in the hooks environment.
    package.path  = package.path  .. ";.\\LuaSocket\\?.lua"
    package.cpath = package.cpath .. ";.\\LuaSocket\\?.dll"
    local okSock, sock = pcall(require, "socket")
    logi("LuaSocket in hooks: " .. tostring(okSock) .. " " .. tostring(sock))
    if okSock then
        local u = sock.udp()
        logi("udp() object: " .. tostring(u))
        if u then u:close() end
    end

    local summary = string.format(
        "ARMABRIDGE Test 1 done. Outbox=%s  SameEnv=%s  LuaSocket=%s  (details in dcs.log)",
        tostring(back), tostring(cross), tostring(okSock))
    pcall(net.dostring_in, "server", "trigger.action.outText('" .. summary:gsub("'", "") .. "', 30)")
    logi(summary)
    logi("===== Test 1 end =====")
end

local cb = {}
function cb.onSimulationFrame()
    if done then return end
    -- Wait until the mission has been running a few seconds so its env is ready.
    if DCS.getModelTime() > 5 then
        done = true
        local ok, err = pcall(runTests)
        if not ok then logi("Test 1 crashed: " .. tostring(err)) end
    end
end
function cb.onSimulationStop()
    done = false
end

DCS.setUserCallbacks(cb)
logi("Test 1 hook loaded")
