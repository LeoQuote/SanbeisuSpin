-- Locales_enUS.lua —— 英文（未完成，留给你自己填）
--
-- 填法：把下面每一行前面的 "-- " 删掉，再把右边的中文换成英文即可。
-- 没填的键继续显示中文，所以可以一条一条补，随时能进游戏看效果。
-- 键名的权威清单见 Locales.lua（那边是完整的中文原文）。
--
-- 注意：周数写法（一周半 / 三周）走 Wording.CountTitle，用的是汉字数字。
-- 英文要改成 "3.5 turns" 这种写法，得另写一个数字函数，在 Wording.lua 里替换。
local addonName, addon = ...

addon:ApplyLocale({
    -- ON = "on",
    -- OFF = "off",
    -- SWITCH_ON = "on",
    -- SWITCH_OFF = "off",
    -- PAUSED_IN_COMBAT = "paused in combat",

    -- DIRECTION_FORWARD = "forward",
    -- DIRECTION_BACKWARD = "backward",
    -- VERB_SPIN = "spin",
    -- TURNS_HALF = "half turn",
    -- TURNS_FORMAT = "%s turns",
    -- TURNS_HALF_FORMAT = "%s and a half turns",

    -- TIER_LEGENDARY = "Legendary",
    -- TIER_EPIC = "Epic",
    -- TIER_RARE = "Rare",
    -- TIER_GOLD = "Gold Rare",

    -- RATING_PERFECT = "Perfect",
    -- RATING_GREAT = "Nice",
    -- RATING_GOOD = "Good",
    -- RATING_OK = "Meh",
    -- RATING_MISS = "Miss",
    -- POSE_STRAIGHT = "straight",
    -- POSE_PIKE = "pike",
    -- POSE_TUCK = "tuck",
})