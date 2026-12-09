-- 运行时冒烟测试：用一套假的 WoW API 把插件完整加载一遍，
-- 模拟一次旋转，检查事件、采样、判定、飘字、斜杠命令都不报错。
--   lua tests/smoke.lua
local scriptPath = (arg and arg[0]) or "tests/smoke.lua"
local root = scriptPath:match("^(.*)/tests/[^/]*$") or "."

---------------------------------------------------------------------------
-- 假的 WoW 环境
---------------------------------------------------------------------------

local frames = {}
local fontObjects = {}

local function NewFontObject(font, height, flags)
    return {
        GetFont = function()
            return font, height, flags
        end,
    }
end

fontObjects.GameFontNormalHuge2Outline = NewFontObject("Fonts\\FRIZQT__.TTF", 24, "OUTLINE")
fontObjects.GameFontHighlightMed2Outline = NewFontObject("Fonts\\FRIZQT__.TTF", 13, "OUTLINE")

local function NewRegion(kind)
    local region = {
        kind = kind,
        shown = true,
        text = "",
        fontObject = nil,
        font = { "Fonts\\FRIZQT__.TTF", 12, "" },
    }

    function region:SetPoint() end
    function region:ClearAllPoints() end
    function region:Show() self.shown = true end
    function region:Hide() self.shown = false end
    function region:SetAlpha() end
    function region:SetScale() end
    function region:SetText(value) self.text = value end
    function region:GetText() return self.text end
    function region:GetFont() return self.font[1], self.font[2], self.font[3] end
    function region:SetFont(path, size, flags) self.font = { path, size, flags } end
    function region:SetFontObject(object) self.fontObject = object end
    function region:SetTextColor(r, g, b) self.color = { r, g, b } end
    function region:SetJustifyH() end
    function region:SetSize() end

    return region
end

local function NewFrame()
    local frame = NewRegion("Frame")
    frame.scripts = {}
    frame.events = {}

    function frame:SetScript(name, fn) self.scripts[name] = fn end
    function frame:GetScript(name) return self.scripts[name] end
    function frame:RegisterEvent(name) self.events[name] = true end
    function frame:UnregisterEvent(name) self.events[name] = nil end
    function frame:SetFrameStrata() end
    function frame:CreateFontString() return NewRegion("FontString") end
    function frame:CreateTexture() return NewRegion("Texture") end

    frames[#frames + 1] = frame
    return frame
end

local gameTime = 1000
local facing = 0.0
local falling = false

CreateFrame = function()
    return NewFrame()
end

UIParent = NewFrame()

C_AddOns = { GetAddOnMetadata = function() return "0.2.0" end }
C_PlayerInfo = { GetGlidingInfo = function() return false, true, 0 end }
C_Timer = {
    After = function(_, fn) fn() end,
}

GetTime = function() return gameTime end
local inCombat = false
UnitAffectingCombat = function() return inCombat end
UnitExists = function() return true end
UnitIsDeadOrGhost = function() return false end
GetPlayerFacing = function() return facing end
IsFalling = function() return falling end
IsFlying = function() return false end
IsMounted = function() return false end

SOUNDKIT = { IG_MAINMENU_OPTION_CHECKBOX_ON = 1, TRADING_POST_UI_COMPLETED_ACTIVITY_TOAST = 2 }
local soundsPlayed = 0
PlaySound = function() soundsPlayed = soundsPlayed + 1 end

SlashCmdList = {}
local printed = {}
local realPrint = print
print = function(msg) printed[#printed + 1] = tostring(msg) end

---------------------------------------------------------------------------
-- 加载插件
---------------------------------------------------------------------------

_G.GameFontNormalHuge2Outline = fontObjects.GameFontNormalHuge2Outline
_G.GameFontHighlightMed2Outline = fontObjects.GameFontHighlightMed2Outline

local function LoadModule(name)
    local chunk = assert(loadfile(root .. "/SanbeisuSpin/" .. name))
    chunk("SanbeisuSpin", SanbeisuSpinAddon)
end

SanbeisuSpinAddon = {}
local addon = SanbeisuSpinAddon
for _, name in ipairs({ "Locales.lua", "Core.lua", "Tracker.lua", "Grader.lua", "Wording.lua", "Sensor.lua", "Display.lua", "Diagnostics.lua" }) do
    LoadModule(name)
end

---------------------------------------------------------------------------
-- 驱动
---------------------------------------------------------------------------

local function FireEvent(event, payload)
    for _, frame in ipairs(frames) do
        if frame.events[event] then
            frame.scripts.OnEvent(frame, event, payload)
        end
    end
end

local function FireUpdate(elapsed)
    local copy = {}
    for i, frame in ipairs(frames) do
        copy[i] = frame
    end
    for _, frame in ipairs(copy) do
        if frame.shown and frame.scripts.OnUpdate then
            frame.scripts.OnUpdate(frame, elapsed)
        end
    end
end

local passed, failed = 0, 0
local failures = {}

local function Check(name, ok, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        failures[#failures + 1] = name .. (detail and ("  → " .. tostring(detail)) or "")
    end
end

---------------------------------------------------------------------------
-- 跑一遍
---------------------------------------------------------------------------

-- 动画驱动必须是加载时就存在的单例；之前它建在 Init 末尾，
-- Init 半路出错就会留下 updater 为 nil，之后每次出字都炸
Check("动画驱动加载即存在", addon.Display.updater ~= nil)

local ok, err = pcall(function()
    FireEvent("ADDON_LOADED", "SanbeisuSpin")
    Check("存档已初始化", SanbeisuSpinDB ~= nil and SanbeisuSpinDB.enabled == true)
    Check("默认门槛 0.75 周", SanbeisuSpinDB.minTurns == 0.75, SanbeisuSpinDB.minTurns)
    Check("锚点有默认值", SanbeisuSpinDB.anchor.point == "CENTER")

    -- 登录前就敲命令：运行时必须自补，不能因为 tracker 还没建就炸
    addon:HandleCommand("turns 1.0")
    Check("登录前命令自补运行时", addon.tracker ~= nil)
    addon:HandleCommand("turns 0.75")
    Check("门槛恢复", SanbeisuSpinDB.minTurns == 0.75, SanbeisuSpinDB.minTurns)

    FireEvent("PLAYER_LOGIN")
    Check("tracker 已创建", addon.tracker ~= nil)

    -- 地面上转一整圈：不该有任何提示
    local step = 12  -- 每帧 12°，60fps
    for _ = 1, 30 do
        facing = facing + math.rad(step)
        gameTime = gameTime + 1 / 60
        FireUpdate(1 / 60)
    end
    for _ = 1, 20 do
        gameTime = gameTime + 1 / 60
        FireUpdate(1 / 60)
    end
    Check("地面转体不出提示", #addon.Display.active == 0, #addon.Display.active)
    Check("地面转体不播音效", soundsPlayed == 0, soundsPlayed)

    -- 跳起来再转：起跳后转半秒
    falling = true
    facing = facing + math.rad(step)
    gameTime = gameTime + 1 / 60
    FireUpdate(1 / 60)

    for _ = 1, 29 do
        facing = facing + math.rad(step)
        gameTime = gameTime + 1 / 60
        FireUpdate(1 / 60)
    end
    Check("空中旋转中不应提前出结果", #addon.Display.active == 0, #addon.Display.active)

    -- 落地：当场结算
    falling = false
    gameTime = gameTime + 1 / 60
    FireUpdate(1 / 60)
    Check("落地瞬间出飘字", #addon.Display.active == 1, #addon.Display.active)
    Check("音效播放一次", soundsPlayed == 1, soundsPlayed)

    local line = addon.Display.active[1] and addon.Display.active[1].line
    local titleText = line and line.title:GetText()
    local subText = line and line.sub:GetText()
    local titleNumber = tonumber(titleText)
    Check("大字是分数", titleNumber ~= nil and titleNumber >= 0 and titleNumber <= 10, titleText)
    Check("大字保留一位小数", titleText and titleText:find("%.%d$") ~= nil, titleText)
    Check("小字是「向前转体X周 <角度>」", subText ~= nil and subText:find("^向前转体.+周 %d+°$") ~= nil, subText)
    Check("小字含角度", subText and subText:find("°") ~= nil, subText)

    local tierText = line and line.tier and line.tier:GetText()
    local expectedTier = addon.Wording.Tier(titleNumber)
    Check("分数上方有品级", tierText ~= nil and tierText ~= "", tierText)
    Check("品级与分数匹配", tierText == expectedTier, tierText)
    local tierColor = line and line.tier and line.tier.color
    local _, er, eg, eb = addon.Wording.Tier(titleNumber)
    Check("品级与分数同色",
        tierColor ~= nil and math.abs(tierColor[1] - er) < 1e-6
        and math.abs(tierColor[2] - eg) < 1e-6 and math.abs(tierColor[3] - eb) < 1e-6,
        tierColor and table.concat(tierColor, ","))

    -- 飘字结束后回到池子
    for _ = 1, 130 do
        gameTime = gameTime + 1 / 60
        FireUpdate(1 / 60)
    end
    Check("飘字自动消失", #addon.Display.active == 0, #addon.Display.active)
    Check("动画帧自己停了", addon.Display.updater.shown == false)

    -- 名字与斜杠命令
    Check("插件名是 SanbeisuSpin", addon.name == "SanbeisuSpin", addon.name)
    Check("主命令是 /sanbeisu", SLASH_SANBEISUSPIN1 == "/sanbeisu", SLASH_SANBEISUSPIN1)
    Check("注册了斜杠处理", type(SlashCmdList["SANBEISUSPIN"]) == "function")
    Check("旧命令 /spin 仍可用", SLASH_SANBEISUSPIN3 == "/spin", SLASH_SANBEISUSPIN3)
    local beforeSlash = #printed
    SlashCmdList["SANBEISUSPIN"]("")
    Check("斜杠命令有输出", #printed > beforeSlash)
    Check("输出前缀用的是插件名", printed[#printed]:find("SanbeisuSpin|r:") ~= nil, printed[#printed])

    -- 斜杠命令
    addon:HandleCommand("")
    addon:HandleCommand("sens strict")
    Check("灵敏度切换生效", SanbeisuSpinDB.sensitivity == "strict")
    Check("灵敏度带上门槛", SanbeisuSpinDB.minTurns == 1.0, SanbeisuSpinDB.minTurns)
    addon:HandleCommand("sens normal")
    Check("切回标准门槛", SanbeisuSpinDB.minTurns == 0.75, SanbeisuSpinDB.minTurns)
    addon:HandleCommand("turns 1.5")
    Check("手动改门槛", SanbeisuSpinDB.minTurns == 1.5, SanbeisuSpinDB.minTurns)
    addon:HandleCommand("turns 0")
    addon:HandleCommand("sound")
    Check("音效开关生效", SanbeisuSpinDB.sound == false)
    addon:HandleCommand("sound")

    addon:HandleCommand("demo")
    Check("demo 有飘字", #addon.Display.active > 0, #addon.Display.active)

    local before = #printed
    addon:HandleCommand("selftest")
    local found = false
    for i = before, #printed do
        if printed[i]:find("自检完成") then
            found = true
            Check("内置自检全通过", printed[i]:find("0 失败") ~= nil, printed[i])
        end
    end
    Check("内置自检有输出", found)

    addon:HandleCommand("debug")
    Check("调试开关生效", SanbeisuSpinDB.debug == true)
    addon:HandleCommand("debug")

    addon:HandleCommand("off")
    Check("关闭生效", SanbeisuSpinDB.enabled == false)
    addon:HandleCommand("on")

    addon:HandleCommand("reset")
    Check("重置回默认门槛", SanbeisuSpinDB.minTurns == 0.75, SanbeisuSpinDB.minTurns)
    Check("重置后锚点回默认", SanbeisuSpinDB.anchor.y == 60, SanbeisuSpinDB.anchor.y)

    -- 战斗中整体停摆：不算、不出字、不响
    addon:HandleCommand("demo")
    Check("进战斗前有飘字可清", #addon.Display.active > 0, #addon.Display.active)
    local soundBeforeCombat = soundsPlayed
    FireEvent("PLAYER_REGEN_DISABLED")
    Check("战斗状态被记录", addon:IsInCombat() == true)
    Check("进战斗立刻清空飘字", #addon.Display.active == 0, #addon.Display.active)

    falling = true
    for _ = 1, 30 do
        facing = facing + math.rad(step)
        gameTime = gameTime + 1 / 60
        FireUpdate(1 / 60)
    end
    falling = false
    gameTime = gameTime + 1 / 60
    FireUpdate(1 / 60)
    Check("战斗中跳转不出飘字", #addon.Display.active == 0, #addon.Display.active)
    Check("战斗中不播音效", soundsPlayed == soundBeforeCombat, soundsPlayed)

    FireEvent("PLAYER_REGEN_ENABLED")
    Check("出战斗恢复", addon:IsInCombat() == false)

    -- 出战斗后照常工作
    falling = true
    facing = facing + math.rad(step)
    gameTime = gameTime + 1 / 60
    FireUpdate(1 / 60)
    for _ = 1, 30 do
        facing = facing + math.rad(step)
        gameTime = gameTime + 1 / 60
        FireUpdate(1 / 60)
    end
    falling = false
    gameTime = gameTime + 1 / 60
    FireUpdate(1 / 60)
    Check("出战斗后照常出飘字", #addon.Display.active == 1, #addon.Display.active)

    for _ = 1, 130 do
        gameTime = gameTime + 1 / 60
        FireUpdate(1 / 60)
    end

    -- 界面初始化报错：错误必须原样抛出（不吞、不改成聊天输出），
    -- 但 tracker 要已经建好，不能让判定层跟着陪葬
    addon.Display.initialized = false
    local realInit = addon.Display.Init
    addon.Display.Init = function() error("模拟界面初始化失败") end
    addon.tracker = nil
    local runtimeOk, runtimeErr = pcall(function() addon:EnsureRuntime() end)
    Check("界面报错按原样抛出", runtimeOk == false)
    Check("抛出的就是原始错误", tostring(runtimeErr):find("模拟界面初始化失败") ~= nil, runtimeErr)
    Check("界面报错后 tracker 仍然建好", addon.tracker ~= nil)
    Check("半初始化时 initialized 保持 false", addon.Display.initialized == false)
    local showOk = pcall(function() addon.Display:Show({ turns = 1, score = 9 }) end)
    Check("界面没起来时出字不报错", showOk)
    addon.Display.Init = realInit

    local chatted = false
    for i = 1, #printed do
        if printed[i]:find("界面初始化失败") then
            chatted = true
        end
    end
    Check("错误不写进聊天框", chatted == false)

end)

print = realPrint

if not ok then
    print("运行时错误：" .. tostring(err))
    os.exit(2)
end

print(string.format("SanbeisuSpin 冒烟测试：%d 通过，%d 失败", passed, failed))
for _, line in ipairs(failures) do
    print("  FAIL  " .. line)
end

os.exit(failed == 0 and 0 or 1)