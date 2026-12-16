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

function methodBlock(source, signature, label) {
  const match = source.match(signature);
  assert.ok(match, `Missing generated method ${label}`);
  return match[0];
}

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
run("haxe", [`${relative}/build-ts.hxml`]);

const probeSource = readFileSync(
  path.join(fixture, "out/typescript/ClosureNullableParamsProbe.ts"),
  "utf8"
);
const directAdderSource = readFileSync(
  path.join(fixture, "out/typescript/DirectNullableAdder.ts"),
  "utf8"
);

// Unguarded nullable numeric closure operands keep explicit Register.unsafeCast<number>.
const unguardedLeading = methodBlock(
  probeSource,
  /\bstatic unguardedLeading\(\)[\s\S]*?\n\t\}/,
  "unguardedLeading"
);
assert.ok(
  unguardedLeading.includes("Register.unsafeCast<number>(a) + b.length"),
  `Expected unguarded leading nullable param to bridge to number:\n${unguardedLeading}`
);

const unguardedTrailing = methodBlock(
  probeSource,
  /\bstatic unguardedTrailing\(\)[\s\S]*?\n\t\}/,
  "unguardedTrailing"
);
assert.ok(
  unguardedTrailing.includes("a + Register.unsafeCast<number>(b)"),
  `Expected unguarded trailing nullable param to bridge to number:\n${unguardedTrailing}`
);

// Defaulted and explicitly guarded parameters stay cast-free.
for (const name of [
  "defaultedLeading",
  "defaultedIdentity",
  "guardedReassign",
  "guardedEarlyReturn",
  "stringConcat",
  "narrowedRelational"
]) {
  const block = methodBlock(
    probeSource,
    new RegExp(`\\bstatic ${name}\\([\\s\\S]*?\\n\\t\\}`),
    name
  );
  assert.ok(
    !block.includes("Register.unsafeCast"),
    `${name} must not emit redundant Register.unsafeCast:\n${block}`
  );
}

// Reassigning a defaulted parameter to null must restore the numeric cast.
const invalidated = methodBlock(
  probeSource,
  /\bstatic invalidatedDefault\([\s\S]*?\n\t\}/,
  "invalidatedDefault"
);
assert.ok(
  invalidated.includes("Register.unsafeCast<number>(a) + 2"),
  `invalidatedDefault must restore numeric cast after nullable assignment:\n${invalidated}`
);

// Direct @:genes.moduleFunction module must retain Register import when casting.
assert.ok(
  directAdderSource.includes("Register.unsafeCast<number>(x) + y"),
  `DirectNullableAdder must emit nullable numeric bridge:\n${directAdderSource}`
);
assert.ok(
  directAdderSource.includes('import {Register} from "./genes/Register.js"'),
  `DirectNullableAdder must retain genes.Register import:\n${directAdderSource}`
);

runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
run(process.execPath, [`${relative}/out/runtime/out/typescript/index.js`]);

run("haxe", [`${relative}/build-classic.hxml`]);
const classicSource = readFileSync(
  path.join(fixture, "out/classic/ClosureNullableParamsProbe.js"),
  "utf8"
);
assert.ok(
  !classicSource.includes("unsafeCast"),
  "Classic JS output must never emit TypeScript unsafeCast bridges"
);
run(process.execPath, [`${relative}/out/classic/index.js`]);

console.log("Closure nullable params: narrowing, strict TS matrix, direct module function, and classic parity passed.");
