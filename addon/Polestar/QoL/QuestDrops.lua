-- Personal observations for the Target List's current collect goals. A
-- sample is a corpse in a complete, attributable loot window, not a kill.
-- Loot without a readable source or with uncertain personal rights is unknown.
local _, ns = ...
local QoL, C, L = ns.QoL, ns.Compat, ns.L
local Drops = { revision = 0 }
QoL.QuestDrops = Drops

local HISTORY = 48
local CORPSES = 256
local DEATH_AGE = 300
local deaths, corpses, cursor = {}, {}, 0
local handled, recent, handledCursor = {}, {}, 0
local clearEpoch = 0
local targets, read, cleared, windowSources, otherLootAt

local function npcOf(guid)
	if type(guid) ~= "string" then return nil end
	local kind, id = guid:match("^(%a+)%-[^-]*%-[^-]*%-[^-]*%-[^-]*%-(%d+)%-")
	if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end

function Drops.SetTargets(info)
	targets = nil
	if not info or not QoL.On("targetDropStats") then return end
	for _, mob in pairs(info) do
		if mob.dropGoal then targets = info; return end
	end
end

local function soloNow()
	return IsInGroup and C.Readable(IsInGroup()) == false
end

local function rememberDeath(_, guid)
	guid = C.Readable(guid)
	if not targets or not npcOf(guid) or deaths[guid] then return end
	cursor = cursor % CORPSES + 1
	local old = corpses[cursor]
	if old then deaths[old] = nil end
	corpses[cursor], deaths[guid] = guid, { at = GetTime(), solo = soloNow(), clearEpoch = clearEpoch }
end

local LOOT_CAST = { [921] = true, [8613] = true, [8617] = true, [8618] = true, [10768] = true }
local function lootCast(_, unit, _, spell)
	if C.Readable(unit) == "player" and LOOT_CAST[C.Readable(spell)] then otherLootAt = GetTime() end
end

local function closed()
	read, cleared, windowSources = nil, nil, nil
end

-- Once a corpse was sampled, or one of its slots vanished before a
-- complete read, reopening it cannot establish another opportunity.
local function markHandled(guid)
	if handled[guid] then return end
	handledCursor = handledCursor % CORPSES + 1
	local old = recent[handledCursor]
	if old then handled[old] = nil end
	recent[handledCursor], handled[guid] = guid, true
end

local function beforeRead(_, slot)
	if read or not targets then return end
	cleared = true
	slot = C.Readable(slot)
	local sources = windowSources and windowSources[slot]
	if sources then
		for _, guid in ipairs(sources) do markHandled(guid) end
		windowSources[slot] = nil
	else
		-- An unattributed slot could have come from any corpse already
		-- dead. Require a death observed after this clear before counting.
		clearEpoch = clearEpoch + 1
	end
end

local function changed()
	Drops.revision = Drops.revision + 1
	ns.Fire("QUEST_DROP_STATS_CHANGED")
end

local function stats(info, create)
	local goal = info and info.dropGoal
	if not goal then return nil end
	local state = ns.CharState()
	local all = state.questDrops
	local quest = all and all[goal.quest]
	local item = quest and quest[goal.item]
	if item or not create then return item end
	if not all then all = {}; state.questDrops = all end
	if not quest then quest = {}; all[goal.quest] = quest end
	item = { mobs = {}, history = {}, total = 0, samples = 0 }
	quest[goal.item] = item
	return item
end

local function record(info, guid, quantity, at)
	local entry = stats(info, true)
	local history = entry.history
	-- The retained samples also prevent recounting a reopened corpse across
	-- /reload. GUIDs stay in this character's SavedVariables.
	for i = #history, 1, -1 do
		if history[i][3] == guid then return false end
	end
	local mob = entry.mobs[info.npc]
	if not mob then mob = { hits = 0, samples = 0 }; entry.mobs[info.npc] = mob end
	mob.samples = mob.samples + 1
	if quantity > 0 then mob.hits = mob.hits + 1 end
	entry.samples = entry.samples + 1
	entry.total = entry.total + quantity
	at = math.max(at, history[#history] and history[#history][1] or at)
	if #history >= HISTORY then entry.before = table.remove(history, 1)[2] end
	history[#history + 1] = { at, entry.total, guid }
	return true
end

local function ownLoot(guid, solo)
	-- A loot window proves an inspected source on solo play. In a group even
	-- coins can appear from another member's corpse, so require the API to
	-- affirm that this player has loot and may take it from this GUID.
	if CanLootUnit then
		local ok, hasLoot, canLoot = pcall(CanLootUnit, guid)
		if ok then
			canLoot = C.Readable(canLoot)
			if canLoot == false then return false end
			if canLoot == true and C.Readable(hasLoot) == true then return true end
		end
	end
	return solo
end

local CORPSE_UNITS = { "target", "mouseover", "softinteract" }
local function isCorpse(guid, now)
	local death = deaths[guid]
	if clearEpoch > 0 and not (death and death.clearEpoch == clearEpoch) then return false end
	if death and now - death.at <= DEATH_AGE then return true end
	if not (UnitGUID and UnitIsDead) then return false end
	for _, unit in ipairs(CORPSE_UNITS) do
		if C.Readable(UnitGUID(unit)) == guid and C.Readable(UnitIsDead(unit)) == true then return true end
	end
	return false
end

-- Merge each slot's explicit source/quantity pairs into one entry per
-- corpse. Missing links, unknown sources and cleared slots leave the whole
-- snapshot incomplete. Never substitute the current target for a source.
local function slotSources(found, item, locked, ...)
	local n = select("#", ...)
	if n == 0 or n % 2 ~= 0 then return nil end
	local sources = {}
	for i = 1, n, 2 do
		local guid, amount = C.Readable((select(i, ...))), C.Readable((select(i + 1, ...)))
		if type(guid) ~= "string" or guid == "" then return nil end
		local npc = npcOf(guid)
		if npc then
			sources[#sources + 1] = guid
			local s = found[guid]
			if not s then s = { npc = npc, items = {} }; found[guid] = s end
			if item then
				local was = s.items[item]
				if locked ~= false or type(amount) ~= "number" or amount <= 0 then
					s.items[item] = false
				elseif was ~= false then
					s.items[item] = (was or 0) + amount
				end
			end
		end
	end
	return sources
end

local function snapshot(n, types)
	local found, sources, complete = {}, {}, true
	for slot = 1, n do
		local kind = C.Readable(GetLootSlotType(slot))
		local item, locked
		if kind == types.Item then
			local link = C.Readable(GetLootSlotLink(slot))
			item = type(link) == "string" and tonumber(link:match("item:(%d+)"))
			if not item then complete = false end
			locked = C.Readable((select(6, GetLootSlotInfo(slot))))
		elseif kind ~= nil and kind == types.None then
			beforeRead(nil, slot)
			return nil
		elseif kind ~= types.Money and kind ~= types.Currency then
			complete = false
		end
		sources[slot] = slotSources(found, item, locked, GetLootSourceInfo(slot))
		if not sources[slot] then complete = false end
	end
	if complete then return found end
	windowSources = sources
end

local function stillNeeded(info)
	local goal = info.dropGoal
	local p = goal.progress
	if p and p.cur and p.max and p.cur >= p.max then return false end
	if not C.IsOnQuest(goal.quest) or C.IsQuestFailed(goal.quest) or C.IsQuestReadyForTurnIn(goal.quest) then return false end
	if not goal.line then return true end
	local objectives = C.GetQuestObjectives(goal.quest)
	local line = objectives and objectives[goal.line]
	return line and line.type == "item" and not line.finished
end

local function readWindow()
	if not targets or read or cleared then return end
	local now = GetTime()
	if otherLootAt and now - otherLootAt <= 3 then return end
	local types = Enum and Enum.LootSlotType
	if not (types and GetNumLootItems and GetLootSlotType and GetLootSlotLink and GetLootSlotInfo and GetLootSourceInfo) then return end
	if IsFishingLoot and C.Readable(IsFishingLoot()) ~= false then return end
	local n = C.Readable(GetNumLootItems())
	if type(n) ~= "number" or n < 1 then return end
	local byNPC, found = {}, snapshot(n, types)
	if not found then return end
	read, windowSources = true, nil
	for _, info in pairs(targets) do
		if info.dropGoal and info.npc and stillNeeded(info) then
			byNPC[info.npc] = byNPC[info.npc] or {}
			local forNPC = byNPC[info.npc]
			forNPC[info.dropGoal] = info
		end
	end
	local any, at = false, C.Now()
	local solo = soloNow()
	for guid, loot in pairs(found) do
		local goals = byNPC[loot.npc]
		local death = deaths[guid]
		local soloDeath = solo and death and death.solo and now - death.at <= DEATH_AGE
		if goals and not handled[guid] and isCorpse(guid, now) and ownLoot(guid, soloDeath) then
			local counted
			for goal, info in pairs(goals) do
				local quantity = loot.items[goal.item]
				if quantity ~= false and record(info, guid, quantity or 0, at) then counted = true end
			end
			if counted then
				markHandled(guid)
				any = true
			end
		end
	end
	if any then changed() end
end

-- QoL.xml loads this before Toggles.lua on the same event bus, so the
-- LOOT_READY snapshot runs before Polestar's fast loot calls LootSlot.
-- LOOT_OPENED is a fallback only for a manual opening: an auto-loot window
-- first seen at that point may already have lost its quest item's slot.
ns.RegisterEvent("LOOT_READY", readWindow)

local function opened(_, autoLoot, fromItem)
	if C.Readable(autoLoot) == false and C.Readable(fromItem) == false then readWindow() end
end

local function partyKill(event, _, guid)
	rememberDeath(event, guid)
end

local events = {
	UNIT_DIED = rememberDeath, PARTY_KILL = partyKill, UNIT_SPELLCAST_SUCCEEDED = lootCast,
	LOOT_OPENED = opened, LOOT_SLOT_CLEARED = beforeRead, LOOT_CLOSED = closed, PLAYER_LEAVING_WORLD = closed,
}
local listening = false
local function sync()
	local on = QoL.On("targetDropStats")
	if listening == on then return end
	listening = on
	for event, fn in pairs(events) do
		if on then ns.RegisterEvent(event, fn) else ns.UnregisterEvent(event, fn) end
	end
	closed()
	if not on then targets = nil end
	changed()
end

ns.RegisterEvent("PLAYER_LOGIN", sync)
ns.On("SETTING_CHANGED", function(path)
	if path == "qol.targetDropStats" or path == "qol" or path == "" then sync() end
end)
ns.RegisterEvent("QUEST_REMOVED", function(_, quest)
	local all = ns.CharState().questDrops
	quest = C.Readable(quest)
	if all and quest and all[quest] then all[quest] = nil; changed() end
end)

function Drops.Rate(info)
	if not QoL.On("targetDropStats") then return nil end
	local entry = stats(info)
	local mob = entry and entry.mobs[info.npc]
	if not mob then return nil end
	return L["%d%% (%d/%d)"]:format(math.floor(100 * mob.hits / mob.samples + 0.5), mob.hits, mob.samples)
end

local chart, segments
local WIDTH, HEIGHT = 156, 34
local function drawSegment(i, x, y, w, h, tone)
	local tex = segments[i]
	if not tex then
		tex = chart:CreateTexture(nil, "ARTWORK")
		tex:SetTexture(ns.Theme.Media("white"))
		segments[i] = tex
	end
	tex:SetVertexColor(ns.Theme.Color(tone))
	tex:ClearAllPoints()
	tex:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", x, 3 + y)
	tex:SetSize(math.max(w, 1), math.max(h, 1))
	tex:Show()
end

local function plot(tip, entry)
	if not GameTooltip_InsertFrame then return end
	if not chart then
		chart = ns.CreateFrameUnder("Frame", nil, tip)
		chart:SetSize(WIDTH + 2, HEIGHT + 7)
		chart:EnableMouse(false)
		segments = {}
	end
	local history = entry.history
	local first, latest = history[1][1], history[#history][1]
	local span = math.max(latest - first, 1)
	local x, y, i = 0, HEIGHT * (entry.before or 0) / math.max(entry.total, 1), 1
	drawSegment(i, 0, 0, WIDTH, 1, "textDim")
	for _, sample in ipairs(history) do
		local nextY = HEIGHT * sample[2] / math.max(entry.total, 1)
		if nextY ~= y then
			local nextX = WIDTH * (sample[1] - first) / span
			drawSegment(i + 1, x, y, nextX - x, 1, "accent")
			drawSegment(i + 2, nextX, y, 1, nextY - y, "accent")
			x, y, i = nextX, nextY, i + 2
		end
	end
	drawSegment(i + 1, x, y, WIDTH - x, 1, "accent")
	for j = i + 2, #segments do segments[j]:Hide() end
	GameTooltip_InsertFrame(tip, chart)
end

function Drops.Tooltip(tip, info, names, infos)
	if not QoL.On("targetDropStats") then return end
	local entry = stats(info)
	if names and #names > 1 then
		for _, name in ipairs(names) do
			local rate = Drops.Rate(infos[name])
			if rate then
				tip:AddDoubleLine(name, rate)
				if not entry then entry = stats(infos[name]) end
			end
		end
	else
		local rate = Drops.Rate(info)
		if rate then tip:AddLine(L["Observed drop rate: %s"]:format(rate), 1, 1, 1, true) end
	end
	if not entry then return end
	tip:AddLine(L["%d items over %d observed loot opportunities"]:format(entry.total, entry.samples), 1, 1, 1, true)
	local history = entry.history
	local span = history[#history][1] - history[1][1]
	tip:AddLine(L["Cumulative drops over time · %d s"]:format(span), 1, 1, 1, true)
	plot(tip, entry)
end
