-- The quest room's hand-in guides (carried/log and carried/quest:<quest id> and carried/<map>).
-- Rebuilt in their existing tabs on quest changes, without selecting them.
local ns = Polestar
local L, Lookup = ns.L, ns.Lookup
local Handins = ns.Handins

local KIND, ID = "carried", "log"
local plans, pending = {}, false

local function signature(ids) return table.concat(ids, ",") end

local function plannerId(guideId)
	local kind, id = Lookup.ParseGuideId(guideId)
	if kind == KIND then return id end
end

local function openGuides()
	local E = ns.Engine
	return E and E.TabIds and E.TabIds() or {}
end

local function note(title, text)
	return { title = title, goals = { { t = "note", text = text } } }
end

local function questTitle(id)
	local rec = ns.Codex.Quest(id)
	return ns.Compat.GetQuestTitle(id) or (rec and rec.title) or (L["Quest"] .. " " .. id)
end

local function guideTitle(quest, zone)
	if zone then
		local name = ns.Compat.MapName(zone)
		return name and L["Hand in quests in %s"]:format(name) or L["Hand in quests in this zone"]
	end
	return quest and questTitle(quest) or L["Hand in your finished quests"]
end

local function currentInstance()
	local D, C = ns.Dungeons, ns.Compat
	if not (D and D.ForMap and C and C.IsInInstance and C.GetInstanceMapID) then return nil end
	if not C.IsInInstance() then return nil end
	return D.ForMap(C.GetInstanceMapID())
end

local function enderInstance(at)
	local X = ns.Codex
	if not (at and X) then return nil end
	if at.npc and X.Npc then
		local r = X.Npc(at.npc)
		if r and r.instance then return r.instance end
	end
	if at.object and X.Object then
		local r = X.Object(at.object)
		if r and r.instance then return r.instance end
	end
	return nil
end

local function collect(ids, quest, zone)
	local here = currentInstance()
	local p = { title = guideTitle(quest, zone), signature = signature(ids), instance = here, stops = {}, inside = {}, unplaced = {}, anywhere = {}, from = ns.PlayerPoint() }
	local byKey = {}
	for _, id in ipairs(ids) do
		-- How it is done beyond its objectives (the Codex's `how`, our public
		-- words: Find the Gems' phial, #5239), the note of its turn-in.
		local rec = ns.Codex.Quest(id)
		local how = rec and type(rec.how) == "string" and rec.how ~= "" and rec.how or nil
		local q = { id = id, title = quest and p.title or questTitle(id), how = how }
		-- Recipient selection is cheap; transport-aware ordering is refined
		-- across frames after the guide opens. Other-faction fallbacks are not
		-- hand-in destinations for this character.
		local at = ns.RoutePlan.Ender(id, zone)
		if at and at.anywhere then
			-- Called up where the player stands (an item's): a step first, no travel.
			p.anywhere[#p.anywhere + 1] = { at = at, quests = { q } }
		elseif at then
			local inst = enderInstance(at)
			if not quest and (at.inside or inst) and (not here or inst ~= here) then
				-- #5670: "Hand in your finished quests" skips turn-ins inside dungeons
				-- unless the player is already in that dungeon; single-quest guides
				-- (carried/<quest id>) still show the entrance when asked directly.
				p.inside[#p.inside + 1] = { quest = q, at = at }
			else
				local key = table.concat({ at.npc and "npc" or "object", at.npc or at.object, at.map, at.x, at.y, at.f or "l" }, ":")
				local stop = byKey[key]
				if not stop then
					stop = { key = key, at = at, inP = at, outP = at, deps = {}, quests = {} }
					byKey[key], p.stops[#p.stops + 1] = stop, stop
				end
				stop.quests[#stop.quests + 1] = q
			end
		elseif not zone then
			p.unplaced[#p.unplaced + 1] = q
		end
	end
	p.order = ns.HandinRoute.Order(p.stops, p.from)
	-- A single destination needs no travel-order refinement.
	p.refining = not quest and p.from ~= nil and #p.stops > 0 and ns.Nav and ns.Nav.EstimateTravelCooperative ~= nil
	return p
end

-- A note line and what follows it, either may be nil.
local function join(a, b)
	if a and b then return a .. " " .. b end
	return a or b
end

local function render(p, quest, zone)
	local steps = {}
	-- An ender an item calls up (RoutePlan.Ender's `anywhere`): use it where
	-- you stand, then hand the quest in, no waypoint.
	for _, s in ipairs(p.anywhere) do
		local at, q = s.at, s.quests[1]
		local itemName = ns.Codex.Name("item", at.item) or (L["Item"] .. " " .. at.item)
		local g = { t = "turnin", quest = q.id, title = q.title, currentLog = true, note = q.how }
		if at.npc then g.npc, g.npcName = at.npc, at.name else g.object, g.objName = at.object, at.name end
		steps[#steps + 1] = { title = at.name or L["Quest giver"], note = string.format(L["Use %s where you stand, then hand the quest in."], itemName),
			goals = { { t = "use", item = at.item, itemName = itemName, anywhere = true }, g } }
	end
	for _, i in ipairs(p.order) do
		local s = p.stops[i]
		local at, goals = s.at, {}
		-- The waypoint is the entrance; each goal keeps the inside hint even
		-- when the player hides the step's tips.
		local hint = at.inside and string.format(L["%s: inside %s."], at.name or "?", at.zone or "?") or nil
		for _, q in ipairs(s.quests) do
			local g = { t = "turnin", quest = q.id, title = q.title, currentLog = true, map = at.map, x = at.x, y = at.y, f = at.f, z = at.z }
			g.note = join(hint, q.how)
			if at.npc then g.npc, g.npcName = at.npc, at.name else g.object, g.objName = at.object, at.name end
			goals[#goals + 1] = g
		end
		if p.uncertain and p.uncertain[i] then
			local warning = L["Travel time to this hand-in is unknown. Its location is still shown."]
			hint = hint and (hint .. " " .. warning) or warning
		end
		steps[#steps + 1] = { title = at.name or L["Quest giver"], goals = goals, note = hint }
	end
	local unplaced = {}
	for _, q in ipairs(p.unplaced) do
		-- These are still live quest-log attempts. A generic task could retain
		-- its check-off when the same repeatable is accepted again immediately.
		unplaced[#unplaced + 1] = { t = "turnin", quest = q.id, title = q.title, currentLog = true,
			note = join((L["Where it is turned in is not known: %s"]):format(ns.Quoted(q.title)), q.how) }
	end
	if #unplaced > 0 then
		steps[#steps + 1] = { title = L["Hand-ins without a known location"], goals = unplaced,
			note = #p.stops == 0 and L["None of these has a known place to hand it in."] or nil }
	end
	if #p.inside > 0 then
		local target = steps[#steps]
		if not target then
			target = { title = p.title, goals = {} }
			steps[1] = target
		end
		for _, item in ipairs(p.inside) do
			local q, at = item.quest, item.at
			local text = string.format(L["Turned in inside the dungeon: %s."], ns.Quoted(q.title))
			if at.name and at.zone then text = join(text, string.format(L["%s: inside %s."], at.name, at.zone)) end
			target.goals[#target.goals + 1] = { t = "note", text = join(text, q.how) }
		end
	end
	if #steps == 0 then steps[1] = note(p.title, zone and L["No ready quests with a known hand-in location in this zone."] or Handins.NotReady(quest)) end
	if p.refining then
		local warning = L["Refining the travel order. Travel times are estimates."]
		steps[1].note = steps[1].note and (steps[1].note .. " " .. warning) or warning
	end
	if p.partial then
		local warning = L["Travel estimates are incomplete. The order uses the estimates available and approximate distances."]
		steps[1].note = steps[1].note and (steps[1].note .. " " .. warning) or warning
	end
	return { title = p.title, steps = steps, zone = zone, zoneName = zone and ns.Compat.MapName(zone), followsLog = true }
end

local function routeId(quest, zone)
	return zone or (quest and "quest:" .. quest) or ID
end

local function same(plan, ids)
	return plan and not plan.cancelled and plan.signature == signature(ids) and plan.instance == currentInstance()
end

local function routeQuest(id)
	return type(id) == "string" and tonumber(id:match("^quest:(%d+)$")) or nil
end

function Handins.BuildGuide(quest, zone)
	if not ns.IsLoggedIn() then
		local title = guideTitle(quest, zone)
		return { title = title, zone = zone, zoneName = zone and ns.Compat.MapName(zone),
			steps = { note(title, L["Waiting for your quest log."]) } }
	end
	local id, ids = routeId(quest, zone), Handins.Ready(quest)
	local plan = plans[id]
	if not same(plan, ids) then
		plan = collect(ids, quest, zone)
		plans[id] = plan
	end
	return render(plan, quest, zone)
end

local function publish(id)
	local def, reason = Lookup.BuildGuide(KIND, id)
	if not def then return nil, reason end
	local ok, err = ns.RegisterGuide(def)
	if ok then ns.Fire("PACKS_CHANGED") end
	return ok, err
end

local function refine(id)
	local plan = plans[id]
	if not (plan and plan.refining and not plan.started) then return end
	plan.started = true
	local gid = Lookup.GuideId(KIND, id)
	ns.HandinRoute.Refine(plan.stops, plan.from, function()
		if plans[id] ~= plan or not openGuides()[gid] then return false end
		-- Quest updates can change and revert before the refresh debounce.
		-- Remember cancellation so that the next refresh restarts the job.
		if not same(plan, Handins.Ready()) then plan.cancelled = true; return false end
		return true
	end, function(order, uncertain, partial)
		plan.order, plan.uncertain, plan.refining, plan.partial = order or plan.order, uncertain, false, partial
		publish(id)
	end)
end

function Handins.Refresh(force)
	if not ns.IsLoggedIn() then return end
	for guideId in pairs(openGuides()) do
		local id = plannerId(guideId)
		if id then
			local ids = Handins.Ready(routeQuest(id))
			local plan = plans[id]
			if force or not same(plan, ids) then
				plans[id] = nil
				if publish(id) then refine(id) end
			end
		end
	end
end

local function soon()
	if pending or not ns.IsLoggedIn() then return end
	for guideId in pairs(openGuides()) do
		if plannerId(guideId) then
			pending = true
			ns.After(0.5, function()
				pending = false
				Handins.Refresh()
			end)
			return
		end
	end
end

function Handins.Start(quest, zone)
	if not zone and #Handins.Ready(quest) == 0 then
		ns.Print(Handins.NotReady(quest))
		return nil, "nothing"
	end
	local id = routeId(quest, zone)
	plans[id] = nil
	local gid, reason = Lookup.Guide(KIND, id)
	if gid then
		refine(id)
		ns.Fire("SHOW_FRAME")
	elseif reason == "tabs" then
		ns.Print(L["Could not open a new tab."])
	elseif reason == "combat" then
		ns.Print(L["Wait until combat ends to load the quest data."])
	else
		ns.Print(L["The hand-in guide could not load. Check that the Polestar_Codex addon is installed and enabled."])
	end
	return gid, reason
end

ns.OnLogin(soon)
ns.RegisterEvent("QUEST_LOG_UPDATE", soon)
ns.RegisterEvent("QUEST_REMOVED", soon)
ns.RegisterEvent("QUEST_ACCEPTED", soon)
ns.RegisterEvent("QUEST_TURNED_IN", soon)
ns.On("GUIDE_CHANGED", function()
	local open = openGuides()
	for id in pairs(plans) do if not open[Lookup.GuideId(KIND, id)] then plans[id] = nil end end
	soon()
end)
ns.On("TAB_CLOSED", function(guideId)
	local id = plannerId(guideId)
	if id then plans[id] = nil end
end)
ns.RegisterEvent("PLAYER_ENTERING_WORLD", function()
	local here = currentInstance()
	for id, plan in pairs(plans) do
		if not plan.from or plan.instance ~= here then plans[id] = nil end
	end
	soon()
end)
