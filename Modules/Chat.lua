-- Chat: typing comfort, readability, copying the chat and automatic tabs by theme.

local _, ns = ...
local L = ns.L
local TW = ns.TW

local HISTORY_SIZE = 50
local URL_PREFIX = "addon:Tinkerwise:url:" -- "addon" links are the game's own kind for addons
local COMBAT_LOG_INDEX = 2

local URL_EVENTS = {
    "SAY", "YELL", "GUILD", "OFFICER", "PARTY", "PARTY_LEADER", "RAID", "RAID_LEADER",
    "RAID_WARNING", "BATTLEGROUND", "BATTLEGROUND_LEADER", "WHISPER", "WHISPER_INFORM", "BN_WHISPER", "BN_WHISPER_INFORM", "CHANNEL",
}

local TABS = {
    { key = "tabGuild", name = L["Guild"], groups = { "GUILD", "OFFICER" } },
    { key = "tabGroup", name = L["Group"], groups = {
        "PARTY", "PARTY_LEADER", "RAID", "RAID_LEADER", "RAID_WARNING", "BATTLEGROUND", "BATTLEGROUND_LEADER",
        "INSTANCE_CHAT", "INSTANCE_CHAT_LEADER",
    } },
}

local mod

-- CHAT_FRAMES also lists the temporary windows of whisper conversations.
local function ForEachWindow(func)
    if CHAT_FRAMES then
        for _, name in ipairs(CHAT_FRAMES) do
            if _G[name] then func(_G[name], _G[name]:GetID()) end
        end
    else
        for i = 1, NUM_CHAT_WINDOWS do
            if _G["ChatFrame" .. i] then func(_G["ChatFrame" .. i], i) end
        end
    end
end

local function ForEachChatFrame(func)
    ForEachWindow(function(frame, id)
        if id ~= COMBAT_LOG_INDEX then func(frame, id) end
    end)
end

local function IsWhisperWindow(frame)
    return frame.isTemporary and (frame.chatType == "WHISPER" or frame.chatType == "BN_WHISPER")
end

---------------------------------------------------------------------------
-- Copy window (also shows a clicked link, ready to copy)
---------------------------------------------------------------------------

local copyWin, copyEdit

local function BuildCopyWindow()
    copyWin = CreateFrame("Frame", "TinkerwiseChatCopyFrame", UIParent, "BackdropTemplate")
    copyWin:SetSize(640, 420)
    copyWin:SetPoint("CENTER")
    copyWin:SetFrameStrata("DIALOG")
    copyWin:SetMovable(true)
    copyWin:SetClampedToScreen(true)
    copyWin:EnableMouse(true)
    copyWin:RegisterForDrag("LeftButton")
    copyWin:SetScript("OnDragStart", copyWin.StartMoving)
    copyWin:SetScript("OnDragStop", copyWin.StopMovingOrSizing)
    copyWin:Hide()
    TW:SkinDialog(copyWin, L["Copy (Ctrl + C)"])
    tinsert(UISpecialFrames, "TinkerwiseChatCopyFrame")

    local scroll = CreateFrame("ScrollFrame", "TinkerwiseChatCopyScroll", copyWin, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 24, -40)
    scroll:SetPoint("BOTTOMRIGHT", -42, 24)

    copyEdit = CreateFrame("EditBox", nil, scroll)
    copyEdit:SetMultiLine(true)
    copyEdit:SetAutoFocus(false)
    copyEdit:SetMaxLetters(0)
    copyEdit:SetFontObject(ChatFontNormal)
    copyEdit:SetWidth(570)
    copyEdit:SetScript("OnEscapePressed", function() copyWin:Hide() end)
    -- Read-only: typing puts the original text back.
    copyEdit:SetScript("OnTextChanged", function(self, userInput)
        if userInput then
            self:SetText(self.original)
            self:HighlightText()
        end
    end)
    scroll:SetScrollChild(copyEdit)
end

local function ShowCopyWindow(text)
    if not copyWin then BuildCopyWindow() end
    copyEdit.original = text
    copyEdit:SetText(text)
    copyWin:Show()
    copyEdit:SetFocus()
    copyEdit:HighlightText()
end

local function PlainText(text)
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1")
        :gsub("|T.-|t", ""):gsub("|A.-|a", ""))
end

local function CopyFrame(frame)
    local lines = {}
    for i = 1, frame:GetNumMessages() do
        local text = frame:GetMessageInfo(i)
        -- A secret line (combat, instance) cannot be read: it is left out.
        if not (issecretvalue and issecretvalue(text)) and text then lines[#lines + 1] = PlainText(text) end
    end
    ShowCopyWindow(table.concat(lines, "\n"))
end

local copyButtons = {}

local function CopyButton(frame)
    local b = copyButtons[frame]
    if b then return b end
    b = CreateFrame("Button", nil, frame)
    b:SetSize(16, 16)
    b:SetPoint("TOPRIGHT", -2, -2)
    b:SetFrameLevel(frame:GetFrameLevel() + 5)
    b:SetAlpha(0.5)
    b:SetNormalTexture("Interface\\Buttons\\UI-GuildButton-PublicNote-Up")
    b:SetScript("OnClick", function() CopyFrame(frame) end)
    b:SetScript("OnEnter", function(self)
        self:SetAlpha(1)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(L["Copy this chat window"])
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self)
        self:SetAlpha(0.5)
        GameTooltip:Hide()
    end)
    copyButtons[frame] = b
    return b
end

-- Small cross on the tab of a whisper conversation. A new message opens the tab again.
local closeButtons = {}

local function WhisperCloseButton(frame)
    local b = closeButtons[frame]
    if b then return b end
    b = CreateFrame("Button", nil, _G[frame:GetName() .. "Tab"])
    b:SetSize(16, 16)
    b:SetPoint("RIGHT", 2, -1)
    b:SetNormalTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Up")
    b:SetPushedTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Down")
    b:SetHighlightTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight", "ADD")
    b:SetScript("OnClick", function()
        FCF_Close(frame)
        -- Out of the dock, a window still shown would stay over the general one.
        if frame:IsShown() and not frame.isDocked then frame:Hide() end
    end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L["Close this conversation"])
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    closeButtons[frame] = b
    return b
end

---------------------------------------------------------------------------
-- Resizing, available even when the window is locked
---------------------------------------------------------------------------

local MIN_W, MIN_H, MAX_W, MAX_H = 200, 100, 1400, 1000
local resizeGrips = {}

-- A docked window must cover the main one exactly, or switching tabs moves the background.
local function AlignDockedWindows()
    if not mod.active then return end
    ForEachWindow(function(frame)
        if frame ~= ChatFrame1 and frame.isDocked then
            -- Keeping it on screen would push it up when the main window sits low.
            frame:SetClampedToScreen(false)
            frame.twUnclamped = true
            frame:ClearAllPoints()
            frame:SetAllPoints(ChatFrame1)
        elseif frame.twUnclamped then
            frame:SetClampedToScreen(true)
            frame.twUnclamped = nil
        end
    end)
end

local function ResizeGrip(frame)
    local grip = resizeGrips[frame]
    if grip then return grip end
    grip = CreateFrame("Button", nil, frame)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", 2, -2)
    grip:SetFrameLevel(frame:GetFrameLevel() + 5)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    -- Docked windows all follow the main one.
    local function Target() return frame.isDocked and ChatFrame1 or frame end
    grip:SetScript("OnMouseDown", function()
        local target = Target()
        target:SetResizable(true)
        if target.SetResizeBounds then
            target:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
        else
            target:SetMinResize(MIN_W, MIN_H)
            target:SetMaxResize(MAX_W, MAX_H)
        end
        target:StartSizing("BOTTOMRIGHT")
    end)
    grip:SetScript("OnMouseUp", function()
        local target = Target()
        target:StopMovingOrSizing()
        if FCF_SavePositionAndDimensions then FCF_SavePositionAndDimensions(target) end
        mod.db.sizes = mod.db.sizes or {}
        mod.db.sizes[target:GetID()] = { w = target:GetWidth(), h = target:GetHeight() }
        AlignDockedWindows()
    end)
    resizeGrips[frame] = grip
    return grip
end

-- The game's own saved size does not always survive a reload, hence this copy.
-- Only a size that differs is set, so that nothing visibly moves.
local function RestoreSize(frame)
    local db = mod.db
    local size = db and db.enabled and db.resizeGrip and db.sizes and db.sizes[frame:GetID()]
    if size and (math.abs(frame:GetWidth() - size.w) > 0.5 or math.abs(frame:GetHeight() - size.h) > 0.5) then
        frame:SetSize(size.w, size.h)
    end
end

local function RestoreSizes()
    ForEachWindow(RestoreSize)
    AlignDockedWindows()
end

-- Runs right after the game places a window, during the loading screen.
if FCF_RestorePositionAndDimensions then
    hooksecurefunc("FCF_RestorePositionAndDimensions", RestoreSize)
end

---------------------------------------------------------------------------
-- Clickable links
---------------------------------------------------------------------------

local function IsURL(word)
    return word:match("^https?://") or word:match("^www%.[%w%-]")
end

local function LinkifyWord(word)
    if IsURL(word) then
        return "|cff66bbff|H" .. URL_PREFIX .. word .. "|h[" .. word .. "]|h|r"
    end
end

local function URLFilter(_, _, message, ...)
    -- A secret message (combat, instance) can be neither read nor compared: it is left as it is.
    if type(message) ~= "string" or (issecretvalue and issecretvalue(message)) then return end
    local linked = message:gsub("[^%s|]+", LinkifyWord)
    if linked ~= message then return false, linked, ... end
end

-- The game hands the clicks on "addon" links over: its own function is not replaced, which would run
-- every other link, secret ones included, under the addon's taint.
local linkHandlerInstalled
local function InstallLinkHandler()
    if linkHandlerInstalled or not (EventRegistry and EventRegistry.RegisterCallback) then return end
    linkHandlerInstalled = true
    EventRegistry:RegisterCallback("SetItemRef", function(_, link)
        if type(link) ~= "string" or (issecretvalue and issecretvalue(link)) then return end
        if link:sub(1, #URL_PREFIX) == URL_PREFIX then ShowCopyWindow(link:sub(#URL_PREFIX + 1)) end
    end, mod)
end

local function SetURLFilter(on)
    for _, event in ipairs(URL_EVENTS) do
        ChatFrame_RemoveMessageEventFilter("CHAT_MSG_" .. event, URLFilter)
        if on then ChatFrame_AddMessageEventFilter("CHAT_MSG_" .. event, URLFilter) end
    end
end

---------------------------------------------------------------------------
-- Readability: through the game's own mechanisms
---------------------------------------------------------------------------

-- The chat windows' AddMessage is not replaced: every line would then be written by the addon, and the
-- game's fading code would run under its taint, with secret messages in instances and in combat.

-- Numbered channels: "[1. General - Elwynn Forest]" becomes "[1]". A message filter changes the channel
-- name the game writes between the brackets, and nothing else.
local function ChannelFilter(_, _, message, author, language, channelString, target, flags, zoneID, number, ...)
    if type(number) == "number" and not (issecretvalue and (issecretvalue(channelString) or issecretvalue(number))) then
        channelString = tostring(number)
    end
    return false, message, author, language, channelString, target, flags, zoneID, number, ...
end

local function SetChannelFilter(on)
    ChatFrame_RemoveMessageEventFilter("CHAT_MSG_CHANNEL", ChannelFilter)
    if on then ChatFrame_AddMessageEventFilter("CHAT_MSG_CHANNEL", ChannelFilter) end
end

-- The time: the game's own setting (Interface > Chat). Turned on only if it was off, and turned back off
-- only if Tinkerwise turned it on.
local TIMESTAMP_FORMAT = "%H:%M "

local function ApplyTimestamps(on)
    local db = mod.db
    local current = GetCVar("showTimestamps")
    if on then
        if current == "none" then
            SetCVar("showTimestamps", TIMESTAMP_FORMAT)
            db.timestampsSet = true
        end
    elseif db.timestampsSet then
        if current == TIMESTAMP_FORMAT then SetCVar("showTimestamps", "none") end
        db.timestampsSet = nil
    end
end
local classColorBackup

local function ApplyClassColors()
    local on = mod.active and mod.db.classColors
    -- This setting takes priority over ChatTypeInfo below. The player's value survives a logout.
    local override = GetCVar("chatClassColorOverride")
    if override then
        if on then
            if not mod.db.classOverrideBackup then mod.db.classOverrideBackup = override end
            SetCVar("chatClassColorOverride", "0")
        elseif mod.db.classOverrideBackup then
            SetCVar("chatClassColorOverride", mod.db.classOverrideBackup)
            mod.db.classOverrideBackup = nil
        end
    end
    if on and not classColorBackup then
        classColorBackup = {}
        for chatType, info in pairs(ChatTypeInfo) do classColorBackup[chatType] = info.colorNameByClass or false end
    end
    if on then
        for _, info in pairs(ChatTypeInfo) do info.colorNameByClass = true end
    elseif classColorBackup then
        for chatType, value in pairs(classColorBackup) do ChatTypeInfo[chatType].colorNameByClass = value end
        classColorBackup = nil
    end
end

---------------------------------------------------------------------------
-- Input history, kept between sessions
---------------------------------------------------------------------------

local historyHooked, historyRestored, restoring

local function RememberLine(_, line)
    if restoring or not (mod.active and mod.db.keepHistory) or not line or line == "" then return end
    local history = mod.db.history
    history[#history + 1] = line
    if #history > HISTORY_SIZE then table.remove(history, 1) end
end

local function SetupHistory()
    ForEachChatFrame(function(frame)
        if frame.editBox and not historyHooked then hooksecurefunc(frame.editBox, "AddHistoryLine", RememberLine) end
    end)
    historyHooked = true
    if historyRestored or not mod.db.keepHistory then return end
    historyRestored = true
    restoring = true
    ForEachChatFrame(function(frame)
        if frame.editBox then
            for _, line in ipairs(mod.db.history) do frame.editBox:AddHistoryLine(line) end
        end
    end)
    restoring = false
end

---------------------------------------------------------------------------
-- Tabs by theme
---------------------------------------------------------------------------

local function FindTab(name)
    for i = 1, NUM_CHAT_WINDOWS do
        local tabName, _, _, _, _, _, shown, _, docked = GetChatWindowInfo(i)
        if tabName == name and (shown or docked) then return _G["ChatFrame" .. i] end
    end
end

local function AddGroup(frame, group)
    if not ChatTypeGroup[group] then return end
    for _, existing in ipairs(frame.messageTypeList or {}) do
        if existing == group then return end
    end
    ChatFrame_AddMessageGroup(frame, group)
end

local function SetGeneralGroups(tab, add)
    for _, group in ipairs(tab.groups) do
        if add then
            AddGroup(ChatFrame1, group)
        elseif ChatTypeGroup[group] then
            ChatFrame_RemoveMessageGroup(ChatFrame1, group)
        end
    end
end

-- The single Whispers tab was replaced by one tab per conversation.
local function RemoveOldWhispersTab()
    local db = mod.db
    if db.tabs.tabWhispers == "own" then
        local frame = FindTab(L["Whispers"])
        if frame then FCF_Close(frame) end
    end
    db.tabs.tabWhispers = nil
    if db.moved.tabWhispers then
        AddGroup(ChatFrame1, "WHISPER")
        AddGroup(ChatFrame1, "BN_WHISPER")
        db.moved.tabWhispers = nil
    end
end

-- One tab per whisper conversation is built into the game: these settings turn it on.
local WHISPER_CVARS = { "whisperMode", "bnWhisperMode" }

local function ApplyWhisperMode()
    local db = mod.db
    local on = mod.active and db.whisperTabs
    db.whisperBackup = db.whisperBackup or {}
    for _, cvar in ipairs(WHISPER_CVARS) do
        local value = GetCVar(cvar)
        if value and on then
            db.whisperBackup[cvar] = db.whisperBackup[cvar] or value
            SetCVar(cvar, "popout")
        elseif value and db.whisperBackup[cvar] then
            SetCVar(cvar, db.whisperBackup[cvar])
            db.whisperBackup[cvar] = nil
        end
    end
end

-- A whisper conversation sometimes leaves the dock without being closed: its window then shows over the
-- general one, and its tab, no longer clipped, sticks out past the others. It is docked again, in the
-- background. A window the player dragged away (it is no longer placed on the general one) stays out.
local function IsOverMainWindow(frame)
    if frame:GetNumPoints() == 0 then return false end
    local _, relativeTo = frame:GetPoint(1)
    return relativeTo == ChatFrame1
end

local function RedockWhispers()
    if not (mod.active and mod.db.whisperTabs) or MOVING_CHATFRAME or not GENERAL_CHAT_DOCK then return end
    ForEachWindow(function(frame)
        if IsWhisperWindow(frame) and frame.inUse and not frame.isDocked and frame:IsShown()
            and IsOverMainWindow(frame) then
            FCF_DockFrame(frame, #FCFDock_GetChatFrames(GENERAL_CHAT_DOCK) + 1, false)
        end
    end)
end

local function OpenTab(tab)
    local frame = FindTab(tab.name)
    if frame then
        mod.db.tabs[tab.key] = "found" -- the player's own tab: never closed by the addon
        return
    end
    FCF_OpenNewWindow(tab.name, true)
    frame = FindTab(tab.name)
    if not frame then
        TW:Print(format(L["no free chat window for the \"%s\" tab."], tab.name))
        return
    end
    ChatFrame_RemoveAllMessageGroups(frame)
    for _, group in ipairs(tab.groups) do
        if ChatTypeGroup[group] then ChatFrame_AddMessageGroup(frame, group) end
    end
    mod.db.tabs[tab.key] = "own"
end

local function IsSelectedTab(frame)
    if not frame.isDocked or not FCFDock_GetSelectedWindow or not GENERAL_CHAT_DOCK then return true end
    return FCFDock_GetSelectedWindow(GENERAL_CHAT_DOCK) == frame
end

local function IsFlashTexture(tab, region)
    local name = region:GetName()
    return region == tab.glow or (name and name:find("Glow", 1, true) ~= nil)
end

-- With a custom background, the tabs share its color and opacity; the unselected ones are lighter.
-- This includes the glowing overlay of the selected tab, which would otherwise brighten it.
-- The hover highlight and the flash of new messages keep their look.
local function ApplyTabBackgrounds()
    local db = mod.db
    local custom = mod.active and db.customBackground
    ForEachWindow(function(frame)
        local tab = _G[frame:GetName() .. "Tab"]
        if not tab then return end
        if custom then
            local alpha = db.bgOpacity / 100 * (IsSelectedTab(frame) and 1 or 0.5)
            tab.twSavedTextures = tab.twSavedTextures or {}
            for _, region in ipairs({ tab:GetRegions() }) do
                if region:IsObjectType("Texture") and region:GetDrawLayer() ~= "HIGHLIGHT"
                    and not IsFlashTexture(tab, region) then
                    if not tab.twSavedTextures[region] then
                        local r, g, b = region:GetVertexColor()
                        tab.twSavedTextures[region] = { r = r, g = g, b = b, alpha = region:GetAlpha() }
                    end
                    region:SetVertexColor(db.bgColor.r, db.bgColor.g, db.bgColor.b)
                    region:SetAlpha(alpha)
                end
            end
        elseif tab.twSavedTextures then
            for region, saved in pairs(tab.twSavedTextures) do
                region:SetVertexColor(saved.r, saved.g, saved.b)
                region:SetAlpha(saved.alpha)
            end
            tab.twSavedTextures = nil
        end
    end)
end

-- Each tab takes the color of its messages, so it follows the player's chat colors.
local function ApplyTabColors()
    ApplyTabBackgrounds()
    for _, tab in ipairs(TABS) do
        local frame = FindTab(tab.name)
        local button = frame and _G[frame:GetName() .. "Tab"]
        local text = button and button:GetFontString()
        if text then
            local color = NORMAL_FONT_COLOR
            if mod.active and mod.db.colorTabs and mod.db.tabs[tab.key] then
                color = ChatTypeInfo[tab.groups[1]] or color
            end
            text:SetTextColor(color.r, color.g, color.b)
        end
    end
    ForEachWindow(function(frame)
        local button = IsWhisperWindow(frame) and _G[frame:GetName() .. "Tab"]
        local text = button and button:GetFontString()
        if text then
            local color = mod.active and mod.db.colorTabs and ChatTypeInfo[frame.chatType] or NORMAL_FONT_COLOR
            text:SetTextColor(color.r, color.g, color.b)
        end
    end)
end

-- Tabs made by an older version have Group first: reopened once, in the order of TABS.
-- A tab the player made is left where it is.
local function ReorderOldTabs()
    local db = mod.db
    if db.guildTabFirst then return end
    db.guildTabFirst = true
    if db.tabs.tabGroup ~= "own" or db.tabs.tabGuild ~= "own" then return end
    for _, tab in ipairs(TABS) do
        local frame = FindTab(tab.name)
        if frame then FCF_Close(frame) end
        db.tabs[tab.key] = nil
    end
end

local tabColorsHooked

local function SyncTabs()
    -- The game repaints the tabs each time the selected one changes.
    if not tabColorsHooked and FCFTab_UpdateColors then
        tabColorsHooked = true
        hooksecurefunc("FCFTab_UpdateColors", ApplyTabColors)
    end
    if mod.active then ReorderOldTabs() end
    for _, tab in ipairs(TABS) do
        local db = mod.db
        local wanted = mod.active and db[tab.key]
        if wanted and not db.tabs[tab.key] then
            OpenTab(tab)
        elseif not wanted and db.tabs[tab.key] then
            if db.tabs[tab.key] == "own" then
                local frame = FindTab(tab.name)
                if frame then FCF_Close(frame) end
            end
            db.tabs[tab.key] = nil
        end

        -- Only a tab that exists may take its messages away from the general tab.
        local frame = wanted and db.removeFromGeneral and db.tabs[tab.key] and FindTab(tab.name)
        if frame then
            for _, group in ipairs(tab.groups) do AddGroup(frame, group) end
            SetGeneralGroups(tab, false)
            db.moved[tab.key] = true
        elseif db.moved[tab.key] then
            SetGeneralGroups(tab, true)
            db.moved[tab.key] = nil
        end
    end
    ApplyTabColors()
end

---------------------------------------------------------------------------
-- Applying the settings
---------------------------------------------------------------------------

-- The game colors the column of chat buttons along with the window: it would stick out on the left.
-- Only its own textures go: the buttons are child frames.
local function SetButtonColumnBackground(frame, hidden)
    local column = frame.buttonFrame or _G[frame:GetName() .. "ButtonFrame"]
    if not column then return end
    if hidden and not frame.twHiddenRegions then
        frame.twHiddenRegions = {}
        for _, region in ipairs({ column:GetRegions() }) do
            if region:IsObjectType("Texture") and region:IsShown() then
                region:Hide()
                table.insert(frame.twHiddenRegions, region)
            end
        end
    elseif not hidden and frame.twHiddenRegions then
        for _, region in ipairs(frame.twHiddenRegions) do region:Show() end
        frame.twHiddenRegions = nil
    end
end

-- Every window, combat log included, so that docked tabs share the same background.
local function ApplyBackground()
    local db = mod.db
    local custom = mod.active and db.customBackground
    ForEachWindow(function(frame, i)
        SetButtonColumnBackground(frame, custom)
        local backup = db.backgroundBackup and db.backgroundBackup[i]
        if custom then
            if not backup and not frame.isTemporary then
                local _, _, r, g, b, alpha = GetChatWindowInfo(i)
                db.backgroundBackup = db.backgroundBackup or {}
                db.backgroundBackup[i] = { r = r, g = g, b = b, alpha = alpha }
            end
            -- A whisper window has no saved settings of its own: nothing is saved for it.
            FCF_SetWindowColor(frame, db.bgColor.r, db.bgColor.g, db.bgColor.b, frame.isTemporary)
            FCF_SetWindowAlpha(frame, db.bgOpacity / 100, frame.isTemporary)
        elseif backup then
            FCF_SetWindowColor(frame, backup.r, backup.g, backup.b)
            FCF_SetWindowAlpha(frame, backup.alpha)
            db.backgroundBackup[i] = nil
        end
    end)
    ApplyTabBackgrounds()
end

-- Every window, combat log and whisper tabs included. The game keeps the size of the regular
-- windows itself; whisper windows only get the font.
local function SetFontSize(frame, size)
    if not frame.isTemporary and FCF_SetChatWindowFontSize then
        FCF_SetChatWindowFontSize(nil, frame, size)
    else
        local file, _, flags = frame:GetFont()
        if file then frame:SetFont(file, size, flags) end
    end
end

local function ApplyFontSize()
    local db = mod.db
    local on = mod.active
    ForEachWindow(function(frame, i)
        local backup = db.fontBackup and db.fontBackup[i]
        if on then
            -- Windows never set up (voice) report a size of 0: nothing to give back for them.
            if not backup and not frame.isTemporary then
                local _, size = GetChatWindowInfo(i)
                if size and size > 0 then
                    db.fontBackup = db.fontBackup or {}
                    db.fontBackup[i] = size
                end
            end
            local _, current = frame:GetFont()
            if not current or math.floor(current + 0.5) ~= db.fontSize then SetFontSize(frame, db.fontSize) end
        elseif backup then
            if backup > 0 then SetFontSize(frame, backup) end
            db.fontBackup[i] = nil
        end
    end)
end

-- The game reads these values each time it fades the tabs.
local TAB_ALPHAS = { "CHAT_FRAME_TAB_SELECTED_NOMOUSE_ALPHA", "CHAT_FRAME_TAB_NORMAL_NOMOUSE_ALPHA" }
local tabAlphaBackup

local function ApplyTabVisibility()
    local on = mod.active and mod.db.alwaysShowTabs
    if not on and not tabAlphaBackup then return end
    if on and not tabAlphaBackup then
        tabAlphaBackup = {}
        for _, name in ipairs(TAB_ALPHAS) do tabAlphaBackup[name] = _G[name] end
    end
    for _, name in ipairs(TAB_ALPHAS) do _G[name] = on and 1 or tabAlphaBackup[name] end
    ForEachWindow(function(frame)
        local tab = _G[frame:GetName() .. "Tab"]
        if tab and on then
            tab:SetAlpha(1)
        elseif tab and FCFTab_UpdateAlpha then
            FCFTab_UpdateAlpha(frame)
        end
    end)
    if not on then tabAlphaBackup = nil end
end

-- The game already plays its whisper sound on the effects channel: this one goes through the main
-- channel, so it is heard with effects muted, and the taskbar icon flashes when the game is in the background.
local WHISPER_SOUND = SOUNDKIT and SOUNDKIT.TELL_MESSAGE or 3081
local ALERT_DELAY = 3 -- seconds: one alert for a burst of messages
local lastAlert = 0
local alerts = CreateFrame("Frame")
alerts:SetScript("OnEvent", function()
    if GetTime() - lastAlert < ALERT_DELAY then return end
    lastAlert = GetTime()
    PlaySound(WHISPER_SOUND, "Master")
    if FlashClientIcon then FlashClientIcon() end
end)

local function ApplyWhisperAlert(on)
    alerts:UnregisterAllEvents()
    if on then
        alerts:RegisterEvent("CHAT_MSG_WHISPER")
        alerts:RegisterEvent("CHAT_MSG_BN_WHISPER")
    end
end

local function Apply()
    local on, db = mod.active, mod.db
    ApplyBackground()
    ApplyFontSize()
    ApplyTabVisibility()
    ForEachChatFrame(function(frame)
        if frame.editBox then frame.editBox:SetAltArrowKeyMode(not (on and db.arrowKeys)) end
        frame:SetFading(not (on and db.noFade))
        if on and db.copyButton then
            CopyButton(frame):Show()
        elseif copyButtons[frame] then
            copyButtons[frame]:Hide()
        end
        if on and db.whisperClose and IsWhisperWindow(frame) then
            WhisperCloseButton(frame):Show()
        elseif closeButtons[frame] then
            closeButtons[frame]:Hide()
        end
        if on and db.resizeGrip then
            ResizeGrip(frame):Show()
        elseif resizeGrips[frame] then
            resizeGrips[frame]:Hide()
        end
    end)
    if on and db.links then InstallLinkHandler() end
    SetURLFilter(on and db.links)
    SetChannelFilter(on and db.shortChannels)
    ApplyTimestamps(on and db.timestamps)
    ApplyClassColors()
    ApplyWhisperMode()
    ApplyWhisperAlert(on and db.whisperAlert)
end

local gameHooked

local function HookGame()
    if gameHooked then return end
    gameHooked = true
    if FCF_OpenTemporaryWindow then
        hooksecurefunc("FCF_OpenTemporaryWindow", function()
            if mod.active then
                Apply()
                SyncTabs()
                RedockWhispers()
            end
        end)
    end
    -- No channel is chosen for the selected tab: setting the typing box's channel from an addon
    -- taints it, and protected commands typed afterwards (/invite, /cast...) are then refused.
    if FCFDock_SelectWindow then
        hooksecurefunc("FCFDock_SelectWindow", function() AlignDockedWindows() end)
    end
    -- Checked on the next frame: a closed conversation is no longer in use by then, and a dragged one moves.
    if FCFDock_RemoveChatFrame then
        hooksecurefunc("FCFDock_RemoveChatFrame", function() C_Timer.After(0, RedockWhispers) end)
    end
end

local events = CreateFrame("Frame")
-- The game reloads these when entering the world.
events:SetScript("OnEvent", function()
    ApplyClassColors()
    RestoreSizes()
    C_Timer.After(1, RestoreSizes)
end)

mod = TW:NewModule("Chat", {
    title = L["Chat"],
    icon = "Interface\\Icons\\INV_Letter_05",
    section = L["Interface"],
    desc = L["Improves the chat: easier typing, more readable lines, copying a window's text and automatic tabs by theme."],
    defaults = {
        arrowKeys = true, keepHistory = true, links = true,
        timestamps = true, classColors = true, shortChannels = true, noFade = false,
        copyButton = true, resizeGrip = true, fontSize = 12,
        customBackground = true, bgColor = { r = 0, g = 0, b = 0 }, bgOpacity = 40,
        whisperAlert = true,
        whisperTabs = true, whisperClose = true, tabGroup = true, tabGuild = true, removeFromGeneral = true, colorTabs = true, alwaysShowTabs = true,
    },
    options = {
        { type = "header", label = L["Typing"] },
        { type = "toggle", key = "arrowKeys", label = L["Arrow keys without Alt"] },
        { type = "toggle", key = "keepHistory", label = L["Keep sent messages between sessions"] },
        { type = "toggle", key = "links", label = L["Clickable web links"] },
        { type = "header", label = L["Readability"] },
        { type = "toggle", key = "timestamps", label = L["Show the time"] },
        { type = "toggle", key = "classColors", label = L["Color names by class"] },
        { type = "toggle", key = "shortChannels", label = L["Shorten channel names"] },
        { type = "toggle", key = "noFade", label = L["Keep messages from fading"] },
        { type = "header", label = L["Windows"] },
        { type = "toggle", key = "copyButton", label = L["Copy button on chat windows"] },
        { type = "toggle", key = "resizeGrip", label = L["Resize handle on chat windows"] },
        { type = "slider", key = "fontSize", label = L["Font size"], min = 10, max = 20, step = 1 },
        { type = "header", label = L["Background"] },
        { type = "toggle", key = "customBackground", label = L["Custom background"] },
        { type = "color", key = "bgColor", label = L["Background color"] },
        { type = "slider", key = "bgOpacity", label = L["Opacity (%)"], min = 0, max = 100, step = 5 },
        { type = "header", label = L["Tabs"] },
        { type = "toggle", key = "whisperTabs", label = L["One new tab per whisper conversation"] },
        { type = "toggle", key = "whisperClose", label = L["Close button on whisper tabs"] },
        { type = "toggle", key = "whisperAlert", label = L["Sound and flashing icon when you are whispered"] },
        { type = "toggle", key = "tabGuild", label = L["Guild"] },
        { type = "toggle", key = "tabGroup", label = L["Group and raid"] },
        { type = "toggle", key = "removeFromGeneral", label = L["Remove these messages from the General tab"] },
        { type = "toggle", key = "colorTabs", label = L["Color these tabs"] },
        { type = "toggle", key = "alwaysShowTabs", label = L["Always show tabs"] },
    },
})

function mod:OnEnable()
    self.db.history = self.db.history or {}
    self.db.tabs = self.db.tabs or {}
    self.db.moved = self.db.moved or {}
    self.db.moveFromGeneral = nil -- previous option, off by default: replaced by removeFromGeneral
    events:RegisterEvent("PLAYER_ENTERING_WORLD")
    SetupHistory()
    Apply()
    HookGame()
    -- Chat window settings are not ready yet at login.
    C_Timer.After(1, function()
        if self.active then
            RemoveOldWhispersTab()
            SyncTabs()
            RestoreSizes()
        end
    end)
end

-- Its tabs stay open when only its settings change.
function mod:OnProfileChanged()
    SetupHistory()
    Apply()
    SyncTabs()
    RestoreSizes()
end

function mod:OnDisable()
    events:UnregisterAllEvents()
    Apply()
    SyncTabs()
    if copyWin then copyWin:Hide() end
end

function mod:OnOptionChanged(key)
    if key == "keepHistory" then SetupHistory() end
    Apply()
    SyncTabs()
end
