-- Tracker.lua —— 纯逻辑：把「朝向角度 + 空中状态」的采样流变成「一次空中转体动作」
--
-- 游戏能读到的只有朝向（yaw）和是否在空中。判定流程：
--   · 起跳（离开地面）开始观察，落地（着地）当场结算，跟跳水一样「入水即定格」；
--   · 只有空中的旋转才计入，地面转体一律不记；
--   · 逐帧累计有符号角度增量，越界折回，得到净转过多少圈。
--
-- 这个文件不引用任何 WoW API，可以脱离游戏跑测试（见 tests/run.lua）。
local addonName, addon = ...

local Tracker = {}
Tracker.__index = Tracker
addon.Tracker = Tracker

local PI = math.pi
local TWO_PI = 2 * PI
local RAD = PI / 180

-- 灵敏度预设。
-- startRate    : 角速度超过它才算「开始起转」
-- stopRate     : 角速度低于它的采样不计入平稳度统计（减速收尾不算动作本体）
-- minPeakRate  : 峰值角速度门槛，太低视为随手晃了一下
-- minTurns     : 至少转过多少圈才值得评价
Tracker.presets = {
    loose  = { startRate =  70 * RAD, stopRate = 30 * RAD, minPeakRate = 170 * RAD, minTurns = 0.5 },
    normal = { startRate = 110 * RAD, stopRate = 45 * RAD, minPeakRate = 260 * RAD, minTurns = 0.75 },
    strict = { startRate = 160 * RAD, stopRate = 60 * RAD, minPeakRate = 380 * RAD, minTurns = 1.0 },
}

local CONSTANTS = {
    minDuration = 0.15,   -- 有效旋转时长下限
    maxGap = 0.25,        -- 两次采样间隔超过它 = 断档（加载界面、掉帧），丢弃这一段
    maxDuration = 6.0,    -- 单次动作最长跟踪时间，防止长年绕圈滚雪球
    smoothing = 0.05,     -- 角速度低通时间常数（秒）
}

-- 把角度差折到 (-π, π]，越过 ±π 时不会算出「转了大半圈」的假增量
local function Fold(delta)
    if delta > PI then
        return delta - TWO_PI
    elseif delta < -PI then
        return delta + TWO_PI
    end
    return delta
end

local function CopyTable(source)
    local result = {}
    for k, v in pairs(source) do
        result[k] = v
    end
    return result
end

---------------------------------------------------------------------------
-- 构造
---------------------------------------------------------------------------

function Tracker.New(config)
    local self = setmetatable({}, Tracker)
    self:SetConfig(config)
    self:Reset()
    return self
end

--- 切换灵敏度 / 门槛，运行中可随时调用
function Tracker:SetConfig(config)
    config = config or {}
    local preset = Tracker.presets[config.preset or "normal"] or Tracker.presets.normal

    local cfg = CopyTable(CONSTANTS)
    for k, v in pairs(preset) do
        cfg[k] = v
    end
    if type(config.minTurns) == "number" then
        cfg.minTurns = config.minTurns
    end
    if type(config.startRate) == "number" then
        cfg.startRate = config.startRate
    end
    if type(config.stopRate) == "number" then
        cfg.stopRate = config.stopRate
    end
    if type(config.minPeakRate) == "number" then
        cfg.minPeakRate = config.minPeakRate
    end

    self.config = cfg
end

function Tracker:Reset()
    self.lastAngle = nil
    self.lastTime = nil
    self.smoothRate = 0
    self.session = nil
    self.airborne = nil
    self.airStart = nil
    self.airTime = 0
    self.airNet = 0
end

--- 当前平滑后的角速度（弧度/秒），调试用
function Tracker:GetRate()
    return self.smoothRate or 0
end

---------------------------------------------------------------------------
-- 采样
---------------------------------------------------------------------------

--- 喂一帧朝向（弧度）+ 是否在空中。返回一次动作的结果表，没有动作结束时返回 nil。
function Tracker:Update(now, angle, airborne)
    if type(angle) ~= "number" then
        return nil
    end
    airborne = airborne and true or false

    -- 先处理起跳/落地：落地这一刻要当场结算，不能把落地后的地面转动算进动作
    local cfg = self.config

    if self:UpdateAir(now, airborne) then
        local result
        if self.session then
            -- 落地这一帧的转角也是这一跳的一部分，先记上再结算（高速转体一帧就是几十度）
            if self.lastAngle and self.lastTime then
                local dt = now - self.lastTime
                if dt > 0 and dt <= cfg.maxGap then
                    local delta = Fold(angle - self.lastAngle)
                    self:FeedSession(delta, delta / dt, now)
                end
            end
            result = self:FinishSession(now)
        end
        self.lastAngle, self.lastTime, self.smoothRate = angle, now, 0
        self.airNet = 0
        return result
    end

    if self.lastAngle == nil then
        self.lastAngle, self.lastTime, self.smoothRate = angle, now, 0
        return nil
    end

    local dt = now - self.lastTime
    if dt <= 0 then
        return nil
    end

    local prevAngle = self.lastAngle
    local prevTime = self.lastTime
    self.lastAngle, self.lastTime = angle, now

    if dt > cfg.maxGap then
        -- 断档：这一段的角度差不可信，直接丢弃
        self.smoothRate = 0
        self.session = nil
        return nil
    end

    local delta = Fold(angle - prevAngle)
    local rate = delta / dt
    local alpha = dt / (cfg.smoothing + dt)
    self.smoothRate = self.smoothRate + (rate - self.smoothRate) * alpha
    local speed = math.abs(self.smoothRate)

    if airborne then
        -- 空气中的每一帧都记着：起转前那段还没到 startRate 的转角也是这一跳转出来的
        self.airNet = (self.airNet or 0) + delta
    end

    if not self.session then
        -- 只有空中起转才算动作：地面转体一律不记
        if airborne and speed >= cfg.startRate then
            self.session = self:StartSession(prevTime, delta, rate)
        end
        return nil
    end

    return self:FeedSession(delta, rate, now)
end

--- 维护空中状态。返回 true 表示这一帧刚刚落地。
function Tracker:UpdateAir(now, airborne)
    if self.airborne == nil then
        self.airborne = airborne
        if airborne then
            self.airStart = now
            self.airTime = 0
        end
        return false
    end

    if airborne == self.airborne then
        return false
    end

    self.airborne = airborne
    if airborne then
        self.airStart = now
        self.airTime = 0
        self.airNet = 0
        return false
    end

    self.airTime = now - (self.airStart or now)
    return true
end

function Tracker:StartSession(startTime, delta, rate)
    -- 接上起转前已经在空中转掉的那一小段，否则每次都系统性少算一点
    local seed = self.airNet or 0
    if math.abs(seed) > PI then
        seed = delta
    end

    return {
        startTime = startTime,
        net = seed,
        gross = math.abs(seed),
        peakRate = math.abs(rate),
        rateSum = 0,
        rateSqSum = 0,
        rateCount = 0,
        lastSign = delta >= 0 and 1 or -1,
        flips = 0,
        activeTime = 0,
    }
end

function Tracker:FeedSession(delta, rate, now)
    local cfg = self.config
    local s = self.session

    s.net = s.net + delta
    s.gross = s.gross + math.abs(delta)

    local absRate = math.abs(rate)
    if absRate > s.peakRate then
        s.peakRate = absRate
    end

    if absRate >= cfg.stopRate then
        s.rateSum = s.rateSum + absRate
        s.rateSqSum = s.rateSqSum + absRate * absRate
        s.rateCount = s.rateCount + 1
        s.activeTime = now - s.startTime
    end

    -- 方向抖动：来回晃不算转体，计入扣分
    if math.abs(delta) > 0.01 then
        local sign = delta > 0 and 1 or -1
        if s.lastSign ~= 0 and sign ~= s.lastSign then
            s.flips = s.flips + 1
        end
        s.lastSign = sign
    end

    -- 安全阀：一直在天上转（跳崖、御空）时不无限累计
    if now - s.startTime >= cfg.maxDuration then
        return self:FinishSession(now)
    end

    return nil
end

---------------------------------------------------------------------------
-- 结算
---------------------------------------------------------------------------

function Tracker:FinishSession(now)
    local cfg = self.config
    local s = self.session
    self.session = nil

    if not s then
        return nil
    end

    local turns = math.abs(s.net) / TWO_PI
    if turns < cfg.minTurns then
        return nil
    end
    if s.peakRate < cfg.minPeakRate then
        return nil
    end
    if s.activeTime < cfg.minDuration then
        return nil
    end

    local meanRate, cv = 0, 0
    if s.rateCount > 0 and s.rateSum > 0 then
        meanRate = s.rateSum / s.rateCount
        local variance = s.rateSqSum / s.rateCount - meanRate * meanRate
        if variance < 0 then
            variance = 0
        end
        cv = math.sqrt(variance) / meanRate
    end

    return {
        turns = turns,                      -- 净转过的圈数
        delta = s.net,                      -- 有符号净角度（弧度）
        direction = s.net >= 0 and 1 or -1, -- +1 顺时针，-1 逆时针
        peakRate = s.peakRate,              -- 峰值角速度（弧度/秒）
        meanRate = meanRate,
        cv = cv,                            -- 角速度变异系数，越小越稳
        flips = s.flips,                    -- 中途反向次数
        duration = s.activeTime,            -- 实际在转的时长
        airTime = self.airTime or 0,        -- 这一跳的滞空时长
        landed = not self.airborne,         -- 是不是落地结算的
        startTime = s.startTime,
        endTime = now,
        axis = "yaw",
    }
end

--- 手动中断（死亡、传送、切图）
function Tracker:Cancel()
    self.session = nil
end