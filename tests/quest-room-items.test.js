'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

const setup = `
local P, w = Polestar, stub.world
local Q, E, C = P.QuestDB, P.Engine, P.Codex
w.addMap(1429, { name = "Elwynn Forest", c = 0, left = 1500, right = -1500, top = 500, bottom = -1500 })
w.moveTo(1429, 40, 40)
P.RegisterPack({ addon = "Polestar_Test", id = "test", format = 1, title = "Test", author = "Test", version = "1", license = "MIT" })
P.Set("behavior.suggestFrom", "test")
P.RegisterGuide({ id = "test/main", pack = "test", title = "Main", steps = {
	{ goals = { { t = "goto", map = 1429, x = 70, y = 50 } } },
} })
local titles = { [10] = "Crate quest", [20] = "Incomplete quest", [30] = "Starter quest", [40] = "Repeatable", [50] = "Old quest" }
w.titles = titles
local records = {
	[10] = { id = 10, title = titles[10], ["end"] = { npc = { 197 } }, objectives = {{ type = "item", id = 101, count = 1 }} },
	[20] = { id = 20, title = titles[20], ["end"] = { npc = { 197 } }, objectives = {{ type = "kill", id = 299, count = 3 }} },
	[30] = { id = 30, title = titles[30], start = { item = { 103 } }, ["end"] = { npc = { 197 } }, objectives = {} },
}
C.Load = function() return true end
C.Quest = function(q) return records[q] end
C.Npc = function(id)
	if id == 197 then return { id = id, name = "Recipient", spawns = { { map = 1429, x = 46, y = 40 } } } end
	if id == 299 then return { id = id, name = "Wolf", spawns = { { map = 1429, x = 49, y = 40 } } } end
end
w.accept(10, { { id = 101, type = "item", required = 1, fulfilled = 1 } }, titles[10])
w.accept(20, { { required = 3, fulfilled = 1 } }, titles[20])
w.completed[40], w.completed[50] = true, true
w.repeatable[40] = true
stub.login()
stub.advance(0.5)
C_QuestLog.IsRepeatableQuest = function(id) return w.repeatable[id] == true end
local links = { [101] = { 10 }, [102] = { 10, 20 }, [103] = { 30 }, [104] = { 40 }, [105] = { 50 }, [107] = { 50 },
	[108] = { 50 }, [109] = { 50 } }
local loading = false
Q.IsRunning = function() return true end
Q.ItemQuests = function(id) return not loading and links[id] or nil, not loading end
Q.GetQuestTitle = function(id) return titles[id] end
Q.CheckAvailable = function(id) return id == 30 end
local slots = { {101, 2}, {101, 1}, {102, 1}, {103, 1}, {104, 1}, {105, 2}, {106, 1}, {107, 1, true}, {108, 1}, {109, 1} }
for id = 101, 109 do w.itemInfo[id] = { name = "Item " .. id, classID = id == 108 and 7 or 12 }; w.addItem(id, 1) end
local client = P.QoL.Client
C_Container = {
	GetContainerNumSlots = function(bag) return bag == 0 and #slots or 0 end,
	GetContainerItemInfo = function(_, slot)
		local s = slots[slot]
		if s then return { itemID = s[1], stackCount = s[2], hasNoValue = s[3] } end
	end,
	GetContainerItemQuestInfo = function(_, slot)
		local s = slots[slot]
		if s and s[1] == 103 then return { isQuestItem = true, questID = 30, isActive = false } end
	end,
	UseContainerItem = function() error("Review must never use or sell a bag slot") end,
	PickupContainerItem = function() error("Review must never pick up or delete an item") end,
}
client.SlotSellPrice = function(_, _, id) return id == 105 and 10 or 0 end
P.QoL.Kept = function(id) return id == 109 and 1 or nil end
local function itemRows()
	local out = {}
	local rows, pending = P.QuestBag.Rows()
	for _, row in ipairs(rows) do
		out[tostring(row.id)] = { status = row.status, count = row.count, vendor = row.vendor, actions = row.actions,
			who = row.recipient and row.recipient.name }
	end
	return out, pending
end
`;

const run = (script, saved) => runAddon({
	stubs: ['stub_world.lua'], addons: ['Polestar'], saved,
	before: saved ? `
		local loaded = stub.addonLoaded
		function stub.addonLoaded(name)
			if name == "Polestar" then Polestar.Codex.Load = function() return true end end
			return loaded(name)
		end` : '',
	script: setup + '\n' + script,
}).emitted[0];

test('quest items group stacks and keep ready, repeatable, starting and unknown items distinct from leftovers', () => {
	const out = run(`
local rows = itemRows()
loading = true
local unresolved, pending = itemRows()
emit({ rows = rows, unresolved = unresolved["105"], pending = pending })
`);
	assert.deepEqual(out.rows['101'], { status: 'ready', count: 3, actions: [10], who: 'Recipient' });
	assert.deepEqual(out.rows['102'].actions, [10, 20]);
	assert.equal(out.rows['103'].status, 'start');
	assert.equal(out.rows['104'].status, 'keep');
	assert.deepEqual(out.rows['105'], { status: 'leftover', count: 2, vendor: 20, actions: {} });
	assert.equal(out.rows['106'].status, 'unknown');
	assert.equal(out.rows['107'].vendor, 0);
	assert.equal(out.rows['108'], undefined, 'an ordinary bag item for a past quest stays out');
	assert.equal(out.rows['109'].status, 'keep');
	assert.equal(out.pending, true);
	assert.equal(out.unresolved.status, 'unknown');
	assert.equal(out.unresolved.vendor, undefined);
});

test('selected items open one guide for their distinct quests and leave the original tab open', () => {
	const out = run(`
E.SetGuide("test/main")
P.UI.ShowQuestRoom("items")
local room = PolestarQuestRoom
local initiallyEnabled = room.GuideMe:IsEnabled()
for _, row in ipairs(room.rows) do
	if row.psItem == 101 or row.psItem == 102 or row.psItem == 103 then
		row.Select:SetChecked(true)
		stub.RunScript(row.Select, "OnClick", "LeftButton")
	else
		assert(not row.Select:IsShown())
	end
end
stub.RunScript(room.GuideMe, "OnClick", "LeftButton")
stub.advance(0.5)
local guide = E.GetGuide()
local turns, collects, accepts = {}, {}, {}
for _, step in ipairs(guide.steps) do
	for _, goal in ipairs(step.goals) do
		if goal.t == "turnin" then turns[#turns + 1] = { quest = goal.quest, npc = goal.npc, currentLog = goal.currentLog == true } end
		if goal.t == "collect" then collects[#collects + 1] = goal.item end
		if goal.t == "accept" then accepts[#accepts + 1] = goal.quest end
	end
end
emit({ initial = initiallyEnabled, shown = room:IsShown(), previous = E.GetTabs()[1].guideId,
	guide = guide.id, turns = turns, collects = collects, accepts = accepts, waypoint = E.GetWaypoint().x })
`);
	assert.equal(out.initial, false);
	assert.equal(out.shown, false);
	assert.equal(out.previous, 'test/main');
	assert.equal(out.guide, 'lookup/bagquests/a30-l10-l20');
	assert.deepEqual(out.turns, [
		{ quest: 10, npc: 197, currentLog: true },
		{ quest: 30, npc: 197, currentLog: false },
		{ quest: 20, npc: 197, currentLog: true },
	]);
	assert.deepEqual(out.collects, {}, 'the ready quest does not send you to fetch the crate again');
	assert.deepEqual(out.accepts, [30], 'the item-started quest can start without fetching the item again');
	assert.equal(out.waypoint, 46);
});

test('a bag route can hand in a quest through an item before traveling', () => {
	const out = run(`
records[10].endItem = 101
local gid = P.QuestBag.Start({ [101] = true, [103] = true })
assert(gid)
local first, second = E.GetGuide().steps[1], E.GetGuide().steps[2]
emit({ use = first.goals[1].t, item = first.goals[1].item, anywhere = first.goals[1].anywhere,
	turn = first.goals[2].t, quest = first.goals[2].quest, map = first.goals[2].map,
	nextQuest = second.goals[1].quest })
`);
	assert.deepEqual(out, { use: 'use', item: 101, anywhere: true, turn: 'turnin', quest: 10, nextQuest: 30 });
});

test('a saved bag route rebuilds from the logged-in quest state', () => {
	const out = run(`
local g = E.GetGuide()
local goal = g and g.steps[1].goals[1]
emit({ guide = g and g.id, action = goal and goal.t, quest = goal and goal.quest, x = goal and goal.x })
`, { Polestar: 'PolestarCharDB = { schema = 1, tabs = { "lookup/bagquests/l10" }, guide = "lookup/bagquests/l10", activeTab = 1 }' });
	assert.deepEqual(out, { guide: 'lookup/bagquests/l10', action: 'turnin', quest: 10, x: 46 });
});

test('bag routes group recipients, visit the nearest first and refine with travel estimates', () => {
	const out = run(`
local names = { [71] = "Far errand", [72] = "Near errand", [73] = "Another near errand" }
local get = C.Quest
C.Quest = function(q)
	if names[q] then return { id = q, title = names[q], ["end"] = { npc = { q == 71 and 301 or 302 } } } end
	return get(q)
end
local npc = C.Npc
C.Npc = function(id)
	if id == 301 or id == 302 then
		return { id = id, name = id == 301 and "Far" or "Near",
			spawns = { { map = 1429, x = id == 301 and 80 or 45, y = 40 } } }
	end
	return npc(id)
end
for id, title in pairs(names) do w.accept(id, { { required = 1, fulfilled = 1 } }, title) end
Q.ItemQuests = function(id) return id == 102 and { 71, 72, 73 } or nil, true end
Q.ObjectivesForItem = function() return nil end
local function recipients()
	local out = {}
	for _, step in ipairs(E.GetGuide().steps) do
		local ids = {}
		for _, goal in ipairs(step.goals) do ids[#ids + 1] = goal.quest end
		out[#out + 1] = ids
	end
	return out
end
P.Nav.EstimateTravelCooperative = function(from, to)
	if not from then return to.x == 80 and 5 or 95 end
	return 15
end
assert(P.QuestBag.Start({ [102] = true }))
local provisional = recipients()
stub.advance(0.8)
emit({ provisional = provisional, refined = recipients() })
`);
	assert.deepEqual(out.provisional, [[72, 73], [71]]);
	assert.deepEqual(out.refined, [[71], [72, 73]]);
});

test('a later bag quest stays behind its prerequisite, and tradeable cloth can be gathered anywhere', () => {
	const out = run(`
local cloth = 4338
w.itemInfo[cloth] = { name = "Cloth", classID = 7, bind = 0 }
local get = C.Quest
C.Quest = function(q)
	if q == 82 then return { id = q, title = "Needs cloth", pre = { 81 }, start = { npc = { 302 } },
		["end"] = { npc = { 302 } }, objectives = {{ type = "item", id = cloth, count = 20 }} } end
	if q == 81 then return { id = q, title = "Prerequisite", start = { npc = { 301 } },
		["end"] = { npc = { 301 } }, objectives = {} } end
	return get(q)
end
local npc = C.Npc
C.Npc = function(id)
	if id == 301 or id == 302 or id == 303 then
		return { id = id, name = "NPC " .. id, level = id == 303 and 56 or 3,
			spawns = { { map = 1429, x = id == 302 and 44 or 80, y = 40 } } }
	end
	return npc(id)
end
C.Item = function(id) if id == cloth then return { sources = { { type = "drop", npc = 303, chance = 91 } } } end end
local def = assert(P.Lookup.BuildGuide("bagquests", "a82"))
local collect = def.steps[2].goals[2]
emit({ first = def.steps[1].goals[1].quest, second = def.steps[2].goals[1].quest,
	type = collect.t, count = collect.count, map = collect.map or false, source = collect.from or false })
`);
	assert.deepEqual(out, { first: 81, second: 82, type: 'collect', count: 20, map: false, source: false });
});

test('Your quests opens the bag review with Free mode off, without a second guide-menu entry', () => {
	const out = run(`
assert(P.Free.Load())
P.Free.Route = function() return {}, {} end
P.Free.Quests = function() return {} end
P.UI.ShowFreeMode("quests")
stub.advance(0.5)
local tile = P.Free.Page.parts.QuestItems
local r = { visible = tile:IsVisible(), label = tile.Text:GetText(), on = P.Free.IsOn() }
for _, button in ipairs(P.Gamepad.Collect(PolestarPicker)) do
	if button == tile then r.reachable = true end
end
stub.RunScript(tile, "OnClick", "LeftButton")
r.view = PolestarQuestRoom:IsVisible() and PolestarQuestRoom.Title:GetText()
r.guide = E.GetGuide().id
local menu
P.Widgets.ShowMenu = function(_, items) menu = items end
P.UI.GuideFrame.OpenMenu(CreateFrame("Button", nil, UIParent))
r.listedInMenu = false
for _, item in ipairs(menu) do
	if item.text == "Review quest items" then r.listedInMenu = true end
end
emit(r)`);
	assert.deepEqual(out, { visible: true, label: 'Review quest items', on: false, reachable: true,
		view: 'Quest items', guide: 'test/main', listedInMenu: false });
});
