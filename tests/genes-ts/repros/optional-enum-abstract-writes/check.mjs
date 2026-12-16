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
  execFileSync(command, args, { cwd: root, stdio: "inherit" });

/** Returns one generated static method, so each check names its own path. */
function methodSource(text, name) {
  const start = text.indexOf(`\tstatic ${name}(`);
  assert.ok(start >= 0, `Missing generated method ${name}`);
  const end = text.indexOf("\n\t}", start);
  assert.ok(end >= 0, `Missing end of generated method ${name}`);
  return text.slice(start, end);
}

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
run("haxe", [`${relative}/build-ts.hxml`]);
const source = readFileSync(path.join(fixture, "out/typescript/OptionalKindWrites.ts"), "utf8");

// A `@:ts.optional` property is `T | undefined` in TypeScript. A present
// value is written as it is: no assertion to Haxe's `T | null`.
assert.ok(source.includes('kind?: ("auto" | "full") | undefined'), "optional property type");
for (const [method, fragments] of [
  ["fromParameter", ['return {"kind": kind};']],
  ["fromPinnedParameter", ['return {"stage": stage};']],
  ["throughCall", ['OptionalKindWrites.read({"kind": kind})']],
  ["nested", ['return {"options": {"kind": kind}};']],
  ["assigned", ["options.kind = kind;", "options.stage = stage;"]],
  ["fromLoop", ['out.push({"kind": kind});', 'out.push({"kind": kind1});']],
  // TypeScript sees this parameter as `string`, so an assertion stays.
  ["fromBroadParameter", ['return {"kind": (kind as "auto" | "full")};']],
]) {
  const body = methodSource(source, method);
  for (const fragment of fragments)
    assert.ok(body.includes(fragment), `${method} must contain ${fragment}:\n${body}`);
  assert.ok(!body.includes("| null"), `${method} must not assert to a null union:\n${body}`);
}

// Controls. A nullable value still becomes `undefined` at the optional
// property. An ordinary Haxe optional field keeps its `T | null` contract.
assert.ok(methodSource(source, "fromNullable").includes('return {"kind": (kind ?? undefined)};'),
  "nullable writes keep their undefined normalization");
assert.ok(methodSource(source, "ordinaryOptional").includes('return {"plain": (kind as "auto" | "full" | null)};'),
  "ordinary optional fields are unchanged");

runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.consumer.json`]);
run(process.execPath, [`${relative}/out/runtime/out/typescript/index.js`]);
run(process.execPath, [`${relative}/runtime.mjs`, `${relative}/out/runtime/out/typescript/OptionalKindWrites.js`]);
run("haxe", [`${relative}/build-classic.hxml`]);
run(process.execPath, [`${relative}/out/classic/index.js`]);
run(process.execPath, [`${relative}/runtime.mjs`, `${relative}/out/classic/OptionalKindWrites.js`]);
console.log("Optional enum-abstract writes: output shape, strict consumers and both runtimes passed.");
