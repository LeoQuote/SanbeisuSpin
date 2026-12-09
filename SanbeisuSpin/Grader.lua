-- Grader.lua —— 纯逻辑：把一次旋转动作判成一个「跳水动作」
--
-- 判定维度：
--   1. 完成度  —— 净圈数离最近的一个半周有多远（跳水里的入水角度）
--   2. 平稳度  —— 旋转过程中角速度是否稳定（变异系数）
--   3. 抖动    —— 中途反向次数
--   4. 姿势    —— 由峰值角速度反推（直体 / 屈体 / 抱膝）
--
-- 不引用任何 WoW API，可离线测试。
local addonName, addon = ...

local Grader = {}
addon.Grader = Grader

local PI = math.pi
local DEG = 180 / PI

-- 姿势阈值（角速度，弧度/秒）。默认按「人类手速」经验取值，可在 config 里覆盖。
Grader.defaults = {
    pikeRate = 380 / DEG,   -- 慢速 = 直体
    tuckRate = 700 / DEG,   -- 中速 = 屈体，更快 = 抱膝

    accuracyWeight = 0.6,
    consistencyWeight = 0.4,
    consistencyScale = 0.55,-- cv 到约 1.8 平稳度才归零（人的手速本来就不可能匀速）
    scoreGamma = 1.0,       -- 总分曲线的弯折度：1 = 不额外抬中段（抬中段交给完成度的平方曲线）
    flipPenalty = 0.2,      -- 每次反向扣的分
    flipPenaltyCap = 3,

    -- 完成度：偏差按平方摊到 0，0.7 半周（126°）以外算完全没对上
    accuracySpan = 0.7,

    ratingPerfect = 9.5,
    ratingGreat = 8.5,
    ratingGood = 7.0,
    ratingOk = 5.5,
}

local function Clamp(value, min, max)
    if value < min then
        return min
    elseif value > max then
        return max
    end
    return value
end

local function Round(value, digits)
    local factor = 10 ^ (digits or 0)
    return math.floor(value * factor + 0.5) / factor
end

local function PickRating(score, cfg)
    if score >= cfg.ratingPerfect then
        return "perfect"
    elseif score >= cfg.ratingGreat then
        return "great"
    elseif score >= cfg.ratingGood then
        return "good"
    elseif score >= cfg.ratingOk then
        return "ok"
    end
    return "miss"
end

local function PickPose(peakRate, cfg)
    if peakRate >= cfg.tuckRate then
        return "tuck"
    elseif peakRate >= cfg.pikeRate then
        return "pike"
    end
    return "straight"
end

--- result: Tracker 的输出；返回判定表（永远返回表，过滤已在 Tracker 做过）
function Grader.Grade(result, config)
    local cfg = {}
    for k, v in pairs(Grader.defaults) do
        cfg[k] = v
    end
    for k, v in pairs(config or {}) do
        cfg[k] = v
    end

    local halves = (result.turns or 0) * 2
    local landed = math.floor(halves + 0.5)
    if landed < 1 then
        landed = 1
    end

    -- 完成度：离最近的半周越近越高，但要用平方曲线 —— 手转出来的圈数本来就不会刚好落在半周上，
    -- 偏个三十几度是常态，线性扣分太狠，会把「转得挺漂亮」的人直接打到 5 分。
    -- 现在偏 0.2 半周（36°）掉 8%，偏 0.4 半周（72°）还有 0.67，偏到 0.7 半周（126°）才归零。
    local halfError = math.abs(halves - landed)
    local ratio = Clamp(halfError / cfg.accuracySpan, 0, 1)
    local accuracy = 1 - ratio * ratio

    -- 平稳度：角速度变异系数，越小越稳。人的手速不可能匀速，
    -- 所以留了余量：cv 到 1/consistencyScale 左右才归零。
    local consistency = Clamp(1 - (result.cv or 0) * cfg.consistencyScale, 0, 1)

    local flips = result.flips or 0
    local weighted = cfg.accuracyWeight * accuracy + cfg.consistencyWeight * consistency
    local score = 10 * (weighted > 0 and weighted ^ cfg.scoreGamma or 0)
        - math.min(flips, cfg.flipPenaltyCap) * cfg.flipPenalty
    score = Round(Clamp(score, 0, 10), 1)

    local pose = PickPose(result.peakRate or 0, cfg)

    -- 难度系数：给个参考值，别当真
    local dd = 1.0 + 0.3 * (landed / 2)
    if pose == "pike" then
        dd = dd + 0.1
    elseif pose == "tuck" then
        dd = dd + 0.2
    end
    if flips > 0 then
        dd = dd - 0.2
    end

    return {
        turns = result.turns or 0,
        halves = halves,
        landedHalves = landed,
        halfError = halfError,
        degrees = math.abs(result.delta or 0) * DEG,
        direction = result.direction or 1,
        pose = pose,
        accuracy = accuracy,
        consistency = consistency,
        flips = flips,
        score = score,
        rating = PickRating(score, cfg),
        dd = Round(dd, 1),
        peakDegrees = (result.peakRate or 0) * DEG,
        duration = result.duration or 0,
        airTime = result.airTime or 0,
        landed = result.landed and true or false,
        axis = result.axis or "yaw",
    }
end

Grader.Round = Round
Grader.Clamp = Clamp