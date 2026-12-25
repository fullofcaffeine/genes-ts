import assert from "node:assert/strict";
import { pathToFileURL } from "node:url";
import path from "node:path";

const {
  ChildTarget,
  ContravariantHandler,
  MutableHolder,
  ParentTarget,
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
assert.deepEqual(probe.castMutableArrayUpcast([child]), [child]);
assert.deepEqual(probe.castMutableArrayNullable(["a"]), ["a"]);
assert.deepEqual(probe.castReadOnlyToMutableArray([child]), [child]);
assert.equal(probe.castOneOf2Downcast(child), child);
assert.deepEqual(probe.keepAssignableDependencyList([child]), [child]);
assert.equal(probe.keepAssignableOneOf2(child), child);
assert.equal(probe.keepAssignableReorderedEither("ok"), "ok");
assert.equal(probe.castNarrowedNullOpaqueString("opaque"), "opaque");
assert.equal(probe.castNarrowedNullOpaqueString(null), "fallback");
assert.equal(probe.keepAssignableNumeric(7), 7);
assert.equal(probe.keepDynamicSource("dyn"), "dyn");
assert.equal(probe.castUnrelatedPrimitive("42"), "42");
assert.equal(probe.castModeFromInt(7), 7);
assert.deepEqual(probe.castModesLocal(["fast"]), ["fast"]);
assert.deepEqual(probe.castModesReturn(["safe"]), ["safe"]);
const fromMode = probe.castFromModeSource();
assert.equal(fromMode.fromCall, "fast");
assert.equal(fromMode.fromField, "safe");
assert.equal(probe.castDirectModeLocalAndReassign("fast", "safe"), "fast");
assert.equal(probe.castDirectModeLocalAndReassign("", "safe"), "safe");
assert.equal(probe.castGenericTaggedArg({ item: 99, mode: "fast" }), 99);
assert.equal(probe.castTsOptionalRecordLiteral("opt-lit").item, "opt-lit");
assert.equal(probe.castTsOptionalFieldAssign({}, "opt-set").item, "opt-set");
const undefOpt = probe.castUndefinableOptionalArgs("u-target", "fast");
assert.equal(undefOpt.target, "u-target");
assert.equal(undefOpt.mode, "fast");
const dict = { a: "one" };
assert.equal(probe.castDynamicAccessToTarget(dict), dict);
assert.equal(probe.castTargetToDynamicInt(child), child);
assert.equal(probe.castEitherToTarget("either"), "either");
assert.equal(probe.castTargetToEither(child), child);
assert.equal(probe.castAnyTypedHost("host"), "host");
const handler = new ContravariantHandler(() => {});
assert.equal(probe.castHandlerToParent(handler), handler);
assert.equal(probe.castHandlerToNullable(handler), handler);
const sender = {
  lastCount: 0,
  send(msg, count) {
    this.lastCount = count == null ? msg.length : count;
  }
};
assert.equal(probe.castRichSenderCall(sender), 2);
const holder = new MutableHolder(new ParentTarget("before"));
const replacement = new ParentTarget("after");
assert.equal(probe.castWritableFieldAssign(holder, replacement), replacement);
const fn = () => {};
assert.equal(probe.castRequiredToOptionalFn(fn), fn);
assert.deepEqual(probe.castStatementLoop([1, 0, 2, -1, 3]), [1, 2]);
assert.equal(probe.fastCodeAtString("ABC", 1), 66);
assert.equal(probe.unsafeCodeAtString("ABC", 2), 67);
assert.equal(probe.fastCodeAtNarrowedNullString("ABC", 0), 65);
assert.equal(probe.fastCodeAtNarrowedNullString(null, 0), -1);
assert.equal(probe.fastCodeAtAliasString("XYZ", 0), 88);
assert.equal(probe.fastCodeAtExpr("A", "B"), 65);
assert.equal(probe.widenNullableUnknownReturn(null), null);
assert.equal(probe.widenNullableUnknownArg("ok"), "ok");
assert.equal(probe.genericIdentityUnknown("reply"), "reply");
const fakeWidget = { id: "w1" };
assert.equal(probe.castIdenticalTsTypeExterns(fakeWidget), fakeWidget);
assert.equal(probe.castTsTypeExternToAbstract(fakeWidget), fakeWidget);
assert.equal(probe.castJsRequireWithTsTypeOverride(fakeWidget), fakeWidget);
assert.equal(probe.castJsRequireToTsType(fakeWidget), fakeWidget);
assert.equal(probe.castTsTypeToJsRequire(fakeWidget), fakeWidget);
assert.equal(probe.castIdenticalJsRequireCrossModule(fakeWidget), fakeWidget);
assert.equal(probe.castCrossModuleTsTypeTypedef(fakeWidget), fakeWidget);
assert.equal(probe.castIdenticalTsTypeUpcastToNull(fakeWidget), fakeWidget);
assert.equal(probe.castIdenticalTsTypeNarrowedNull(fakeWidget), fakeWidget);
assert.equal(probe.castIdenticalTsTypeNarrowedNull(null), null);
const fakeHandle = { tag: "h1" };
assert.equal(probe.castJsRequireNsToTsTypeNs(fakeHandle), fakeHandle);
const fakeBox = { value: "v" };
assert.equal(probe.castIdenticalGenericTsType(fakeBox), fakeBox);
assert.equal(probe.invokeDirect("direct"), "direct");
assert.equal(probe.readDirectValue(), "hello");
assert.equal(probe.readDirectOnlyValue(), "direct-only");
assert.deepEqual(probe.readDirectOnlyList(), ["direct-item"]);
