'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');
const { writeCodexPack } = require('./helpers/codex');
const { TEST_PACK } = require('./helpers/packs');
const fixture = require('./fixtures/codex/lookup.json');

const ID = 'lookup/dungeonrun/ashen-crypt';

function run(script, { held = true, saved } = {}) {
	const codex = structuredClone(fixture);
	// The objective is inside the dungeon. The quest-log counts come from the client.
	codex.quests[7001].objectives = [];
	const pack = writeCodexPack(codex);
	try {
		return runAddon({
			stubs: ['stub_world.lua'],
			addons: ['Polestar'],
			saved: saved && { Polestar: `PolestarCharDB = ${saved}` },
			before: `
${pack.stubLua}
local w = stub.world
w.addMap(9001, { name = "Test Vale", c = 0, left = 1500, right = -1500, top = 500, bottom = -500 })
w.moveTo(9001, 50, 50)
w.setLevel(24)
${held ? 'w.accept(7001, { { required = 5, fulfilled = 0 } }, "Trouble in the Vale")' : ''}
do
	local load = C_AddOns.LoadAddOn
	function C_AddOns.LoadAddOn(name)
		local ok, why = load(name)
		if ok and name == "Polestar_Codex" and not Polestar.Dungeons.Meta() then
			local D = Polestar.Dungeons
			D.Register("meta", { schema = 1 })
			D.Register("dungeon", { ["ashen-crypt"] = {
				name = "Ashen Crypt", map = 9999, minLevel = 18, maxLevel = 26, zone = 9001,
				entrance = { map = 9001, x = 30, y = 70, f = "e" }, quests = { A = 1, H = 0 },
			} }, { ["ashen-crypt"] = [[return {
				quests = { { id = 7001, title = "Trouble in the Vale", faction = "A", level = 18,
					start = { kind = "npc", id = 5008, map = 9001, x = 50, y = 50 },
					finish = { kind = "npc", id = 5009, map = 9001, x = 60, y = 60 },
				} }, chain = {}, bosses = {},
			}]] })
		end
		return ok, why
	end
end`,
			script: `
${TEST_PACK}
local P, w = Polestar, stub.world
local D, E, UI, R = P.Dungeons, P.Engine, P.UI, P.RoutePlan
local key = "ashen-crypt"
assert(P.RegisterGuide({ id = "test/main", pack = "test", title = "Main route", steps = {
	{ goals = { { t = "goto", map = 9001, x = 80, y = 80 } } },
} }))
stub.login()
stub.fire("QUEST_LOG_UPDATE")
P.Compat.GetQuestLevel = function() return 5 end
${script}`,
		}).emitted[0];
	} finally {
		pack.cleanup();
	}
}

test('an all-picked-up dungeon has an openable guide that protects its quests until closed', () => {
	const out = run(`
assert(E.OpenTab("test/main", true))
local _, stock = D.PickUp(key)
assert(stock == "nothing")
UI.ShowQuestRoom()
local function shown()
	for _, row in ipairs(PolestarQuestRoom.rows) do
		if row:IsShown() and row.psQuest == 7001 then return true end
	end
	return false
end
local before = shown()
assert(D.Open(key))
local id = assert(UI.DungeonsSection.OpenGuide())
local g = E.GetGuide()
assert(g.steps[#g.steps].goals[1].run == key)
assert(E.OpenTab("test/main", true))
local protected = R.DungeonGuideForQuest(7001).id
local during = shown()
E.CloseTab(2)
stub.advance(0.6)
emit({ id = id, protected = protected, before = before, during = during, after = shown() })
`);
	assert.deepEqual(out, { id: ID, protected: ID, before: true, during: false, after: true });
});

test('one tab uses pickup goals, the instance tracker, and the stock turn-in planner', () => {
	const out = run(`
assert(E.OpenTab("test/main", true))
assert(D.Open(key))
local id = assert(UI.DungeonsSection.OpenGuide())
local pick = false
for _, step in ipairs(E.GetGuide().steps) do
	for _, goal in ipairs(step.goals) do
		if goal.t == "accept" and goal.quest == 7001 then pick = true end
	end
end
w.accept(7001, { { required = 5, fulfilled = 0 } }, "Trouble in the Vale")
stub.fire("QUEST_LOG_UPDATE")
local tab, why = D.DungeonGuideHandIn(key)
assert(not tab and why == "nothing")
w.inInstance = true
function GetInstanceInfo() return "Ashen Crypt", "party", 1, "Normal", 5, 0, false, 9999 end
stub.fire("PLAYER_ENTERING_WORLD", false, false)
stub.advance(0.6)
local tracked = assert(D.Run.Model()).quests[1].id
local complete = E.GetTabs()[2].complete
w.finish(7001)
stub.fire("QUEST_LOG_UPDATE")
w.inInstance = false
stub.fire("PLAYER_ENTERING_WORLD", false, false)
stub.advance(0.6)
assert(D.Open(key))
assert(UI.DungeonsSection.HandIn() == id)
local g = E.GetGuide()
local q = g.steps[1].goals[1].quest
emit({ id = g.id, kind = g.kind, tracked = tracked, quest = q, tabs = #E.GetTabs(), pick = pick,
	complete = complete, protected = R.DungeonGuideForQuest(7001).id })
`, { held: false });
	assert.deepEqual(out, { id: ID, kind: 'handin', tracked: 7001, quest: 7001, tabs: 2, pick: true, complete: true, protected: ID });
});

test('a saved Dungeon Guide tab restores with all quests already accepted', () => {
	const out = run(`
local g = assert(E.GetGuide())
local id = g.id
local kept = R.DungeonGuideForQuest(7001).id
P.Set("dungeons.guide", false)
local again = D.OpenDungeonGuide(key)
emit({ id = id, kept = kept, closed = E.GetTabs()[1] == nil, hidden = P.Guides.Get(id) == nil,
	reopen = again ~= nil, unprotected = R.DungeonGuideForQuest(7001) == nil })
`, { saved: `{ guide = "${ID}", tabs = { "${ID}" }, activeTab = 1 }` });
	assert.deepEqual(out, { id: ID, kept: ID, closed: true, hidden: true, reopen: false, unprotected: true });
});

test('a saved hand-in phase survives login and keeps a completed dungeon tab', () => {
	const saved = `{ guide = "${ID}", tabs = { "${ID}" }, activeTab = 1, dungeonGuideHandins = { ["ashen-crypt"] = true } }`;
	const out = run(`
local g = assert(E.GetGuide())
local count = #E.GetTabs()
local opened = assert(D.OpenDungeonGuide(key))
emit({ id = g.id, kind = g.kind, dungeon = g.dungeon, same = E.GetGuide() == g,
	open = opened, initial = count, final = #E.GetTabs() })
`, { held: false, saved });
	assert.deepEqual(out, { id: ID, kind: 'handin', dungeon: 'ashen-crypt', same: true, open: ID, initial: 1, final: 1 });
});

test('with Dungeon guides off, the stock pickup and hand-in tabs still open', () => {
	const out = run(`
P.Set("dungeons.guide", false)
assert(not D.OpenDungeonGuide(key))
assert(D.Open(key))
assert(not UI.DungeonsSection.OpenGuide())
local prep = assert(UI.DungeonsSection.PickUp())
w.accept(7001, { { required = 5, fulfilled = 5 } }, "Trouble in the Vale")
w.finish(7001)
stub.fire("QUEST_LOG_UPDATE")
assert(D.Open(key))
local handin = assert(UI.DungeonsSection.HandIn())
emit({ prep = prep, handin = handin })
`, { held: false });
	assert.deepEqual(out, { prep: 'lookup/pickup/ashen-crypt', handin: 'lookup/handin/ashen-crypt' });
});

test('Quest Room excludes a protected dungeon quest from bulk cleanup', () => {
	const out = run(`
assert(E.OpenTab("test/main", true))
assert(D.OpenDungeonGuide(key))
assert(E.OpenTab("test/main", true))
local offRoute = R.OffRoute
R.OffRoute = function()
	-- Exercise the row protection even if a section includes the quest.
	return { { quest = 7001, title = "Trouble in the Vale" } }
end
UI.ShowQuestRoom("offroute")
local row = PolestarQuestRoom.rows[1]
local protected = { check = row.Check:IsShown(), abandon = row.Abandon:IsShown(), why = row.Why:GetText() }
E.CloseTab(2)
stub.advance(0.6)
emit({ protected = protected, check = row.Check:IsShown(), abandon = row.Abandon:IsShown() })
R.OffRoute = offRoute
`);
	assert.deepEqual(out, {
		protected: { check: false, abandon: false, why: 'In your open guide · Ashen Crypt' },
		check: true,
		abandon: true,
	});
});
