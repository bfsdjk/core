--[[
    合集脚本加载器 · main_hub.lua

    部署（GitHub Public 仓库根目录，例如 bfsdjk/core）：
      1. 上传本文件为 main_hub.lua
      2. 玩家执行器执行：
         loadstring(game:HttpGet("https://raw.githubusercontent.com/bfsdjk/core/refs/heads/main/main_hub.lua"))()

    界面流程：
      ① 获取秘钥：点「复制秘钥链接」→ 浏览器打开 https://jnkie.com/get-key/tongji 拿秘钥
      ② 保存秘钥：粘贴秘钥 → 点「保存并验证」→ 请求 JNKIE 投递接口验证；通过后写本地文件 + getgenv().SCRIPT_KEY
      ③ 载入脚本：点「载入脚本」→ 自动带好 getgenv().SCRIPT_KEY，再 loadstring(game:HttpGet(脚本链接))()

    说明：JNKIE 上传的脚本源码不用再放任何密钥校验 —— 验证与保存都在本加载器完成。
]]

local CFG = {
    -- 秘钥获取页（tongji 服务）
    KEY_URL = "https://jnkie.com/get-key/tongji",
    -- 本地保存秘钥的文件（执行器 workspace 根目录）
    KEY_FILE = "jnkie_tongji_key.txt",
    -- WindUI（与通缉面板同一来源；本地有 WindUI.lua 时优先用本地）
    WINDUI_URL = "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
    WINDUI_MIRRORS = {
        "https://cdn.jsdelivr.net/gh/Footagesus/WindUI@main/dist/main.lua",
        "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
    },
    WIN_TITLE = "合集脚本加载器",
    WIN_AUTHOR = "寂灭",
    -- 合集脚本列表：JNKIE 公开链接；同一个 tongji 秘钥；可继续往下加条目
    SCRIPTS = {
        {
            Id = "tongji",
            Name = "通缉（Wanted）",
            Desc = "ESP / 自瞄 / 子弹追踪 · JNKIE 加密（需要秘钥）",
            Url = "https://api.jnkie.com/api/v1/luascripts/public/9a93e124a19ee7acc4eb8727807ec4b7f427e2d9e80f78b85bf274e3fd293704/download",
            NeedKey = true,
        },
        -- 加新脚本照抄一行（Url 填 JNKIE 生成的 public 链接；Delivery 不用写，会自动从 /public/<hash>/download 推导）：
        -- { Id = "xxx", Name = "游戏名", Desc = "说明", Url = "https://api.jnkie.com/api/v1/luascripts/public/<hash>/download", NeedKey = true },
        -- 其它游戏（同样传到 JNKIE 后把 public 链接填进来，秘钥共用 tongji）：
        -- { Id = "robru", Name = "RobRush", Desc = "ESP / 自瞄", Url = "https://api.jnkie.com/api/v1/luascripts/public/<hash>/download", NeedKey = true },
        -- { Id = "guildwars", Name = "GUILD WARS", Desc = "ESP / 自瞄", Url = "https://api.jnkie.com/api/v1/luascripts/public/<hash>/download", NeedKey = true },
    },
}

-- ===== 基础工具 =====

local function trim(s)
    s = tostring(s or "")
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function say(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[i] = tostring(select(i, ...))
    end
    pcall(warn, "[HubLoader] " .. table.concat(parts, " "))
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
        return nil, "HttpGet 返回类型异常: " .. tostring(typeof(body))
    end
    return body
end

-- request：syn.request / request / http_request / http.request（JNKIE Loader 也用这一套）
local function getRequestFn()
    if type(syn) == "table" and type(syn.request) == "function" then
        return syn.request
    end
    if type(request) == "function" then
        return request
    end
    if type(http_request) == "function" then
        return http_request
    end
    if type(http) == "table" and type(http.request) == "function" then
        return http.request
    end
    return nil
end

-- 带超时的 request（返回 ok, response|错误码）
local function doRequest(opt, timeout)
    local fn = getRequestFn()
    if not fn then
        return false, "NO_REQUEST_FN"
    end
    local done, ok, res = false, false, nil
    task.spawn(function()
        ok, res = pcall(fn, opt)
        done = true
    end)
    local started = os.clock()
    while not done and (os.clock() - started) <= (timeout or 15) do
        task.wait()
    end
    if not done then
        return false, "TIMEOUT"
    end
    if not ok then
        return false, tostring(res)
    end
    if type(res) ~= "table" then
        return false, "BAD_RESPONSE"
    end
    return true, res
end

local function respCode(res)
    return tonumber(res.StatusCode or res.statusCode or res.Status or res.status)
end

local function respBody(res)
    local b = res.Body
    if b == nil then
        b = res.body
    end
    if type(b) == "string" then
        return b
    end
    return ""
end

-- https://api.jnkie.com/api/v1/luascripts/public/<hash>/download
--   -> https://api.jnkie.com/api/v1/luascripts/delivery/<hash>?v=2&errors=text  （JNKIE Loader 的投递地址）
local function deliveryUrlFor(url)
    if type(url) ~= "string" then
        return nil
    end
    local hash = url:match("/luascripts/public/([%w]+)/download")
    if not hash then
        return nil
    end
    return "https://api.jnkie.com/api/v1/luascripts/delivery/" .. hash .. "?v=2&errors=text"
end

-- 验证秘钥：POST 秘钥到 JNKIE 投递接口
--   200       -> 有效
--   400/401/403 -> 无效（body 第一行 LDR-DENIED:CODE，第二行提示文字）
-- 返回 ok(boolean), message(string)
local function verifyKey(key, deliveryUrl)
    if type(key) ~= "string" or trim(key) == "" then
        return false, "请先粘贴秘钥"
    end
    if type(deliveryUrl) ~= "string" or deliveryUrl == "" then
        -- 非 JNKIE public 链接：没有在线验证接口，直接放行
        return true, "跳过在线验证"
    end
    local ok, res = doRequest({
        Url = deliveryUrl,
        Method = "POST",
        Headers = { ["Content-Type"] = "text/plain" },
        Body = key,
    }, 15)
    if not ok then
        if res == "NO_REQUEST_FN" then
            return false, "当前执行器没有 request 函数，无法验证秘钥"
        elseif res == "TIMEOUT" then
            return false, "验证超时，请检查网络后重试"
        end
        return false, "验证请求失败：" .. tostring(res)
    end
    local code = respCode(res)
    if code == 200 or code == 302 or code == 303 then
        return true, "秘钥有效"
    end
    local body = respBody(res)
    if code == 400 or code == 401 or code == 403 then
        local first, msg = body:match("^([^\r\n]+)\r?\n([^\r\n]+)")
        if type(msg) == "string" and msg ~= "" then
            return false, msg
        end
        if type(first) == "string" and first ~= "" then
            return false, first
        end
        return false, "秘钥无效（HTTP " .. tostring(code) .. "）"
    end
    return false, "验证失败（HTTP " .. tostring(code or "?") .. "）"
end

-- ===== 本地保存 =====

local function readSavedKey()
    local ok, data = pcall(function()
        if type(isfile) == "function" and type(readfile) == "function" and isfile(CFG.KEY_FILE) then
            return readfile(CFG.KEY_FILE)
        end
    end)
    if ok and type(data) == "string" then
        return trim(data)
    end
    return ""
end

local function writeSavedKey(key)
    if type(writefile) ~= "function" then
        return false
    end
    local ok = pcall(writefile, CFG.KEY_FILE, key)
    return ok and true or false
end

-- ===== WindUI =====

local function loadWindUI()
    -- 本地 WindUI.lua 优先（和通缉面板逻辑一致）
    do
        local ok, res = pcall(function()
            if type(isfile) == "function" and type(readfile) == "function" and isfile("WindUI.lua") then
                local code = readfile("WindUI.lua")
                if type(code) == "string" and #code > 1000 then
                    local fn = loadstring(code)
                    if fn then
                        return fn()
                    end
                end
            end
        end)
        if ok and type(res) == "table" and type(res.CreateWindow) == "function" then
            return res
        end
    end
    local urls = { CFG.WINDUI_URL }
    for _, u in ipairs(CFG.WINDUI_MIRRORS) do
        urls[#urls + 1] = u
    end
    for round = 1, 2 do
        for _, u in ipairs(urls) do
            local body = httpGet(u)
            if type(body) == "string" and #body > 1000 and body:sub(1, 1) ~= "<" then
                local fn, cerr = loadstring(body)
                if fn then
                    local ok, res = pcall(fn)
                    if ok and type(res) == "table" and type(res.CreateWindow) == "function" then
                        return res
                    end
                    say("WindUI 运行失败:", tostring(res))
                else
                    say("WindUI 编译失败:", tostring(cerr))
                end
            else
                say("WindUI 拉取失败:", tostring(u))
            end
        end
        if round < 2 then
            task.wait(1)
        end
    end
    return nil
end

local WindUI = loadWindUI()
if not WindUI then
    say("WindUI 加载失败，请检查网络后重新执行")
    return
end

local env = (type(getgenv) == "function" and getgenv()) or _G
local savedKey = readSavedKey()
local currentKey = savedKey
local verifiedByEntry = {} -- [entry.Id] = key（本会话已验证过的秘钥）
local loading = false

if savedKey ~= "" then
    env.SCRIPT_KEY = savedKey
end

local okWin, win = pcall(function()
    return WindUI:CreateWindow({
        Title = CFG.WIN_TITLE,
        Icon = "key-round",
        Author = CFG.WIN_AUTHOR,
        Folder = "HubLoader",
        Size = UDim2.fromOffset(560, 620),
        MinSize = Vector2.new(460, 460),
        Resizable = true,
    })
end)
if not okWin or not win then
    say("创建窗口失败:", tostring(win))
    return
end

local function notify(content, dur)
    pcall(function()
        WindUI:Notify({ Title = CFG.WIN_TITLE, Content = tostring(content), Duration = dur or 4 })
    end)
end

-- 第一个需要秘钥的脚本对应的投递验证地址（tongji 秘钥通用）
local function primaryDeliveryUrl()
    for _, entry in ipairs(CFG.SCRIPTS) do
        if entry.NeedKey then
            local d = entry.Delivery or deliveryUrlFor(entry.Url)
            if type(d) == "string" and d ~= "" then
                return d
            end
        end
    end
    return nil
end

local statusPara
local keyInput

local function setStatus(text)
    pcall(function()
        if statusPara and statusPara.SetDesc then
            statusPara:SetDesc(tostring(text))
        end
    end)
end

-- 写入 getgenv().SCRIPT_KEY + 本地文件（JNKIE Loader 读取 getgenv().SCRIPT_KEY or SCRIPT_KEY）
local function persistKey(key)
    env.SCRIPT_KEY = key
    local wrote = writeSavedKey(key)
    return wrote
end

local function readKey()
    local k = trim(currentKey)
    if k == "" and keyInput and type(keyInput.Value) == "string" then
        k = trim(keyInput.Value)
    end
    return k
end

local function copyKeyLink()
    local copied = false
    pcall(function()
        if type(setclipboard) == "function" then
            setclipboard(CFG.KEY_URL)
            copied = true
        elseif type(toclipboard) == "function" then
            toclipboard(CFG.KEY_URL)
            copied = true
        end
    end)
    if copied then
        notify("已复制秘钥链接，请到浏览器打开：" .. CFG.KEY_URL, 5)
    else
        notify("复制失败，请手动打开：" .. CFG.KEY_URL, 6)
    end
    return copied
end

-- 保存并验证（按钮回调）
local function doSaveKey()
    local key = readKey()
    if key == "" then
        notify("请先粘贴秘钥", 3)
        return false
    end
    currentKey = key
    setStatus("正在验证秘钥…")
    local ok, msg = verifyKey(key, primaryDeliveryUrl())
    if not ok then
        verifiedByEntry = {}
        setStatus("秘钥无效：" .. tostring(msg))
        notify("秘钥验证失败：" .. tostring(msg), 6)
        return false
    end
    for _, entry in ipairs(CFG.SCRIPTS) do
        if entry.NeedKey and (entry.Delivery or deliveryUrlFor(entry.Url)) == primaryDeliveryUrl() then
            verifiedByEntry[entry.Id] = key
        end
    end
    local wrote = persistKey(key)
    setStatus("秘钥有效，已保存" .. (wrote and "（本地文件 + SCRIPT_KEY）" or "（本次会话有效，未能写入文件）"))
    notify("秘钥验证通过，已保存", 4)
    return true
end

-- 载入前确保秘钥：没验证过就验证一次并保存（避免带着无效秘钥被 JNKIE Loader 踢出）
local function ensureKey(entry)
    local key = readKey()
    if key == "" then
        return nil, "请先在「② 保存秘钥」粘贴秘钥并保存"
    end
    currentKey = key
    if verifiedByEntry[entry.Id] ~= key then
        local d = entry.Delivery or deliveryUrlFor(entry.Url)
        local ok, msg = verifyKey(key, d)
        if not ok then
            verifiedByEntry[entry.Id] = nil
            setStatus("秘钥无效：" .. tostring(msg))
            return nil, msg
        end
        verifiedByEntry[entry.Id] = key
        local wrote = persistKey(key)
        setStatus("秘钥有效，已保存" .. (wrote and "（本地文件 + SCRIPT_KEY）" or "（本次会话有效）"))
    end
    env.SCRIPT_KEY = key
    return key
end

-- 运行本体前销毁加载器自己的 WindUI 界面（避免两个 WindUI 实例的 ScreenGui 打架）
local function destroyHubUI()
    pcall(function()
        if win and win.Destroy then
            win:Destroy()
        end
    end)
    task.wait(0.6)
    pcall(function()
        for _, g in ipairs({ WindUI.ScreenGui, WindUI.NotificationGui, WindUI.DropdownGui, WindUI.TooltipGui }) do
            if g and g.Destroy then
                g:Destroy()
            end
        end
    end)
end

local function loadScript(entry)
    if loading then
        return
    end
    if type(entry) ~= "table" or type(entry.Url) ~= "string" or entry.Url == "" then
        notify("脚本条目没有配置链接", 4)
        return
    end
    loading = true
    local ok, err = pcall(function()
        if entry.NeedKey then
            local key, why = ensureKey(entry)
            if not key then
                error(why or "秘钥无效", 0)
            end
        end
        local src, ferr = httpGet(entry.Url)
        if type(src) ~= "string" or #src < 20 then
            error("拉取脚本失败：" .. tostring(ferr or "空响应"), 0)
        end
        if src:sub(1, 1) == "<" then
            error("脚本链接返回了 HTML 网页（可能被 Cloudflare 校验拦截），请稍后重试", 0)
        end
        local chunk, cerr = loadstring(src)
        if not chunk then
            error("脚本编译失败：" .. tostring(cerr), 0)
        end
        destroyHubUI()
        local runOk, runErr = pcall(chunk)
        if not runOk then
            error("脚本运行出错：" .. tostring(runErr), 0)
        end
    end)
    loading = false
    if not ok then
        say("载入失败:", tostring(err))
        notify("载入失败：" .. tostring(err), 6)
    end
end

-- ===== 界面 =====

local tab = win:Tab({ Title = "加载", Icon = "key-round" })

-- ① 获取秘钥
local keyLinkSection = tab:Section({ Title = "① 获取秘钥", Opened = true })
keyLinkSection:Paragraph({
    Title = "获取秘钥链接",
    Desc = "点「复制秘钥链接」→ 浏览器打开 → 按页面提示拿到秘钥\n" .. CFG.KEY_URL,
    Buttons = {
        {
            Title = "复制秘钥链接",
            Variant = "Primary",
            Callback = function()
                copyKeyLink()
            end,
        },
    },
})

-- ② 保存秘钥
local keySection = tab:Section({ Title = "② 保存秘钥", Opened = true })
keyInput = keySection:Input({
    Title = "秘钥",
    Desc = "粘贴秘钥后点「保存并验证」（验证通过才保存）",
    Placeholder = "在这里粘贴秘钥",
    Value = savedKey,
    Callback = function(v)
        currentKey = trim(v)
    end,
})
keySection:Button({
    Title = "保存并验证",
    Desc = "向 JNKIE 投递接口验证，通过后写入本地文件并设置 SCRIPT_KEY",
    Icon = "shield-check",
    Callback = function()
        doSaveKey()
    end,
})
statusPara = keySection:Paragraph({
    Title = "秘钥状态",
    Desc = (savedKey ~= "" and "已读取本地保存的秘钥，正在验证…" or "尚未保存秘钥"),
})

-- ③ 载入脚本
local scriptSection = tab:Section({ Title = "③ 载入脚本", Opened = true })
for _, entry in ipairs(CFG.SCRIPTS) do
    scriptSection:Paragraph({
        Title = entry.Name,
        Desc = entry.Desc,
        Buttons = {
            {
                Title = "载入脚本",
                Variant = "Primary",
                Callback = function()
                    loadScript(entry)
                end,
            },
        },
    })
end

-- 启动时静默验证本地保存的秘钥，更新状态栏
task.spawn(function()
    if savedKey == "" then
        return
    end
    local d = primaryDeliveryUrl()
    local ok, msg = verifyKey(savedKey, d)
    if ok then
        for _, entry in ipairs(CFG.SCRIPTS) do
            if entry.NeedKey and (entry.Delivery or deliveryUrlFor(entry.Url)) == d then
                verifiedByEntry[entry.Id] = savedKey
            end
        end
        setStatus("本地保存的秘钥有效（已加载到 SCRIPT_KEY）")
    else
        setStatus("本地保存的秘钥无效：" .. tostring(msg) .. "，请重新获取并保存")
    end
end)

say("已加载（合集脚本加载器）")
