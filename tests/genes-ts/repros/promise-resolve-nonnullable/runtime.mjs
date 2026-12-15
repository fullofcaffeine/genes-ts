import assert from "node:assert/strict";
import { pathToFileURL } from "node:url";
import path from "node:path";

const { PromiseResolveProbe: probe } = await import(
  pathToFileURL(path.resolve(process.argv[2])).href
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
