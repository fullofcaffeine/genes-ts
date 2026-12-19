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
const source = readFileSync(path.join(fixture, "out/typescript/CoalescedStructureProbe.ts"), "utf8");
assert.ok(source.includes("const tmp1: Style | null = (tmp != null) ? tmp : (second.style ?? null);"),
  "a chain of ?? keeps the name in each temporary");
assert.ok(source.includes("const box: Box<string> ="), "type arguments stay");
assert.ok(source.includes('const shown: Box<"block" | "none"> ='), "a closed enum stays closed");
assert.ok(source.includes("const style: Style | null = (use) ?"), "Null is printed once");
assert.match(source, /const style: \{\s+color\?: string \| null\s+\} \| null = /,
  "a structure that the source writes out stays");
assert.equal(source.match(/let style: Style;/g)?.length, 2, "a value that Haxe writes after the declaration counts");
assert.equal(source.match(/let style: \{/g)?.length, 1, "a later value without the name keeps the fields");

run("haxe", [`${relative}/build-classic.hxml`]);
const results = [`${relative}/out/runtime/out/typescript/index.js`, `${relative}/out/classic/index.js`]
  .map((file) => run(process.execPath, [file]).split(": ").slice(1).join(": ").trim());
const expected = [
  // no style, then a style in the props
  "no color/none red/block blue/none red/block no color/none/4 nothing nothing no color/none red/block one/none green/none red/block silver empty/none no color no color silver/red pink no color no color",
  "black/block black/block black/block white/none black/block/2 black/block unused black/block black/block black/block black/block black/block white/none black full/block black black black/grey black black gold+no color"
].join(" ");
assert.deepEqual(results, [expected, expected], "both outputs give the same results");
console.log("Named structures after ??: strict TypeScript and both runtimes passed.");
