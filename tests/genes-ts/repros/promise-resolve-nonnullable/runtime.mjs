import assert from "node:assert/strict";
import { pathToFileURL } from "node:url";
import path from "node:path";

const modulePath = process.argv[2];
const isTypeScriptRuntime = modulePath.includes("/typescript/");
const { PromiseResolveProbe: probe } = await import(
  pathToFileURL(path.resolve(modulePath)).href
);

const reply = { status: 200 };
assert.equal(await probe.completed(reply), reply);
assert.equal(await probe.completedInline(reply), reply);
assert.deepEqual(await probe.completedLiteral(), { status: 200 });
const withNote = await probe.completedOptionalLiteral();
assert.deepEqual(withNote, { status: 201 });
assert.equal(Object.hasOwn(withNote, "note"), false);
assert.equal(await probe.completedAlias(reply), reply);
const items = [reply];
assert.equal(await probe.completedArray(items), items);
assert.equal(await probe.completedNarrowed(reply), reply);
assert.deepEqual(await probe.completedNarrowed(null), { status: 0 });
assert.equal(await probe.completedDynamic(reply), reply);
assert.equal(await probe.completedNullable(reply), reply);
assert.equal(await probe.completedNullable(null), null);
assert.equal(await probe.completedExplicitNull(), null);
const customThenable = {
  then(onFulfilled) {
    return Promise.resolve(reply).then(onFulfilled);
  }
};
assert.equal(await probe.completedThenable(customThenable), reply);
assert.equal(await probe.completedPromise(Promise.resolve(reply)), reply);
assert.equal(await probe.completedCrossModuleSubtype(), 202);
assert.equal(
  await probe.completedCrossModuleUnnarrowed({ code: 203, extra: false }),
  203
);
assert.deepEqual(await probe.completedHostReply({ status: "ok" }), {
  status: "ok"
});
assert.deepEqual(await probe.completedTsOptFromPlain({ status: 204 }), {
  status: 204
});
const tsOptNull = await probe.completedTsOptLiteralNullable(null);
assert.equal(tsOptNull.status, 204);
assert.equal(tsOptNull.note, isTypeScriptRuntime ? undefined : null);
const nativeRenamed = await probe.completedNativeRenamedLiteral();
if (isTypeScriptRuntime) {
  assert.deepEqual(nativeRenamed, { http_status: 205 });
} else {
  assert.equal(nativeRenamed.http_status ?? nativeRenamed.status, 205);
}
assert.deepEqual(await probe.completedChainedEnumLiteral(), { mode: "fast" });
assert.equal(await probe.completedChainedDirectMode(), "fast");
assert.deepEqual(await probe.completedModeArray(["fast", "safe"]), [
  "fast",
  "safe"
]);
assert.deepEqual(await probe.completedHostShellAlias({ status: "ok" }), {
  status: "ok"
});
assert.deepEqual(await probe.completedHostShellIdentity({ status: "ok" }), {
  status: "ok"
});
assert.deepEqual(
  await probe.completedModeSlotFromStringSlot({ mode: "safe", ok: true }),
  { mode: "safe", ok: true }
);
assert.equal(await probe.completedUnknownFromBoundary(reply), reply);
assert.equal(await probe.completedUnknownFromBoundaryLocal("hello"), "hello");
assert.equal(await probe.completedUnknownFromBoundaryNullable(null), null);
assert.equal(await probe.completedUnknownFromBoundaryNullable(reply), reply);
assert.deepEqual(await probe.completedUnknownFromBoundaryLiteral(), { status: 206 });
assert.equal(
  await probe.completedUnknownFromBoundaryExistingPromise(Promise.resolve(reply)),
  reply
);
assert.equal(await probe.completedAlreadyUnknown(reply), reply);
assert.equal(await probe.completedUnknownGenericPair(), "hi");
assert.equal(await probe.completedUnknownGenericParam(reply), reply);
assert.equal(await probe.completedUnknownFromBoundaryDynamic(reply), reply);
assert.equal(await probe.completedUnknownFromBoundaryNull(), 42);
assert.equal(await probe.completedUnknownFromTypedNullUnknown(), 42);
assert.equal(await probe.completedUnknownFromRawSyntax(), 123);
assert.equal(await probe.completedUnknownFromNullNarrowedBranch(null), 42);
assert.equal(await probe.completedUnknownAfterEarlyReturn(null), 42);
assert.equal(await probe.completedUnknownAfterEarlyReturn("ok"), "non-null");
assert.equal(await probe.completedUnknownFromTypeofNarrowed("str"), "str");
assert.equal(await probe.completedUnknownFromOptionalField({}), undefined);
assert.equal(await probe.completedUnknownFromOptionalField({ opt: "v" }), "v");
assert.equal(await probe.completedUnknownFromOverriddenCallableVar(), 7);
assert.equal(await probe.completedUnknownFromLocalVar("local"), "local");
const noopConsumer = () => {};
assert.equal(await probe.completedIdenticalConsumerCast(noopConsumer), noopConsumer);
assert.equal(await probe.completedContravariantConsumerCast(noopConsumer), noopConsumer);
const widget = { kind: "widget", id: "w1" };
assert.equal(await probe.completedIdenticalTsTypeCast(widget), widget);
