import assert from "node:assert/strict";
import { test } from "node:test";

import { guideTitle } from "./guide-title.mjs";

test("the customization exposes the map action", () => {
  assert.equal(guideTitle("Elwynn").showMap, true);
});
