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
const source = readFileSync(path.join(fixture, "out/typescript/NullableBranchProbe.ts"), "utf8");
const method = (name) => {
  const start = source.search(new RegExp(`static ${name}[<(]`));
  assert.notEqual(start, -1, `${name} is in the output`);
  return source.slice(start, source.indexOf("\n\t}", start));
};
/** Counts the assertions of both kinds: `unsafeCast<T>(value)` and `value!`. */
const assertions = (name) => method(name).match(/unsafeCast|\)!/g)?.length ?? 0;
assert.match(method("numberArgument"), /\(use\) \? \(\(props\.count \?\? null\)\)! : 1\)/,
  "only the branch that can be null gets the assertion");
assert.equal(assertions("wholeCondition"), 1, "a condition that can be null gets one assertion");
for (const name of ["nullable", "guarded", "opaque", "thrown"])
  assert.equal(assertions(name), 0, `${name} needs no assertion`);

run("haxe", [`${relative}/build-classic.hxml`]);
const results = [`${relative}/out/runtime/out/typescript/index.js`, `${relative}/out/classic/index.js`]
  .map((file) => run(process.execPath, [file]).split(": ").slice(1).join(": ").trim());
const expected = "red red red red red label a style label nothing nothing other red own label 8/8/4/4/8/8 caught failed no color label generic 2/2/2/2/2/2 passed reads: 1";
assert.deepEqual(results, [expected, expected], "both outputs give the same results");
console.log("Nullable condition branches: strict TypeScript and both runtimes passed.");
