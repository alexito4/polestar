'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');
const { TEST_PACK, TEST_SOURCE } = require('./helpers/packs');

function run(script) {
	return runAddon({
		stubs: ['stub_world.lua'],
		addons: ['Polestar'],
		before: `
local w = stub.world
w.addMap(1432, { name = "Loch Modan", c = 0, left = -1993.75, right = -4752.083, top = -4487.5, bottom = -6327.083 })
w.addMap(1417, { name = "Arathi Highlands", c = 0, left = -866.667, right = -4466.667, top = -133.333, bottom = -2533.333 })
w.moveTo(1432, 30, 65)
w.faction = "Alliance"
`,
		script: `
${TEST_PACK}
${TEST_SOURCE}
local P, w = Polestar, stub.world
local E, N, LK = P.Engine, P.Nav, P.UI.Lookup
stub.login()
P.Set("nav.travel", false)
${script}`,
	}).emitted;
}

test('Lookup browses farming without a query and reuses the searched item page', () => {
	const [nav, cloth, vision, searched] = run(`
P.UI.ShowLookup({ query = "" })
local keys = {}
for i, row in ipairs(LK.Nav()) do keys[i] = row.label end
emit(keys)
LK.SetKind("tailoring")
emit({ id = LK.Selected().id, rows = LK.shown.rows, source = LK.detail.sources[1] })
LK.SetKind("enchanting")
LK.Step(1)
LK.Step(1)
emit({ id = LK.Selected().id, source = LK.detail.sources[1], gear = LK.detail.sources[3] })
P.UI.ShowLookup({ query = "Vision Dust", kind = "item", id = 11137 })
LK.Select("item", 11137, { title = "Vision Dust", status = "nosource" })
emit({ id = LK.detail.id, status = LK.detail.status, source = LK.detail.sources[1] })
`);
	assert.deepEqual(nav.slice(0, 3), ['Everything', 'Tailoring', 'Enchanting']);
	assert.equal(cloth.id, 2589);
	assert.equal(cloth.rows, 6);
	assert.match(cloth.source.label, /Loch Modan/);
	assert.match(cloth.source.facts, /11–12.*Non-elite/);
	assert.equal(cloth.source.farm, 'Farm this');
	assert.equal(vision.id, 11137);
	assert.match(vision.source.label, /Crimson Silk Vest/);
	assert.match(vision.source.facts, /75% chance.*Arathi Highlands/);
	assert.match(vision.gear.detail, /item level 36–45/);
	assert.equal(searched.id, vision.id);
	assert.equal(searched.status, undefined);
	assert.deepEqual(searched.source, vision.source);
});

test('Linen farming repeats through Nav, holds the exact step and stops at its waypoint', () => {
	const [out] = run(`
assert(P.RegisterGuide({ id = "test/bags", pack = "test", title = "Bag test", steps = {
	{ title = "First", goals = { { t = "collect", item = 2589, itemName = "Linen Cloth", count = 1, map = 1432, x = 40, y = 60 } } },
	{ title = "Second", goals = { { t = "goto", map = 1432, x = 42, y = 60 } } },
} }))
assert(E.SetGuide("test/bags"))
stub.advance(0.6)
local original, step = assert(N.GetTarget()), E.GetStepIndex()
P.UI.ShowLookup({ query = "" })
LK.SetKind("tailoring")
assert(LK.TakeSource(1))
local function arrive()
	local target = N.GetTarget()
	w.moveTo(target.map, target.x, target.y)
	local state = N.Sample()
	stub.advance(0.1)
	return state
end
local first = N.GetTarget()
local arrivedFirst = arrive()
local second = N.GetTarget()
local arrivedSecond = arrive()
local third = N.GetTarget()
w.addItem(2589)
stub.advance(0.6)
local held = E.GetStepIndex()
P.UI.ShowLookup({ query = "" })
local stopLabel = LK.detail.sources[1].farm
PolestarPicker:Hide()
P.UI.GuideFrame.TakeBanner()
local returned, sameTarget = E.GetStepIndex(), N.GetTarget() == original
E.RequestUpdate()
stub.advance(0.6)
emit({ step = step, held = held, returned = returned, sameTarget = sameTarget, resumed = E.GetStepIndex(),
	tabCount = #E.GetTabs(), points = { first.x, second.x, third.x }, arrivals = { arrivedFirst, arrivedSecond },
	stopLabel = stopLabel, stopped = N.Farming() == nil })
`);
	assert.deepEqual(out.points, [29.57, 32.37, 29.57]);
	assert.deepEqual(out.arrivals, ['arrived', 'arrived']);
	assert.equal(out.step, 1);
	assert.equal(out.held, out.step);
	assert.equal(out.returned, out.step);
	assert.equal(out.sameTarget, true);
	assert.equal(out.resumed, 2);
	assert.equal(out.tabCount, 1);
	assert.equal(out.stopLabel, 'Stop farming');
	assert.equal(out.stopped, true);
});

test('craft farming uses the ingredient waypoint and a superseding target cancels a queued lap', () => {
	const [out] = run(`
P.UI.ShowLookup({ query = "", kind = "item", id = 11137 })
assert(LK.TakeSource(1))
local craft = N.GetTarget()
w.moveTo(craft.map, craft.x, craft.y)
assert(N.Sample() == "arrived")
local other = N.SetTarget(1432, 40, 50, "Picked point")
stub.advance(0.1)
emit({ map = craft.map, name = craft.label, stopped = N.Farming() == nil, sameTarget = N.GetTarget() == other })
`);
	assert.deepEqual(out, { map: 1417, name: 'Silk Cloth', stopped: true, sameTarget: true });
});

test('the farming setting removes both entry points and ends a running farm', () => {
	const [out] = run(`
P.UI.ShowLookup({ query = "" })
LK.SetKind("tailoring")
assert(LK.TakeSource(1))
P.Set("lookup.farming", false)
P.UI.ShowLookup({ query = "Vision Dust", kind = "item", id = 11137 })
LK.Select("item", 11137, { title = "Vision Dust", status = "nosource" })
local status = LK.detail.status
local hidden = #LK.Nav() == 1
P.Set("lookup.farming", true)
emit({ hidden = hidden, stopped = N.Farming() == nil, status = status, restored = LK.detail.sources[1].farm })
`);
	assert.deepEqual(out, { hidden: true, stopped: true, status: 'nosource', restored: 'Farm this' });
});

test('stopping a farm returns to a picked waypoint or a dismissed arrow', () => {
	const [out] = run(`
assert(P.RegisterGuide({ id = "test/return", pack = "test", title = "Return test", steps = {
	{ title = "First", goals = { { t = "goto", map = 1432, x = 40, y = 60 } } },
	{ title = "Look ahead", goals = { { t = "goto", map = 1432, x = 42, y = 60 } } },
} }))
assert(E.SetGuide("test/return"))
E.Goto(2)
stub.advance(0.6)
local function startFarm()
	P.UI.ShowLookup({ query = "" })
	LK.SetKind("tailoring")
	assert(LK.TakeSource(1))
end
local manual = assert(N.SetTarget(1432, 48, 62, "Picked point"))
local trip = assert(N.StartTrip(manual, "Picked point"))
startFarm()
assert(not N.Trip())
N.StopFarm()
local returned, sameTrip = N.GetTarget() == manual, N.Trip() == trip
N.ClearTarget()
assert(not N.GetTarget())
startFarm()
N.StopFarm()
emit({ returned = returned, sameTrip = sameTrip, step = E.GetStepIndex(), dismissed = N.GetTarget() == nil })
`);
	assert.deepEqual(out, { returned: true, sameTrip: true, step: 2, dismissed: true });
});

test('both Vision Dust recipes route to their own cloth', () => {
	const [out] = run(`
local result = {}
for i = 1, 2 do
	P.UI.ShowLookup({ query = "", kind = "item", id = 11137 })
	assert(LK.TakeSource(i))
	result[i] = { label = N.GetTarget().label, map = N.GetTarget().map }
	N.StopFarm()
end
emit(result)
`);
	assert.deepEqual(out, [{ label: 'Silk Cloth', map: 1417 }, { label: 'Mageweave Cloth', map: 1446 }]);
});
