import assert from "node:assert/strict";
import { pathToFileURL } from "node:url";
import path from "node:path";

// The fix changes only TypeScript types. Both generated runtimes must write
// the same present values into the optional fields.
const { OptionalKindWrites: probe } = await import(pathToFileURL(path.resolve(process.argv[2])).href);
assert.deepEqual(probe.fromParameter("full"), { kind: "full" });
assert.deepEqual(probe.fromPinnedParameter("page"), { stage: "page" });
assert.equal(probe.throughCall("full"), "full");
assert.deepEqual(probe.nested("auto"), { options: { kind: "auto" } });
assert.deepEqual(probe.assigned("full", "shell"), { kind: "full", stage: "shell" });
assert.deepEqual(probe.fromBroadParameter("auto"), { kind: "auto" });
assert.deepEqual(probe.fromLoop(), [{ kind: "auto" }, { kind: "full" }]);
assert.deepEqual(probe.ordinaryOptional("auto"), { plain: "auto" });
assert.equal(probe.fromNullable(null).kind ?? null, null);
