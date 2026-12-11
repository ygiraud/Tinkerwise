-- RankUp: a new rank of a spell is learned, and the buttons of the action bars that held the best rank
-- so far take the new one. A lower rank put on a bar on purpose stays: only the previous best moves up.
-- A button can also bring every lower rank up at once. Out of combat only: in combat it waits.

local _, ns = ...
local L = ns.L
local TW = ns.TW

local MAX_ACTION_SLOTS = 180
local Plain = ns.Spells and ns.Spells.Plain or function(v) return v end

local mod, db
local best -- spell name -> { id, rank }: the best rank known, as seen last time
local pending = {} -- old spell id -> new spell id, waiting for the end of the fight

local function SpellName(id)
    if C_Spell and C_Spell.GetSpellName then return Plain(C_Spell.GetSpellName(id)) end
    return Plain((GetSpellInfo(id)))
end

-- The number in "Rank 3" (in any language), or nil for a spell without ranks.
local function RankOf(id, subtext)
    if not subtext or subtext == "" then
        local get = C_Spell and C_Spell.GetSpellSubtext or _G.GetSpellSubtext
        subtext = get and Plain(get(id))
    end
    return tonumber(type(subtext) == "string" and subtext:match("%d+") or nil)
end

-- Calls fn(spellID, subtext) for each spell of the player's spell book that can be cast.
local function EachBookSpell(fn)
    local book = C_SpellBook
    if book and book.GetNumSpellBookSkillLines and book.GetSpellBookItemInfo then
        local bank = Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
        local spellType = Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
        for line = 1, book.GetNumSpellBookSkillLines() or 0 do
            local info = book.GetSpellBookSkillLineInfo(line)
            if info and not info.offSpecID then
                for i = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
                    local item = book.GetSpellBookItemInfo(i, bank)
                    if item and item.spellID and (not spellType or item.itemType == spellType) and not item.isPassive then
                        fn(item.spellID, item.subName)
                    end
                end
            end
        end
    elseif GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemInfo then
        for tab = 1, GetNumSpellTabs() do
            local _, _, offset, count = GetSpellTabInfo(tab)
            for i = offset + 1, offset + count do
                local kind, id = GetSpellBookItemInfo(i, BOOKTYPE_SPELL or "spell")
                if kind == "SPELL" and id then fn(id) end
            end
        end
    end
end

-- The best rank known of every spell with ranks: name -> { id, rank }.
local function BestRanks()
    local found = {}
    EachBookSpell(function(id, subtext)
        local rank = RankOf(id, Plain(subtext))
        local name = rank and SpellName(id)
        if name and (not found[name] or rank > found[name].rank) then found[name] = { id = id, rank = rank } end
    end)
    return found
end

local function PickupSpellID(id)
    if C_Spell and C_Spell.PickupSpell then C_Spell.PickupSpell(id) else PickupSpell(id) end
end

-- Puts the new spells on the buttons of the old ones: { [old id] = new id }. Returns the number changed.
local function Replace(changes)
    if not next(changes) then return 0 end
    if InCombatLockdown() then
        for old, new in pairs(changes) do pending[old] = new end
        return 0
    end
    if GetCursorInfo() then -- the player is holding something: once the cursor is free
        for old, new in pairs(changes) do pending[old] = new end
        return 0
    end
    local count, names = 0, {}
    for slot = 1, MAX_ACTION_SLOTS do
        local kind, id = GetActionInfo(slot)
        local new = kind == "spell" and changes[id]
        if new then
            PickupSpellID(new)
            if GetCursorInfo() then
                PlaceAction(slot)
                ClearCursor() -- the old rank, swapped out
                count = count + 1
                names[new] = (names[new] or 0) + 1
            end
        end
    end
    if db.announce then
        for id, buttons in pairs(names) do
            TW:Print(format(L["%s rank %d put on %d button(s)."], SpellName(id) or "?", RankOf(id) or 0, buttons))
        end
    end
    return count
end

-- The spell book changed: the ranks newly learned take the place of the previous best ones.
local function Check()
    local now = BestRanks()
    if best then
        local changes = {}
        for name, rank in pairs(now) do
            local before = best[name]
            if before and before.id ~= rank.id and rank.rank > before.rank then changes[before.id] = rank.id end
        end
        Replace(changes)
    end
    best = now
end

-- Every lower rank on the bars up to the best one, on demand.
local function UpgradeAll()
    if InCombatLockdown() then
        TW:Print(L["cannot apply settings in combat."])
        return
    end
    if GetCursorInfo() then
        TW:Print(L["let go of what the cursor holds first."])
        return
    end
    local now = BestRanks()
    local changes = {}
    for slot = 1, MAX_ACTION_SLOTS do
        local kind, id = GetActionInfo(slot)
        if kind == "spell" and id then
            local name, rank = SpellName(id), RankOf(id)
            local top = name and now[name]
            if top and rank and top.id ~= id and top.rank > rank then changes[id] = top.id end
        end
    end
    if Replace(changes) == 0 then TW:Print(L["every spell on your bars is already at its best rank."]) end
    best = now
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" or event == "CURSOR_CHANGED" then
        if not next(pending) or InCombatLockdown() or GetCursorInfo() then return end
        local changes = pending
        pending = {}
        Replace(changes)
        return
    end
    -- The book is complete a moment after the event, which often comes several times in a row.
    if events.waiting then return end
    events.waiting = true
    C_Timer.After(0.5, function()
        events.waiting = nil
        if db and mod.active then Check() end
    end)
end)

mod = TW:NewModule("RankUp", {
    title = L["Rank Up"],
    icon = "Interface\\Icons\\INV_Misc_Book_11",
    section = L["Character"],
    desc = L["When you learn a new rank of a spell, the buttons of your action bars that held the best rank so far take the new one, out of combat. A lower rank you put on a bar on purpose stays."],
    defaults = { announce = true },
    options = {
        { type = "toggle", key = "announce", label = L["Say it in the chat"] },
        { type = "execute", label = L["Bring every spell on my bars to its best rank"], func = UpgradeAll },
    },
})

function mod:OnEnable()
    db = self.db
    best = nil
    for _, e in ipairs({ "SPELLS_CHANGED", "LEARNED_SPELL_IN_TAB", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_REGEN_ENABLED", "CURSOR_CHANGED" }) do
        pcall(events.RegisterEvent, events, e)
    end
    if IsLoggedIn() then best = BestRanks() end
end

function mod:OnDisable()
    events:UnregisterAllEvents()
    pending = {}
end
