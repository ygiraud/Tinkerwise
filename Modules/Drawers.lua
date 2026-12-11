-- Drawers: buttons for the game's own action bars that open a list, as on the class bar. A drawer is
-- a group of the class bar (portals, aspects, demons...) or one of your own.
--
-- Each drawer is a macro of this character, "/click TinkerwiseDrawer<key>", put on any bar. The macro
-- clicks a hidden secure button, which opens or closes the list. Out of combat, the list is hung on
-- the bar button holding the macro and opens towards the middle of the screen; that button gets the
-- class bar's arrow, and the macro's name is hidden on it. A list closes once a button is used, or a
-- moment after the mouse left.
--
-- Your drawers fill up as the game's bars do: with a spell, an item or a macro on the cursor, they
-- all open with a "+" slot to drop it on; dropped on an entry, it goes in its place; an entry dragged
-- out leaves the drawer (shift-drag when the bars are locked).

local _, ns = ...
local L = ns.L
local TW = ns.TW

local Spells = ns.Spells
local Plain = Spells.Plain
local Kit = ns.ClassBarKit -- from ClassBar.lua
if not Kit then return end

local BUTTON_SIZE, PADDING = 45, 4
local MACRO_PREFIX = "TW-" -- the macro of a drawer is "TW-" .. its key
local DEFAULT_ICON = "INV_Misc_Bag_08"
local FRAME_ATLAS = "UI-HUD-ActionBar-IconFrame"

-- The bars of the game, ActionButton1 to 12 and so on.
local BAR_BUTTONS = { "ActionButton", "MultiBarBottomLeftButton", "MultiBarBottomRightButton", "MultiBarRightButton",
                      "MultiBarLeftButton", "MultiBar5Button", "MultiBar6Button", "MultiBar7Button" }

local mod, db
local drawers = {} -- key -> { toggle, list, buttons, plus, arrow }
local pending = false
local lastIcon = {} -- key -> the icon last given to its macro
local namesHidden = {} -- bar button -> true while its macro name is hidden
local openedForDrop = false -- the drawers were opened because the cursor holds something

local function HasAtlas(name)
    return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil
end

---------------------------------------------------------------------------
-- What a drawer holds: { kind = "spell" | "item" | "macro", id, name }
---------------------------------------------------------------------------

local function EntryIcon(entry)
    if entry.kind == "spell" then return Spells.Icon(entry.id) end
    if entry.kind == "item" then return ns.API.GetItemIcon(entry.id) end
    local index = GetMacroIndexByName(entry.name)
    return index > 0 and select(2, GetMacroInfo(index)) or nil
end

-- The class bar's groups that hold several spells: a drawer each, keyed by their place.
local CLASS = {}
for i, group in ipairs(Kit.groups or {}) do
    if #group.spells > 1 then CLASS[#CLASS + 1] = { key = "C" .. i, label = group.label, group = group } end
end

local function UserDrawer(key)
    local id = key and key:sub(1, 1) == "U" and tonumber(key:sub(2))
    for _, drawer in ipairs(id and db.drawers or {}) do
        if drawer.id == id then return drawer end
    end
end

-- The entries of a drawer by its key, as they are now.
local function Entries(key)
    for _, class in ipairs(CLASS) do
        if class.key == key then
            local entries = {}
            for _, id in ipairs(Kit.KnownSpells(class.group)) do entries[#entries + 1] = { kind = "spell", id = id } end
            return entries
        end
    end
    local drawer = UserDrawer(key)
    return drawer and drawer.entries or {}
end

-- Every drawer that may have a macro: the class ones, then yours.
local function AllKeys()
    local keys = {}
    for _, class in ipairs(CLASS) do keys[#keys + 1] = class.key end
    for _, drawer in ipairs(db.drawers) do keys[#keys + 1] = "U" .. drawer.id end
    return keys
end

-- The entry on the cursor, if it is one a drawer can hold.
local function CursorEntry()
    local kind, a, _, d = GetCursorInfo()
    if kind == "spell" then
        local id = d
        if not id and C_SpellBook and C_SpellBook.GetSpellBookItemInfo then
            local info = C_SpellBook.GetSpellBookItemInfo(a, Enum.SpellBookSpellBank.Player)
            id = info and info.spellID
        end
        return id and { kind = "spell", id = id }
    elseif kind == "item" then
        return { kind = "item", id = a }
    elseif kind == "macro" then
        local name = GetMacroInfo(a)
        if name and name:sub(1, #MACRO_PREFIX) ~= MACRO_PREFIX then return { kind = "macro", name = name } end
    end
end

local function PickupEntry(entry)
    if entry.kind == "spell" then
        if C_Spell and C_Spell.PickupSpell then C_Spell.PickupSpell(entry.id) else PickupSpell(entry.id) end
    elseif entry.kind == "item" then
        if C_Item and C_Item.PickupItem then C_Item.PickupItem(entry.id) else PickupItem(entry.id) end
    else
        PickupMacro(entry.name)
    end
end

---------------------------------------------------------------------------
-- Macros
---------------------------------------------------------------------------

local function MacroIcon(key)
    local first = Entries(key)[1]
    return first and EntryIcon(first) or DEFAULT_ICON
end

-- The same, as a texture path for the settings window.
local function ShownIcon(key)
    local icon = MacroIcon(key)
    return icon == DEFAULT_ICON and "Interface\\Icons\\" .. DEFAULT_ICON or icon
end

-- Creates or updates the macro of the drawer; returns its index, or nil (in combat, or no room).
local function EnsureMacro(key)
    if InCombatLockdown() then return end
    local name = MACRO_PREFIX .. key
    local body = "/click TinkerwiseDrawer" .. key
    lastIcon[key] = MacroIcon(key)
    local index = GetMacroIndexByName(name)
    if index > 0 then return EditMacro(index, name, lastIcon[key], body) or index end
    local ok, created = pcall(CreateMacro, name, lastIcon[key], body, true)
    if not ok or not created or created == 0 then
        TW:Print(L["no room left for a macro of this character."])
        return
    end
    return created
end

-- Puts the drawer in hand, to drop on a bar.
local function PickUp(key)
    if InCombatLockdown() then
        TW:Print(L["cannot apply settings in combat."])
        return
    end
    local index = EnsureMacro(key)
    if not index then return end
    ClearCursor()
    PickupMacro(index)
end

---------------------------------------------------------------------------
-- Secure frames
---------------------------------------------------------------------------

-- On the hidden button the macro clicks. A click may come down then up, or only up: it acts once.
local TOGGLE = [[
    if down then
        self:SetAttribute("sawdown", true)
    elseif self:GetAttribute("sawdown") then
        self:SetAttribute("sawdown", nil)
        return false
    end
    if owner:IsShown() then
        owner:Hide()
    else
        owner:Show()
        owner:RegisterAutoHide(1.5)
        local anchor = self:GetFrameRef("anchor")
        if anchor then owner:AddToAutoHide(anchor) end
    end
    return false
]]
local CLOSE_PRE = [[ if not down then return nil, "close" end ]]
local CLOSE_POST = [[ owner:Hide() ]]

local Changed -- after an entry was added or removed

-- Drops the cursor's entry in the drawer, at that place (the end without one).
local function DropIn(key, at)
    local drawer = UserDrawer(key)
    if not drawer or InCombatLockdown() then return end
    local entry = CursorEntry()
    if not entry then return end
    ClearCursor()
    table.insert(drawer.entries, math.min(at or #drawer.entries + 1, #drawer.entries + 1), entry)
    Changed()
end

-- An entry dragged out leaves the drawer, on the cursor to go elsewhere.
local function DragOut(key, j)
    local drawer = UserDrawer(key)
    if not drawer or InCombatLockdown() or not drawer.entries[j] then return end
    if GetCVarBool("lockActionBars") and not IsModifiedClick("PICKUPACTION") then return end
    local entry = table.remove(drawer.entries, j)
    PickupEntry(entry)
    Changed()
end

local function NewPlus(d, key)
    local b = CreateFrame("Button", nil, d.list)
    b:SetSize(BUTTON_SIZE, BUTTON_SIZE)
    if HasAtlas(FRAME_ATLAS .. "-Background") then
        local back = b:CreateTexture(nil, "BACKGROUND")
        back:SetAllPoints()
        back:SetAtlas(FRAME_ATLAS .. "-Background")
    end
    local border = b:CreateTexture(nil, "ARTWORK")
    if HasAtlas(FRAME_ATLAS) then
        border:SetAtlas(FRAME_ATLAS)
        border:SetPoint("TOPLEFT")
        border:SetSize(BUTTON_SIZE + 1, BUTTON_SIZE)
    else
        border:SetTexture("Interface\\Buttons\\UI-Quickslot")
        border:SetPoint("CENTER")
        border:SetSize(BUTTON_SIZE * 66 / 36, BUTTON_SIZE * 66 / 36)
    end
    local plus = b:CreateTexture(nil, "OVERLAY")
    plus:SetTexture("Interface\\PaperDollInfoFrame\\Character-Plus")
    plus:SetSize(18, 18)
    plus:SetPoint("CENTER")
    plus:SetAlpha(0.7)
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:SetScript("OnReceiveDrag", function() DropIn(key) end)
    b:SetScript("OnClick", function() DropIn(key) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L["Drop a spell, an item or a macro here"], 1, 1, 1)
        GameTooltip:AddLine(L["Drag an entry out of the drawer to remove it."], 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    return b
end

local function Build(key)
    local d = drawers[key]
    if d then return d end
    d = { key = key, buttons = {} }
    d.toggle = CreateFrame("Button", "TinkerwiseDrawer" .. key, UIParent, "SecureActionButtonTemplate")
    d.toggle:SetSize(1, 1)
    d.toggle:RegisterForClicks("AnyUp", "AnyDown")
    d.toggle:Hide()
    d.list = CreateFrame("Frame", "TinkerwiseDrawerList" .. key, UIParent, "SecureHandlerBaseTemplate")
    d.list:SetFrameStrata("DIALOG")
    d.list:EnableMouse(true)
    d.list:Hide()
    SecureHandlerWrapScript(d.toggle, "OnClick", d.list, TOGGLE)
    if key:sub(1, 1) == "U" then d.plus = NewPlus(d, key) end
    -- The arrow on the bar button, as on the class bar: above it, not part of it.
    d.arrowHolder = CreateFrame("Frame", nil, UIParent)
    d.arrowHolder:Hide()
    d.arrow = d.arrowHolder:CreateTexture(nil, "OVERLAY")
    if HasAtlas("UI-HUD-ActionBar-Flyout") and SetClampedTextureRotation then
        d.arrow:SetAtlas("UI-HUD-ActionBar-Flyout")
        d.arrow:SetSize(18, 7)
        d.arrow.turns = true
    else
        d.arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
        d.arrow:SetSize(14, 14)
        d.arrow:SetPoint("BOTTOMRIGHT", -2, 2)
    end
    drawers[key] = d
    return d
end

local function ListButton(d, j)
    local b = d.buttons[j]
    if b then return b end
    b = Kit.NewButton("TinkerwiseDrawerList" .. d.key .. "Button" .. j, d.list)
    b:SetAttribute("useOnKeyDown", false) -- on the way up, just before the list closes
    SecureHandlerWrapScript(b, "OnClick", d.list, CLOSE_PRE, CLOSE_POST)
    if d.plus then
        b:RegisterForDrag("LeftButton")
        b:SetScript("OnDragStart", function() DragOut(d.key, j) end)
        b:SetScript("OnReceiveDrag", function() DropIn(d.key, j) end)
    end
    d.buttons[j] = b
    return b
end

local function SetEntry(b, entry)
    b.itemID, b.spellID, b.isList = nil, nil, nil
    b:SetAttribute("spell", nil)
    b:SetAttribute("item", nil)
    b:SetAttribute("macro", nil)
    b:SetAttribute("macrotext", nil)
    if entry.kind == "spell" then
        Kit.SetListSpell(b, entry.id) -- by name, as the class bar: the best rank, demons included
    elseif entry.kind == "item" then
        b.itemID = entry.id
        b.icon:SetTexture(ns.API.GetItemIcon(entry.id))
        b:SetAttribute("type", "item")
        b:SetAttribute("item", "item:" .. entry.id)
    else
        b.icon:SetTexture(EntryIcon(entry) or 134400)
        b:SetAttribute("type", "macro")
        b:SetAttribute("macro", entry.name)
    end
end

local function ButtonSlot(button)
    local slot = button.action or button:GetAttribute("action")
    return type(slot) == "number" and slot or nil
end

-- The visible bar button that holds the macro, if any.
local function BarButton(macroIndex)
    if not macroIndex or macroIndex == 0 then return end
    local fallback
    for _, prefix in ipairs(BAR_BUTTONS) do
        for i = 1, 12 do
            local button = _G[prefix .. i]
            local slot = button and ButtonSlot(button)
            if slot then
                local kind, id = GetActionInfo(slot)
                if kind == "macro" and id == macroIndex then
                    if button:IsVisible() then return button end
                    fallback = fallback or button
                end
            end
        end
    end
    return fallback
end

-- The name of a drawer's macro is not shown on the bars; the others are left as they are.
local function HideMacroNames()
    for _, prefix in ipairs(BAR_BUTTONS) do
        for i = 1, 12 do
            local button = _G[prefix .. i]
            local label = button and button.Name
            local slot = label and ButtonSlot(button)
            if slot then
                local kind, id = GetActionInfo(slot)
                local name = kind == "macro" and GetMacroInfo(id)
                local ours = name and name:sub(1, #MACRO_PREFIX) == MACRO_PREFIX
                if ours then
                    label:SetAlpha(0)
                    namesHidden[button] = true
                elseif namesHidden[button] then
                    label:SetAlpha(1)
                    namesHidden[button] = nil
                end
            end
        end
    end
end

-- Fills the list and hangs it on its bar button, opening towards the middle of the screen.
local function Layout(key)
    local d = Build(key)
    local entries = Entries(key)
    local anchor = BarButton(GetMacroIndexByName(MACRO_PREFIX .. key))
    -- Only when the button or the contents changed: an open list stays open through the other events.
    local parts = { anchor and anchor:GetName() or "", tostring(anchor and anchor:GetEffectiveScale()) }
    if anchor then
        local l, b = anchor:GetRect()
        parts[#parts + 1] = tostring(l) .. "," .. tostring(b)
    end
    for _, entry in ipairs(entries) do parts[#parts + 1] = entry.kind .. ":" .. tostring(entry.id or entry.name) end
    local signature = table.concat(parts, "|")
    if d.signature == signature then return end
    d.signature = signature
    local wasShown = d.list:IsShown() and openedForDrop
    d.list:Hide()
    if anchor then
        SecureHandlerSetFrameRef(d.toggle, "anchor", anchor)
    else
        d.toggle:SetAttribute("frameref-anchor", nil)
    end
    local count = #entries
    for j = 1, math.max(count, #d.buttons) do
        local b = j <= count and ListButton(d, j) or d.buttons[j]
        if j <= count then SetEntry(b, entries[j]) end
        b:SetShown(j <= count)
    end
    -- Every place of the list, the "+" last.
    local places = {}
    for j = 1, count do places[j] = d.buttons[j] end
    if d.plus then places[#places + 1] = d.plus end

    local step = BUTTON_SIZE + PADDING
    local length = #places * step + PADDING
    d.list:ClearAllPoints()
    d.arrowHolder:Hide()
    if not anchor then
        d.list:SetPoint("CENTER", UIParent, "CENTER")
    end
    local x, y = (anchor or UIParent):GetCenter()
    local scale = (anchor or UIParent):GetEffectiveScale() / UIParent:GetEffectiveScale()
    x, y = (x or 0) * scale, (y or 0) * scale
    local width, height = UIParent:GetWidth(), UIParent:GetHeight()
    -- Up or down from a bar at the bottom or top; sideways from a bar on a side of the screen.
    local sideways = anchor and (x < width * 0.15 or x > width * 0.85) and y > height * 0.2 and y < height * 0.8
    local side, sign, degrees
    if sideways then
        local right = x < width / 2
        side, sign, degrees = right and "LEFT" or "RIGHT", right and 1 or -1, right and 90 or 270
        d.list:SetSize(length, BUTTON_SIZE)
        if anchor then d.list:SetPoint(side, anchor, right and "RIGHT" or "LEFT") end
    else
        local up = y < height / 2
        side, sign, degrees = up and "BOTTOM" or "TOP", up and 1 or -1, up and 0 or 180
        d.list:SetSize(BUTTON_SIZE, length)
        if anchor then d.list:SetPoint(side, anchor, up and "TOP" or "BOTTOM") end
    end
    for j, b in ipairs(places) do
        local offset = (PADDING + (j - 1) * step) * sign
        b:ClearAllPoints()
        if sideways then b:SetPoint(side, d.list, side, offset, 0) else b:SetPoint(side, d.list, side, 0, offset) end
    end
    if anchor then
        d.arrowHolder:SetAllPoints(anchor)
        d.arrowHolder:SetFrameStrata(anchor:GetFrameStrata())
        d.arrowHolder:SetFrameLevel(anchor:GetFrameLevel() + 10)
        if d.arrow.turns then
            SetClampedTextureRotation(d.arrow, degrees)
            d.arrow:ClearAllPoints()
            -- The side the list opens to: opposite to the list's own anchor point.
            local towards = ({ BOTTOM = "TOP", TOP = "BOTTOM", LEFT = "RIGHT", RIGHT = "LEFT" })[side]
            d.arrow:SetPoint("CENTER", d.arrowHolder, towards)
        end
        d.arrowHolder:Show()
    end
    if wasShown then d.list:Show() end
end

local function Apply()
    if InCombatLockdown() then
        pending = true
        return
    end
    pending = false
    for _, key in ipairs(AllKeys()) do
        local index = GetMacroIndexByName(MACRO_PREFIX .. key)
        if index > 0 then
            -- Only when the icon changed: editing a macro fires UPDATE_MACROS, which brings us back here.
            local icon = MacroIcon(key)
            if lastIcon[key] ~= icon then
                lastIcon[key] = icon
                EditMacro(index, MACRO_PREFIX .. key, icon, "/click TinkerwiseDrawer" .. key)
            end
            Layout(key)
        elseif drawers[key] then
            drawers[key].list:Hide()
            drawers[key].arrowHolder:Hide()
            drawers[key].signature = nil
        end
    end
    HideMacroNames()
end

-- With something a drawer can hold on the cursor, your drawers open to take it, as the game's bars
-- show their empty buttons.
local function UpdateDropTargets()
    if InCombatLockdown() then return end
    local holding = CursorEntry() ~= nil
    for _, drawer in ipairs(db.drawers) do
        local d = drawers["U" .. drawer.id]
        if d and d.arrowHolder:IsShown() then -- on a bar
            if holding then
                pcall(d.list.UnregisterAutoHide, d.list)
                d.list:Show()
            elseif openedForDrop then
                d.list:Hide()
            end
        end
    end
    openedForDrop = holding
end

function Changed()
    lastIcon = {}
    Apply()
    UpdateDropTargets()
    TW:RefreshConfig()
end

-- Events come in bursts.
local scheduled = false
local function Schedule()
    if scheduled then return end
    scheduled = true
    C_Timer.After(0.3, function()
        scheduled = false
        if mod.active then Apply() end
    end)
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" then
        if pending then Apply() end
    elseif event == "PLAYER_REGEN_DISABLED" then
        for _, d in pairs(drawers) do d.list:Hide() end
        openedForDrop = false
    elseif event == "CURSOR_CHANGED" then
        UpdateDropTargets()
    else
        Schedule()
    end
end)

---------------------------------------------------------------------------
-- Options: built again as the drawers come and go.
---------------------------------------------------------------------------

local function DrawerLabel(drawer)
    return format(L["Drawer %d"], drawer.id)
end

local function NewDrawer()
    if InCombatLockdown() then
        TW:Print(L["cannot apply settings in combat."])
        return
    end
    db.nextId = db.nextId or 1
    local drawer = { id = db.nextId, entries = {} }
    db.nextId = db.nextId + 1
    db.drawers[#db.drawers + 1] = drawer
    mod:BuildOptions()
    PickUp("U" .. drawer.id)
    Changed()
end

local function Delete(drawer)
    if InCombatLockdown() then
        TW:Print(L["cannot apply settings in combat."])
        return
    end
    for i, other in ipairs(db.drawers) do
        if other == drawer then
            table.remove(db.drawers, i)
            break
        end
    end
    local key = "U" .. drawer.id
    local index = GetMacroIndexByName(MACRO_PREFIX .. key)
    if index > 0 then DeleteMacro(index) end
    local d = drawers[key]
    if d then
        d.list:Hide()
        d.arrowHolder:Hide()
        d.signature = nil
    end
    mod:BuildOptions()
    Changed()
end

mod = TW:NewModule("Drawers", {
    title = L["Drawers"],
    icon = "Interface\\Icons\\INV_Misc_Bag_10",
    section = L["Character"],
    desc = L["Buttons for your own action bars that open a list, as on the class bar. Take a drawer in hand here and drop it on a bar. To fill one of yours, pick up a spell, an item or a macro: your drawers open, drop it on their \"+\". Drag an entry out of a drawer to remove it."],
    defaults = {},
    options = {},
})

function mod:BuildOptions()
    local options = self.options
    wipe(options)
    -- An icon per drawer: clicked or dragged, it comes in hand to drop on a bar.
    options[#options + 1] = { type = "header", label = L["My drawers"] }
    for _, drawer in ipairs(db and db.drawers or {}) do
        local key = "U" .. drawer.id
        options[#options + 1] = { type = "icon", label = DrawerLabel(drawer), icon = function() return ShownIcon(key) end,
                                  hint = L["Click or drag: in hand, to drop on a bar. Right-click twice: delete."],
                                  func = function() PickUp(key) end, alt = function() Delete(drawer) end }
    end
    options[#options + 1] = { type = "icon", label = L["New drawer"], icon = "+",
                              hint = L["Creates an empty drawer, in hand to drop on a bar."], func = NewDrawer }
    if #CLASS > 0 then
        options[#options + 1] = { type = "header", label = L["Drawers of the class bar"] }
        for _, class in ipairs(CLASS) do
            options[#options + 1] = { type = "icon", label = class.label, icon = function() return ShownIcon(class.key) end,
                                      hint = L["Click or drag: in hand, to drop on a bar."],
                                      func = function() PickUp(class.key) end }
        end
    end
end
mod:BuildOptions()

function mod:OnEnable()
    db = self.db
    db.drawers = db.drawers or {}
    for _, drawer in ipairs(db.drawers) do drawer.entries = drawer.entries or {} end
    db.current, db.newName, db.removed = nil, nil, nil -- the first way to set them up
    self:BuildOptions()
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "SPELLS_CHANGED", "ACTIONBAR_SLOT_CHANGED", "UPDATE_MACROS",
                         "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR", "EDIT_MODE_LAYOUTS_UPDATED",
                         "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "CURSOR_CHANGED" }) do
        pcall(events.RegisterEvent, events, e)
    end
    Schedule()
end

function mod:OnDisable()
    events:UnregisterAllEvents()
    if not InCombatLockdown() then
        for _, d in pairs(drawers) do
            d.list:Hide()
            d.arrowHolder:Hide()
        end
        for button in pairs(namesHidden) do
            if button.Name then button.Name:SetAlpha(1) end
        end
        wipe(namesHidden)
    end
end
