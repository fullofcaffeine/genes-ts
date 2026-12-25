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
const cleanDirectValueTs = readFileSync(
  path.join(fixture, "out/typescript/UncheckedCastDirectValue.ts"),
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
assert.equal(
  readFileSync(
    path.join(fixture, "out/typescript/UncheckedCastDirectValue.ts"),
    "utf8"
  ),
  cleanDirectValueTs,
  "Lexical-binding inventory build must be byte-identical for UncheckedCastDirectValue"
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
  cleanProbeTs.includes("unsafeCast<ParentTarget[]>(children)"),
  `Expected invariant mutable Array<ChildTarget> -> Array<ParentTarget> to keep unsafeCast:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<(string | null)[]>(items)"),
  `Expected invariant mutable Array<String> -> Array<Null<String>> to keep unsafeCast:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<ParentTarget[]>(items)"),
  `Expected ReadOnlyArray<ChildTarget> -> mutable Array<ParentTarget> to keep unsafeCast:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<ChildTarget | string>(value)"),
  `Expected OneOf2<ParentTarget, String> -> OneOf2<ChildTarget, String> downcast to keep unsafeCast:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("const list: ParentTarget[] = children;") &&
    cleanProbeTs.includes("const widened: ParentTarget | string = value;") &&
    cleanProbeTs.includes("const reordered: string | number = value;"),
  `Expected covariant DependencyList, OneOf2, and reordered EitherType casts to elide unsafeCast:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<string>(raw)"),
  `Expected narrowed Null<@:ts.type("unknown") abstract> cast to keep Register.unsafeCast<string>(raw):\n${cleanProbeTs}`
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
  cleanProbeTs.includes('unsafeCast<"fast" | "safe">(raw)') &&
    !cleanProbeTs.includes('unsafeCast<"fast" | "safe">(raw) as'),
  `Expected closed enum-abstract cast without redundant outer 'as':\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes('unsafeCast<("fast" | "safe")[]>(raw)'),
  `Expected -dce full captured closed enum-abstract array cast:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes(
    "const fromCall: UncheckedCastTarget = Register.unsafeCast<UncheckedCastTarget>(UncheckedCastProbe.currentMode());"
  ) &&
    cleanProbeTs.includes(
      "const fromField: UncheckedCastTarget = Register.unsafeCast<UncheckedCastTarget>(UncheckedCastProbe.savedMode);"
    ),
  `cachedInitializerTsType must not unwrap preserved unchecked casts to enum-abstract sources:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes(
    'const directInit: "fast" | "safe" = Register.unsafeCast<"fast" | "safe">(rawA);'
  ) &&
    cleanProbeTs.includes(
      'reassigned = Register.unsafeCast<"fast" | "safe">(rawB);'
    ),
  `Direct enum-abstract local init and reassignment must preserve captured CastMode target under -dce full:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes(
    'Register.unsafeCast<{\n\t\t\titem: number,\n\t\t\tmode: "fast" | "safe"\n\t\t}>(raw)'
  ) ||
    /Register\.unsafeCast<\{\s*item:\s*number,\s*mode:\s*"fast" \| "safe"\s*\}>\(raw\)/.test(
      cleanProbeTs
    ),
  `Generic method argSourceExpected must substitute method type param T -> number:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes(
    '"item": Register.unsafeCast<UncheckedCastTarget>(rawOptional)'
  ) &&
    cleanProbeTs.includes(
      "holder.item = Register.unsafeCast<UncheckedCastTarget>(rawOptional);"
    ),
  `@:ts.optional fields must not leak synthetic | null into unchecked cast targets:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes(
    "takeUndefinableTarget(Register.unsafeCast<UncheckedCastTarget | undefined>(rawTarget))"
  ) &&
    cleanProbeTs.includes(
      'takeUndefinableMode(Register.unsafeCast<"fast" | "safe" | undefined>(rawMode))'
    ),
  `Optional Undefinable<T> parameters must not leak synthetic | null into unchecked cast targets:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<UncheckedCastTarget>(dict)"),
  `Expected cast from DynamicAccess<String>:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<{[key: string]: number}>(target)"),
  `Expected cast to Dynamic<Int>:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<UncheckedCastTarget>(either)"),
  `Expected cast from EitherType<String, Int>:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<string | number>(target)"),
  `Expected cast to EitherType<String, Int>:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<ContravariantHandler<ParentTarget>>(handler)"),
  `Expected invariant generic cast on ContravariantHandler<ChildTarget> -> ParentTarget:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<ContravariantHandler<string | null>>(handler)"),
  `Expected invariant generic cast on ContravariantHandler<String> -> Null<String>:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<RichSenderExtern>(sender).send(\"hi\", 2)"),
  `Expected downcast preserved when calling subclass optional-parameter method:\n${cleanProbeTs}`
);
assert.ok(
  cleanProbeTs.includes("unsafeCast<MutableHolder>(holder).item = next;"),
  `Expected downcast preserved on write target assigning to readonly interface property:\n${cleanProbeTs}`
);
assert.ok(
  /unsafeCast<\(\([^)]*\?[^)]*\) => void\)>\(fn\)|unsafeCast<\([^)]*\?[^)]*\) => void>\(fn\)/.test(
    cleanProbeTs
  ),
  `Expected cast when adapting required parameter function to optional parameter function:\n${cleanProbeTs}`
);

const extractFunctionBody = (source, name) => {
  const start = source.indexOf(`static ${name}(`);
  assert.notEqual(start, -1, `Expected static ${name} in generated TS:\n${source}`);
  const next = source.indexOf("\n\tstatic ", start + 1);
  return next === -1 ? source.slice(start) : source.slice(start, next);
};

// Gap 1: StringTools.fastCodeAt / unsafeCodeAt elide structural unsafeCast on String.
const fastCodeAtBody = extractFunctionBody(cleanProbeTs, "fastCodeAtString");
assert.ok(
  fastCodeAtBody.includes("return s.charCodeAt(index);") &&
    !fastCodeAtBody.includes("unsafeCast"),
  `Expected StringTools.fastCodeAt on String to emit s.charCodeAt(index) without unsafeCast:\n${fastCodeAtBody}`
);
const unsafeCodeAtBody = extractFunctionBody(cleanProbeTs, "unsafeCodeAtString");
assert.ok(
  unsafeCodeAtBody.includes("return s.charCodeAt(index);") &&
    !unsafeCodeAtBody.includes("unsafeCast"),
  `Expected StringTools.unsafeCodeAt on String to emit s.charCodeAt(index) without unsafeCast:\n${unsafeCodeAtBody}`
);
const fastCodeAtNarrowedBody = extractFunctionBody(
  cleanProbeTs,
  "fastCodeAtNarrowedNullString"
);
assert.ok(
  fastCodeAtNarrowedBody.includes("return s.charCodeAt(index);") &&
    !fastCodeAtNarrowedBody.includes("unsafeCast"),
  `Expected narrowed Null<String> fastCodeAt to elide unsafeCast:\n${fastCodeAtNarrowedBody}`
);
const fastCodeAtAliasBody = extractFunctionBody(
  cleanProbeTs,
  "fastCodeAtAliasString"
);
assert.ok(
  fastCodeAtAliasBody.includes("return s.charCodeAt(index);") &&
    !fastCodeAtAliasBody.includes("unsafeCast"),
  `Expected String typedef alias fastCodeAt to elide unsafeCast:\n${fastCodeAtAliasBody}`
);
const fastCodeAtExprBody = extractFunctionBody(cleanProbeTs, "fastCodeAtExpr");
assert.ok(
  fastCodeAtExprBody.includes("(a + b).charCodeAt(0)") &&
    !fastCodeAtExprBody.includes("unsafeCast"),
  `Expected compound String expression fastCodeAt to preserve grouping without unsafeCast:\n${fastCodeAtExprBody}`
);
assert.ok(
  extractFunctionBody(cleanProbeTs, "fastCodeAtNonStringStructuralCast").includes(
    "unsafeCast"
  ),
  `Non-String structural charCodeAt cast must keep unsafeCast:\n${cleanProbeTs}`
);
assert.ok(
  extractFunctionBody(cleanProbeTs, "fastCodeAtWrongSignatureCast").includes(
    "unsafeCast"
  ),
  `Wrong-return charCodeAt cast on String must keep unsafeCast:\n${cleanProbeTs}`
);
assert.ok(
  extractFunctionBody(cleanProbeTs, "fastCodeAtUnnarrowedNullString").includes(
    "unsafeCast"
  ),
  `Unnarrowed Null<String> structural charCodeAt cast must keep unsafeCast:\n${cleanProbeTs}`
);

// Gap 2: Widening Null<Unknown> and Unknown.fromBoundary to unknown elides unsafeCast.
for (const fnName of [
  "widenNullableUnknownReturn",
  "widenNullableUnknownArg",
  "genericIdentityUnknown"
]) {
  const body = extractFunctionBody(cleanProbeTs, fnName);
  assert.ok(
    !body.includes("unsafeCast"),
    `Expected ${fnName} to elide Register.unsafeCast<unknown>:\n${body}`
  );
}

// Gap 3: Identical @:ts.type / @:jsRequire externs elide unsafeCast; distinct or nullable fail closed.
for (const fnName of [
  "castIdenticalTsTypeExterns",
  "castTsTypeExternToAbstract",
  "castJsRequireWithTsTypeOverride",
  "castJsRequireToTsType",
  "castTsTypeToJsRequire",
  "castIdenticalJsRequireCrossModule",
  "castJsRequireNsToTsTypeNs",
  "castCrossModuleTsTypeTypedef",
  "castIdenticalTypeofTsType",
  "castIdenticalGenericTsType",
  "castIdenticalTsTypeUpcastToNull",
  "castIdenticalTsTypeNarrowedNull",
  "castRawArrayAtomic",
  "castBoxSwappedEither"
]) {
  const body = extractFunctionBody(cleanProbeTs, fnName);
  assert.ok(
    !body.includes("unsafeCast"),
    `Expected ${fnName} to elide no-op Register.unsafeCast:\n${body}`
  );
}
for (const fnName of [
  "castDistinctTsTypeExterns",
  "castDistinctPkgTsTypeExterns",
  "castJsRequireOverrideToUnoverridden",
  "castNullableIdenticalTsType",
  "castJsRequireToTypeofTsType",
  "castInstanceTypeToTsType",
  "castGenericTsTypeVariantMismatch",
  "castExternBackedOverriddenTypedef",
  "castEitherBackedOverriddenTypedef",
  "castToExternBackedUnknownTypedef",
  "castToGenericEitherUnknownTypedef",
  "castRawArraySwappedEither"
]) {
  const body = extractFunctionBody(cleanProbeTs, fnName);
  assert.ok(
    body.includes("unsafeCast"),
    `Expected ${fnName} to retain Register.unsafeCast for soundness:\n${body}`
  );
}

const cleanLocalScopeBTs = readFileSync(
  path.join(fixture, "out/typescript/colliding/subB/LocalScopeB.ts"),
  "utf8"
);
assert.ok(
  cleanLocalScopeBTs.includes(
    "Register.unsafeCast<LocalHelper>(LocalScopeA.makeLocalRef())"
  ),
  `Cross-module inline @:ts.type("LocalHelper") collision must retain Register.unsafeCast:\n${cleanLocalScopeBTs}`
);
assert.ok(
  cleanLocalScopeBTs.includes(
    "Register.unsafeCast<import('./RelMod.js').Token>(LocalScopeA.makeRelativeRef())"
  ),
  `Cross-directory relative @:ts.type("import('./RelMod.js').Token") must retain Register.unsafeCast:\n${cleanLocalScopeBTs}`
);
assert.ok(
  cleanDirectTs.includes("export const directCastVal: CrossTarget = Register.unsafeCast<CrossTarget>(\"hello\");"),
  `Expected direct @:genes.moduleValue cast in UncheckedCastDirect.ts:\n${cleanDirectTs}`
);
assert.ok(
  cleanDirectTs.includes("export function directCastToCrossTarget(source: string): CrossTarget") &&
    cleanDirectTs.includes("Register.unsafeCast<CrossTarget>(source)"),
  `Expected direct @:genes.moduleFunction cast in UncheckedCastDirect.ts:\n${cleanDirectTs}`
);
assert.ok(
  cleanDirectValueTs.includes('import {Register} from "./genes/Register.js"') &&
    cleanDirectValueTs.includes('export const directOnlyCastVal: CrossTarget = Register.unsafeCast<CrossTarget>("direct-only");') &&
    cleanDirectValueTs.includes('export const directOnlyCastList: CrossTarget[] = [Register.unsafeCast<CrossTarget>("direct-item")];') &&
    !cleanDirectValueTs.includes("UncheckedCastDirectValue_Fields_"),
  `Expected @:genes.moduleValue-only module to omit synthetic owner and retain Register import:\n${cleanDirectValueTs}`
);

runTypeScriptMatrix(["-p", `${relative}/tsconfig.json`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.bundler.json`]);
runTypeScriptMatrix(["-p", `${relative}/tsconfig.consumer.json`]);
run(process.execPath, [`${relative}/out/runtime/out/typescript/index.js`]);
run(process.execPath, [
  `${relative}/runtime.mjs`,
  `${relative}/out/runtime/out/typescript/UncheckedCastProbe.js`
]);

// Verify -D genes.ts.dynamic_unknown bridges Dynamic (`unknown`) sources to concrete targets
// without treating EitherType<String, Int> as unknown.
run("haxe", [`${relative}/build-ts.hxml`, "-D", "genes.ts.dynamic_unknown"]);
const dynamicUnknownProbeTs = readFileSync(
  path.join(fixture, "out/typescript/UncheckedCastProbe.ts"),
  "utf8"
);
assert.ok(
  dynamicUnknownProbeTs.includes("unsafeCast<UncheckedCastTarget>(raw)"),
  `Under genes.ts.dynamic_unknown, Dynamic source renders as unknown and must bridge to UncheckedCastTarget:\n${dynamicUnknownProbeTs}`
);
assert.ok(
  dynamicUnknownProbeTs.includes("unsafeCast<string | number>(target)"),
  `Under genes.ts.dynamic_unknown, EitherType<String, Int> must not be treated as unknown:\n${dynamicUnknownProbeTs}`
);

run("haxe", [`${relative}/build-classic.hxml`]);
const classicProbeJs = readFileSync(
  path.join(fixture, "out/classic/UncheckedCastProbe.js"),
  "utf8"
);
const classicDirectJs = readFileSync(
  path.join(fixture, "out/classic/UncheckedCastDirect.js"),
  "utf8"
);
const classicDirectValueJs = readFileSync(
  path.join(fixture, "out/classic/UncheckedCastDirectValue.js"),
  "utf8"
);
assert.ok(
  !classicProbeJs.includes("unsafeCast"),
  `Classic JS must not emit unsafeCast:\n${classicProbeJs}`
);
assert.ok(
  !classicDirectJs.includes("unsafeCast") &&
    !classicDirectJs.includes("genes/Register"),
  `Classic JS direct module bindings must stay free of Register:\n${classicDirectJs}`
);
assert.ok(
  !classicDirectValueJs.includes("unsafeCast") &&
    !classicDirectValueJs.includes("genes/Register") &&
    !classicDirectValueJs.includes("UncheckedCastDirectValue_Fields_"),
  `Classic JS @:genes.moduleValue-only module must stay free of Register and synthetic owner:\n${classicDirectValueJs}`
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
  "Unchecked value casts: strict NodeNext/Bundler, dynamic_unknown, consumers, lexical inventory and both runtimes passed."
);
