import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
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
/** Counts the assertions of both kinds: `unsafeCast<T>(value)` and `value!`. */
const assertions = (name) => method(name).match(/unsafeCast|\)!/g)?.length ?? 0;
assert.match(method("localStyle"), /styleColor\(\(value\)!\)/,
  "only the null goes, so the local keeps its TypeScript type");
for (const [name, count] of [["argument", 1], ["numberArgument", 1], ["built", 2], ["fields", 2], ["condition", 2]])
  assert.equal(assertions(name), count, `${name} gets one assertion for each value`);
for (const name of ["sameReturned", "sameInitial", "sameAssigned"])
  assert.match(method(name), /unsafeCast<Named>\(/, `${name} names the type`);
for (const name of ["guarded", "nullable", "present", "wider", "presentField", "shown", "shownField", "opaqueField", "opaque"])
  assert.equal(assertions(name), 0, `${name} needs no assertion`);

run("haxe", [`${relative}/build-classic.hxml`]);
const results = [`${relative}/out/runtime/out/typescript/index.js`, `${relative}/out/classic/index.js`]
  .map((file) => run(process.execPath, [file]).split(": ").slice(1).join(": ").trim());
const expected = "red, nothing, red, red, red, red, green, red, no color, blue, no color, red, nothing, 2, 4, 2, 4, red, 4, green, green, green, red, red, no color, 1.5, 8, 4, 4, 7, grey3";
assert.deepEqual(results, [expected, expected], "both outputs give the same results");
// TypeScript must still report a difference that is not about null.
run("haxe", [`${relative}/build-rejected.hxml`]);
const rejected = readFileSync(path.join(fixture, "out/rejected/RejectedProbe.ts"), "utf8").split("\n");
const check = spawnSync(process.execPath,
  ["scripts/run-typescript.mjs", "apiBridge", "-p", `${relative}/tsconfig.rejected.json`], { cwd: root, encoding: "utf8" });
const reported = [...check.stdout.matchAll(/RejectedProbe\.ts\((\d+),\d+\): error/g)]
  .map((match) => rejected[Number(match[1]) - 1].match(/strict\(|half\(|width\(/)?.[0]);
assert.deepEqual(reported, ["strict(", "half(", "width("], "a wrong field type and a wrong cast stay errors");
console.log("Nullable structures and numbers: strict TypeScript and both runtimes passed.");
