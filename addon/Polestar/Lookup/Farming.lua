-- Curated Forever farming methods. Both Lookup entry points use these item IDs
-- and the same route records. Map points use the Era frame of each UI map.
local _, ns = ...
local L = ns.L
local Farming = {}
ns.Farming = Farming

-- Keep the routes usable with the optional guide pack disabled. These
-- frames are the corresponding rows of forever-db/data/ui_map.jsonl.
ns.RegisterMapFrames({ era = {
	[1417] = { c = 0, left = -866.667, right = -4466.667, top = -133.333, bottom = -2533.333 },
	[1432] = { c = 0, left = -1993.75, right = -4752.083, top = -4487.5, bottom = -6327.083 },
	[1437] = { c = 0, left = -389.583, right = -4525, top = -2147.917, bottom = -4904.167 },
	[1446] = { c = 1, left = -218.75, right = -7118.75, top = -5875, bottom = -10475 },
	[1448] = { c = 1, left = 1641.667, right = -4108.333, top = 7133.333, bottom = 3300 },
	[1452] = { c = 1, left = -316.667, right = -7416.667, top = 8533.333, bottom = 3800 },
} })

local routes = {
	-- Dwarf 01-dun-morogh, "Linen for John Turner". Both points and drops
	-- are also backed by the Forever DB (Stonesplinter Troggs/Scouts).
	[2589] = {
		map = 1432, zone = "Loch Modan", camp = L["Stonesplinter Valley"],
		mobs = L["Stonesplinter Troggs and Scouts"], levels = "11–12",
		warning = L["Stay north of Headsplitter's patrol."],
		points = { {29.57, 72.89}, {32.37, 72.36} },
	},
	-- Alliance 06-wetlands, "Mosshide gnolls". Forever DB drops 1010/1011.
	[2592] = {
		map = 1437, zone = "Wetlands", camp = L["Mosshide camps"],
		mobs = L["Mosshide Fenrunners and Trappers"], levels = "22–24",
		points = { {45.34, 32.49}, {43.56, 34.58} },
	},
	-- Alliance 05-arathi-highlands, "Northfold Manor". Outdoor spawn
	-- coordinates for 2586/2589 projected with Forever DB ui_map 1417.
	[4306] = {
		map = 1417, zone = "Arathi Highlands", camp = L["Northfold Manor"],
		mobs = L["Syndicate Highwaymen and Mercenaries"], levels = "30–32",
		warning = L["Highwaymen can be stealthed."],
		points = { {31.77, 32.99}, {34.69, 29.88}, {32.47, 26.76}, {30.37, 28.86} },
	},
	-- Alliance 40-50/07-un-goro-crater, "Dunemaul Compound". Use the
	-- outdoor groups north of the cave, from Forever DB ui_map 1446.
	[4338] = {
		map = 1446, zone = "Tanaris", camp = L["Dunemaul Compound"],
		mobs = L["Dunemaul Enforcers and Brutes"], levels = "45–48",
		warning = L["Stay outside Gor'marok's cave."],
		points = { {37.94, 59.18}, {40.21, 58.02}, {42.55, 55.91}, {38.36, 54.49} },
	},
	-- Alliance 03-winterspring, "Frostfire Hot Springs". Use the western
	-- camp spawns of 7440, 7441 and 7442, away from the cave.
	[14047] = {
		map = 1452, zone = "Winterspring", camp = L["Frostfire Hot Springs"],
		mobs = L["Winterfall Pathfinders, Totemics and Den Watchers"], levels = "53–56",
		points = { {33.36, 37.72}, {31.43, 36.3}, {30.34, 36.33}, {29.71, 37}, {32.41, 37.65} },
	},
	-- Alliance 02-felwood, "Jadefire Run". Forever DB drops and spawns
	-- of 7107, 7108 and 7111 in the north-west valley.
	[14256] = {
		map = 1448, zone = "Felwood", camp = L["Jadefire Run"],
		mobs = L["Jadefire Tricksters, Betrayers and Hellcallers"], levels = "52–54",
		warning = L["Watch for Xavaric at the far end of the valley."],
		points = { {39.24, 22.27}, {41.02, 20.41}, {42.68, 17.98}, {43.08, 15.61} },
	},
}

local cloth = {
	{2589, "Linen Cloth"}, {2592, "Wool Cloth"}, {4306, "Silk Cloth"},
	{4338, "Mageweave Cloth"}, {14047, "Runecloth"}, {14256, "Felcloth"},
}

local clothNames = {}
for _, entry in ipairs(cloth) do clothNames[entry[1]] = entry[2] end

local enchanting = {
	{ label = L["Dusts"], ids = {10940, 11083, 11137, 11176, 16204} },
	{ label = L["Essences"], ids = {10938, 10939, 10998, 11082, 11134, 11135, 11174, 11175, 16202, 16203} },
	{ label = L["Shards"], ids = {10978, 11084, 11138, 11139, 11177, 11178, 14343, 14344, 22448} },
}
local equipment = {}
for group, section in ipairs(enchanting) do
	for _, id in ipairs(section.ids) do equipment[id] = group end
end

-- Use the shipped Forever gathering areas as the source of truth. Paired
-- guides supply material-specific areas missing from the skill-only guides.
local gatherGroups = {
	{ label = L["Mining"], line = 186, guides = { "mining", "mining-blacksmithing", "mining-engineering", "herbalism-mining" } },
	{ label = L["Herbalism"], line = 182, guides = { "herbalism", "herbalism-alchemy", "herbalism-mining" } },
	{ label = L["Skinning"], line = 393, guides = { "skinning-leatherworking", "leatherworking" } },
	{ label = L["Fishing"], line = 356, guides = { "fishing", "fishing-cooking" } },
}
local gathering
local function clearGathering() gathering = nil end
ns.On("GUIDES_REGISTERED", clearGathering)
ns.On("PACKS_CHANGED", clearGathering)

-- Paired Mining and Herbalism areas share their item list. Attribute only
-- nodes that give the selected item, and use that node's actual skill rank.
local function nodeRank(kinds, line, id, names)
	local rank
	for name in tostring(names or ""):gmatch("[^,]+") do
		local node = kinds[line] and kinds[line][name]
		if node then
			for _, item in ipairs(node.items) do
				if item == id then rank = math.min(rank or node.skill, node.skill) end
			end
		end
	end
	return rank
end

local function rememberArea(index, group, id, goal, step, c, skill)
	group.ids[id] = true
	local areas = index[id]
	if not areas then areas = {}; index[id] = areas end
	areas[#areas + 1] = {
		area = c, only = step.only, goalOnly = goal.only, line = group.line,
		level = type(c.lvl) == "table" and c.lvl.min or c.lvl or 1,
		rank = math.max(skill or 1, tonumber(c.skill) or (goal.gather and goal.gather.rank) or 1),
	}
end

local function gatherIndex()
	if gathering then return gathering end
	gathering = {}
	local kinds = { [182] = {}, [186] = {} }
	local nodes = ns.Nav.nodes
	for _, k in ipairs(nodes.Kinds()) do
		if kinds[k.line] then kinds[k.line][k.name] = k end
	end
	local sites = nodes.ItemSites()
	for _, group in ipairs(gatherGroups) do
		group.ids = {}
		for _, name in ipairs(group.guides) do
			local g = ns.Guides.Get("forever/professions/" .. name)
			for _, step in ipairs(g and ns.Guides.ReadSteps(g) or {}) do
				for _, goal in ipairs(step.goals) do
					local line = type(goal.gather) == "table" and goal.gather.skillLine or goal.skillLine or goal.skill
					if line == group.line and ns.Engine.IsAreaGoal(goal) then
						for _, c in ipairs(goal.candidates) do
							if c.poly and c.area and c.map and c.x and c.y and (line ~= 356 or c.stands) then
								for token in tostring(c.items or goal.item or ""):gmatch("%d+") do
									local id = tonumber(token)
									local skill = nodeRank(kinds, line, id, c.nodes)
									if not kinds[line] or skill then
										rememberArea(gathering, group, id, goal, step, c, skill)
									end
								end
							end
						end
					end
				end
			end
		end
		-- Use exact recorded node positions for materials without a named
		-- area in the guides. They are destinations, with no sweep implied.
		for id, list in pairs(sites[group.line] or {}) do
			if not group.ids[id] then
				for _, site in ipairs(list) do
					local low, _, danger = ns.Maps.GetZoneLevels(site.map)
					if low then
						local rows = gathering[id]
						if not rows then rows = {}; gathering[id] = rows end
						group.ids[id] = true
						rows[#rows + 1] = {
							node = site, line = group.line, rank = site.rank, level = danger or low,
						}
					end
				end
			end
		end
	end
	return gathering
end

-- Reagents from the profession guide and item levels from the Forever client
-- (tools/lib/professions/tailoring-item-levels.json). Convert bolts to cloth
-- so the Farm this action leads to the ingredient the player can gather.
local recipes = {
	{ item = 7058, name = "Crimson Silk Vest", level = 37, cloth = 4306,
		reagents = L["16 Silk Cloth, 2 Fine Thread, 2 Red Dye"] },
	{ item = 9999, name = "Black Mageweave Leggings", level = 41, cloth = 4338,
		reagents = L["10 Mageweave Cloth, 3 Silken Thread"] },
}

function Farming.Enabled()
	return ns.Get("lookup.enabled") and ns.Get("lookup.farming") and true or false
end

function Farming.HasGathering()
	return Farming.Enabled() and (#ns.Nav.nodes.Kinds() > 0 or ns.Guides.Get("forever/professions/fishing") ~= nil)
end

ns.On("SETTING_CHANGED", function(path)
	if path == "" or path == "lookup" or path == "lookup.enabled" or path == "lookup.farming" then
		local Nav = ns.Nav
		if not Farming.Enabled() and Nav and Nav.StopFarm then Nav.StopFarm() end
	end
end)

local function itemName(id, fallback)
	return ns.Compat.GetItemName(id) or ns.Names.Item(id) or fallback or ns.Codex.Name("item", id) or tostring(id)
end

function Farming.Browse(kind)
	local groups = {}
	if kind == "tailoring" then
		local items = {}
		for _, mat in ipairs(cloth) do
			items[#items + 1] = { kind = "item", id = mat[1], title = itemName(mat[1], mat[2]) }
		end
		groups[1] = { label = L["Cloth"], items = items }
	elseif kind == "enchanting" then
		for i, section in ipairs(enchanting) do
			local items = {}
			for _, id in ipairs(section.ids) do
				items[#items + 1] = { kind = "item", id = id, title = itemName(id, ns.QoL.DISENCHANT_NAMES[id]) }
			end
			groups[i] = { label = section.label, items = items }
		end
	elseif kind == "gathering" then
		gatherIndex()
		for _, group in ipairs(gatherGroups) do
			local items = {}
			for id in pairs(group.ids) do
				if Farming.HasMethods(id) then
					items[#items + 1] = { kind = "item", id = id, title = itemName(id) }
				end
			end
			table.sort(items, function(a, b)
				if a.title == b.title then return a.id < b.id end
				return a.title < b.title
			end)
			if #items > 0 then groups[#groups + 1] = { label = group.label, items = items } end
		end
	end
	return groups
end

local function routeSource(item, route)
	local zone = ns.Compat.GetMapName(route.map) or route.zone
	return {
		type = "farm", farm = route, farmItem = item, map = route.map, zone = zone,
		label = route.camp .. " · " .. zone, detail = route.mobs,
		facts = string.format(L["Levels %s · Non-elite mobs"], route.levels), warning = route.warning,
	}
end

local function areaForPlayer(route, player)
	return route.node ~= nil or ns.Guides.CandidateMatches(route.area, player)
		and ns.Guides.Matches(route.only, player) and ns.Guides.Matches(route.goalOnly, player)
end

function Farming.HasMethods(id)
	if not Farming.Enabled() then return false end
	if routes[id] or equipment[id] then return true end
	local areas = gatherIndex()[id]
	if not areas then return false end
	local player = ns.Compat.GetPlayerInfo()
	for _, route in ipairs(areas) do
		if areaForPlayer(route, player) then return true end
	end
	return false
end

local function areaProblem(route, player)
	if (player.level or 1) < route.level then return string.format(L["From character level %d"], route.level) end
	local C = ns.Compat
	if C.Supports("skill") and (C.GetSkillRank(route.line) or 0) < route.rank then
		return string.format(L["Requires %s %d"], L[ns.Lookup.ProfessionName(route.line)], route.rank)
	end
end

local function areaSources(id, areas)
	local out, seen = {}, {}
	local C, player = ns.Compat, ns.Compat.GetPlayerInfo()
	local pc, px, py = C.GetPlayerWorldPosition()
	for _, route in ipairs(areas) do
		if areaForPlayer(route, player) then
			local c = route.area or route.node
			local zone = C.MapName(c.map)
			local place = route.node and ns.Nav.nodes.KindName(c.kind) or ns.Engine.AreaPlace(c)
			if c.near and place ~= zone then place = string.format(L["Near %s"], place) end
			local why = areaProblem(route, player)
			local key = table.concat({ route.line, c.map, c.area or c.kind, c.near and "near" or "" }, ":")
			local mc, x, y = C.MapToWorld(c.map, c.x, c.y, c.f)
			local distance = pc and mc == pc and ((px - x)^2 + (py - y)^2) or math.huge
			if route.node and not zone then zone = tostring(c.map) end
			local row = {
				type = "farm", farm = route, farmItem = id, map = c.map, zone = zone,
				label = (not zone or place == zone) and place or place .. " · " .. zone,
				detail = string.format(L["%s · Skill %d"], L[ns.Lookup.ProfessionName(route.line)], route.rank),
				available = why == nil, whyText = why, distance = distance,
				facts = id == 19807 and L["During the Stranglethorn Fishing Extravaganza."] or nil,
				actionTip = route.node and L["Go to a known spawn."] or nil,
			}
			-- Guide tiers can draw several outlines around the same place.
			-- Keep the usable one with the most spawns, otherwise the lowest gate.
			local entry = seen[key]
			local old = entry and out[entry]
			local count = c.count or 0
			local oldCount = old and old.farm.area and old.farm.area.count or 0
			local better = not old or (row.available and not old.available)
				or (row.available and old.available and count > oldCount)
				or (not row.available and not old.available and (route.level < old.farm.level
					or (route.level == old.farm.level and route.rank < old.farm.rank)))
			if better then
				entry = entry or #out + 1
				seen[key], out[entry] = entry, row
			end
		end
	end
	table.sort(out, function(a, b)
		if a.available ~= b.available then return a.available end
		if a.distance ~= b.distance then return a.distance < b.distance end
		if a.label ~= b.label then return a.label < b.label end
		return a.farm.line < b.farm.line
	end)
	return out
end

-- Display the best general equipment type from the existing Forever bands.
-- Inferred pre-21 shard bands are omitted. Recipes use the exact loot table.
function Farming.Sources(id)
	if not Farming.HasMethods(id) then return nil end
	local route = routes[id]
	if route then return { routeSource(id, route) } end
	local group = equipment[id]
	if not group then
		local areas = areaSources(id, gatherIndex()[id])
		return #areas > 0 and areas or nil
	end
	local out = {}
	for _, recipe in ipairs(recipes) do
		for _, loot in ipairs(ns.QoL.DisenchantLoot(4, 2, recipe.level) or {}) do
			if loot[1] == id then
				local route = routes[recipe.cloth]
				local row = routeSource(recipe.cloth, route)
				row.label = string.format(L["Craft and disenchant %s"], itemName(recipe.item, recipe.name))
				row.detail = recipe.reagents
				row.facts = string.format(L["%d%% chance · %s · Mob levels %s"], loot[2], row.zone, route.levels)
				row.tip = route.camp .. " · " .. route.mobs
				row.actionTip = string.format(L["Farm %s for this recipe."], itemName(recipe.cloth, clothNames[recipe.cloth]))
				out[#out + 1] = row
			end
		end
	end
	local class, quality = group == 2 and 2 or 4, group == 3 and 3 or 2
	local bands = {}
	for _, band in ipairs(ns.QoL.DISENCHANT_BANDS) do
		if band[1] == class and band[2] == quality and not (quality == 3 and band[4] < 21) then
			for _, loot in ipairs(band[5]) do
				if loot[1] == id then
					local last = bands[#bands]
					if last and last[2] + 1 == band[3] then last[2] = band[4]
					else bands[#bands + 1] = { band[3], band[4] } end
				end
			end
		end
	end
	local gear = quality == 3 and L["Rare armour or weapons"] or (class == 2 and L["Uncommon weapons"] or L["Uncommon armour"])
	for _, band in ipairs(bands) do
		out[#out + 1] = {
			type = "craft", label = L["Disenchant"],
			detail = string.format(L["%s · item level %d–%d"], gear, band[1], band[2]),
		}
	end
	return out
end

function Farming.Start(row)
	local route = row and row.farm
	if not (route and Farming.Enabled()) then return false end
	if route.area or route.node then
		local player = ns.Compat.GetPlayerInfo()
		if not areaForPlayer(route, player) or areaProblem(route, player) then return false, "requirements" end
		local map, x, y, frame
		if route.area then
			map, x, y, frame = ns.Engine.GatherFarmEntry(route.line, route.area, row.farmItem)
		else
			map, frame = route.node.map, route.node.f
			x, y = ns.Nav.nodes.SitePoint(route.node)
		end
		if not ns.Compat.MapToWorld(map, x, y, frame) then return false, "location" end
		return ns.Nav.StartFarm(route, itemName(row.farmItem), frame, {
			map = map, x = x, y = y, nodes = ns.Engine.GatherFarmNodes(route.line, route.area, row.farmItem),
		})
	end
	return ns.Nav.StartFarm(route, itemName(row.farmItem, clothNames[row.farmItem]), "e")
end
