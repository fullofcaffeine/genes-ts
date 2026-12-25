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
  "completedIdenticalTsTypeCast"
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
  extractFunctionBody(source, "completedIdenticalTsTypeCast").includes(
    "Promise.resolve(widget)"
  ),
  `Expected plain Promise.resolve(widget) for identical @:ts.type externs:\n${source}`
);
assert.ok(
  extractFunctionBody(source, "completedDistinctTsTypeCast").includes(
    "unsafeCast"
  ),
  `Expected distinct @:ts.type externs inside Promise.resolve to keep unsafeCast:\n${source}`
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
run("haxe", [`${relative}/build-classic.hxml`]);
run(process.execPath, [`${relative}/out/classic/index.js`]);
run(process.execPath, [
  `${relative}/runtime.mjs`,
  `${relative}/out/classic/PromiseResolveProbe.js`
]);
console.log(
  "Promise.resolve non-nullable preservation: strict NodeNext/Bundler, consumers and both runtimes passed."
);
