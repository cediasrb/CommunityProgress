------------------------------------------------------------
-- Chat output formatting
------------------------------------------------------------
local function PrintStatus(message)
    print("|cff3399ffCommunity Progress:|r |cff33ff33" .. message .. "|r")
end
local function PrintVersion()
    print("|cff3399ffCommunity Progress:|r v1.01 by Cedias (Scuffed-MoonGuard)")
end
PrintVersion()
PrintStatus("Successfully Loaded!\n\nUse /cpmove to manually show icon.\n")

------------------------------------------------------------
-- Constants
------------------------------------------------------------
local COMMUNITY_BUFF_ID        = 1263791
local NEIGHBOR_TASK_ID         = 134
local COMMUNITY_ICON_TEXTURE   = 134149
local REQUEST_THROTTLE_SECONDS = 2
local NOTIFY_DISPLAY_SECONDS   = 10
local NOTIFY_FADE_SECONDS      = 1

------------------------------------------------------------
-- State
------------------------------------------------------------
CommunityProgressPosDB = CommunityProgressPosDB or nil

local notifyFrame
local overlayFrame
local lastRequestTime = 0
local lastKnownProgress
local hasInitializedProgress = false
local moveModeActive = false

------------------------------------------------------------
-- Data Helper Functions
------------------------------------------------------------

local function FormatTimeRemaining(seconds)
    if not seconds or seconds <= 0 then
        return ""
    end

    local days = math.floor(seconds / 86400)
    if days >= 1 then
        return days .. (days == 1 and " Day" or " Days")
    end

    local hours = math.floor(seconds / 3600)
    if hours >= 1 then
        return hours .. (hours == 1 and " Hour" or " Hours")
    end

    local minutes = math.floor(seconds / 60)
    return minutes .. (minutes == 1 and " Minute" or " Minutes")
end

local function GetEndeavorTimeRemaining()
    local info = C_NeighborhoodInitiative.GetNeighborhoodInitiativeInfo()
    if not info or not info.duration then
        return nil
    end
    return info.duration
end

local function GetAvailableHouseXP()
    local ok, xp = pcall(C_NeighborhoodInitiative.GetAvailableHouseXP)
    if ok then
        return xp
    end
    return nil
end

local function GetCommunityProgress()
    local info = C_NeighborhoodInitiative.GetNeighborhoodInitiativeInfo()
    if not info or not info.tasks then
        return nil
    end

    for _, task in ipairs(info.tasks) do
        if task.ID == NEIGHBOR_TASK_ID
            and task.requirementsList
            and task.requirementsList[1]
        then
            return tonumber(task.requirementsList[1].requirementText:match("(%d+)"))
        end
    end

    return nil
end

local function ShouldShow()
    return not InCombatLockdown()
end

-- Don't spam this (it just locks us out)
local function RequestFreshNeighborhoodInfo()
    local now = GetTime()
    if now - lastRequestTime < REQUEST_THROTTLE_SECONDS then
        return
    end
    lastRequestTime = now

    if C_NeighborhoodInitiative.RequestNeighborhoodInitiativeInfo then
        C_NeighborhoodInitiative.RequestNeighborhoodInitiativeInfo()
    end
end

-- Finds the live aura instance ID for the community buff on the
-- player, if it's currently active (nil otherwise). Used only for
-- the tooltip on icon.
local function FindCommunityAuraInstanceID()
    local foundInstanceID

    AuraUtil.ForEachAura("player", "HELPFUL", nil, function(auraData)
        if auraData and auraData.spellId == COMMUNITY_BUFF_ID then
            foundInstanceID = auraData.auraInstanceID
            return true
        end
    end, true)

    return foundInstanceID
end

------------------------------------------------------------
-- Notify icon
------------------------------------------------------------

notifyFrame = CreateFrame("Frame", "CommunityProgressNotifyFrame", UIParent)
notifyFrame:SetSize(36, 36)
notifyFrame:Hide()
notifyFrame:SetMovable(true)
notifyFrame:EnableMouse(true)
notifyFrame:RegisterForDrag("LeftButton")

if CommunityProgressPosDB then
    notifyFrame:SetPoint(
        CommunityProgressPosDB.point,
        UIParent,
        CommunityProgressPosDB.point,
        CommunityProgressPosDB.x,
        CommunityProgressPosDB.y
    )
else
    notifyFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
end

notifyFrame:SetScript("OnDragStart", function(self)
    if moveModeActive then
        self:StartMoving()
    end
end)

notifyFrame:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")

    local ok, auraInstanceID = pcall(FindCommunityAuraInstanceID)
    if ok and auraInstanceID then
        GameTooltip:SetUnitAura("player", auraInstanceID)
    else
        GameTooltip:SetText("Community Progress:")
    end

    local progress = GetCommunityProgress()
    if progress then
        GameTooltip:AddLine("\nBe a Good Neighbor:")
        GameTooltip:AddLine("  " .. progress .. "/100", 1, 1, 1)
    end

    local xpAvail = GetAvailableHouseXP()
    if xpAvail then
        GameTooltip:AddLine("\nAvailable House XP:")
        GameTooltip:AddLine(tostring("  " .. xpAvail), 1, 1, 1)
    end

    GameTooltip:Show()
end)

notifyFrame:SetScript("OnLeave", function()
    GameTooltip:Hide()
end)

notifyFrame.icon = notifyFrame:CreateTexture(nil, "ARTWORK")
notifyFrame.icon:SetAllPoints()
notifyFrame.icon:SetTexture(COMMUNITY_ICON_TEXTURE)
notifyFrame.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

notifyFrame.border = notifyFrame:CreateTexture(nil, "OVERLAY")
notifyFrame.border:SetPoint("TOPLEFT", -2, 2)
notifyFrame.border:SetPoint("BOTTOMRIGHT", 2, -2)
notifyFrame.border:SetColorTexture(0, 0, 0, 1)
notifyFrame.border:SetDrawLayer("BACKGROUND")

notifyFrame.text = notifyFrame:CreateFontString(nil, "OVERLAY")
notifyFrame.text:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
notifyFrame.text:SetPoint("BOTTOMRIGHT", 0, 0)

notifyFrame.timeText = notifyFrame:CreateFontString(nil, "OVERLAY")
notifyFrame.timeText:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
notifyFrame.timeText:SetPoint("TOP", 0, 12)

notifyFrame.fadeAnim = notifyFrame:CreateAnimationGroup()
local fadeOut = notifyFrame.fadeAnim:CreateAnimation("Alpha")
fadeOut:SetFromAlpha(1)
fadeOut:SetToAlpha(0)
fadeOut:SetDuration(NOTIFY_FADE_SECONDS)
fadeOut:SetStartDelay(NOTIFY_DISPLAY_SECONDS)
fadeOut:SetSmoothing("OUT")

notifyFrame.fadeAnim:SetScript("OnFinished", function()
    notifyFrame:Hide()
end)

-- Pops icon and starts the fade-out countdown when progress
-- changes. The first read sets baseline.  A change that happens during combat is
-- held until combat ends.
local function RefreshNotifyFrame()
    local remaining = GetEndeavorTimeRemaining()
    if remaining then
        notifyFrame.timeText:SetText(FormatTimeRemaining(remaining))
    end

    local progress = GetCommunityProgress()
    if progress == nil then
        return
    end

    if not hasInitializedProgress then
        hasInitializedProgress = true
        lastKnownProgress = progress
        return
    end

    if progress == lastKnownProgress or not ShouldShow() then
        return
    end

    lastKnownProgress = progress
    notifyFrame.fadeAnim:Stop()
    notifyFrame:SetAlpha(1)
    notifyFrame.text:SetText(progress)
    notifyFrame:Show()
    notifyFrame.fadeAnim:Play()
end

------------------------------------------------------------
-- Slash command: force-show for repositioning
------------------------------------------------------------

SLASH_COMMUNITYPROGRESSMOVE1 = "/cpmove"

SlashCmdList["COMMUNITYPROGRESSMOVE"] = function()
    if moveModeActive then
        moveModeActive = false
        notifyFrame.fadeAnim:Stop()
        notifyFrame:Hide()
        PrintStatus("Move mode OFF")
    else
        moveModeActive = true
        notifyFrame.fadeAnim:Stop()
        notifyFrame:SetAlpha(1)
        notifyFrame.text:SetText(GetCommunityProgress() or 0)
        notifyFrame:Show()
        PrintStatus("Move mode ON, drag the icon, then /cpmove again to hide")
    end
end

------------------------------------------------------------
-- Events
------------------------------------------------------------

overlayFrame = CreateFrame("Frame")
overlayFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
overlayFrame:RegisterEvent("UNIT_AURA")
overlayFrame:RegisterEvent("NEIGHBORHOOD_INITIATIVE_UPDATED")
overlayFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
overlayFrame:RegisterEvent("PLAYER_REGEN_ENABLED")

overlayFrame:SetScript("OnEvent", function(_, event, unit)
    if event == "UNIT_AURA" and unit ~= "player" then
        return
    end

    if event == "PLAYER_REGEN_DISABLED" then
        notifyFrame.fadeAnim:Stop()
        notifyFrame:Hide()
        return
    end

    if event == "PLAYER_REGEN_ENABLED" then
        RefreshNotifyFrame()
        return
    end

    if event == "NEIGHBORHOOD_INITIATIVE_UPDATED" then
        RefreshNotifyFrame()
        return
    end

    -- UNIT_AURA / PLAYER_ENTERING_WORLD: something may have changed.
    RequestFreshNeighborhoodInfo()
    RefreshNotifyFrame()
end)