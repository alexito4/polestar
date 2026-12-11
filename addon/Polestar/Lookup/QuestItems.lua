-- Quest Room's bag review. It reads bags, quest records and vendor prices.
-- The selection opens a lookup guide using the same quest steps as Lookup.
local ADDON, ns = ...
local L, C, Q, Lookup = ns.L, ns.Compat, ns.QuestDB, ns.Lookup
local Bag = {}
ns.QuestBag = Bag

local KIND = "bagquests"
local plans = {}
local priority = { ready = 1, finish = 2, start = 3, leftover = 4, keep = 5, unknown = 6 }

local function readyQuests()
	local ready = {}
	for _, id in ipairs(ns.Handins.Ready()) do ready[id] = true end
	return ready
end

local function isStarter(item, record)
	for _, id in ipairs(record and record.start and record.start.item or {}) do
		if id == item then return true end
	end
	return false
end

local function questTitle(q)
	return C.GetQuestTitle(q) or Q.GetQuestTitle(q) or L["Quest"] .. " " .. q
end

local function describe(row, ready, player)
	local keep, quests, seen = false, {}, {}
	local function add(q)
		if type(q) ~= "number" or seen[q] then return end
		seen[q] = true
		local rec = Q.GetQuest(q)
		row.starter = row.starter or isStarter(row.id, rec)
		local status, reason
		if C.IsOnQuest(q) then
			if not C.IsQuestFailed(q) then status = ready[q] and "ready" or "finish" end
		elseif not C.IsQuestCompleted(q) then
			local ok, why = Q.CheckAvailable(q, player, C.IsQuestCompleted, C.IsOnQuest, { lowLevel = true })
			if ok or why == "prerequisite" or (why == "unknown" and row.starters[q]) then status = "start" end
			if why == "level" then reason = L["Requires level %d"]:format(rec.minLevel) end
		end
		quests[#quests + 1] = { id = q, title = questTitle(q), status = status, reason = reason }
		if status then row.actions[#row.actions + 1] = q end
		local repeatable = C_QuestLog and C_QuestLog.IsRepeatableQuest
		keep = keep or C.IsOnQuest(q) or reason ~= nil or (repeatable and repeatable(q) == true)
	end
	for _, q in ipairs(row.linked or {}) do add(q) end
	for q in pairs(row.starters) do add(q) end
	for _, o in ipairs(Q.ObjectivesForItem(row.id) or {}) do add(o.q) end
	table.sort(quests, function(a, b)
		local pa, pb = priority[a.status] or 9, priority[b.status] or 9
		if pa == pb then return a.id < b.id end
		return pa < pb
	end)
	row.quests = quests
	local marked = ns.QoL.Kept(row.id)
	local top = quests[1]
	if top and top.status then
		row.status = top.status
		if top.status == "ready" then row.recipient = ns.RoutePlan.Ender(top.id) end
	elseif marked or keep or row.starter or (Q.IsRunning() and Q.IsItemNeeded(row.id)) then
		row.status = "keep"
	elseif Q.IsObsoleteQuestItem(row.id) then
		row.status = "leftover"
	else
		row.status = "unknown"
	end
	return row
end

-- One row per distinct item in the carried bags. The quest link index is
-- built across frames; until it is ready, an absent link proves nothing.
function Bag.Rows()
	local client = ns.QoL.Client
	local running = Q.IsRunning()
	local byId, rows, loading = {}, {}, false
	for bag = 0, client.NumBags() do
		for slot = 1, client.NumSlots(bag) do
			local info = client.SlotInfo(bag, slot)
			local id = info and C.Readable(info.itemID)
			if type(id) == "number" then
				local row = byId[id]
				if not row then
					row = { id = id, count = 0, starters = {}, slots = {}, actions = {} }
					row.relevant = client.ItemClass(id) == client.CLASS_QUEST
						or (running and Q.IsItemNeeded(id))
					byId[id] = row
				end
				local starter = client.SlotStartsQuest(bag, slot)
				if starter then row.starter, row.starters[starter] = true, true end
				row.relevant = row.relevant or starter or client.SlotQuest(bag, slot)
				local count = C.Readable(info.stackCount) or 1
				row.count = row.count + count
				row.slots[#row.slots + 1] = { bag = bag, slot = slot, count = count, noValue = info.hasNoValue == true }
			end
		end
	end
	if not next(byId) then return rows, loading end
	local ready, player = readyQuests(), Q.PlayerContext(C.GetPlayerInfo())
	for id, row in pairs(byId) do
		if row.relevant then
			local built
			if running then row.linked, built = Q.ItemQuests(id) end
			loading = loading or built == false
			row.name = C.GetItemName(id)
			if not row.name then C.RequestItem(id); row.name = L["Item %d"]:format(id) end
			describe(row, ready, player)
			if row.status == "leftover" then
				local total = 0
				for _, slot in ipairs(row.slots) do
					local price = slot.noValue and 0 or client.SlotSellPrice(slot.bag, slot.slot, id, slot.count)
					if type(price) ~= "number" then total = nil; break end
					total = total + price * slot.count
				end
				row.vendor = total
			end
			rows[#rows + 1] = row
		end
	end
	table.sort(rows, function(a, b)
		if a.status ~= b.status then return priority[a.status] < priority[b.status] end
		if a.name ~= b.name then return a.name < b.name end
		return a.id < b.id
	end)
	return rows, loading
end

local TITLE = L["Finish quests from your bags"]
local function note(text)
	return { title = TITLE, goals = { { t = "note", text = text } } }
end

local function handIn(q)
	local title, to = questTitle(q), ns.RoutePlan.Ender(q)
	local goal = { t = "turnin", quest = q, title = title, currentLog = true }
	if to then
		goal.map, goal.x, goal.y, goal.f, goal.z = to.map, to.x, to.y, to.f, to.z
		if to.npc then goal.npc, goal.npcName = to.npc, to.name else goal.object, goal.objName = to.object, to.name end
		if to.inside then goal.note = L["%s: inside %s."]:format(to.name or title, to.zone or "?") end
	else
		goal.note = L["Where it is turned in is not known"]
	end
	return { title = to and to.name or title, goals = { goal } }, to
end

local function routeSteps(stops, order, missing, anywhere)
	local steps = {}
	for _, step in ipairs(anywhere) do steps[#steps + 1] = step end
	for _, i in ipairs(order) do
		for _, step in ipairs(stops[i].steps) do steps[#steps + 1] = step end
	end
	if #missing > 0 then steps[#steps + 1] = note(L["No route data for %s. Check these quests manually."]:format(table.concat(missing, ", "))) end
	if #steps == 0 then steps[1] = note(L["No quests from this selection remain."]) end
	return steps
end

local function build(id)
	if not ns.IsLoggedIn() then return { title = TITLE, steps = { note(L["Waiting for your quest log."]) } } end
	local route = ns.RoutePlan
	local ready, player, from = readyQuests(), Lookup.PlayerInfo(), ns.PlayerPoint()
	local seen, missing, nextHandin, work, stops, byRecipient = {}, {}, {}, {}, {}, {}
	local anywhere = {}
	for part in tostring(id):gmatch("[^-]+") do
		local kind, raw = part:match("^([la])(%d+)$")
		if not kind then return nil, "unknown" end
		local q = tonumber(raw)
		local held = C.IsOnQuest(q)
		if held and ready[q] then
			nextHandin[#nextHandin + 1] = q
		elseif held or (kind == "a" and not C.IsQuestCompleted(q)) then
			work[#work + 1] = { quest = q, held = held }
		end
	end
	for _, q in ipairs(nextHandin) do
		if not seen[q] then
			local step, at = handIn(q)
			if at and at.anywhere then
				local itemName = ns.Codex.Name("item", at.item) or (L["Item"] .. " " .. at.item)
				table.insert(step.goals, 1, { t = "use", item = at.item, itemName = itemName, anywhere = true })
				anywhere[#anywhere + 1] = step
				seen[q] = 0 -- Already in the route before travel starts.
			else
				local key = at and route.RecipientKey(at)
				local i = key and byRecipient[key]
				if i then
					local goals = stops[i].steps[1].goals
					goals[#goals + 1] = step.goals[1]
				else
					i = #stops + 1
					stops[i] = { inP = at, outP = at, deps = {}, steps = { step } }
					if key then byRecipient[key] = i end
				end
				seen[q] = i
			end
		end
	end
	for _, task in ipairs(work) do
		if not seen[task.quest] then
			local group = Lookup.QuestItemSteps(task.quest, player, from, task.held)
			if group then
				-- Keep the chain in its authored order. A quest another group
				-- already owns becomes a dependency of this stop.
				local i, deps, groupSteps, first, last = #stops + 1, {}, {}, nil, nil
				for _, step in ipairs(group) do
					local turnin = step.goals[#step.goals]
					local q = turnin and turnin.quest
					local dep = q and seen[q]
					if not dep then
						groupSteps[#groupSteps + 1] = step
						if q then seen[q] = i end
						for _, goal in ipairs(step.goals) do
							if goal.map and goal.x and goal.y and not goal.optional then first, last = first or goal, goal end
						end
					elseif dep ~= i and dep ~= 0 then
						deps[#deps + 1] = dep
					end
				end
				stops[i] = { inP = first, outP = last, deps = deps, steps = groupSteps }
			else
				missing[#missing + 1] = questTitle(task.quest)
			end
		end
	end
	local order = route.OrderStops(stops, from)
	plans[id] = { stops = stops, from = from, missing = missing, anywhere = anywhere }
	return { title = TITLE, steps = routeSteps(stops, order, missing, anywhere) }
end

Lookup.RegisterPlanner(KIND, build)

local function refine(id, gid)
	local plan, E = plans[id], ns.Engine
	plans[id] = nil
	if not (plan and plan.from and #plan.stops > 1 and ns.Nav and ns.Nav.EstimateTravelCooperative) then return end
	for _, stop in ipairs(plan.stops) do if not stop.inP then return end end
	if not ns.HandinRoute then ns.Data.Pack("Polestar_FreeMode") end
	if not ns.HandinRoute then return end
	-- The provisional order is immediately usable. Refine while its initial
	-- state is still current, so taking or handing in a quest mid-plan cannot
	-- publish a route from before that change.
	local guide, first, attempt = ns.Guides.Get(gid), nil, {}
	for _, t in ipairs(E.TabLiveSteps()) do if t.guide == guide then first = t.live; break end end
	if not first then return end
	for part in id:gmatch("[^-]+") do
		local q = tonumber(part:sub(2))
		attempt[q] = { C.IsOnQuest(q), C.IsQuestReadyForTurnIn(q), C.IsQuestCompleted(q) }
	end
	ns.HandinRoute.Refine(plan.stops, plan.from, function()
		if ns.Guides.Get(gid) ~= guide then return false end
		for q, state in pairs(attempt) do
			if C.IsOnQuest(q) ~= state[1] or C.IsQuestReadyForTurnIn(q) ~= state[2] or C.IsQuestCompleted(q) ~= state[3] then return false end
		end
		for _, t in ipairs(E.TabLiveSteps()) do if t.guide == guide then return t.live == first end end
		return false
	end, function(order)
		E.ReplaceSteps(gid, routeSteps(plan.stops, order, plan.missing, plan.anywhere))
	end)
end

function Bag.Start(selected)
	local rows, seen, ids = Bag.Rows(), {}, {}
	for _, row in ipairs(rows) do
		if selected[row.id] then
			for _, q in ipairs(row.actions) do
				if not seen[q] then
					seen[q] = true
					ids[#ids + 1] = (C.IsOnQuest(q) and "l" or "a") .. q
				end
			end
		end
	end
	if #ids == 0 then return nil, "nothing" end
	table.sort(ids)
	local id = table.concat(ids, "-")
	local gid, why = Lookup.Guide(KIND, id)
	if gid then
		refine(id, gid)
		ns.Fire("SHOW_FRAME")
	else
		plans[id] = nil
	end
	return gid, why
end

-- The saved tab is registered before login, when the live log is absent.
-- Replace its waiting step afterwards without selecting the tab.
ns.OnLogin(function()
	ns.After(0, function()
		local E = ns.Engine
		if not (E and E.TabIds) then return end
		local rebuilt = {}
		for gid in pairs(E.TabIds()) do
			local kind, id = Lookup.ParseGuideId(gid)
			if kind == KIND then
				local def = Lookup.BuildGuide(kind, id)
				if def and ns.RegisterGuide(def) then rebuilt[id] = gid end
			end
		end
		if next(rebuilt) then
			ns.Fire("PACKS_CHANGED")
			for id, gid in pairs(rebuilt) do refine(id, gid) end
		end
	end)
end)
