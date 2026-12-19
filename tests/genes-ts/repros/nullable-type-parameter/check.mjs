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
const source = readFileSync(path.join(fixture, "out/typescript/TypeParameterProbe.ts"), "utf8");
const method = (name) => {
  const start = source.search(new RegExp(`static ${name}[<(]`));
  assert.notEqual(start, -1, `${name} is in the output`);
  return source.slice(start, source.indexOf("\n\t}", start));
};
assert.match(method("nullableResult"), /return TypeParameterProbe\.keep\(Register\.unsafeCast<Named>\(/,
  "the argument has the type that the constraint allows");
assert.equal(method("rest").match(/unsafeCast<Named>/g)?.length, 2,
  "each rest argument that can be null gets one assertion");
assert.match(method("guarded"), /keep\(value\)/, "a checked argument needs no assertion");
for (const name of ["free", "nullableConstraint", "optional", "held"])
  assert.doesNotMatch(method(name), /unsafeCast|\)!/, `${name} needs no assertion`);

run("haxe", [`${relative}/build-classic.hxml`]);
const results = [`${relative}/out/runtime/index.js`, `${relative}/out/classic/index.js`]
  .map((file) => run(process.execPath, [file]).split(": ").slice(1).join(": ").trim());
const expected = "red, red, true, 4, blue, 9, 1, 1, 3, red, red, other, red, red, red, true, false, red, red, 2, red, nothing";
assert.deepEqual(results, [expected, expected], "both outputs give the same results");
console.log("Nullable values for type parameters: strict TypeScript and both runtimes passed.");
