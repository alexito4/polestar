'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

const setup = `
local P, w = Polestar, stub.world
local E, R = P.Engine, P.RoutePlan
w.addMap(1429, { c = 0, left = 1500, right = -1500, top = 500, bottom = -500 })
w.moveTo(1429, 20, 50)
w.setLevel(41)
P.RegisterPack({ addon = "Polestar_Test", id = "test", format = 1, title = "Test", author = "Test", version = "1", license = "MIT" })
local function guide(id, title, goals)
	assert(P.RegisterGuide({ id = "test/" .. id, pack = "test", title = title, steps = {
		{ goals = { { t = "goto", map = 1429, x = 70, y = 90, r = 5 } } },
		{ goals = goals },
	} }))
end
guide("main", "Main route", { { t = "note", text = "Next stop" } })
guide("side", "Side guide", {
	{ t = "kill", quest = 7001, oi = 1, target = "Wolf", map = 1429, x = 40, y = 50 },
	{ t = "accept", quest = 7004, title = "The next quest", preAll = { 7003 }, npc = 197, map = 1429, x = 40, y = 50 },
})
w.accept(7001, { { required = 1, fulfilled = 0 } }, "Work in the side guide")
w.accept(7002, { { required = 1, fulfilled = 0 } }, "Unrelated quest")
w.accept(7003, { { required = 1, fulfilled = 1 } }, "Side guide prerequisite")
stub.login()
stub.fire("QUEST_LOG_UPDATE")
P.Compat.GetQuestLevel = function() return 5 end
assert(E.OpenTab("test/main", true))
local function shown()
	local out = {}
	for _, row in ipairs(PolestarQuestRoom.rows) do
		if row:IsShown() then
			out[tostring(row.psQuest)] = { reason = row.Why:GetText(), abandon = row.Abandon:IsShown() }
		end
	end
	return out
end
`;
const run = script => runAddon({ stubs: ['stub_world.lua'], addons: ['Polestar'], script: setup + script }).emitted[0];

test('opening a guide removes its work and prerequisites from the cleanup list, and closing it restores the candidates', () => {
	const result = run(`
P.UI.ShowQuestRoom()
local initial = shown()
local index = assert(E.OpenTab("test/side", false))
stub.advance(0.5)
local open = shown()
E.CloseTab(index)
stub.advance(0.5)
emit({ initial = initial, open = open, closed = shown(), active = E.GetGuide().id })
`);
	assert.deepEqual(Object.keys(result.initial), ['7001', '7002', '7003']);
	assert.deepEqual(Object.keys(result.open), ['7002']);
	assert.equal(result.open['7002'].abandon, true);
	assert.deepEqual(result.closed, result.initial);
	assert.equal(result.active, 'test/main');
});

test('the finished-quests view names the open guide and prevents Abandon on its grey prerequisite', () => {
	const result = run(`
E.OpenTab("test/side", false)
w.accept(7005, { { required = 1, fulfilled = 1 } }, "Unrelated finished quest")
local calls = {}
P.Compat.AskAbandonQuest = function(q) calls[#calls + 1] = q; return true end
P.UI.ShowQuestRoom("carried")
for _, row in ipairs(PolestarQuestRoom.rows) do
	if row:IsShown() then row.Abandon:GetScript("OnClick")(row.Abandon) end
end
emit({ rows = shown(), calls = calls })
`);
	assert.deepEqual(result.rows['7003'], { reason: 'In your open guide · Side guide', abandon: false });
	assert.equal(result.rows['7005'].abandon, true);
	assert.deepEqual(result.calls, [7005]);
});

test('the protection setting restores stock cleanup, including for a finished quest', () => {
	const result = run(`
E.OpenTab("test/side", false)
P.UI.ShowQuestRoom()
P.Set("behavior.protectOpenGuideQuests", false)
local cleanup = shown()
local stock = {}
for _, entry in ipairs(R.Unneeded()) do stock[tostring(entry.quest)] = true end
P.UI.ShowQuestRoom("carried")
local carried = shown()
local calls = {}
P.Compat.AskAbandonQuest = function(q) calls[#calls + 1] = q; return true end
for _, row in ipairs(PolestarQuestRoom.rows) do
	if row:IsShown() and row.psQuest == 7003 then row.Abandon:GetScript("OnClick")(row.Abandon) end
end
P.Set("behavior.protectOpenGuideQuests", true)
local protected = shown()
P.UI.ShowQuestRoom()
emit({ cleanup = cleanup, stock = stock, carried = carried, calls = calls, protected = protected, restored = shown() })
`);
	// Stock cleanup already keeps work ahead in the open side guide.
	assert.deepEqual(Object.keys(result.stock), ['7002', '7003']);
	assert.deepEqual(Object.keys(result.cleanup), Object.keys(result.stock));
	assert.equal(result.carried['7003'].abandon, true);
	assert.deepEqual(result.calls, [7003]);
	assert.deepEqual(result.protected['7003'], { reason: 'In your open guide · Side guide', abandon: false });
	assert.deepEqual(Object.keys(result.restored), ['7002']);
});

test('bulk abandonment rechecks selected quests when an open guide changes', () => {
	const result = run(`
P.UI.ShowQuestRoom()
local room = PolestarQuestRoom
room.SelectAll:GetScript("OnClick")(room.SelectAll)
local calls = {}
P.Compat.AbandonQuest = function(q) calls[#calls + 1] = q; return true end
-- Keep the old selection on screen to exercise the action's protection check.
local layout = P.UI.LayoutQuestRoom
P.UI.LayoutQuestRoom = function() end
assert(E.OpenTab("test/side", false))
stub.advance(0.5)
P.UI.LayoutQuestRoom = layout
room.AbandonPicked:GetScript("OnClick")(room.AbandonPicked)
emit({ calls = calls, rows = shown() })
`);
	assert.deepEqual(result.calls, [7002]);
	assert.deepEqual(Object.keys(result.rows), ['7002']);
});
