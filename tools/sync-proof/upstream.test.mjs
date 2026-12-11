import assert from "node:assert/strict";
import { test } from "node:test";

import { guideTitle } from "./guide-title.mjs";

test("upstream trims the guide title", () => {
  assert.equal(guideTitle("  Elwynn  ").text, "Elwynn");
});
