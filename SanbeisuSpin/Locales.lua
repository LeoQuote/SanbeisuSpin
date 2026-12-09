-- Locales.lua —— 国际化：所有给玩家看的字都从这里取
--
-- 用法：代码里写 addon.L.SOME_KEY，不要写死中文。
-- 默认是中文；Locales_enUS.lua 之类的语言文件调用 addon:ApplyLocale() 覆盖自己有的键，
-- 没覆盖的键继续用中文 —— 所以翻译可以一条一条慢慢补，不会出现空白。
local addonName, addon = ...

local L = {}
addon.L = L

-- 中文（默认语言，也是所有键的权威清单）
local zhCN = {
    -- 通用
    ON = "已开启",
    OFF = "已关闭",
    SWITCH_ON = "开",
    SWITCH_OFF = "关",
    PAUSED_IN_COMBAT = "战斗中暂停",

    -- 飘字：方向 + 动词 + 周数 + 角度
    DIRECTION_FORWARD = "向前",   -- 顺时针
    DIRECTION_BACKWARD = "向后",  -- 逆时针
    VERB_SPIN = "转体",
    TURNS_HALF = "半周",
    TURNS_FORMAT = "%s周",
    TURNS_HALF_FORMAT = "%s周半",
    NUMBER_TWO = "两",            -- 量词前写「两」，不写「二」

    -- 品级
    TIER_LEGENDARY = "传说",
    TIER_EPIC = "史诗",
    TIER_RARE = "稀有",
    TIER_GOLD = "金色稀有",

    -- 评价（目前不上屏，留作以后用）
    RATING_PERFECT = "完美",
    RATING_GREAT = "漂亮",
    RATING_GOOD = "不错",
    RATING_OK = "一般",
    RATING_MISS = "失误",

    -- 姿势（目前不上屏，留作以后用）
    POSE_STRAIGHT = "直体",
    POSE_PIKE = "屈体",
    POSE_TUCK = "抱膝",

    -- 状态与提示
    STATUS_FORMAT = "v%s · %s · 灵敏度 %s · 门槛 %.2f 周",
    MSG_ENABLED = "已开启。",
    MSG_DISABLED = "已关闭。",
    MSG_SOUND = "音效：%s",
    MSG_FLIGHT = "御空/飞行转体：%s",
    FLIGHT_IN = "计入",
    FLIGHT_OUT = "不计入",
    MSG_DEBUG = "调试输出：%s",
    MSG_RESET = "配置已重置。",
    MSG_SENS_USAGE = "用法：%s sens loose|normal|strict",
    MSG_SENS_APPLIED = "灵敏度：%s（%.2f 周起评）",
    MSG_TURNS_USAGE = "用法：%s turns 0.75（0~10，单位：周）",
    MSG_TURNS_SET = "起评门槛：%.2f 周",

    -- 帮助
    HELP_ON = "开关",
    HELP_SENS = "灵敏度",
    HELP_TURNS = "起评门槛（周）",
    HELP_SOUND = "音效开关",
    HELP_FLIGHT = "御空/飞行也算转体的开关",
    HELP_DEMO = "预览飘字效果",
    HELP_SELFTEST = "跑一遍内置逻辑自检",
    HELP_DEBUG = "调试输出开关",
    HELP_RESET = "重置全部配置",

    -- 自检与调试（开发者看的，顺手也走一遍翻译）
    MSG_SELFTEST = "自检完成：%d 通过 / %d 失败",
    DBG_VERDICT = "%s  %.2f 周 / 峰值 %.0f°/s / 偏差 %.3f 半周 / 抖动 %d / 滞空 %.2fs（转体 %.2fs）/ 评分 %.1f",
    DBG_RATE = "角速度 %d°/s · %s",
}

for key, value in pairs(zhCN) do
    L[key] = value
end

-- 中文原文留一份：测试和「恢复默认语言」都用得上
addon.localeDefaults = zhCN

--- 语言文件用这个覆盖键值；只传自己翻好的，其余保持中文
function addon:ApplyLocale(strings)
    for key, value in pairs(strings) do
        L[key] = value
    end
end