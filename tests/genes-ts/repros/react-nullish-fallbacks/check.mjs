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

function extractMethod(source, name) {
  const marker = `static ${name}(`;
  const start = source.indexOf(marker);
  assert.notEqual(start, -1, `Expected generated method ${name}`);
  const nextStatic = source.indexOf("\n\tstatic ", start + marker.length);
  return nextStatic === -1 ? source.slice(start) : source.slice(start, nextStatic);
}

rmSync(path.join(fixture, "out"), { recursive: true, force: true });

run("haxe", [`${relative}/build-tsx.hxml`]);
run("haxe", [`${relative}/build-bundler.hxml`]);

const tsxSource = readFileSync(
  path.join(fixture, "out/tsx/ReactNullishFallbacks.tsx"),
  "utf8"
);
const bundlerSource = readFileSync(
  path.join(fixture, "out/bundler/ReactNullishFallbacks.tsx"),
  "utf8"
);

for (const [label, source] of [
  ["NodeNext TSX", tsxSource],
  ["Bundler TSX", bundlerSource]
]) {
  const exactBlock = extractMethod(source, "exactFallbacks");
  for (const localName of [
    "noteEq",
    "noteNeq",
    "noteCoal",
    "noteCompound",
    "noteNegated",
    "nestedSyncNote",
    "optEq",
    "optNeq",
    "optCoal",
    "tsOptEq",
    "tsOptCoal",
    "undefCoal",
    "undefLocalEq",
    "nestedCond",
    "outerToInner",
    "mapCond",
    "guardedLocal",
    "guardedOpt",
    "guardedMap"
  ]) {
    assert.ok(
      exactBlock.includes(`const ${localName}: string =`),
      `${label}: expected exact non-null local 'const ${localName}: string =' in exactFallbacks`
    );
  }
  assert.ok(
    !exactBlock.includes("Register.unsafeCast"),
    `${label}: exactFallbacks must not emit Register.unsafeCast`
  );

  const earlyExitBlock = extractMethod(source, "earlyExitGuard");
  assert.ok(
    earlyExitBlock.includes("const afterExit: string ="),
    `${label}: early-exit guard local must emit exact non-null string`
  );
  assert.ok(
    !earlyExitBlock.includes("Register.unsafeCast"),
    `${label}: earlyExitGuard must not emit Register.unsafeCast`
  );

  const failClosedBlock = extractMethod(source, "failClosedControls");
  assert.ok(
    failClosedBlock.includes("let mutNote: string | null ="),
    `${label}: mutable fallback local must fail closed as string | null`
  );
  assert.ok(
    failClosedBlock.includes("const dynNote: string | null ="),
    `${label}: Dynamic branch in nullable local must fail closed as string | null`
  );
  assert.ok(
    failClosedBlock.includes("const dynPair: any"),
    `${label}: Dynamic fallback local must preserve any`
  );
  assert.ok(
    failClosedBlock.includes("const eitherNote: string | number | null ="),
    `${label}: EitherType union fallback must fail closed with | null`
  );
  assert.ok(
    failClosedBlock.includes("const oneOfNote: string | number | null ="),
    `${label}: @:ts.type union projection fallback must fail closed with | null`
  );
  assert.ok(
    /\b(?:const|let) keptUndef: string \| undefined =/.test(failClosedBlock),
    `${label}: Undefinable local must preserve string | undefined`
  );
  assert.ok(
    failClosedBlock.includes("const castBranch: string | null ="),
    `${label}: cast in conditional branch must fail closed as string | null`
  );
  assert.ok(
    failClosedBlock.includes("const castOuter: string | null ="),
    `${label}: outer cast around conditional must fail closed as string | null`
  );
  assert.ok(
    failClosedBlock.includes("const aliasCondNote: string | null ="),
    `${label}: effectful/alias-invalidated condition must fail closed as string | null`
  );
  assert.ok(
    /\b(?:const|let) aliasBlockNote: string \| null/.test(failClosedBlock),
    `${label}: alias-invalidated block branch must fail closed as string | null`
  );
  assert.ok(
    failClosedBlock.includes("const getterNote: string | null ="),
    `${label}: repeated getter conditional must fail closed as string | null`
  );
  assert.ok(
    failClosedBlock.includes("const reversedNote: string | null ="),
    `${label}: reversed null-check conditional must fail closed as string | null`
  );
  assert.ok(
    failClosedBlock.includes("const mismatchedNote: string | null ="),
    `${label}: mismatched-field conditional must fail closed as string | null`
  );
  assert.ok(
    failClosedBlock.includes("lookupBox((props.otherTarget.blockAnchor ?? null))"),
    `${label}: optional field inside chained non-null receiver call arg must keep ?? null`
  );

  const jsxBlock = extractMethod(source, "renderArchiveAction");
  assert.ok(
    jsxBlock.includes("opt={props.tsOptNote}"),
    `${label}: direct optional JSX prop must preserve undefined without ?? null`
  );
  assert.ok(
    jsxBlock.includes("opt={(flag) ? props.tsOptNote : props.optNote}"),
    `${label}: ternary branches of direct optional JSX prop must preserve undefined without ?? null`
  );
  assert.ok(
    jsxBlock.includes("formatNullable((props.node.openTarget.blockAnchor ?? null))"),
    `${label}: optional field inside call argument of JSX prop must normalize to ?? null`
  );
  assert.ok(
    /onClick=\{function[\s\S]*?props\.node\.openTarget\.blockAnchor \?\? null[\s\S]*?onAnchor\(\(props\.node\.openTarget\.blockAnchor \?\? null\)\)/.test(
      jsxBlock
    ),
    `${label}: optional nested field inside JSX onClick callback (coalesced & direct arg) must normalize to ?? null`
  );
}

runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.bundler.json`]);
run(process.execPath, [
  `${relative}/runtime.mjs`,
  `${relative}/out/runtime/ReactNullishFallbacks.js`,
  "ts"
]);

run("haxe", [`${relative}/build-classic.hxml`]);
run(process.execPath, [
  `${relative}/runtime.mjs`,
  `${relative}/out/classic/ReactNullishFallbacks.js`,
  "classic"
]);

console.log(
  "React nullish fallbacks: exact typing, fail-closed controls, strict TS 5/6/7 + exactOptionalPropertyTypes, and both runtimes passed."
);
