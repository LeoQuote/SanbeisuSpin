-- Core.lua —— 插件骨架：配置、事件、调度
-- 各文件都拿到 (插件名, 共享表) 两个参数；共享表 addon 就是各模块挂载点。
local addonName, addon = ...

addon.name = addonName
addon.version = C_AddOns.GetAddOnMetadata(addonName, "Version") or "dev"

-- 默认配置，首次登录时写入 SavedVariables。
-- 目标：默认值即可用，所有可调项都有兜底。
addon.defaults = {
    enabled = true,          -- 总开关
    sensitivity = "normal",  -- loose / normal / strict，见 Tracker.presets
    minTurns = 0.75,         -- 不足这个圈数直接忽略
    allowFlight = false,     -- 御空/载具飞行时也算转体（默认只认跳跃和坠落）
    sound = true,
    showAngle = true,        -- 副标题里显示实际角度
    scale = 1,
    anchor = {
        point = "CENTER",
        relativePoint = "CENTER",
        x = 0,
        y = 60,
    },
    debug = false,
}

---------------------------------------------------------------------------
-- 配置
---------------------------------------------------------------------------

local function ApplyDefaults(target, source)
    for key, value in pairs(source) do
        if type(value) == "table" then
            if type(target[key]) ~= "table" then
                target[key] = {}
            end
            ApplyDefaults(target[key], value)
        elseif target[key] == nil then
            target[key] = value
        end
    end
end

function addon:InitDB()
    SanbeisuSpinDB = SanbeisuSpinDB or {}
    ApplyDefaults(SanbeisuSpinDB, self.defaults)
    -- 存档里残留的非法灵敏度按默认处理
    if not self.Tracker.presets[SanbeisuSpinDB.sensitivity] then
        SanbeisuSpinDB.sensitivity = self.defaults.sensitivity
    end
end

function addon:GetDB()
    return SanbeisuSpinDB
end

---------------------------------------------------------------------------
-- 输出
---------------------------------------------------------------------------

addon.command = "/sanbeisu"

function addon:Print(msg)
    print("|cff33ff99" .. self.name .. "|r: " .. tostring(msg))
end

---------------------------------------------------------------------------
-- 调度：每帧一次 OnUpdate，分发给各模块的 ticker
-- 只用一个驱动帧，避免多份 OnUpdate 互相抢时基
---------------------------------------------------------------------------

local tickers = {}
local presenters = {}

function addon:AddTicker(fn)
    tickers[#tickers + 1] = fn
end

function addon:AddPresenter(fn)
    presenters[#presenters + 1] = fn
end

local driver = CreateFrame("Frame")
driver:SetScript("OnUpdate", function(_, elapsed)
    local now = GetTime()
    for i = 1, #tickers do
        tickers[i](now, elapsed)
    end
end)

function addon:DispatchVerdict(verdict)
    for i = 1, #presenters do
        presenters[i](verdict)
    end
end

---------------------------------------------------------------------------
-- 一次旋转结束后的处理流程
-- Tracker 只负责「量」出圈数；Grader 负责「判」；presenter 负责「表现」
---------------------------------------------------------------------------

local function UpdateRotation(now)
    local db = SanbeisuSpinDB
    if not db or not db.enabled then
        return
    end

    -- 战斗中完全不算：一帧都不进采样，省下每帧的取值和数学运算
    if addon.inCombat then
        return
    end

    local tracker = addon.tracker
    if not tracker then
        return
    end

    if not addon.Sensor:CanTrack() then
        tracker:Reset()
        return
    end

    local airborne, airState = addon.Sensor:GetAirState()

    -- 站在地上、手上也没动作：这一帧直接跳过，连朝向都不用读。
    -- 判断用 tracker 自己的状态（而不是只看到 airborne），保证「落地那一帧」一定会被送到。
    if not airborne and not tracker.session and not tracker.airborne and not db.debug then
        return
    end

    local facing = addon.Sensor:GetFacing()
    if not facing then
        -- 拿不到朝向（极端情况），这一帧跳过
        return
    end

    local result = tracker:Update(now, facing, airborne)

    if db.debug then
        addon.debugNextPrint = addon.debugNextPrint or 0
        if now >= addon.debugNextPrint then
            addon.debugNextPrint = now + 0.5
            addon:Print(string.format(
                addon.L.DBG_RATE,
                math.floor(math.abs(tracker:GetRate()) * 180 / math.pi + 0.5),
                airState or "?"
            ))
        end
    end

    if not result then
        return
    end

    local verdict = addon.Grader.Grade(result, {})
    verdict.context = addon.Sensor:GetContext()
    addon:DispatchVerdict(verdict)
end

local function RenderVerdict(verdict)
    addon.Display:Show(verdict, SanbeisuSpinDB)

    if SanbeisuSpinDB.debug then
        addon:Print(string.format(
            addon.L.DBG_VERDICT,
            addon.Wording.CountTitle(verdict.landedHalves),
            verdict.turns,
            verdict.peakDegrees,
            verdict.halfError,
            verdict.flips,
            verdict.airTime or 0,
            verdict.duration or 0,
            verdict.score
        ))
    end
end

local function PlayVerdictSound(verdict)
    if not SanbeisuSpinDB.sound then
        return
    end
    local kit = SOUNDKIT and (SOUNDKIT.TRADING_POST_UI_COMPLETED_ACTIVITY_TOAST
        or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    if kit then
        PlaySound(kit)
    end
end

---------------------------------------------------------------------------
-- 启动
--
-- 分成两层，刻意不写成一个函数：
--   EnsureRuntime 只负责「把跑起来必需的东西建好」（tracker + 采样器），可重复调用、幂等；
--   OnLogin 负责「进游戏后的一次性动作」（定位引导）。
-- tracker 先建、界面后建：界面出错时判定层已经就绪，不会连带出 nil tracker；
-- 错误本身不吞，按原样抛给调用者，由客户端报出真实位置。
---------------------------------------------------------------------------

function addon:EnsureRuntime()
    if not self.tracker then
        self.tracker = self.Tracker.New({
            preset = SanbeisuSpinDB.sensitivity,
            minTurns = SanbeisuSpinDB.minTurns,
        })

        self:AddTicker(UpdateRotation)
        self:AddPresenter(RenderVerdict)
        self:AddPresenter(PlayVerdictSound)
    end

    self:EnsureDisplay()
end

--- 界面单独一层：Init 成功才会把 initialized 置真，所以失败后下次调用会自动重试。
--- 这里不吞错误：让它按原样抛给调用者，由客户端报出真实行号。
function addon:EnsureDisplay()
    if self.Display.initialized then
        return
    end

    self.Display:Init()
    self.Display:ApplyAnchor(SanbeisuSpinDB)
end

function addon:OnLogin()
    if not SanbeisuSpinDB then
        self:InitDB()
    end

    self:EnsureRuntime()
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_DEAD")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")

--- 战斗中整体停摆：不算、不出字。
--- 只用事件维护一个布尔量，避免每帧去问 InCombatLockdown。
local function SetCombatState(inCombat)
    inCombat = inCombat and true or false
    if addon.inCombat == inCombat then
        return
    end
    addon.inCombat = inCombat

    if inCombat then
        -- 进战斗时把手上这一跳作废，飘字立刻收干净，免得动画停在一半
        if addon.tracker then
            addon.tracker:Reset()
        end
        if addon.Display and addon.Display.initialized then
            addon.Display:Clear()
        end
    end
end

function addon:IsInCombat()
    return self.inCombat and true or false
end

events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= addonName then
            return
        end
        addon:InitDB()
        events:UnregisterEvent("ADDON_LOADED")
    elseif event == "PLAYER_LOGIN" then
        events:UnregisterEvent("PLAYER_LOGIN")
        addon:OnLogin()
        SetCombatState(UnitAffectingCombat and UnitAffectingCombat("player"))
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- 兜底：万一 PLAYER_LOGIN 没拿到（插件是后续加载的、或那一步报过错），
        -- 进世界时把运行时补起来，命令和判定都不会因为没有 tracker 而崩
        if not addon.tracker then
            addon:OnLogin()
        end
        -- 传送/重载后朝向会跳变，清掉采样状态
        if addon.tracker then
            addon.tracker:Reset()
        end
        SetCombatState(UnitAffectingCombat and UnitAffectingCombat("player"))
    elseif event == "PLAYER_DEAD" then
        if addon.tracker then
            addon.tracker:Reset()
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        SetCombatState(true)
    elseif event == "PLAYER_REGEN_ENABLED" then
        SetCombatState(false)
    end
end)

---------------------------------------------------------------------------
-- 斜杠命令
---------------------------------------------------------------------------

local SENSITIVITY_ALIASES = {
    loose = "loose", ["灵敏"] = "loose", ["低"] = "loose",
    normal = "normal", ["标准"] = "normal", ["中"] = "normal",
    strict = "strict", ["严格"] = "strict", ["高"] = "strict",
}

function addon:PrintStatus()
    local db = SanbeisuSpinDB
    local L = self.L
    local text = string.format(
        L.STATUS_FORMAT,
        self.version,
        db.enabled and L.ON or L.OFF,
        db.sensitivity,
        db.minTurns
    )
    if self:IsInCombat() then
        text = text .. " · " .. L.PAUSED_IN_COMBAT
    end
    self:Print(text)
end

function addon:PrintHelp()
    self:PrintStatus()
    local L = self.L
    local cmd = self.command
    local rows = {
        { "on|off", L.HELP_ON },
        { "sens loose|normal|strict", L.HELP_SENS },
        { "turns 0.75", L.HELP_TURNS },
        { "sound", L.HELP_SOUND },
        { "flight", L.HELP_FLIGHT },
        { "demo", L.HELP_DEMO },
        { "selftest", L.HELP_SELFTEST },
        { "debug", L.HELP_DEBUG },
        { "reset", L.HELP_RESET },
    }
    for _, row in ipairs(rows) do
        self:Print(string.format("%s %s    %s", cmd, row[1], row[2]))
    end
end

function addon:HandleCommand(input)
    -- 命令可能在登录前就被敲到（例如插件是后续加载的），这里自补一次运行时，
    -- 保证每个分支都能拿到 tracker
    if not SanbeisuSpinDB then
        self:InitDB()
    end
    self:EnsureRuntime()

    local text = (input or ""):match("^%s*(.-)%s*$")
    local command = text:match("^(%S*)")
    local rest = text:match("^%S*%s*(.-)$")
    command = (command or ""):lower()

    if command == "" then
        self:PrintHelp()
    elseif command == "on" then
        SanbeisuSpinDB.enabled = true
        self:Print(self.L.MSG_ENABLED)
    elseif command == "off" then
        SanbeisuSpinDB.enabled = false
        self.tracker:Reset()
        self:Print(self.L.MSG_DISABLED)
    elseif command == "toggle" then
        SanbeisuSpinDB.enabled = not SanbeisuSpinDB.enabled
        self:Print(SanbeisuSpinDB.enabled and self.L.MSG_ENABLED or self.L.MSG_DISABLED)
    elseif command == "sound" then
        SanbeisuSpinDB.sound = not SanbeisuSpinDB.sound
        self:Print(string.format(self.L.MSG_SOUND,
            SanbeisuSpinDB.sound and self.L.SWITCH_ON or self.L.SWITCH_OFF))
    elseif command == "sens" then
        local key = SENSITIVITY_ALIASES[(rest or ""):lower()] or SENSITIVITY_ALIASES[rest or ""]
        if not key then
            self:Print(string.format(self.L.MSG_SENS_USAGE, self.command))
            return
        end
        local preset = self.Tracker.presets[key]
        SanbeisuSpinDB.sensitivity = key
        SanbeisuSpinDB.minTurns = preset.minTurns
        self.tracker:SetConfig({ preset = key, minTurns = SanbeisuSpinDB.minTurns })
        self:Print(string.format(self.L.MSG_SENS_APPLIED, key, SanbeisuSpinDB.minTurns))
    elseif command == "turns" then
        local value = tonumber(rest)
        if not value or value <= 0 or value > 10 then
            self:Print(string.format(self.L.MSG_TURNS_USAGE, self.command))
            return
        end
        SanbeisuSpinDB.minTurns = value
        self.tracker:SetConfig({ preset = SanbeisuSpinDB.sensitivity, minTurns = value })
        self:Print(string.format(self.L.MSG_TURNS_SET, value))
    elseif command == "flight" then
        SanbeisuSpinDB.allowFlight = not SanbeisuSpinDB.allowFlight
        self:Print(string.format(self.L.MSG_FLIGHT,
            SanbeisuSpinDB.allowFlight and self.L.FLIGHT_IN or self.L.FLIGHT_OUT))
    elseif command == "demo" then
        self.Diagnostics:Demo()
    elseif command == "selftest" then
        self.Diagnostics:SelfTest()
    elseif command == "debug" then
        SanbeisuSpinDB.debug = not SanbeisuSpinDB.debug
        self:Print(string.format(self.L.MSG_DEBUG,
            SanbeisuSpinDB.debug and self.L.SWITCH_ON or self.L.SWITCH_OFF))
    elseif command == "reset" then
        for key in pairs(SanbeisuSpinDB) do
            SanbeisuSpinDB[key] = nil
        end
        ApplyDefaults(SanbeisuSpinDB, self.defaults)
        self.tracker:SetConfig({ preset = SanbeisuSpinDB.sensitivity, minTurns = SanbeisuSpinDB.minTurns })
        if self.Display.initialized then
            self.Display:ApplyAnchor(SanbeisuSpinDB)
        end
        self:Print(self.L.MSG_RESET)
    else
        self:PrintHelp()
    end
end

-- 主命令 /sanbeisu，别名 /sbs、/spin（旧名，留着不占地方）
SLASH_SANBEISUSPIN1 = "/sanbeisu"
SLASH_SANBEISUSPIN2 = "/sbs"
SLASH_SANBEISUSPIN3 = "/spin"
SlashCmdList["SANBEISUSPIN"] = function(input)
    addon:HandleCommand(input)
end