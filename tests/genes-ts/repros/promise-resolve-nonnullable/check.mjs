import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, rmSync, writeFileSync } from "node:fs";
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
const source = readFileSync(
  path.join(fixture, "out/typescript/PromiseResolveProbe.ts"),
  "utf8"
);
assert.ok(
  !/Promise\.resolve\([^)]*\|\s*null>\(/.test(source),
  `Non-null Promise.resolve calls must not emit nullable unsafeCast:\n${source}`
);
assert.ok(
  source.includes("Promise.resolve(result)"),
  `Expected direct Promise.resolve(result) without unsafeCast:\n${source}`
);
assert.ok(
  source.includes("Promise.resolve(null)"),
  `Expected explicit Promise.resolve(null) without ThenableStruct cast:\n${source}`
);
assert.ok(
  !source.includes("unsafeCast<ThenableStruct"),
  `Expected Promise.resolve(null) to avoid leaking a ThenableStruct cast:\n${source}`
);
assert.ok(
  source.includes("unsafeCast<CrossReply>(sub)"),
  `Expected planned non-null cross-module assertion for structural subtype:\n${source}`
);
assert.ok(
  source.includes("unsafeCast<CrossUnnarrowedReply>(raw)"),
  `Expected planned non-null cross-module assertion for unnarrowed nullable:\n${source}`
);
assert.ok(
  source.includes("unsafeCast<ModeReply>"),
  `Expected planned non-null assertion for chained enum-abstract object literal:\n${source}`
);
assert.ok(
  source.includes("unsafeCast<HostReply>(raw)"),
  `Expected planned non-null assertion for @:ts.type override mismatch:\n${source}`
);
assert.ok(
  source.includes("unsafeCast<TsOptReply>(plain)"),
  `Expected planned non-null assertion for @:ts.optional mismatch:\n${source}`
);
assert.ok(
  source.includes('Promise.resolve({"http_status": 205})'),
  `Expected @:native field renaming on elided object literal:\n${source}`
);
assert.ok(
  source.includes('unsafeCast<("fast" | "safe")[]>(items)'),
  `Expected planned non-null assertion for nested Array<Mode>:\n${source}`
);
assert.ok(
  source.includes("unsafeCast<HostShellReplyAlias>(raw)"),
  `Expected planned non-null assertion for transparent alias over @:ts.type typedef:\n${source}`
);
assert.ok(
  source.includes("Promise.resolve(value)"),
  `Expected HostShellReply -> HostShellReplyAlias identity elision without unsafeCast:\n${source}`
);
assert.ok(
  source.includes("unsafeCast<ModeSlot>(raw)"),
  `Expected planned non-null assertion for extended typedef ModeSlot:\n${source}`
);
assert.ok(
  source.includes("unsafeCast<DualNestedSlot>(raw)"),
  `Expected planned non-null assertion for nested extended typedef DualNestedSlot:\n${source}`
);
assert.ok(
  source.includes("unsafeCast<NullableModeSlotAlias>(raw)"),
  `Expected planned cast assertion for Null<ModeSlot> typedef alias:\n${source}`
);
assert.ok(
  source.includes('unsafeCast<"cool" | "warm">(slot.a.mode)'),
  `Expected planned cast assertion for chained FAnon copied enum-abstract field:\n${source}`
);

const extractFunctionBody = (text, name) => {
  const match = new RegExp(`static ${name}(?:<[^>]+>)?\\(`).exec(text);
  assert.ok(match, `Expected static ${name} in generated TS:\n${text}`);
  const start = match.index;
  const next = text.indexOf("\n\tstatic ", start + 1);
  return next === -1 ? text.slice(start) : text.slice(start, next);
};

for (const fnName of [
  "completedUnknownFromBoundary",
  "completedUnknownFromBoundaryLocal",
  "completedUnknownFromBoundaryNullable",
  "completedUnknownFromBoundaryLiteral",
  "completedUnknownFromBoundaryExistingPromise",
  "completedAlreadyUnknown",
  "completedUnknownGenericPair",
  "completedUnknownGenericParam",
  "completedUnknownFromBoundaryDynamic",
  "completedUnknownFromBoundaryNull",
  "completedUnknownFromTypedNullUnknown",
  "completedUnknownFromRawSyntax",
  "completedUnknownFromNullNarrowedBranch",
  "completedUnknownAfterEarlyReturn",
  "completedUnknownFromTypeofNarrowed",
  "completedUnknownFromOptionalField",
  "completedUnknownFromOverriddenCallableVar",
  "completedUnknownFromLocalVar",
  "completedIdenticalTsTypeCast",
  "completedIdenticalConsumerCast"
]) {
  const body = extractFunctionBody(source, fnName);
  assert.ok(
    !body.includes("unsafeCast"),
    `Expected ${fnName} to elide Register.unsafeCast:\n${body}`
  );
}
assert.ok(
  extractFunctionBody(source, "completedUnknownFromBoundary").includes(
    "Promise.resolve<unknown>(reply)"
  ),
  `Expected Promise.resolve<unknown>(reply) for Unknown.fromBoundary(reply):\n${source}`
);
assert.ok(
  extractFunctionBody(source, "completedAlreadyUnknown").includes(
    "Promise.resolve(raw)"
  ),
  `Expected plain Promise.resolve(raw) when argument is already unknown:\n${source}`
);
assert.ok(
  extractFunctionBody(source, "completedUnknownFromTypedNullUnknown").includes(
    "Promise.resolve<unknown>(null)"
  ),
  `Expected Promise.resolve<unknown>(null) for (null : Null<Unknown>):\n${source}`
);
assert.ok(
  extractFunctionBody(source, "completedUnknownFromRawSyntax").includes(
    "Promise.resolve<unknown>(123)"
  ),
  `Expected Promise.resolve<unknown>(123) for raw syntax expression:\n${source}`
);
assert.ok(
  extractFunctionBody(source, "completedUnknownFromNullNarrowedBranch").includes(
    "Promise.resolve<unknown>(raw)"
  ) &&
    extractFunctionBody(source, "completedUnknownAfterEarlyReturn").includes(
      "Promise.resolve<unknown>(raw)"
    ) &&
    extractFunctionBody(source, "completedUnknownFromTypeofNarrowed").includes(
      "Promise.resolve<unknown>(raw)"
    ) &&
    extractFunctionBody(source, "completedUnknownFromOptionalField").includes(
      "Promise.resolve<unknown>("
    ) &&
    extractFunctionBody(
      source,
      "completedUnknownFromOverriddenCallableVar"
    ).includes("Promise.resolve<unknown>(PromiseResolveProbe.makeNumericUnknown())") &&
    extractFunctionBody(source, "completedUnknownFromLocalVar").includes(
      "Promise.resolve<unknown>(copy)"
    ),
  `CFA-narrowed params, optional fields, callable FVar overrides, and TVar locals must keep Promise.resolve<unknown>(...):\n${source}`
);
assert.ok(
  extractFunctionBody(source, "completedIdenticalTsTypeCast").includes(
    "Promise.resolve(widget)"
  ),
  `Expected plain Promise.resolve(widget) for identical @:ts.type externs:\n${source}`
);
assert.ok(
  extractFunctionBody(source, "completedIdenticalConsumerCast").includes(
    "Promise.resolve(consumer)"
  ),
  `Expected plain Promise.resolve(consumer) for identical generic @:ts.type consumer:\n${source}`
);
assert.ok(
  extractFunctionBody(source, "completedDistinctTsTypeCast").includes(
    "unsafeCast"
  ),
  `Expected distinct @:ts.type externs inside Promise.resolve to keep unsafeCast:\n${source}`
);
assert.ok(
  extractFunctionBody(source, "completedContravariantConsumerCast").includes(
    "unsafeCast"
  ),
  `Expected contravariant ConsumerA<SubItem> -> ConsumerB<BaseItem> inside Promise.resolve to keep unsafeCast:\n${source}`
);

runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.bundler.json`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.consumer.json`]);
run(process.execPath, [`${relative}/out/runtime/out/typescript/index.js`]);
run(process.execPath, [
  `${relative}/runtime.mjs`,
  `${relative}/out/runtime/out/typescript/PromiseResolveProbe.js`
]);
run("haxe", [`${relative}/build-ts.hxml`, "-D", "genes.ts.dynamic_unknown"]);
const dynamicUnknownSource = readFileSync(
  path.join(fixture, "out/typescript/PromiseResolveProbe.ts"),
  "utf8"
);
assert.ok(
  !extractFunctionBody(
    dynamicUnknownSource,
    "completedUnknownFromBoundaryDynamic"
  ).includes("unsafeCast"),
  `Under genes.ts.dynamic_unknown, Promise.resolve(Unknown.fromBoundary(raw)) must not emit unsafeCast:\n${dynamicUnknownSource}`
);
assert.ok(
  extractFunctionBody(
    dynamicUnknownSource,
    "completedUnknownFromBoundaryDynamic"
  ).includes("Promise.resolve(raw)"),
  `Under genes.ts.dynamic_unknown, Dynamic is already unknown so Promise.resolve(raw) needs no redundant type arg:\n${dynamicUnknownSource}`
);
assert.ok(
  extractFunctionBody(
    dynamicUnknownSource,
    "completedUnknownFromTypedNullUnknown"
  ).includes("Promise.resolve<unknown>(null)"),
  `Under genes.ts.dynamic_unknown, (null : Null<Unknown>) must keep Promise.resolve<unknown>(null):\n${dynamicUnknownSource}`
);
assert.ok(
  extractFunctionBody(
    dynamicUnknownSource,
    "completedUnknownFromRawSyntax"
  ).includes("Promise.resolve<unknown>(123)"),
  `Under genes.ts.dynamic_unknown, js.Syntax.code("123") must keep Promise.resolve<unknown>(123):\n${dynamicUnknownSource}`
);
run("haxe", [`${relative}/build-ts-dynamic-unknown.hxml`]);
const dynamicUnknownProbeTs = readFileSync(
  path.join(
    fixture,
    "out/typescript-dynamic-unknown/DynamicUnknownProbe.ts"
  ),
  "utf8"
);
assert.ok(
  !dynamicUnknownProbeTs.includes("unsafeCast") &&
    !dynamicUnknownProbeTs
      .replace(/from "\.\/genes\/Register\.js"/g, "")
      .includes("Register."),
  `DynamicUnknownProbe must elide all unsafeCast calls cleanly:\n${dynamicUnknownProbeTs}`
);
assert.ok(
  extractFunctionBody(
    dynamicUnknownProbeTs,
    "completedUnknownFromBoundaryDynamic"
  ).includes("Promise.resolve(raw)") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownFromDynamicField"
    ).includes("Promise.resolve(DynamicUnknownProbe.cachedDynamic)") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownFromDynamicCall"
    ).includes("Promise.resolve(DynamicUnknownProbe.getDynamic())"),
  `Direct unknown references under genes.ts.dynamic_unknown must omit redundant <unknown>:\n${dynamicUnknownProbeTs}`
);
assert.ok(
  extractFunctionBody(
    dynamicUnknownProbeTs,
    "completedUnknownFromNarrowedDynamic"
  ).includes("Promise.resolve<unknown>(raw)") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownFromExternUndefined"
    ).includes("Promise.resolve<unknown>(undefined)") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownFromTypedNullUnknown"
    ).includes("Promise.resolve<unknown>(null)") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownFromRawSyntax"
    ).includes("Promise.resolve<unknown>(123)") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownFromBoundaryNull"
    ).includes("Promise.resolve<unknown>(null)") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownFromNullNarrowedDynamic"
    ).includes("Promise.resolve<unknown>(raw)") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownAfterEarlyReturnDynamic"
    ).includes("Promise.resolve<unknown>(raw)") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownFromTypeofDynamic"
    ).includes("Promise.resolve<unknown>(raw)") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownFromOptionalDynamicField"
    ).includes("Promise.resolve<unknown>((holder.opt ?? null))") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownFromOverriddenCallableVar"
    ).includes("Promise.resolve<unknown>(DynamicUnknownProbe.makeNumericDynamic())") &&
    extractFunctionBody(
      dynamicUnknownProbeTs,
      "completedUnknownFromBoundaryString"
    ).includes("Promise.resolve<unknown>(s)"),
  `Narrowed, extern, literal, and raw-syntax sources under genes.ts.dynamic_unknown must keep Promise.resolve<unknown>(...):\n${dynamicUnknownProbeTs}`
);
// Isolate typechecking of the dynamic_unknown probe from unrelated Dynamic internals
// inside the generated genes/Register.ts runtime helper, while ensuring DynamicUnknownProbe.ts
// itself references no members on Register.
rmSync(
  path.join(fixture, "out/typescript-dynamic-unknown/genes/Register.ts"),
  { force: true }
);
writeFileSync(
  path.join(fixture, "out/typescript-dynamic-unknown/genes/Register.d.ts"),
  "export declare const Register: Record<string, never>;\n"
);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.dynamic-unknown.json`]);
run("haxe", [`${relative}/build-classic.hxml`]);
run(process.execPath, [`${relative}/out/classic/index.js`]);
run(process.execPath, [
  `${relative}/runtime.mjs`,
  `${relative}/out/classic/PromiseResolveProbe.js`
]);
console.log(
  "Promise.resolve non-nullable preservation: strict NodeNext/Bundler, consumers and both runtimes passed."
);
