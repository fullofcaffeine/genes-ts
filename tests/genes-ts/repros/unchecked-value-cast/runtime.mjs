import assert from "node:assert/strict";
import { pathToFileURL } from "node:url";
import path from "node:path";

const {
  ChildTarget,
  UncheckedCastProbe: probe
} = await import(pathToFileURL(path.resolve(process.argv[2])).href);

probe.evaluations = 0;
assert.equal(probe.castLocal("hello"), "hello");
assert.equal(probe.castReturn("world"), "world");
assert.equal(probe.castSingleEval(), "eval-1");
assert.equal(probe.evaluations, 1);
assert.equal(probe.castCrossModuleArgument("cross"), "cross");
assert.equal(probe.castAssignment("assign"), "assign");
const coll = probe.castArrayAndRecord("coll");
assert.deepEqual(coll.items, ["coll"]);
assert.equal(coll.item, "coll");
assert.equal(probe.castSwitchValue(1, "sw"), "sw");
assert.equal(probe.castSwitchValue(2, "sw").label, "two");
assert.equal(probe.castSwitchValue(0, "sw").label, "default");
assert.equal(probe.castMemberRead({ label: "lbl" }), "lbl");
assert.equal(probe.castNullableMemberRead({ label: "nlbl" }), "nlbl");
const bound = probe.castBoundMethod({
  label: "ok",
  greet() {
    return "bound:" + this.label;
  }
});
assert.equal(bound(), "bound:ok");
const child = new ChildTarget("kind", 9);
assert.equal(probe.castDowncast(child), child);
assert.equal(probe.keepAssignableUpcast(child), child);
assert.equal(probe.keepAssignableNumeric(7), 7);
assert.equal(probe.keepDynamicSource("dyn"), "dyn");
assert.equal(probe.castUnrelatedPrimitive("42"), "42");
assert.equal(probe.invokeDirect("direct"), "direct");
