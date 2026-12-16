import assert from "node:assert/strict";
import path from "node:path";
import { pathToFileURL } from "node:url";

const modulePath = process.argv[2];
const profile = process.argv[3] ?? "ts";
if (!modulePath) {
  throw new Error("Expected compiled ReactNullishFallbacks module path");
}

const loaded = await import(pathToFileURL(path.resolve(modulePath)).href);
const { ReactNullishFallbacks, GetterBox } = loaded;
const { StringMap } = await import(
  pathToFileURL(path.resolve(path.dirname(modulePath), "haxe/ds/StringMap.js")).href
);

function makeNotes(entries) {
  const map = new StringMap();
  for (const [k, v] of entries) {
    map.set(k, v);
  }
  return map;
}

const presentProps = {
  syncNote: "synced",
  otherNote: "other",
  nested: { syncNote: "nested" },
  optNote: "opt",
  tsOptNote: "tsOpt",
  undefNote: "undef",
  directUndef: undefined,
  eitherNote: "either",
  oneOfNote: "oneOf",
  dynField: "dyn",
  node: { openTarget: { blockAnchor: "blk-1" } },
  otherTarget: { blockAnchor: "blk-2" }
};

assert.equal(
  ReactNullishFallbacks.exactFallbacks(
    presentProps,
    "fb",
    "fb2",
    true,
    makeNotes([["k", "mapped"]]),
    "k"
  ),
  [
    "synced",
    "synced",
    "synced",
    "synced",
    "synced",
    "nested",
    "opt",
    "opt",
    "opt",
    "tsOpt",
    "tsOpt",
    "undef",
    "undef",
    "synced",
    "synced",
    "mapped",
    "synced",
    "opt",
    "mapped"
  ].join("|")
);

const missingProps = {
  syncNote: null,
  otherNote: null,
  nested: { syncNote: null },
  directUndef: undefined,
  eitherNote: null,
  oneOfNote: null,
  dynField: null,
  node: { openTarget: {} },
  otherTarget: {}
};

assert.equal(
  ReactNullishFallbacks.exactFallbacks(
    missingProps,
    "fb",
    "fb2",
    false,
    makeNotes([]),
    "k"
  ),
  [
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb",
    "fb"
  ].join("|")
);

assert.equal(ReactNullishFallbacks.earlyExitGuard("present", "fb"), "present");
assert.equal(ReactNullishFallbacks.earlyExitGuard(null, "fb"), "fb");

const failClosedProps = {
  syncNote: "live",
  otherNote: "other",
  nested: { syncNote: "nested" },
  directUndef: undefined,
  eitherNote: null,
  oneOfNote: null,
  dynField: null,
  node: { openTarget: {} },
  otherTarget: {}
};

assert.equal(
  ReactNullishFallbacks.failClosedControls(
    failClosedProps,
    "fb",
    null,
    42,
    7,
    new GetterBox()
  ),
  [
    "null",
    "fb",
    "null",
    "42",
    "7",
    "fb",
    "live",
    "live",
    "null",
    "other",
    "null",
    "null",
    "fb",
    "fallback-box"
  ].join("|")
);

const seenPresent = [];
const presentElement = ReactNullishFallbacks.renderArchiveAction(
  presentProps,
  true,
  anchor => seenPresent.push(anchor)
);
const presentButton = presentElement.props.children;
assert.equal(presentButton.props["aria-label"], "blk-1");
assert.equal(presentButton.props.title, "blk-1");
presentButton.props.onClick({});
assert.deepEqual(seenPresent, ["blk-1", "blk-1"]);

const seenMissing = [];
const missingElement = ReactNullishFallbacks.renderArchiveAction(
  missingProps,
  true,
  anchor => seenMissing.push(anchor)
);
const missingButton = missingElement.props.children;
assert.equal(missingButton.props["aria-label"], "none");
assert.equal(missingButton.props.title, "missing");
missingButton.props.onClick({});
assert.equal(seenMissing.length, 2);
assert.strictEqual(seenMissing[0], null);
if (profile === "classic") {
  assert.strictEqual(seenMissing[1], undefined);
} else {
  assert.strictEqual(seenMissing[1], null);
}
