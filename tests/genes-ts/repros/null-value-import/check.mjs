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
const output = (name) =>
  readFileSync(path.join(fixture, `out/typescript/${name}.ts`), "utf8");
for (const name of ["Argument", "Construct", "ObjectField", "Element", "Branch", "Returned", "Assign", "ResolvedLabel"]) {
  assert.match(output(name), /Register\.unsafeCast<Label>\(null\)/, `${name} names the type`);
  assert.match(output(name), /import type \{Label\} from/, `${name} imports the type`);
}
for (const name of ["Compare", "Optional"])
  assert.doesNotMatch(output(name), /\bLabel\b/, `${name} does not need the type`);
assert.doesNotMatch(output("ResolvedPromise"), /import type/, "Promise.resolve(null) needs no type");
assert.match(output("SameName"), /first: Label = /, "the null does not change the name of another import");

run("haxe", [`${relative}/build-classic.hxml`]);
const results = [`${relative}/out/runtime/index.js`, `${relative}/out/classic/index.js`]
  .map((file) => run(process.execPath, [file]).split(": ").slice(1).join(": ").trim());
const expected = "nothing, nothing, nothing, nothing/first, nothing, nothing, something, nothing, a promise, a promise, nothing, text02";
assert.deepEqual(results, [expected, expected], "both outputs give the same results");
console.log("Null for a class that a module uses in no other place: strict TypeScript and both runtimes passed.");
