-- Display.lua —— 运行时：头顶飘字（伤害数字那种感觉）
-- 大字是分数，小字是「周数 · 方向 · 角度 · 姿势」；暂时不做按档位配色。
--
-- 说明：客户端没有「世界坐标 -> 屏幕坐标」的公开接口，也没有 self nameplate，
-- 所以飘字固定锚在屏幕上的一个点（默认人物上方偏一点），位置存在 SanbeisuSpinDB.anchor。
local addonName, addon = ...

local Display = {}
addon.Display = Display

local TITLE_SIZE = 30
local TIER_SIZE = 14
local SUB_SIZE = 15
local DURATION = 1.6        -- 单条存活时间
local RISE = 76             -- 上浮像素
local FADE_START = 0.45     -- 生命周期的这个比例之后开始变淡
local STACK_WINDOW = 0.35   -- 这段时间内出现的新字往上错开
local STACK_STEP = 16
local POOL_LIMIT = 12
local JITTER = 12

---------------------------------------------------------------------------
-- 字体
--
-- 统一用系统默认字体 + 指定字号，不区分字体对象。
---------------------------------------------------------------------------

local function SetFontSize(fontString, size)
    fontString:SetFontObject(GameFontNormal)
    local path, _, flags = fontString:GetFont()
    fontString:SetFont(path, size, flags or "OUTLINE")
end

---------------------------------------------------------------------------
-- 动画驱动
--
-- 做成模块级单例，在文件加载时就建好，不依赖 Init 是否走完：
-- 否则 Init 半路出错会留下「锚点在、updater 不在」的状态，之后每次出字都炸。
---------------------------------------------------------------------------

local updater = CreateFrame("Frame")
updater:Hide()
updater:SetScript("OnUpdate", function()
    Display:OnUpdate()
end)
Display.updater = updater

---------------------------------------------------------------------------
-- 初始化
---------------------------------------------------------------------------

function Display:Init()
    if self.initialized then
        return
    end
    self.active = self.active or {}
    self.free = self.free or {}

    local anchor = CreateFrame("Frame", "SanbeisuSpinAnchor", UIParent)
    anchor:SetSize(300, 70)
    anchor:SetFrameStrata("HIGH")
    anchor:Hide()
    self.anchor = anchor

    -- 走到这里才算初始化完成：中途抛错时 initialized 仍是 false，
    -- 下次 EnsureRuntime 会重试，而不是留下一个「半初始化」的僵尸状态
    self.initialized = true
end

---------------------------------------------------------------------------
-- 位置
---------------------------------------------------------------------------

function Display:ApplyAnchor(db)
    if not self.anchor then
        return
    end
    local anchorCfg = (db and db.anchor) or {}
    self.anchor:ClearAllPoints()
    self.anchor:SetPoint(
        anchorCfg.point or "CENTER",
        UIParent,
        anchorCfg.relativePoint or "CENTER",
        anchorCfg.x or 0,
        anchorCfg.y or 0
    )
    self.anchor:Show()
end

---------------------------------------------------------------------------
-- 条目池
---------------------------------------------------------------------------

local function CreateLine(self)
    local line = CreateFrame("Frame", nil, self.anchor)
    line:SetSize(300, 70)

    local title = line:CreateFontString(nil, "OVERLAY")
    title:SetPoint("BOTTOM", line, "CENTER", 0, 0)
    SetFontSize(title, TITLE_SIZE)
    title:SetTextColor(1, 1, 1)
    title:SetJustifyH("CENTER")
    line.title = title

    -- 品级：压在分数正上方的一行小字，跟分数同色
    local tier = line:CreateFontString(nil, "OVERLAY")
    tier:SetPoint("BOTTOM", title, "TOP", 0, 1)
    SetFontSize(tier, TIER_SIZE)
    tier:SetTextColor(1, 1, 1)
    tier:SetJustifyH("CENTER")
    line.tier = tier

    local sub = line:CreateFontString(nil, "OVERLAY")
    sub:SetPoint("TOP", title, "BOTTOM", 0, -2)
    SetFontSize(sub, SUB_SIZE)
    sub:SetJustifyH("CENTER")
    sub:SetTextColor(0.92, 0.92, 0.92)
    line.sub = sub

    return line
end

function Display:Acquire()
    local line = table.remove(self.free)
    if line then
        return line
    end
    if #self.active >= POOL_LIMIT then
        -- 池满：回收最老的一条
        local oldest = table.remove(self.active, 1)
        return oldest.line
    end
    line = CreateLine(self)
    return line
end

---------------------------------------------------------------------------
-- 播放
---------------------------------------------------------------------------

function Display:Show(verdict, db)
    if not self.initialized or not self.anchor then
        return
    end

    local title, sub, tierName, tierR, tierG, tierB = addon.Wording.Build(verdict, db)
    local now = GetTime()

    -- 连续刷新时把新字往上错开，避免叠在一起看不清
    local overlap = 0
    for i = 1, #self.active do
        if now - self.active[i].start < STACK_WINDOW then
            overlap = overlap + 1
        end
    end

    local line = self:Acquire()
    line.title:SetText(title)
    line.title:SetTextColor(tierR, tierG, tierB)
    line.sub:SetText(sub)
    if line.tier then
        line.tier:SetText(tierName or "")
        line.tier:SetTextColor(tierR, tierG, tierB)
    end

    line:Show()
    line:SetAlpha(1)
    line:SetPoint("CENTER", self.anchor, "CENTER", 0, 0)

    self.active[#self.active + 1] = {
        line = line,
        start = now,
        duration = DURATION,
        baseY = overlap * STACK_STEP,
        x = math.random(-JITTER, JITTER),
        scale = (db and db.scale) or 1,
    }

    self.updater:Show()
end

function Display:OnUpdate()
    if not self.anchor then
        return
    end
    local now = GetTime()
    local active = self.active

    for i = #active, 1, -1 do
        local item = active[i]
        local progress = (now - item.start) / item.duration

        if progress >= 1 then
            item.line:Hide()
            self.free[#self.free + 1] = item.line
            table.remove(active, i)
        else
            -- 上浮：先快后慢
            local rise = RISE * (1 - (1 - progress) ^ 3)

            local alpha = 1
            if progress > FADE_START then
                alpha = 1 - (progress - FADE_START) / (1 - FADE_START)
            end

            -- 出现时轻微弹一下
            local pop = 1
            if progress < 0.12 then
                pop = 0.72 + (progress / 0.12) * 0.40
            elseif progress < 0.30 then
                pop = 1.12 - (progress - 0.12) / 0.18 * 0.12
            end

            item.line:SetPoint("CENTER", self.anchor, "CENTER", item.x, item.baseY + rise)
            item.line:SetAlpha(alpha)
            item.line:SetScale(item.scale * pop)
        end
    end

    if #active == 0 then
        self.updater:Hide()
    end
end
--- 立刻收掉所有在飘的字（进战斗时用，别让动画停在半路）
function Display:Clear()
    local active = self.active
    if active then
        for i = #active, 1, -1 do
            local item = active[i]
            item.line:Hide()
            item.line:SetAlpha(1)
            self.free[#self.free + 1] = item.line
            active[i] = nil
        end
    end
    if self.updater then
        self.updater:Hide()
    end
end
