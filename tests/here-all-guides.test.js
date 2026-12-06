'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

const setup = `
local P, w = Polestar, stub.world
local E = P.Engine
w.addMap(1429, { c = 0, left = 1500, right = -1500, top = 500, bottom = -500 })
w.moveTo(1429, 20, 50)
w.setLevel(20)
P.RegisterPack({ addon = "Polestar_Test", id = "test", format = 1, title = "Test", author = "Test", version = "1", license = "MIT" })
local function guide(id, title, first, goals, category)
	assert(P.RegisterGuide({ id = "test/" .. id, pack = "test", title = title, category = category,
		steps = { { goals = { { t = "goto", map = 1429, x = first, y = 90, r = 5 } } }, { goals = goals } } }))
end
local function at(t, fields)
	fields.t, fields.map, fields.x, fields.y = t, 1429, fields.x or 50, 50
	return fields
end
local function rows(x, seconds)
	w.moveTo(1429, x, 50)
	stub.advance(seconds or 1)
	E.WhileHereTick(P.Compat.GetPlayerWorldPosition())
	return E.GetWhileHereList()
end
local function live() return E.TabLiveSteps()[1].live end
guide("main", "Leveling", 80, { { t = "note", text = "Next stop" } })
stub.login()
stub.fire("QUEST_LOG_UPDATE")
P.Set("behavior.skipGrey", false)
P.Set("behavior.whileHereVendors", false)
assert(E.OpenTab("test/main", true))
`;

const run = script => runAddon({ stubs: ['stub_world.lua'], addons: ['Polestar'], script: setup + script }).emitted[0];

test('all guides adds a later optional pickup, respects prerequisites, and keeps both tabs in place', () => {
	const result = run(`
guide("class", "Class errand", 82, {
	at("accept", { quest = 7001, title = "Local pickup", npc = 197, optional = true }),
	at("accept", { quest = 7002, title = "Locked pickup", npc = 197, preAll = { 7999 } }),
}, "Class")
local i = assert(E.OpenTab("test/class", false))
local before = #rows(50)
P.Set("behavior.whileHereAllGuides", true)
local picked = rows(50)
local aim = #picked > 0 and E.AimWhileHere(1)
local aimed = E.GetWaypoint()
local state = { before = before, rows = picked, aim = aim, quest = aimed and aimed.quest or 0, aimedGuide = aimed and aimed.hereGuide,
	active = E.GetGuide().id, live = live(), other = E.TabLiveSteps()[i].live }
E.CloseTab(i)
state.after = #rows(50)
state.restored = E.GetWaypoint().x
emit(state)
`);
	assert.equal(result.before, 0);
	assert.deepEqual(result.rows.map(row => row.quest), [7001]);
	assert.match(result.rows[0].hereSub, /Class errand.*Step 2/);
	assert.equal(result.aim, true);
	assert.equal(result.quest, 7001);
	assert.equal(result.aimedGuide, 'test/class');
	assert.deepEqual([result.active, result.live, result.other], ['test/main', 1, 1]);
	assert.equal(result.after, 0);
	assert.equal(result.restored, 80);
});

test('all guides can offer still-open work behind a late tab\'s live step', () => {
	const result = run(`
for i = 1, 11 do
	guide("far" .. i, "Far guide " .. i, 90, { { t = "note", text = "Far stop" } })
	E.OpenTab("test/far" .. i, false)
end
assert(P.RegisterGuide({ id = "test/late", pack = "test", title = "Late guide", steps = {
	{ goals = { at("collect", { item = 4338, itemName = "Cloth", count = 5, optional = true }) } },
	{ goals = { { t = "goto", map = 1429, x = 95, y = 90, r = 5 } } },
} }))
local index = assert(E.OpenTab("test/late", false))
P.Set("behavior.whileHereAllGuides", true)
local found = rows(50, 2)
emit({ index = index, live = E.TabLiveSteps()[index].live, rows = found })
`);
	assert.equal(result.index, 13);
	assert.equal(result.live, 2);
	assert.equal(result.rows.length, 1);
	assert.equal(result.rows[0].item, 4338);
	assert.match(result.rows[0].hereSub, /Late guide.*Step 1/);
});

test('later profession objectives appear on movement, deduplicate, and are withdrawn when done or disabled', () => {
	const result = run(`
local material = at("collect", { item = 4338, itemName = "Cloth", count = 5, spots = { { x = 70, y = 50, r = 30 } } })
guide("tailor", "Tailoring", 82, { material }, "Professions")
guide("cloth", "Cloth run", 85, { at("collect", { item = 4338, itemName = "Cloth", count = 5 }) }, "Professions")
E.OpenTab("test/tailor", false)
E.OpenTab("test/cloth", false)
P.Set("behavior.whileHereAllGuides", true)
local distant = #rows(20)
local near = rows(50)
local alternative = rows(70)
w.addItem(4338, 5)
local done = #rows(70)
P.Set("behavior.whileHereAllGuides", false)
w.removeItem(4338)
emit({ distant = distant, near = near, alternative = alternative, done = done, disabled = #rows(50) })
`);
	assert.equal(result.distant, 0);
	assert.equal(result.near.length, 1);
	assert.equal(result.near[0].item, 4338);
	assert.equal(result.alternative.length, 1);
	assert.equal(result.alternative[0].x, 70);
	assert.equal(result.done, 0);
	assert.equal(result.disabled, 0);
});

test('a later dungeon hand-in waits for completion and respects a live combat deferral', () => {
	const result = run(`
w.accept(7003, { { required = 1, fulfilled = 0 } }, "Dungeon errand")
guide("dungeon", "Dungeon errand", 82, {
	at("turnin", { quest = 7003, title = "Dungeon errand", npc = 197 }),
}, "Dungeons")
E.OpenTab("test/dungeon", false)
P.Set("behavior.whileHereAllGuides", true)
local before = #rows(50)
stub.inCombat = true
stub.fire("PLAYER_REGEN_DISABLED")
w.progress(7003, 1, 1)
local during = #rows(50)
stub.inCombat = false
stub.fire("PLAYER_REGEN_ENABLED")
local finished = rows(50)
w.turnIn(7003)
emit({ before = before, during = during, finished = finished, after = #rows(50) })
`);
	assert.equal(result.before, 0);
	assert.equal(result.during, 0);
	assert.equal(result.finished.length, 1);
	assert.equal(result.finished[0].here, 'turnin');
	assert.match(result.finished[0].hereSub, /Dungeon errand/);
	assert.equal(result.after, 0);
});

test('profession purchases stop appearing when the skill passes their section', () => {
	const result = run(`
local rank = 150
P.Compat.GetSkillRank = function(line)
	if line == 333 or line == "Enchanting" then return rank, 225 end
	return nil
end
assert(P.RegisterGuide({ id = "test/enchanting", pack = "test", title = "Enchanting 1-300", category = "Professions",
	sections = {
		{ skill = "Enchanting", skillLine = 333, from = 1, to = 2 },
		{ skill = "Enchanting", skillLine = 333, from = 150, to = 151 },
		{ skill = "Enchanting", skillLine = 333, from = 225, to = 250 },
	},
	steps = {
		{ section = 1, goals = { at("buy", { item = 6217, itemName = "Copper Rod", count = 1 }) } },
		{ section = 2, goals = { at("buy", { item = 17034, itemName = "Maple Seed", count = 32 }) } },
		{ section = 2, goals = { at("buy", { item = 17035, itemName = "Stranglethorn Seed", count = 50 }) } },
		{ section = 3, goals = { { t = "train", skill = "Enchanting", skillLine = 333, rank = 4, rankMax = 300 } } },
		{ section = 3, goals = { at("buy", { item = 11137, itemName = "Vision Dust", count = 34 }) } },
	},
}))
local tab = assert(E.OpenTab("test/enchanting", false))
P.Set("behavior.whileHereAllGuides", true)
local function items()
	local ids = {}
	for _, row in ipairs(rows(50)) do ids[#ids + 1] = row.item end
	table.sort(ids)
	return ids
end
local before = items()
rank = 225
stub.fire("SKILL_LINES_CHANGED")
local background = items()
E.SelectTab(tab)
emit({ before = before, background = background, active = items() })
`);
	assert.deepEqual(result.before, [11137, 17034, 17035]);
	assert.deepEqual(result.background, [11137]);
	assert.deepEqual(result.active, [11137]);
});
