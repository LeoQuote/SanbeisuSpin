-- Diagnostics.lua —— 运行时：效果预览与内置自检
-- /sanbeisu demo      连放几条示例飘字
-- /sanbeisu selftest  用合成数据跑一遍 Tracker + Grader，验证逻辑没跑偏
local addonName, addon = ...

local Diagnostics = {}
addon.Diagnostics = Diagnostics

local TWO_PI = 2 * math.pi

local function NormalizeAngle(angle)
    while angle > math.pi do
        angle = angle - TWO_PI
    end
    while angle <= -math.pi do
        angle = angle + TWO_PI
    end
    return angle
end

---------------------------------------------------------------------------
-- 预览
---------------------------------------------------------------------------

-- 四条刚好落进四个品级，一次就能把配色都看全
local DEMO_RESULTS = {
    -- 传说：两周半，干净利落
    { turns = 2.5, delta = 2.5 * TWO_PI, peakRate = 13.0, cv = 0.12, flips = 0, duration = 1.25, direction = 1, airTime = 1.35 },
    -- 史诗：一周，转速不太稳
    { turns = 1.05, delta = 1.05 * TWO_PI, peakRate = 9.0, cv = 0.85, flips = 0, duration = 0.75, direction = -1, airTime = 0.85 },
    -- 稀有：一周半转成一点七，欠转
    { turns = 1.7, delta = 1.7 * TWO_PI, peakRate = 8.0, cv = 0.70, flips = 0, duration = 0.85, direction = 1, airTime = 0.95 },
    -- 金色稀有：两周半卡在半周上，又抖
    { turns = 2.25, delta = 2.25 * TWO_PI, peakRate = 10.0, cv = 0.90, flips = 1, duration = 0.95, direction = 1, airTime = 1.05 },
}

function Diagnostics:Demo()
    for index, result in ipairs(DEMO_RESULTS) do
        C_Timer.After((index - 1) * 0.55, function()
            local verdict = addon.Grader.Grade(result, {})
            verdict.context = addon.Sensor:GetContext()
            addon.Display:Show(verdict, SanbeisuSpinDB)
        end)
    end
end

---------------------------------------------------------------------------
-- 自检
---------------------------------------------------------------------------

local function NewTracker()
    return addon.Tracker.New({ preset = "normal", minTurns = 0.75 })
end

-- 按「角速度 + 持续时长 + 是否在空中」喂合成采样
local function RunSegments(tracker, segments, fps, state)
    local step = 1 / (fps or 60)
    state = state or { angle = 0, time = 0 }
    local results = {}

    for _, segment in ipairs(segments) do
        local rate = math.rad(segment.rate)
        local air = segment.air ~= false
        local steps = math.max(1, math.floor(segment.duration / step + 0.5))
        for _ = 1, steps do
            state.angle = state.angle + rate * step
            state.time = state.time + step
            local result = tracker:Update(state.time, NormalizeAngle(state.angle), air)
            if result then
                results[#results + 1] = result
            end
        end
    end

    return results, state
end

local GROUND = { rate = 0, duration = 0.4, air = false }

function Diagnostics:SelfTest()
    local passed, failed = 0, 0

    local function Check(name, ok, detail)
        if ok then
            passed = passed + 1
        else
            failed = failed + 1
            addon:Print("|cffff5555FAIL|r " .. name .. (detail and ("  → " .. detail) or ""))
        end
    end

    -- 1. 跳起来转一整圈
    local results = RunSegments(NewTracker(), { { rate = 720, duration = 0.5, air = true }, GROUND })
    local verdict = results[1] and addon.Grader.Grade(results[1], {})
    Check("空中 720°/s × 0.5s 应判为一周",
        verdict and verdict.landedHalves == 2,
        verdict and ("实测 " .. string.format("%.2f 周", verdict.turns)))

    -- 2. 两周半
    results = RunSegments(NewTracker(), { { rate = 900, duration = 1.0, air = true }, GROUND })
    verdict = results[1] and addon.Grader.Grade(results[1], {})
    Check("空中 900°/s × 1.0s 应判为两周半",
        verdict and verdict.landedHalves == 5,
        verdict and ("实测 " .. string.format("%.2f 周", verdict.turns)))

    -- 3. 地面转一整圈不该触发
    results = RunSegments(NewTracker(), { { rate = 720, duration = 0.5, air = false }, GROUND })
    Check("地面转体不应触发", #results == 0, "实际触发 " .. #results .. " 次")

    -- 4. 空跳不转
    results = RunSegments(NewTracker(), { { rate = 0, duration = 0.8, air = true }, GROUND })
    Check("空跳不转不应触发", #results == 0, "实际触发 " .. #results .. " 次")

    -- 5. 不足门槛：空中 0.3 圈
    results = RunSegments(NewTracker(), { { rate = 720, duration = 0.15, air = true }, GROUND })
    Check("空中 0.3 圈不应触发", #results == 0, "实际触发 " .. #results .. " 次")

    -- 6. 空中左右来回晃（净转角接近 0）
    results = RunSegments(NewTracker(), {
        { rate = 600, duration = 0.2, air = true },
        { rate = -600, duration = 0.2, air = true },
        { rate = 600, duration = 0.2, air = true },
        { rate = -600, duration = 0.2, air = true },
        GROUND,
    })
    Check("空中来回晃不应触发", #results == 0, "实际触发 " .. #results .. " 次")

    -- 7. 反向旋转
    results = RunSegments(NewTracker(), { { rate = -720, duration = 0.5, air = true }, GROUND })
    Check("反向转应为逆时针",
        results[1] and results[1].direction == -1,
        results[1] and ("direction=" .. tostring(results[1].direction)))

    -- 8. 跨越 ±π 的角度回绕
    results = RunSegments(NewTracker(), {
        { rate = 400, duration = 1.0, air = true },
        GROUND,
    }, nil, { angle = math.pi - 0.2, time = 0 })
    Check("跨越 ±π 不应多算圈数",
        results[1] and results[1].turns < 1.3,
        results[1] and string.format("%.2f 周", results[1].turns))

    -- 9. 慢速漂移不该触发
    results = RunSegments(NewTracker(), { { rate = 20, duration = 3.0, air = true }, GROUND })
    Check("慢速漂移不应触发", #results == 0, "实际触发 " .. #results .. " 次")

    -- 10. 采样断档后不应把断档前后的角度拼成一次动作
    local tracker = NewTracker()
    local st = { angle = 0, time = 0 }
    RunSegments(tracker, { { rate = 720, duration = 0.4, air = true } }, 60, st)
    st.time = st.time + 1.0
    tracker:Update(st.time, NormalizeAngle(st.angle), true)
    local after = RunSegments(tracker, { { rate = 720, duration = 0.2, air = true }, GROUND }, 60, st)
    Check("断档后不应把前后两段拼成一次动作", #after == 0, "实际触发 " .. #after .. " 次")

    addon:Print(string.format("|cff33ff99" .. addon.L.MSG_SELFTEST .. "|r", passed, failed))
end