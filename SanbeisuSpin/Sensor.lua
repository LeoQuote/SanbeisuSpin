-- Sensor.lua —— 运行时：从游戏里取朝向和状态
-- 这一层是唯一依赖 WoW API 的「输入」层；以后要接第二路数据（比如载具的俯仰角）
-- 就加在这里，Tracker 不用改。
local addonName, addon = ...

local Sensor = {}
addon.Sensor = Sensor

local PLAYER = "player"

--- 当前能不能采样
function Sensor:CanTrack()
    if not UnitExists(PLAYER) then
        return false
    end
    if UnitIsDeadOrGhost(PLAYER) then
        return false
    end
    return true
end

--- 玩家朝向（弧度）。这是客户端唯一稳定可读的旋转量。
function Sensor:GetFacing()
    if GetPlayerFacing then
        local facing = GetPlayerFacing()
        if type(facing) == "number" then
            return facing
        end
    end
    -- 老接口兜底：12.x 文档里已不列，但部分客户端仍保留
    if GetUnitFacing then
        local facing = GetUnitFacing(PLAYER)
        if type(facing) == "number" then
            return facing
        end
    end
    return nil
end

--- 是否在空中。这是动作成立的前提：只有跳起来后的转体才算数。
-- 返回 airborne, state；state 用于调试（ground / air / flying / gliding）
function Sensor:GetAirState()
    local db = SanbeisuSpinDB or {}
    local allowFlight = db.allowFlight and true or false

    local gliding = false
    if C_PlayerInfo and C_PlayerInfo.GetGlidingInfo then
        local isGliding = C_PlayerInfo.GetGlidingInfo()
        gliding = isGliding and true or false
    end

    local flying = (IsFlying and IsFlying()) and true or false

    -- 载具飞行 / 御空默认不算：那里一直在转向，会把提示刷爆
    if flying and not allowFlight then
        return false, "flying"
    end
    if gliding and not allowFlight then
        return false, "gliding"
    end

    if (IsFalling and IsFalling()) or flying or gliding then
        return true, "air"
    end
    return false, "ground"
end

--- 动作发生时的场景，用来给文案加定语（目前只留给调试/后续扩展）
function Sensor:GetContext()
    local context = {
        falling = false,
        flying = false,
        gliding = false,
        mounted = false,
    }

    if IsFalling then
        context.falling = IsFalling() and true or false
    end
    if IsFlying then
        context.flying = IsFlying() and true or false
    end
    if IsMounted then
        context.mounted = IsMounted() and true or false
    end
    if C_PlayerInfo and C_PlayerInfo.GetGlidingInfo then
        local isGliding = C_PlayerInfo.GetGlidingInfo()
        context.gliding = isGliding and true or false
    end

    return context
end