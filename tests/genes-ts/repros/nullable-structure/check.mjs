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
const source = readFileSync(path.join(fixture, "out/typescript/NullableStructureProbe.ts"), "utf8");
const method = (name) => {
  const start = source.search(new RegExp(`static ${name}[<(]`));
  assert.notEqual(start, -1, `${name} is in the output`);
  return source.slice(start, source.indexOf("\n\t}", start));
};
assert.match(method("localStyle"), /styleColor\(Register\.unsafeCast<Style>\(value\)\)/,
  "the assertion has the name that the destination has");
for (const [name, count] of [["argument", 1], ["numberArgument", 1], ["built", 2], ["condition", 2]])
  assert.equal(method(name).match(/unsafeCast/g)?.length, count, `${name} gets one assertion for each value`);
for (const name of ["guarded", "nullable", "present", "wider", "shown", "opaque"])
  assert.doesNotMatch(method(name), /unsafeCast/, `${name} needs no assertion`);

run("haxe", [`${relative}/build-classic.hxml`]);
const results = [`${relative}/out/runtime/out/typescript/index.js`, `${relative}/out/classic/index.js`]
  .map((file) => run(process.execPath, [file]).split(": ").slice(1).join(": ").trim());
const expected = "red, nothing, red, red, red, red, green, red, no color, blue, no color, red, nothing, 2, 4, 2, 4, red, red, red, no color, 1.5, 4, grey3";
assert.deepEqual(results, [expected, expected], "both outputs give the same results");
console.log("Nullable structures and numbers: strict TypeScript and both runtimes passed.");
