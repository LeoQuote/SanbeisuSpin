-- Wording.lua —— 纯逻辑：把判定表翻译成人话
-- 具体的字在 Locales.lua 里（addon.L），这里只负责拼句子和算汉字数字。
local addonName, addon = ...

local Wording = {}
addon.Wording = Wording

local DIGITS = { "零", "一", "二", "三", "四", "五", "六", "七", "八", "九" }
local PLACES = { "千", "百", "十", "" }      -- 千位、百位、十位、个位
local SECTIONS = { "", "万", "亿", "万亿" }  -- 每四位一节

local RATING_KEYS = {
    perfect = "RATING_PERFECT",
    great = "RATING_GREAT",
    good = "RATING_GOOD",
    ok = "RATING_OK",
    miss = "RATING_MISS",
}

local POSE_KEYS = {
    straight = "POSE_STRAIGHT",
    pike = "POSE_PIKE",
    tuck = "POSE_TUCK",
}

-- 转体方向的日常说法：顺时针 = 向前，逆时针 = 向后
local HEADING_KEYS = {
    [1] = "DIRECTION_FORWARD",
    [-1] = "DIRECTION_BACKWARD",
}

--- 0..9999 的汉字写法（不含前导零）
local function SectionToChinese(n)
    local out = ""
    local pendingZero = false
    local place = 1000

    for i = 1, 4 do
        local digit = math.floor(n / place) % 10
        if digit == 0 then
            -- 只有后面还有非零数字时才补「零」，避免「一千零零一」
            if out ~= "" and n % place ~= 0 then
                pendingZero = true
            end
        else
            if pendingZero then
                out = out .. "零"
                pendingZero = false
            end
            out = out .. DIGITS[digit + 1] .. PLACES[i]
        end
        place = place / 10
    end

    return out
end

--- 任意非负整数 -> 汉字。10 读作「十」而不是「一十」，1024 读作「一千零二十四」。
function Wording.ChineseNumber(n)
    n = math.floor(tonumber(n) or 0)
    if n <= 0 then
        return "零"
    end

    -- 每四位切一节，从低位往高位收集
    local sections = {}
    local count = 0
    while n > 0 do
        count = count + 1
        sections[count] = n % 10000
        n = math.floor(n / 10000)
    end

    local out = ""
    local needZero = false

    for i = count, 1, -1 do
        local section = sections[i]
        if section == 0 then
            if out ~= "" then
                needZero = true
            end
        else
            local text = SectionToChinese(section)

            -- 只有最高位那一节、且是 10~19 时，才把「一十」写成「十」
            if i == count and section >= 10 and section < 20 then
                text = text:gsub("^一", "")
            end

            if out ~= "" and (needZero or section < 1000) then
                out = out .. "零"
            end

            out = out .. text .. SECTIONS[i]
            needZero = false
        end
    end

    return out
end

-- 量词前的「二」要写成「两」：两周、两周半（英文这类语言不需要，L.NUMBER_TWO 可留空）
local function CountWord(n)
    if n == 2 and addon.L.NUMBER_TWO and addon.L.NUMBER_TWO ~= "" then
        return addon.L.NUMBER_TWO
    end
    return Wording.ChineseNumber(n)
end

--- 半周数 -> 「半周 / 一周 / 一周半 / 两周半 / 十周 / 二十三周半」
--- 不设上限，周数按汉字自然延伸
function Wording.CountTitle(halves)
    halves = math.floor((halves or 0) + 0.5)
    if halves <= 1 then
        return addon.L.TURNS_HALF
    end

    local whole = math.floor(halves / 2)
    local isHalf = (halves % 2) == 1
    if isHalf then
        return string.format(addon.L.TURNS_HALF_FORMAT, CountWord(whole))
    end
    return string.format(addon.L.TURNS_FORMAT, CountWord(whole))
end

---------------------------------------------------------------------------
-- 品级（照游戏装备的品质分档，颜色也沿用习惯）
-- 分数从高到低匹配第一档 min 满足 score >= min 的，所以表要按从高到低排
---------------------------------------------------------------------------

Wording.TIERS = {
    { min = 9,  key = "TIER_LEGENDARY", color = { 1.00, 0.50, 0.00 } }, -- 橙
    { min = 7,  key = "TIER_EPIC",      color = { 0.64, 0.21, 0.93 } }, -- 紫
    { min = 6,  key = "TIER_RARE",      color = { 0.00, 0.44, 0.87 } }, -- 蓝
    { min = -9, key = "TIER_GOLD",      color = { 0.85, 0.73, 0.35 } }, -- 暗金
}

--- 分数 -> 品级名 + 颜色（r, g, b）
function Wording.Tier(score)
    score = score or 0
    for _, tier in ipairs(Wording.TIERS) do
        if score >= tier.min then
            return addon.L[tier.key], tier.color[1], tier.color[2], tier.color[3]
        end
    end
    local last = Wording.TIERS[#Wording.TIERS]
    return addon.L[last.key], last.color[1], last.color[2], last.color[3]
end

function Wording.Rating(key)
    return addon.L[RATING_KEYS[key] or RATING_KEYS.miss]
end

function Wording.Pose(key)
    return addon.L[POSE_KEYS[key] or POSE_KEYS.straight]
end

function Wording.Heading(value)
    return addon.L[HEADING_KEYS[value >= 0 and 1 or -1]]
end

--- 生成头顶飘字的文本：
---   大字 = 分数，上面一行小字是品级（传说/史诗/稀有/金色稀有），两者同色
---   小字 = 「向前转体三周半 1260°」这种连续的一句话
--- 「转体」目前是固定词，以后要区分空翻/转体就从 verdict 里取动作类型替换
function Wording.Build(verdict, db)
    local title = string.format("%.1f", verdict.score or 0)

    local text = Wording.Heading(verdict.direction)
        .. addon.L.VERB_SPIN
        .. Wording.CountTitle(verdict.landedHalves)

    if not db or db.showAngle ~= false then
        text = text .. string.format(" %d°", math.floor((verdict.degrees or 0) + 0.5))
    end

    return title, text, Wording.Tier(verdict.score)
end