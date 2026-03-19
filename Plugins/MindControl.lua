
assert(BigWigs, "BigWigs not found!")

local L = AceLibrary("AceLocale-2.2"):new("BigWigsMindControl")

L:RegisterTranslations("enUS", function() return {
	["MindControl"] = true,
	["Mind Control Buff Removal"] = true,
	["Options for the Mind Control buff removal."] = true,
	["Disabled"] = true,
	["Disable the Mind Control buff removal."] = true,
	["Test"] = true,
	["Test MC buff removal (active for 30s — get MC'd to verify)."] = true,
} end)

-----------------------------------------------------------------------
--      Module Declaration
-----------------------------------------------------------------------

BigWigsMindControl = BigWigs:NewModule("MindControl")
BigWigsMindControl.revision = 20001
BigWigsMindControl.external = true
BigWigsMindControl.defaultDB = {
	disabled = false,
}
BigWigsMindControl.consoleCmd = L["MindControl"]
BigWigsMindControl.consoleOptions = {
	type = "group",
	name = L["Mind Control Buff Removal"],
	desc = L["Options for the Mind Control buff removal."],
	args = {
		disabled = {
			type = "toggle",
			name = L["Disabled"],
			desc = L["Disable the Mind Control buff removal."],
			order = 1,
			get = function() return BigWigsMindControl.db.profile.disabled end,
			set = function(v) BigWigsMindControl.db.profile.disabled = v end,
		},
		[L["Test"]] = {
			type = "execute",
			name = L["Test"],
			desc = L["Test MC buff removal (active for 30s — get MC'd to verify)."],
			order = 2,
			handler = BigWigsMindControl,
			func = "TestMC",
		},
	},
}

-----------------------------------------------------------------------
--      Buffs to cancel when mind controlled
-----------------------------------------------------------------------
local buffsToRemoveSet = {
	-- Warrior
	["Recklessness"]            = true,
	["Berserker Rage"]          = true,
	["Flurry"]                  = true,
	-- Paladin
	["Seal of Command"]         = true,
	["Seal of Justice"]         = true,
	-- Hunter
	["Rapid Fire"]              = true,
	-- Rogue
	["Slice and Dice"]          = true,
	["Blade Flurry"]            = true,
	["Adrenaline Rush"]         = true,
	["Cold Blood"]              = true,
	["Sprint"]                  = true,
	["Vanish"]                  = true,
	-- Priest
	["Power Infusion"]          = true,
	-- Mage
	["Arcane Power"]            = true,
	["Presence of Mind"]        = true,
	-- Warlock
	["Nightfall"]               = true,
	-- Shared / trinket procs
	["Crusader"]                = true,
	["Kiss of the Spider"]      = true,
	["Earthstrike"]             = true,
	["Slayer's Crest"]          = true,
	["Essence of Sapphiron"]    = true,
	["Badge of the Swarmguard"] = true,
	["Insight of the Qiraji"]   = true,
	["Ephemeral Power"]         = true,
	["Unstable Power"]          = true,
	-- Racial abilities
	["Stoneform"]               = true,
	["Berserking"]              = true,
	["Will of the Forsaken"]    = true,
	--["Blood Fury"]            = true,
}


-----------------------------------------------------------------------
--      OnUpdate frame — polls UnitIsCharmed every 0.5s while active.
--      Showing the frame starts checking; hiding it stops checking.
-----------------------------------------------------------------------
-- TODO: Can use Aura events to toggle the OnUpdate checks
-- TODO: PLAYER_REGEN_ENABLED to guarantee disabled when out of combat?
-- TODO: Remove prints
local checkFrame = CreateFrame("Frame", "BigWigsMindControlFrame")
checkFrame:Hide()
local elapsed = 0
checkFrame:SetScript("OnUpdate", function()
	elapsed = elapsed + arg1
	if elapsed >= 0.1 then
		elapsed = 0
		BigWigsMindControl:CheckMindControl()
	end
end)

function BigWigsMindControl:CheckMindControl()
	if UnitIsCharmed("player") then
		BigWigsMindControl:RemoveBuffs()
	end
end

-----------------------------------------------------------------------
--      Initialization
-----------------------------------------------------------------------

function BigWigsMindControl:OnEnable()
	self.engaged = false
end

function BigWigsMindControl:OnDisable()
	self:Disengage()
end

-----------------------------------------------------------------------
--      Public API — called by boss modules
-----------------------------------------------------------------------

-- Called by a boss module when the fight reaches a point where MC is possible.
-- The boss module is responsible for checking its own db settings before calling.
function BigWigsMindControl:Engage()
	if self.db.profile.disabled then return end
	self.engaged = true
	elapsed = 0
	checkFrame:Show()
end

-- Called by a boss module on wipe or boss death.
function BigWigsMindControl:Disengage()
	self.engaged = false
	checkFrame:Hide()
	self:CancelScheduledEvent("BigWigsMCTestStop")
end

-----------------------------------------------------------------------
--      Test — activates polling for 30s without requiring a boss fight.
--      Click Test, cast a buff, then get MC'd to verify removal works.
-----------------------------------------------------------------------
function BigWigsMindControl:TestMC()
	print("[MCBuffRemoval] Test started (30s window — get MC'd to verify removal)")
	elapsed = 0
	checkFrame:Show()
	self:ScheduleEvent("BigWigsMCTestStop", function()
		if not BigWigsMindControl.engaged then
			checkFrame:Hide()
			print("[MCBuffRemoval] Test window expired.")
		end
	end, 30)
end

-----------------------------------------------------------------------
--      Buff removal logic
--
--  SetUnitBuff  — buffs only (ignores debuffs), but its 1-based index is
--                 NOT compatible with CancelPlayerBuff when debuffs exist.
--  SetPlayerBuff — correct 0-based index for CancelPlayerBuff, but
--                  includes debuffs with no reliable way to filter them.
--
--  Strategy: use SetUnitBuff to build the set of active buff names (so
--  debuffs are excluded), then use SetPlayerBuff to find the correct
--  cancellation index for each name in that set.
-----------------------------------------------------------------------
function BigWigsMindControl:RemoveBuffs()
	-- Step 1: build set of currently active buff names using SetUnitBuff
	-- (1-based, buffs only — debuffs are excluded).
	local activeBuffs = {}
	for i = 1, 32 do
		GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
		GameTooltip:ClearLines()
		GameTooltip:SetUnitBuff("player", i)
		local name = GameTooltipTextLeft1 and GameTooltipTextLeft1:GetText() or nil
		if name then
			activeBuffs[name] = true
		end
	end

	-- Step 2: scan SetPlayerBuff (0-based, includes debuffs) for slots whose
	-- name is in both our removal list AND the active-buff set from Step 1.
	-- This cross-reference prevents accidentally canceling a debuff that
	-- shares a name with a buff in our list.
	local buffRemovalIndexes = {}
	for i = 0, 64 do
		GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
		GameTooltip:ClearLines()
		GameTooltip:SetPlayerBuff(i)
		local name = GameTooltipTextLeft1 and GameTooltipTextLeft1:GetText() or nil
		if name then
			print("[MCBuffRemoval] slot " .. i .. ": " .. name)
			if buffsToRemoveSet[name] and activeBuffs[name] then
				tinsert(buffRemovalIndexes, i)
			end
		end
	end

	GameTooltip:Hide()

	-- Cancel from the highest index downward so lower indices remain valid.
	-- SetPlayerBuff and CancelPlayerBuff share the same 0-based index space.
	for i = getn(buffRemovalIndexes), 1, -1 do
		print("[MCBuffRemoval] Canceling buff at index " .. buffRemovalIndexes[i])
		CancelPlayerBuff(buffRemovalIndexes[i])
	end
end
