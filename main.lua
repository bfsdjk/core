local CFG = {
    PAYLOAD_URL = "https://cdn.jsdelivr.net/gh/bfsdjk/core@main/core.lua",
    MIRRORS = {
        "https://raw.githubusercontent.com/bfsdjk/core/refs/heads/main/core.lua",
        "https://fastly.jsdelivr.net/gh/bfsdjk/core@main/core.lua",
        "https://gcore.jsdelivr.net/gh/bfsdjk/core@main/core.lua",
    },
    NO_CACHE = true,
    WAIT_READY = true,
    KEEP_AWAKE = true,
    RETRIES = 2,
    RETRY_DELAY = 2,
}

local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local ContentProvider = game:GetService("ContentProvider")

local function notify(msg, dur)
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = "PanelUI",
            Text = tostring(msg),
            Duration = dur or 5,
        })
    end)
end

local function say(...)
    local n = select("#", ...)
    local parts = {}
    for i = 1, n do
        parts[i] = tostring((select(i, ...)))
    end
    pcall(warn, "[PanelUI/link] " .. table.concat(parts, " "))
end

local function waitReady()
    if not CFG.WAIT_READY then return end
    local ok = pcall(function()
        if not game:IsLoaded() then
            game.Loaded:Wait()
        end
        local started = os.clock()
        while ContentProvider.RequestQueueSize > 20 and os.clock() - started < 20 do
            task.wait(0.2)
        end
    end)
    if not ok then task.wait(0.2) end
end

local function keepAwake()
    if not CFG.KEEP_AWAKE then return end
    pcall(function()
        Players.LocalPlayer.Idled:Connect(function()
            local vu = game:GetService("VirtualUser")
            pcall(function() vu:CaptureController() end)
            pcall(function() vu:ClickButton2(Vector2.new()) end)
        end)
    end)
end

local function httpGet(url)
    local ok, body = pcall(function()
        return game:HttpGet(url)
    end)
    if not ok then
        return nil, tostring(body)
    end
    if typeof(body) == "Instance" and body:IsA("StringValue") then
        body = body.Value
    end
    if type(body) ~= "string" then
        return nil, "HttpGet 返回类型异常: " .. typeof(body)
    end
    return body
end

local function withNonce(url)
    if not CFG.NO_CACHE then return url end
    local sep = url:find("?", 1, true) and "&" or "?"
    return url .. sep .. "nonce=" .. tostring(os.time())
end

local function looksLikePayload(body)
    if type(body) ~= "string" or #body < 1000 then return false end
    if body:sub(1, 1) == "<" or body:find("<!DOCTYPE", 1, true) then return false end
    if body:find("PanelUI protected build", 1, true) then return true end
    if body:find("local _payload", 1, true) then return true end
    return #body > 50000
        and body:find("loadstring", 1, true) ~= nil
        and body:find("bit32.bxor", 1, true) ~= nil
        and (body:find("iscclosure", 1, true) ~= nil or body:find("debug.info", 1, true) ~= nil)
end

local function pullPayload()
    local urls = { CFG.PAYLOAD_URL }
    for _, u in ipairs(CFG.MIRRORS) do
        if type(u) == "string" and u ~= "" then
            urls[#urls + 1] = u
        end
    end

    local lastReason = "no url"
    for round = 1, CFG.RETRIES + 1 do
        for _, url in ipairs(urls) do
            local body, err = httpGet(withNonce(url))
            if body then
                if looksLikePayload(body) then
                    return body
                end
                lastReason = ("正文不像本体: %s (%d 字节)"):format(url, #body)
            else
                lastReason = ("拉取失败: %s -> %s"):format(url, tostring(err))
            end
        end
        if round <= CFG.RETRIES then
            task.wait(CFG.RETRY_DELAY)
        end
    end
    return nil, lastReason
end

waitReady()
keepAwake()

local src, why = pullPayload()
if not src then
    notify("脚本拉取失败: " .. tostring(why), 8)
    say("fetch failed:", why)
    return
end

local chunk, compileErr = loadstring(src, "PanelUI/link-payload")
if not chunk then
    notify("脚本编译失败: " .. tostring(compileErr), 8)
    say("compile failed:", compileErr)
    return
end

local ok, runErr = pcall(chunk)
if not ok then
    notify("脚本运行出错: " .. tostring(runErr), 8)
    say("runtime error:", runErr)
end
