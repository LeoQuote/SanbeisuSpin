-- 离线逻辑测试：不启动游戏，直接跑 Tracker / Grader / Wording
--   lua tests/run.lua
-- 这三个模块刻意不引用 WoW API，所以能在普通 Lua 里跑。
local scriptPath = (arg and arg[0]) or "tests/run.lua"
local root = scriptPath:match("^(.*)/tests/[^/]*$") or "."

local addon = {}

local function LoadModule(name)
    local chunk = assert(loadfile(root .. "/SanbeisuSpin/" .. name))
    chunk("SanbeisuSpin", addon)
end

LoadModule("Locales.lua")
LoadModule("Tracker.lua")
LoadModule("Grader.lua")
LoadModule("Wording.lua")

local Tracker, Grader, Wording = addon.Tracker, addon.Grader, addon.Wording

---------------------------------------------------------------------------
-- 迷你测试框架
---------------------------------------------------------------------------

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

local function Near(value, expected, tolerance)
    return value ~= nil and math.abs(value - expected) <= (tolerance or 1e-6)
end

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
-- 合成采样：segment = { rate = 度/秒, duration = 秒, air = 是否在空中 }
---------------------------------------------------------------------------

local function NewTracker(preset)
    return Tracker.New({ preset = preset or "normal", minTurns = 0.75 })
end

local function RunSegments(tracker, segments, state, fps)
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

-- 一次完整的跳跃：起跳 -> 空中转 -> 落地
local function Jump(rate, duration, fps)
    return RunSegments(NewTracker(), {
        { rate = rate, duration = duration, air = true },
        { rate = 0, duration = 0.4, air = false },
    }, nil, fps)
end

---------------------------------------------------------------------------
-- 前提：必须是空中转体
---------------------------------------------------------------------------

do
    local results = RunSegments(NewTracker(), {
        { rate = 720, duration = 0.5, air = false },  -- 地面转一整圈
        { rate = 0, duration = 0.4, air = false },
    })
    Check("地面转一整圈不应触发", #results == 0, "触发 " .. #results .. " 次")
end

do
    local results = RunSegments(NewTracker(), {
        { rate = 0, duration = 0.8, air = true },      -- 跳起来但没转
        { rate = 0, duration = 0.3, air = false },
    })
    Check("空跳不转不应触发", #results == 0, "触发 " .. #results .. " 次")
end

do
    -- 地面上先转一整圈，再跳起来转一整圈：只应该按空中那一圈算
    local results = RunSegments(NewTracker(), {
        { rate = 720, duration = 0.5, air = false },
        { rate = 720, duration = 0.5, air = true },
        { rate = 0, duration = 0.4, air = false },
    })
    Check("地面转体不会被算进空中动作", #results == 1, "触发 " .. #results .. " 次")
    Check("只计空中那一圈", results[1] and Near(results[1].turns, 1, 0.08), results[1] and results[1].turns)
end

do
    -- 落地后在地面上继续转，不应该再出一次提示
    local results = RunSegments(NewTracker(), {
        { rate = 720, duration = 0.5, air = true },
        { rate = 720, duration = 1.0, air = false },
        { rate = 0, duration = 0.3, air = false },
    })
    Check("落地后地面转动不再触发", #results == 1, "触发 " .. #results .. " 次")
end

---------------------------------------------------------------------------
-- 圈数识别
---------------------------------------------------------------------------

do
    local results = Jump(720, 0.5)
    Check("空中一整圈应触发一次", #results == 1, "触发 " .. #results .. " 次")
    local verdict = results[1] and Grader.Grade(results[1], {})
    Check("一整圈判为一周", verdict and verdict.landedHalves == 2, verdict and verdict.landedHalves)
    Check("一整圈圈数接近 1", results[1] and Near(results[1].turns, 1, 0.05), results[1] and results[1].turns)
    Check("记录了滞空时长", results[1] and Near(results[1].airTime, 0.5, 0.05), results[1] and results[1].airTime)
    Check("落地结算", results[1] and results[1].landed == true)
end

do
    local results = Jump(900, 1.0)
    local verdict = results[1] and Grader.Grade(results[1], {})
    Check("两周半判为两周半", verdict and verdict.landedHalves == 5, verdict and verdict.landedHalves)
    Check("两周半标题文案", verdict and Wording.CountTitle(verdict.landedHalves) == "两周半",
        verdict and Wording.CountTitle(verdict.landedHalves))
end

do
    local results = Jump(720, 0.15)
    Check("空中 0.3 圈不应触发", #results == 0, "触发 " .. #results .. " 次")
end

do
    local results = Jump(720, 0.34)  -- 0.68 圈，卡在 0.75 门槛下
    Check("空中 0.68 圈不应触发", #results == 0, "触发 " .. #results .. " 次")
end

do
    local results = RunSegments(NewTracker(), {
        { rate = 600, duration = 0.2, air = true },
        { rate = -600, duration = 0.2, air = true },
        { rate = 600, duration = 0.2, air = true },
        { rate = -600, duration = 0.2, air = true },
        { rate = 0, duration = 0.3, air = false },
    })
    Check("空中左右来回晃不应触发", #results == 0, "触发 " .. #results .. " 次")
end

do
    local results = Jump(-720, 0.5)
    Check("反向旋转方向为 -1", results[1] and results[1].direction == -1,
        results[1] and results[1].direction)
    Check("反向旋转圈数为正", results[1] and Near(results[1].turns, 1, 0.05), results[1] and results[1].turns)
end

do
    -- 从 π 附近开始转，必然跨越 ±π 回绕点
    local tracker = NewTracker()
    local state = { angle = math.pi - 0.2, time = 0 }
    local results = RunSegments(tracker, {
        { rate = 400, duration = 1.0, air = true },
        { rate = 0, duration = 0.3, air = false },
    }, state)
    Check("跨越 ±π 仍能识别", #results == 1, "触发 " .. #results .. " 次")
    Check("跨越 ±π 圈数不多算", results[1] and Near(results[1].turns, 400 / 360, 0.1),
        results[1] and results[1].turns)
end

do
    local results = Jump(20, 3.0)
    Check("慢速漂移不应触发", #results == 0, "触发 " .. #results .. " 次")
end

do
    -- 断档：前半段不该被拼进后半段
    local tracker = NewTracker()
    local state = { angle = 0, time = 0 }
    RunSegments(tracker, { { rate = 720, duration = 0.4, air = true } }, state)
    state.time = state.time + 1.0
    tracker:Update(state.time, NormalizeAngle(state.angle), true)
    local results = RunSegments(tracker, { { rate = 720, duration = 0.2, air = true }, { rate = 0, duration = 0.3, air = false } }, state)
    Check("断档后应丢弃旧动作", #results == 0, "触发 " .. #results .. " 次")
end

do
    -- 一直在天上不掉（比如御空）：maxDuration 收口，不应无限累计
    local results = RunSegments(NewTracker(), { { rate = 400, duration = 12.0, air = true } })
    Check("长滞空应被收口", #results >= 1, "触发 " .. #results .. " 次")
    Check("长滞空圈数受 maxDuration 限制", results[1] and results[1].turns <= 6.0 * 400 / 360 + 0.2,
        results[1] and results[1].turns)
end

do
    -- 帧率无关：首帧只丢一个采样点，差异应小于一帧的量
    local slow = Jump(720, 0.5, 30)
    local fast = Jump(720, 0.5, 120)
    Check("30fps 与 120fps 圈数差异小于一帧",
        slow[1] and fast[1] and Near(slow[1].turns, fast[1].turns, 0.07),
        slow[1] and fast[1] and string.format("%.3f vs %.3f", slow[1].turns, fast[1].turns))
end

do
    -- 连续两次跳跃应各自结算
    local tracker = NewTracker()
    local state = { angle = 0, time = 0 }
    local results = {}
    for _ = 1, 2 do
        local one = RunSegments(tracker, {
            { rate = 720, duration = 0.5, air = true },
            { rate = 0, duration = 0.2, air = false },
        }, state)
        for _, result in ipairs(one) do
            results[#results + 1] = result
        end
    end
    Check("连跳两次各自结算", #results == 2, "触发 " .. #results .. " 次")
end

---------------------------------------------------------------------------
-- Grader：评分
---------------------------------------------------------------------------

do
    local result = { turns = 2.5, delta = 2.5 * TWO_PI, peakRate = math.rad(900), cv = 0.0, flips = 0, duration = 1.0, direction = 1, airTime = 1.2 }
    local verdict = Grader.Grade(result, {})
    Check("标准两周半得满分", verdict.score == 10, verdict.score)
    Check("标准两周半评为完美", verdict.rating == "perfect", verdict.rating)
    Check("900°/s 判为抱膝", verdict.pose == "tuck", verdict.pose)
    Check("分数不超过 10", verdict.score <= 10, verdict.score)
    Check("评分带上滞空时长", verdict.airTime == 1.2, verdict.airTime)
end

do
    local result = { turns = 1.3, delta = 1.3 * TWO_PI, peakRate = math.rad(500), cv = 0.1, flips = 0, duration = 0.9, direction = 1 }
    local verdict = Grader.Grade(result, {})
    Check("1.3 圈归到一周半", verdict.landedHalves == 3, verdict.landedHalves)
    Check("1.3 圈算欠转", verdict.accuracy < 0.7, verdict.accuracy)
    Check("1.3 圈不给满分", verdict.score < 8.5, verdict.score)
end

do
    local clean = Grader.Grade({ turns = 1, delta = TWO_PI, peakRate = math.rad(400), cv = 0.05, flips = 0, duration = 0.8, direction = 1 }, {})
    local shaky = Grader.Grade({ turns = 1, delta = TWO_PI, peakRate = math.rad(400), cv = 0.05, flips = 3, duration = 0.8, direction = 1 }, {})
    Check("抖动会扣分", shaky.score < clean.score, string.format("%.1f vs %.1f", shaky.score, clean.score))
    Check("抖动扣分有下限", shaky.score >= 0, shaky.score)
end

do
    local verdict = Grader.Grade({ turns = 2, delta = 2 * TWO_PI, peakRate = math.rad(200), cv = 0, flips = 0, duration = 1.0, direction = -1 }, {})
    Check("200°/s 判为直体", verdict.pose == "straight", verdict.pose)
    Check("逆时针方向", verdict.direction == -1, verdict.direction)
end

do
    -- 手感曲线：正常发挥就该落在 7~8 分，别让人怎么跳都是 5 分
    local function Score(turns, cv, flips)
        local verdict = Grader.Grade({
            turns = turns, delta = turns * TWO_PI, peakRate = math.rad(600),
            cv = cv, flips = flips or 0, duration = 1.0, direction = 1,
        }, {})
        return verdict.score
    end

    local typical = Score(2.5 + 12 / 360, 0.5)
    Check("偏 12°、不太稳也在 8 分以上", typical >= 8.4 and typical < 9.2, typical)

    local loose = Score(2.5 + 20 / 360, 0.65, 1)
    Check("偏 20°、有点飘还在 8 分档", loose >= 7.8 and loose < 8.6, loose)

    Check("欠转 45° 还有 8 分档", Score(2.375, 0.4) >= 8.0, Score(2.375, 0.4))
    Check("欠转 90° 掉到 6 分档", Score(2.75, 0.4) < 6.5, Score(2.75, 0.4))
    Check("转速忽快忽慢会降档", Score(2.5, 1.6) < 7.0, Score(2.5, 1.6))
    Check("完美仍然只有 10 分", Score(2.5, 0) == 10, Score(2.5, 0))
    Check("转五周不比两周半难拿分", Score(5 + 12 / 360, 0.5) >= typical - 0.3, Score(5 + 12 / 360, 0.5))
end

---------------------------------------------------------------------------
-- Wording：品级
---------------------------------------------------------------------------

do
    local cases = {
        { 10.0, "传说" }, { 9.0, "传说" }, { 8.9, "史诗" }, { 7.0, "史诗" },
        { 6.9, "稀有" }, { 6.0, "稀有" }, { 5.9, "金色稀有" }, { 0, "金色稀有" },
    }
    for _, case in ipairs(cases) do
        local name = Wording.Tier(case[1])
        Check(string.format("%.1f 分是%s", case[1], case[2]), name == case[2], name)
    end

    local _, _, tierName = Wording.Build({
        landedHalves = 5, degrees = 900, direction = 1, score = 9.9,
    }, {})
    Check("文案带出品级", tierName == "传说", tierName)
end

---------------------------------------------------------------------------
-- 多语言
---------------------------------------------------------------------------

do
    local verdict = { landedHalves = 5, degrees = 900, direction = 1, score = 9.9 }

    local _, zhSub, zhTier = Wording.Build(verdict, {})
    Check("默认是中文", zhSub == "向前转体两周半 900°", zhSub)

    addon:ApplyLocale({
        DIRECTION_FORWARD = "forward ",
        VERB_SPIN = "spin ",
        TURNS_FORMAT = "%s turns",
        TURNS_HALF_FORMAT = "%s and a half turns",
        TIER_LEGENDARY = "Legendary",
    })
    local _, enSub, enTier = Wording.Build(verdict, {})
    Check("语言包能覆盖方向与动词", enSub:find("^forward spin ") ~= nil, enSub)
    Check("语言包能覆盖周数写法", enSub:find("turns 900°$") ~= nil, enSub)
    Check("语言包能覆盖品级名", enTier == "Legendary", enTier)
    Check("没翻译的键回落中文", addon.L.PAUSED_IN_COMBAT == "战斗中暂停", addon.L.PAUSED_IN_COMBAT)

    addon:ApplyLocale(addon.localeDefaults)
    local _, backSub = Wording.Build(verdict, {})
    Check("能切回中文", backSub == "向前转体两周半 900°", backSub)

    -- 源码里用到的 L.XXX 必须都有定义，否则游戏里会显示 nil
    local scanned = 0
    for _, file in ipairs({ "Core.lua", "Wording.lua", "Display.lua", "Diagnostics.lua" }) do
        local handle = io.open(root .. "/SanbeisuSpin/" .. file)
        if handle then
            local source = handle:read("a")
            handle:close()
            for key in source:gmatch("L%.([A-Z][A-Z_]+)") do
                scanned = scanned + 1
                Check("语言键 " .. key .. " 有定义（" .. file .. "）", addon.L[key] ~= nil, addon.L[key])
            end
        end
    end
    Check("扫到了语言键引用", scanned > 10, scanned)
end

---------------------------------------------------------------------------
-- Wording：文案
---------------------------------------------------------------------------

do
    local expected = {
        [1] = "半周", [2] = "一周", [3] = "一周半",
        [4] = "两周", [5] = "两周半", [6] = "三周",
        [7] = "三周半", [8] = "四周",
        [20] = "十周", [21] = "十周半", [40] = "二十周",
        [46] = "二十三周", [99] = "四十九周半",
    }
    for halves, text in pairs(expected) do
        Check("圈数文案 " .. halves .. " -> " .. text, Wording.CountTitle(halves) == text, Wording.CountTitle(halves))
    end
end

do
    -- 汉字数字：能自然延伸到很大的数
    local expected = {
        [0] = "零", [9] = "九", [10] = "十", [11] = "十一", [19] = "十九",
        [20] = "二十", [21] = "二十一", [99] = "九十九",
        [100] = "一百", [101] = "一百零一", [110] = "一百一十",
        [1000] = "一千", [1001] = "一千零一", [1010] = "一千零一十",
        [10000] = "一万", [10010] = "一万零一十",
    }
    for n, text in pairs(expected) do
        Check("汉字数字 " .. n .. " -> " .. text, Wording.ChineseNumber(n) == text, Wording.ChineseNumber(n))
    end
end

do
    local title, sub = Wording.Build({
        landedHalves = 5, degrees = 905, direction = 1, pose = "tuck", score = 9.2, rating = "great",
    }, { showAngle = true })
    Check("大字是分数", title == "9.2", title)
    Check("小字是连续的一句话", sub == "向前转体两周半 905°", sub)
    Check("顺时针写成向前", sub:find("^向前转体") ~= nil, sub)
    Check("大字不再重复分数", sub:find("9.2") == nil, sub)
end

do
    -- 十周这种大圈数也要出得来
    local title, sub = Wording.Build({
        landedHalves = 20, degrees = 3600, direction = -1, pose = "straight", score = 10,
    }, {})
    Check("大字分数保留一位小数", title == "10.0", title)
    Check("十周文案", sub == "向后转体十周 3600°", sub)
end

---------------------------------------------------------------------------
-- 输出
---------------------------------------------------------------------------

print(string.format("SanbeisuSpin 逻辑测试：%d 通过，%d 失败", passed, failed))
for _, line in ipairs(failures) do
    print("  FAIL  " .. line)
end

os.exit(failed == 0 and 0 or 1)