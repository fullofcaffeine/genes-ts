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
const source = readFileSync(path.join(fixture, "out/typescript/UndefinedFallbackProbe.ts"), "utf8");
for (const value of [
  `{"color": undefined}`,
  `{"color": (props.name ?? undefined)}`,
  `{"color": ((active) ? (props.name ?? undefined) : undefined)}`,
  `{"width": (props.count ?? undefined)}`,
  `{"any": ((active) ? (props.count ?? undefined) : undefined)}`,
  `{"color": ((active) ? ((strong) ? (props.name ?? undefined) : "weak") : undefined)}`,
  `{"colors": ((active) ? [(props.name ?? null)] : undefined)}`,
])
  assert.ok(source.includes(`return ${value};`), `the output has ${value}`);

run("haxe", [`${relative}/build-classic.hxml`]);
const [typescript, classic] = ["runtime", "classic"].map((output) =>
  run(process.execPath, [`${relative}/out/${output}/index.js`]).trim().split("\n")
    .map((line) => line.split(": ").slice(1).join(": ")));
const full = "red green blue red red red red none/2 red";
const empty = "none none none other none second none none none";
assert.equal(typescript[0], ["none none",
  full, "red red red red red red none/red none/2 red", "none strong none none none none none none none",
  empty, "none none none none none none none/none none none", "none strong none none none none none none none"].join(" "));
assert.equal(typescript[0], classic[0], "both outputs give the same values");
assert.equal(typescript[1], "0, true", "no field with @:ts.optional holds null in TypeScript output, and `last` does");
console.log("Nullable values in fields with @:ts.optional: strict TypeScript and both runtimes passed.");
