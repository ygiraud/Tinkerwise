-- Changelog: what each version brings, newest first. WhatsNew.lua shows each character, once, what
-- came out since the version it last played with, all versions in between gathered.
--
-- For a release: add an entry on top with the version of the toc, and its lines in three lists:
--   new       what did not exist
--   improved  what works better
--   fixed     what was broken
-- Each line is one sentence, translated in Locales/frFR.lua.

local _, ns = ...
local L = ns.L

ns.Changelog = {
    {
        version = "2.0.2",
        new = {
            L["Nameplates: your threat percentage on each enemy, in a group or with a pet, from green to red."],
        },
        fixed = {
            L["Check-up: more dishes are recognized as food, and the alert waits for the game to load your bags."],
            L["Settings: no more blocked action when the window is opened during a fight."],
        },
    },
    {
        version = "2.0.1",
        new = {
            L["Rank Up: a new rank of a spell takes the place of the previous one on your action bars."],
            L["Drawers: buttons for your own action bars that open a list, from the class bar's groups or of your own."],
        },
        improved = {
            L["Hunters: the card asks to feed the pet as soon as it is no longer happy, in towns too, even without a food it is known to eat."],
            L["Mages: Comprehend Scroll on the class bar."],
            L["Minimap: when the column of icons is full, the next ones can go on the other side of the map before the drawer."],
            L["Minimap: the icons stand closer to the map, and their distance can be set."],
        },
        fixed = {
            L["Chat: a whisper tab that left the dock by itself goes back into it, instead of showing its messages over the other tabs."],
        },
    },
    {
        version = "2.0.0",
        new = {
            L["A new settings window: night or grimoire style, a welcome page of tiles, a dot to turn each tool on or off, switches and sliders in rows."],
            L["A setup in a few steps chooses the tools to turn on, for the account and for each new character. /tw setup opens it again."],
            L["Quick by default, the setup opens for every new character and only asks for its Edit Mode layout and action bars."],
            L["The news of each version show once, like these. /tw news shows them all."],
            L["Hunters: the aspects on the class bar, and a favorite aspect offered when none is worn."],
        },
        improved = {
            L["The tools are sorted into seven sections; error messages, reminders and Wowhead links get pages of their own."],
            L["Warlocks: no summon reminder while another demon is out."],
        },
    },
    {
        version = "1.17.1",
        improved = {
            L["The favorite demon and stone come first on the class bar."],
        },
    },
    {
        version = "1.17.0",
        new = {
            L["The travel journal becomes an open book whose pages turn."],
            L["Warlocks choose their favorite demon and stone in the reminders."],
        },
    },
    {
        version = "1.16.0",
        new = {
            L["Sleeping bag check and alerts, a threshold for elixirs, and the demons summoned from the class bar."],
        },
    },
}
