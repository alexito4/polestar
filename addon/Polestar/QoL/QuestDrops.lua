-- Personal observations for the Target List's current collect goals. A
-- sample is a corpse in a complete, attributable loot window. A separate
-- history tracks reported kills and the player's own item receipts.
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
local targets, previousTargets, previousAt
local read, cleared, windowSources, otherLootAt, lastReceiptLine
local recentKills = setmetatable({}, { __mode = "k" })
local completionPending = {}
local RECEIPT_GRACE = 5 -- a loot receipt can follow removal of its completed row
local SUMMARY_DELAY = 1

local function npcOf(guid)
	if type(guid) ~= "string" then return nil end
	local kind, id = guid:match("^(%a+)%-[^-]*%-[^-]*%-[^-]*%-[^-]*%-(%d+)%-")
	if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end

function Drops.SetTargets(info)
	local nextTargets
	if info and QoL.On("targetDropStats") then
		for _, mob in pairs(info) do
			if mob.dropGoal then nextTargets = info; break end
		end
	end
	if targets and targets ~= nextTargets then previousTargets, previousAt = targets, GetTime() end
	targets = nextTargets
end

local function soloNow()
	return IsInGroup and C.Readable(IsInGroup()) == false
end

local function rememberDeath(_, guid)
	guid = C.Readable(guid)
	if not targets or not npcOf(guid) then return nil end
	local death = deaths[guid]
	if death then return death end
	cursor = cursor % CORPSES + 1
	local old = corpses[cursor]
	if old then deaths[old] = nil end
	death = { at = GetTime(), solo = soloNow(), clearEpoch = clearEpoch }
	corpses[cursor], deaths[guid] = guid, death
	return death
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

local function firstTimedSample(entry)
	local corpse = entry.history[1]
	local receipt = entry.collected and entry.collected.history[1]
	if corpse and receipt then return math.min(corpse[1], receipt[1]) end
	return (corpse or receipt) and (corpse or receipt)[1]
end

local function stats(info, create)
	local goal = info and info.dropGoal
	if not goal then return nil end
	local state = ns.CharState()
	local all = state.questDrops
	local quest = all and all[goal.quest]
	local item = quest and quest[goal.item]
	if not create then return item end
	if not item then
		if not all then all = {}; state.questDrops = all end
		if not quest then quest = {}; all[goal.quest] = quest end
		item = { mobs = {}, history = {}, total = 0, samples = 0 }
		quest[goal.item] = item
	end
	item.startedAt = item.startedAt or firstTimedSample(item) or C.Now()
	item.name = info.item or item.name
	item.line = goal.line or item.line
	return item
end

local function appendHistory(series, stamp, total, guid)
	local history = series.history
	if #history >= HISTORY then series.before = table.remove(history, 1)[2] end
	history[#history + 1] = { stamp, total, guid }
end

-- Existing party samples use the same reported kills and personal receipts.
local function killYield(entry)
	return entry.killYield or entry.partyYield
end

local function rateText(hits, samples)
	return L["%d%% (%d/%d)"]:format(math.floor(100 * hits / samples + 0.5), hits, samples)
end

-- Count one success per rise in the cumulative receipt history. Older
-- builds kept only the visible chart, so any lost prefix stays unknown.
local function runRate(yield)
	local hits, prior = yield.pastHits or 0, yield.before or 0
	for _, point in ipairs(yield.history) do
		if point[2] > prior then hits = hits + 1 end
		prior = point[2]
	end
	return hits, (yield.pastKills or 0) + #yield.history
end

local function corpseHits(entry)
	local hits = 0
	for _, mob in pairs(entry.mobs) do hits = hits + mob.hits end
	return hits
end

local function recordKill(guid, death)
	if not death or death.counted then return end
	death.counted = true
	local npc, counted = npcOf(guid), {}
	for _, info in pairs(targets or {}) do
		if info.npc == npc and info.dropGoal then
			local entry = stats(info, true)
			if not counted[entry] then
				local startingItems = entry.collected and entry.collected.total or 0
				local yield = killYield(entry) or { kills = 0, items = startingItems, before = startingItems, history = {} }
				entry.killYield, entry.partyYield = yield, nil
				yield.kills = yield.kills + 1
				if #yield.history >= HISTORY then
					yield.pastKills = (yield.pastKills or 0) + 1
					if yield.history[1][2] > (yield.before or 0) then yield.pastHits = (yield.pastHits or 0) + 1 end
				end
				appendHistory(yield, yield.kills, yield.items)
				recentKills[entry] = { item = info.dropGoal.item, at = death.at }
				counted[entry] = true
			end
		end
	end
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
	appendHistory(entry, at, entry.total, guid)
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

local function creditedKill(event, _, guid)
	guid = C.Readable(guid)
	recordKill(guid, rememberDeath(event, guid))
end

local function recordReceipt(entry, quantity, at)
	local yield = killYield(entry)
	local prior = yield and yield.items or 0
	local collected = entry.collected or { total = prior, before = prior, history = {} }
	entry.collected = collected
	collected.total = collected.total + quantity
	local history = collected.history
	at = math.max(at, history[#history] and history[#history][1] or at)
	appendHistory(collected, at, collected.total)
	if yield then
		yield.items = collected.total
		yield.history[#yield.history][2] = yield.items
	end
end

-- A self receipt confirms collection even when its corpse, rights or full
-- loot window are unavailable. It never creates a per-mob loot opportunity.
local function personalLoot(_, message, ...)
	if not (targets or previousTargets or next(recentKills)) then return end
	local item, _, quantity = C.PersonalLoot(message)
	if not item or quantity <= 0 then return end
	local line = C.Readable((select(10, ...)))
	if type(line) == "number" and line > 0 then
		if line == lastReceiptLine then return end
		lastReceiptLine = line
	end
	local now, at = GetTime(), C.Now()
	local seen = {}
	local function collect(info)
		local goal = info.dropGoal
		if goal and goal.item == item and C.IsOnQuest(goal.quest) then
			local entry = stats(info, true)
			if not seen[entry] then
				recordReceipt(entry, quantity, at)
				seen[entry] = true
			end
		end
	end
	for _, info in pairs(targets or {}) do collect(info) end
	if previousTargets and now - previousAt <= RECEIPT_GRACE then
		for _, info in pairs(previousTargets) do collect(info) end
	else
		previousTargets = nil
	end
	for entry, recent in pairs(recentKills) do
		if now - recent.at > DEATH_AGE then
			recentKills[entry] = nil
		elseif item == recent.item and not seen[entry] then
			recordReceipt(entry, quantity, at)
		end
	end
end

local function leavingWorld()
	closed()
	previousTargets, previousAt, lastReceiptLine = nil, nil, nil
	for entry in pairs(recentKills) do recentKills[entry] = nil end
end

local function queueSummary(quest, item, entry)
	if entry.summarySent or completionPending[entry] or (not killYield(entry) and entry.samples == 0) then return end
	entry.finishedAt = entry.finishedAt or C.Now()
	completionPending[entry] = true
	-- The quest log and the target list can update before the last loot
	-- receipt arrives. Keep the entry alive through that event burst.
	ns.After(SUMMARY_DELAY, function()
		completionPending[entry], recentKills[entry] = nil, nil
		if not QoL.On("targetDropStats") then return end
		entry.summarySent = true
		local yield = killYield(entry)
		local hits, samples, label
		if yield then
			hits, samples = runRate(yield)
			label = samples < yield.kills and L["Recent drop rate: %s"] or L["Drop rate: %s"]
		else
			hits, samples = corpseHits(entry), entry.samples
			label = L["Confirmed drop rate: %s"]
		end
		local name = entry.name or (ns.Names and ns.Names.Item(item)) or C.GetQuestTitle(quest) or tostring(item)
		local rate = label:format(rateText(hits, samples))
		local startedAt = entry.startedAt or firstTimedSample(entry)
		if startedAt then
			local elapsed = math.max(0, entry.finishedAt - startedAt)
			local duration = ("%d:%02d"):format(math.floor(elapsed / 60), elapsed % 60)
			ns.Notice(L["Finished collecting %s · %s · %s elapsed"]:format(name, rate, duration))
		else
			ns.Notice(L["Finished collecting %s · %s"]:format(name, rate))
		end
	end)
end

local function checkCompleted()
	for quest, items in pairs(ns.CharState().questDrops or {}) do
		if C.IsOnQuest(quest) and not C.IsQuestFailed(quest) then
			local ready = C.IsQuestReadyForTurnIn(quest)
			local objectives = not ready and C.GetQuestObjectives(quest)
			for item, entry in pairs(items) do
				local objective = objectives and objectives[entry.line]
				if ready or (objective and objective.type == "item" and objective.finished) then queueSummary(quest, item, entry) end
			end
		end
	end
end

local function turnedIn(_, quest)
	quest = C.Readable(quest)
	local all = ns.CharState().questDrops
	for item, entry in pairs(all and all[quest] or {}) do queueSummary(quest, item, entry) end
end

local events = {
	UNIT_DIED = rememberDeath, PARTY_KILL = creditedKill, UNIT_SPELLCAST_SUCCEEDED = lootCast,
	LOOT_OPENED = opened, LOOT_SLOT_CLEARED = beforeRead, LOOT_CLOSED = closed, CHAT_MSG_LOOT = personalLoot,
	QUEST_LOG_UPDATE = checkCompleted, QUEST_TURNED_IN = turnedIn, PLAYER_LEAVING_WORLD = leavingWorld,
}
local listening = false
local function sync()
	local on = QoL.On("targetDropStats")
	if listening == on then return end
	listening = on
	for event, fn in pairs(events) do
		if on then ns.RegisterEvent(event, fn) else ns.UnregisterEvent(event, fn) end
	end
	leavingWorld()
	if not on then targets, previousTargets = nil, nil end
	changed()
end

ns.RegisterEvent("PLAYER_LOGIN", sync)
ns.On("SETTING_CHANGED", function(path)
	if path == "qol.targetDropStats" or path == "qol" or path == "" then sync() end
end)
ns.RegisterEvent("QUEST_REMOVED", function(_, quest)
	local all = ns.CharState().questDrops
	quest = C.Readable(quest)
	local removed = all and quest and all[quest]
	if removed then
		for _, entry in pairs(removed) do
			if not completionPending[entry] then recentKills[entry] = nil end
		end
		all[quest] = nil
		changed()
	end
end)

function Drops.Rate(info)
	if not QoL.On("targetDropStats") then return nil end
	local entry = stats(info)
	local mob = entry and entry.mobs[info.npc]
	if not mob then return nil end
	local chance = info.chance
	local tone
	if type(chance) == "number" and chance > 0 then
		local observed = 100 * mob.hits / mob.samples
		if observed > chance then tone = "success"
		elseif observed < chance then tone = "danger" end
	end
	return rateText(mob.hits, mob.samples), tone
end

local function tooltipRate(info)
	local rate, tone = Drops.Rate(info)
	if tone then return "|c" .. ns.Theme.Hex(tone) .. rate .. "|r" end
	return rate
end

local chart, segments, lootLabel, historyLabel, killLabel, timeLabel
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
	return i + 1
end

local function drawStep(i, x, y, nextX, nextY)
	if nextX > x then i = drawSegment(i, x, y, nextX - x, 1, "accent") end
	return drawSegment(i, nextX, y, 1, nextY - y, "accent")
end

local function plotCumulative(i, base, history, total, before, first)
	local span = math.max(history[#history][1] - first, 1)
	local scale = HEIGHT / math.max(total, 1)
	local x, y = 0, base + scale * (before or 0)
	i = drawSegment(i, 0, base, WIDTH, 1, "textDim")
	for _, sample in ipairs(history) do
		local nextY = base + scale * sample[2]
		if nextY > y then
			local nextX = WIDTH * (sample[1] - first) / span
			i = drawStep(i, x, y, nextX, nextY)
			x, y = nextX, nextY
		end
	end
	return drawSegment(i, x, y, WIDTH - x, 1, "accent")
end

-- The old history already records the corpse and running item count. Each
-- increase is one hit, even for a stack, and the count before the retained
-- history tells us whether its first corpse dropped anything.
local function lootSeries(entry, item)
	local getChance = ns.QuestDB and ns.QuestDB.GetDropChance
	local series, prior = {}, entry.before or 0
	local hits, streak, longest = 0, 0, 0
	local expected = getChance and 0
	for i, sample in ipairs(entry.history) do
		local drop = sample[2] > prior
		prior = sample[2]
		if drop then
			hits, streak = hits + 1, 0
		else
			streak = streak + 1
			longest = math.max(longest, streak)
		end
		if expected then
			local npc = npcOf(sample[3])
			local chance = npc and getChance(item, npc)
			-- A partial baseline would compare different sets of corpses.
			if type(chance) == "number" and chance > 0 and chance <= 100 then
				expected = expected + chance / 100
			else
				expected = nil
			end
		end
		series[i] = { drop = drop, expected = expected }
	end
	return series, hits, expected, longest
end

local function plotLoot(i, base, series, hits, expected)
	local step = WIDTH / #series
	local scale = HEIGHT / math.max(hits, expected or 0, 1)
	i = drawSegment(i, 0, base, WIDTH, 1, "textDim")
	if expected then
		local dot, left = 0, 0
		for n, point in ipairs(series) do
			local rightX = n * step
			-- Space dots in pixels even for very short or long histories.
			while dot <= rightX do
				local fraction = (dot - (rightX - step)) / step
				local value = left + fraction * (point.expected - left)
				i = drawSegment(i, dot, base + value * scale, 2, 2, "textDim")
				dot = dot + 4
			end
			left = point.expected
		end
	end
	local x, y, count = 0, base, 0
	for n, point in ipairs(series) do
		if point.drop then
			count = count + 1
			local nextX, nextY = n * step, base + count * scale
			i = drawStep(i, x, y, nextX, nextY)
			x, y = nextX, nextY
		end
	end
	return drawSegment(i, x, y, WIDTH - x, 1, "accent")
end

local function plotHistory(i, series, base)
	local step = WIDTH / #series
	local width = math.min(step - 1, 4)
	for n, point in ipairs(series) do
		local x = (n - 0.5) * step - width / 2
		i = drawSegment(i, x, base, width, point.drop and 8 or 2, point.drop and "accent" or "textDim")
	end
	return i
end

local function placeLabel(label, text, y, width)
	ns.Theme.Font(label, "small")
	label:SetTextColor(ns.Theme.Color("text"))
	label:ClearAllPoints()
	label:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", 0, y)
	label:SetText(text)
	label:SetWordWrap(true)
	label:SetWidth(math.max(1, math.min(width, label:GetUnboundedStringWidth())))
	label:Show()
	return label:GetStringHeight()
end

local function plot(parent, maxWidth, entry, item)
	if not chart then
		chart = CreateFrame("Frame", nil, parent)
		chart:EnableMouse(false)
		lootLabel = chart:CreateFontString(nil, "OVERLAY")
		historyLabel = chart:CreateFontString(nil, "OVERLAY")
		segments = {}
	end
	local nextSegment, height, width = 1, 0, WIDTH + 2
	local yield = killYield(entry)
	if yield then
		if not killLabel then killLabel = chart:CreateFontString(nil, "OVERLAY") end
		local labelY = HEIGHT + 6
		height = labelY + placeLabel(killLabel, L["Items by observed kill"], labelY, maxWidth)
		width = math.max(width, killLabel:GetWidth())
		nextSegment = plotCumulative(nextSegment, 0, yield.history, yield.items, yield.before, yield.history[1][1] - 1)
	elseif killLabel then
		killLabel:Hide()
	end
	if entry.samples > 0 then
		local series, hits, expected, longest = lootSeries(entry, item)
		local historyY = height + 13 + (yield and 6 or 0)
		local historyH = placeLabel(historyLabel, L["Drop history · longest miss streak: %d"]:format(longest), historyY, maxWidth)
		local lootY = historyY + historyH + 2
		local label = expected and L["Loots with drops: %d observed · %.1f expected"]:format(hits, expected)
			or L["Loots with drops: %d observed"]:format(hits)
		local labelY = lootY + HEIGHT + 6
		local labelH = placeLabel(lootLabel, label, labelY, maxWidth)
		height = labelY + labelH
		width = math.max(width, lootLabel:GetWidth(), historyLabel:GetWidth())
		nextSegment = plotLoot(nextSegment, lootY, series, hits, expected)
		nextSegment = plotHistory(nextSegment, series, historyY - 13)
	else
		lootLabel:Hide()
		historyLabel:Hide()
	end
	local collection = entry.collected or (entry.samples > 0 and entry)
	if collection then
		local history = collection.history
		local timeY = height > 0 and height + 6 or 0
		nextSegment = plotCumulative(nextSegment, timeY, history, collection.total, collection.before, history[1][1])
		local labelY = timeY + HEIGHT + 6
		if not timeLabel then timeLabel = chart:CreateFontString(nil, "OVERLAY") end
		local label = entry.collected and L["Items over time"] or L["Drops over time"]
		height = labelY + placeLabel(timeLabel, label, labelY, maxWidth)
		width = math.max(width, timeLabel:GetWidth())
	elseif timeLabel then
		timeLabel:Hide()
	end
	chart:SetSize(width, height + 4)
	for i = nextSegment, #segments do segments[i]:Hide() end
	return chart
end

function Drops.Tooltip(lines, info, names, infos)
	if not QoL.On("targetDropStats") then return end
	local chartInfo = info
	local entry = stats(chartInfo)
	local summaryItem
	if names and #names > 1 then
		for _, name in ipairs(names) do
			local target = infos[name]
			local rate = tooltipRate(target)
			if rate then lines[#lines + 1] = { left = name, right = rate } end
			if not entry or entry.samples == 0 then
				local candidate = stats(target)
				if candidate and (not entry or candidate.samples > 0) then
					chartInfo, entry, summaryItem = target, candidate, target.item
				end
			end
		end
	else
		local rate = tooltipRate(info)
		if rate then lines[#lines + 1] = L["Confirmed (this mob): %s"]:format(rate) end
	end
	if not entry then return end
	local yield = killYield(entry)
	if entry.partyKills and not yield then
		local count = summaryItem and L["Party kills observed for %s: %d"]:format(summaryItem, entry.partyKills)
			or L["Party kills observed: %d"]:format(entry.partyKills)
		lines[#lines + 1] = count
	end
	if yield then
		local hits, samples = runRate(yield)
		local label = samples < yield.kills and L["Recent run (all mobs): %s"] or L["Your run (all mobs): %s"]
		lines[#lines + 1] = label:format(rateText(hits, samples))
		if hits > 0 then
			local kills = math.floor(samples / hits + 0.5)
			lines[#lines + 1] = kills == 1 and L["Next drop: ~1 more kill on average"]
				or L["Next drop: ~%d more kills on average"]:format(kills)
		end
	end
	local function content(parent, width) return plot(parent, width, entry, chartInfo.dropGoal.item) end
	if entry.samples > 0 then
		-- Pool successful corpses across the objective.
		local overall = rateText(corpseHits(entry), entry.samples)
		local summary = summaryItem and L["Confirmed for %s (all mobs): %s"]:format(summaryItem, overall)
			or L["Confirmed (all mobs): %s"]:format(overall)
		lines[#lines + 1] = summary
	end
	local collection = entry.collected or (entry.samples > 0 and entry)
	if collection then
		local history = collection.history
		local span = history[#history][1] - history[1][1]
		local label = entry.collected and L["Items collected: %d · %d s"] or L["Cumulative drops · %d items · %d s"]
		lines[#lines + 1] = label:format(collection.total, span)
	end
	return (yield or collection) and content or nil
end
