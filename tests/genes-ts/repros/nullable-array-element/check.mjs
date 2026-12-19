import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, rmSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { runTypeScriptMatrix } from "../toolchains.mjs";

const fixture = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(fixture, "../../../..");
const relative = path.relative(root, fixture);
const run = (command, args) =>
  execFileSync(command, args, { cwd: root, encoding: "utf8" });

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
run("haxe", [`${relative}/build-ts.hxml`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
const source = readFileSync(path.join(fixture, "out/typescript/NullableElementProbe.ts"), "utf8");
const method = (name) => {
  const start = source.search(new RegExp(`static ${name}[<(]`));
  assert.notEqual(start, -1, `${name} is in the output`);
  return source.slice(start, source.indexOf("\n\t}", start));
};
/** Counts the assertions of both kinds: `unsafeCast<T>(value)` and `value!`. */
const assertions = (name) => method(name).match(/unsafeCast|\)!/g)?.length ?? 0;
assert.match(method("argument"), /sum\(\[1, Register\.unsafeCast<number>\(\(props\.count \?\? null\)\)\]\)/,
  "only the element that can be null gets the assertion");
assert.match(method("rest"), /count\("rest", Register\.unsafeCast<number>\(.*\), 2, Register\.unsafeCast<number>\(/,
  "each rest argument that can be null gets the assertion");
for (const name of ["coalesced", "condition"])
  assert.equal(assertions(name), 1, `${name} gets one assertion`);
for (const name of ["nullable", "inferred", "guarded", "opaque", "nullableRest", "spread"])
  assert.equal(assertions(name), 0, `${name} needs no assertion`);

run("haxe", [`${relative}/build-classic.hxml`]);
const results = [`${relative}/out/runtime/out/typescript/index.js`, `${relative}/out/classic/index.js`]
  .map((file) => run(process.execPath, [file]).split(": ").slice(1).join(": ").trim());
const expected = "label none 5 5 label 4 1 red own+label 6 4 4 label+generic 2 2 label rest4/2/4 sizes4/2 2 spread5/6 4";
assert.deepEqual(results, [expected, expected], "both outputs give the same results");
console.log("Nullable array elements: strict TypeScript and both runtimes passed.");
