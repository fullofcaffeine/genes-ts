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
  execFileSync(command, args, { cwd: root, stdio: "inherit" });

rmSync(path.join(fixture, "out"), { recursive: true, force: true });
run("haxe", [`${relative}/build-ts.hxml`]);
const cleanProbeTs = readFileSync(
  path.join(fixture, "out/typescript/UncheckedCastProbe.ts"),
  "utf8"
);
const cleanDirectTs = readFileSync(
  path.join(fixture, "out/typescript/UncheckedCastDirect.ts"),
  "utf8"
);

// Verify lexical-binding authority registration under inventory mode matches
// the clean build byte for byte and registers Register only in TS mode.
const tsInventory = spawnSync(
  "haxe",
  [`${relative}/build-ts.hxml`, "-D", "genes.lexical_binding_inventory"],
  { cwd: root, encoding: "utf8" }
);
assert.equal(
  tsInventory.status,
  0,
  `TS lexical-binding inventory build failed:\n${tsInventory.stdout}${tsInventory.stderr}`
);
const inventoryOutput = `${tsInventory.stdout}${tsInventory.stderr}`;
assert.ok(
  inventoryOutput.includes(
    "[GTS-LEXICAL-INVENTORY] UncheckedCastDirect:typescript:root:Register:0,1"
  ),
  `Expected TypeScript Register authority registration in function scope 1 for UncheckedCastDirect:\n${inventoryOutput}`
);
assert.ok(
  inventoryOutput.includes(
    "[GTS-LEXICAL-INVENTORY] UncheckedCastDirect:classic:root:Register:0\n"
  ) &&
    !inventoryOutput.includes(
      "[GTS-LEXICAL-INVENTORY] UncheckedCastDirect:classic:root:Register:0,1"
    ),
  `Classic profile must not register Register in function scope 1 for UncheckedCastDirect:\n${inventoryOutput}`
);
assert.equal(
  readFileSync(
    path.join(fixture, "out/typescript/UncheckedCastProbe.ts"),
    "utf8"
  ),
  cleanProbeTs,
  "Lexical-binding inventory build must be byte-identical to clean TS output"
);
assert.equal(
  readFileSync(
    path.join(fixture, "out/typescript/UncheckedCastDirect.ts"),
    "utf8"
  ),
  cleanDirectTs,
  "Lexical-binding inventory build must be byte-identical for UncheckedCastDirect"
);

// Generated TypeScript shape checks.
assert.ok(
  cleanProbeTs.includes("unsafeCast<UncheckedCastTarget>(source)"),
  `Expected typed Register.unsafeCast<UncheckedCastTarget>(source):\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<CrossTarget>(source)"),
  `Expected planned cross-module Register.unsafeCast<CrossTarget>(source):\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<ChildTarget>(parent)"),
  `Expected Register.unsafeCast<ChildTarget>(parent) for downcast:\n${cleanProbeTs}`
);
assert.ok(
  !cleanProbeTs.includes("unsafeCast<any>"),
  `Must never emit Register.unsafeCast<any>:\n${cleanProbeTs}`
);
assert.ok(
  !cleanProbeTs.includes("unsafeCast<ParentTarget>(child)"),
  `Must not emit redundant unsafeCast on assignable upcast:\n${cleanProbeTs}`
);
assert.ok(
  !cleanProbeTs.includes("unsafeCast<number>(count)"),
  `Must not emit redundant unsafeCast on Int -> Float:\n${cleanProbeTs}`
);
assert.ok(
  !cleanProbeTs.includes("unsafeCast<UncheckedCastTarget>(raw)"),
  `Must not emit redundant unsafeCast on Dynamic source:\n${cleanProbeTs}`
);
assert.ok(
  cleanDirectTs.includes("Register.unsafeCast<CrossTarget>(source)"),
  `Expected Register.unsafeCast<CrossTarget>(source) in direct module function:\n${cleanDirectTs}`
);

runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.bundler.json`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.consumer.json`]);
run(process.execPath, [`${relative}/out/runtime/out/typescript/index.js`]);
run(process.execPath, [
  `${relative}/runtime.mjs`,
  `${relative}/out/runtime/out/typescript/UncheckedCastProbe.js`
]);

run("haxe", [`${relative}/build-classic.hxml`]);
const classicProbeJs = readFileSync(
  path.join(fixture, "out/classic/UncheckedCastProbe.js"),
  "utf8"
);
const classicDirectJs = readFileSync(
  path.join(fixture, "out/classic/UncheckedCastDirect.js"),
  "utf8"
);
assert.ok(
  !classicProbeJs.includes("unsafeCast"),
  `Classic JS must not emit unsafeCast:\n${classicProbeJs}`
);
assert.ok(
  !classicDirectJs.includes("unsafeCast"),
  `Classic JS direct module function must not emit unsafeCast:\n${classicDirectJs}`
);
assert.ok(
  classicDirectJs.includes("return source;"),
  `Classic JS direct module function must preserve plain return source:\n${classicDirectJs}`
);
run(process.execPath, [`${relative}/out/classic/index.js`]);
run(process.execPath, [
  `${relative}/runtime.mjs`,
  `${relative}/out/classic/UncheckedCastProbe.js`
]);
console.log(
  "Unchecked value casts: strict NodeNext/Bundler, consumers, lexical inventory and both runtimes passed."
);
