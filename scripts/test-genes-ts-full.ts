import { execFileSync, type ExecFileSyncOptions } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import {
  assertExportedSurfacePolicy,
  type ExportedSurfaceOwnedFileClassification
} from "./exported-surface-policy.js";
import { runGeneratedTypeScriptMatrix } from "./toolchains.js";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, "../..");

function rmrf(relPath: string): void {
  rmSync(path.join(repoRoot, relPath), { recursive: true, force: true });
}

function run(cmd: string, args: ReadonlyArray<string>, opts: ExecFileSyncOptions = {}): void {
  execFileSync(cmd, [...args], {
    cwd: repoRoot,
    stdio: "inherit",
    ...opts
  });
}

function ensureClassicTestArtifacts(): void {
  const jsPath = path.join(repoRoot, "bin", "tests.js");
  const dtsPath = path.join(repoRoot, "bin", "tests.d.ts");

  if (existsSync(jsPath) && existsSync(dtsPath)) return;

  // `tests/genes-ts/full` reuses some of the classic Genes tests (e.g. TestExpose)
  // which assert against the generated `bin/tests.js` + `bin/tests.d.ts`.
  // When running in CI with `SKIP_CLASSIC=1`, those artifacts may not exist yet.
  // Compile them here (without executing the runtime test suite).
  run("haxe", ["test.hxml"]);
}

ensureClassicTestArtifacts();

rmrf("tests/genes-ts/full/out");

run("haxe", ["tests/genes-ts/full/build.hxml"]);

const restOutput = readFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/tests/TestRest.ts"),
  "utf8"
);
if (!restOutput.includes(
  "optionalBeforeRest(arg: string | null = null, ...values: number[])"
)) {
  throw new Error(
    "An optional parameter before rest no longer receives the exact Haxe null default."
  );
}

if (!existsSync(path.join(
  repoRoot,
  "tests/genes-ts/full/out/src-gen/tests/typeonly/TypeOnlyHelper.ts"
))) {
  throw new Error("Type-only DCE dependency was not retained in TS output.");
}

// A closed generated interface must expose the complete declaration-time Haxe
// contract while rejecting arbitrary members. Successful `tsc` alone would not
// prove this if the emitter reintroduced a catch-all index signature.
writeFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/InterfaceSurfaceConsumer.ts"),
  [
    'import type {IMap} from "./haxe/Constraints.js";',
    "declare const map: IMap<string, number>;",
    'map.set("one", 1);',
    'const maybe: number | null = map.get("one");',
    'const exists: boolean = map.exists("one");',
    'const removed: boolean = map.remove("one");',
    "const keys = map.keys();",
    "const values = map.iterator();",
    "const entries = map.keyValueIterator();",
    "const copied: IMap<string, number> = map.copy();",
    "const rendered: string = map.toString();",
    "map.clear();",
    "void maybe; void exists; void removed; void keys; void values;",
    "void entries; void copied; void rendered;",
    "// @ts-expect-error ordinary Haxe interfaces are closed contracts",
    "map.nonexistentMember();",
    "export {};",
    ""
  ].join("\n")
);

// The same immutable public plan owns generic parent applications in TS
// implementation interfaces. Negative calls prove `SurfaceParent<Array<T>>`
// was not widened or reconstructed differently by this printer.
writeFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/PublicSurfaceConsumer.ts"),
  [
    'import type {SurfaceChild} from "./tests/publicsurface/SurfaceParent.js";',
    "declare const child: SurfaceChild<string>;",
    'const inherited: string[] = child.inherited(["surface"]);',
    'const own: string = child.own("surface");',
    "// @ts-expect-error SurfaceChild<T> applies Array<T> to its parent.",
    "child.inherited([1]);",
    "// @ts-expect-error the ordinary Haxe interface remains closed",
    "child.nonexistentMember();",
    "void inherited; void own;",
    "export {};",
    ""
  ].join("\n")
);

// A past compatibility branch matched only the simple names RegroupStatus and
// RegroupResult, so unrelated declarations silently became `any`. This
// consumer uses ordinary user classes with those names. Unused
// `@ts-expect-error` directives expose any future name-based weakening.
writeFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/RegroupIdentityConsumer.ts"),
  [
    'import {RegroupIdentityApi} from "./tests/regroupidentity/RegroupIdentityApi.js";',
    'const status = RegroupIdentityApi.status("flowing");',
    'const result = RegroupIdentityApi.result(7, "converted", true);',
    "const statusValue: string = status.value;",
    "const resultInput: number = result.input;",
    "const resultOutput: string = result.output;",
    "const resultQuality: boolean = result.quality;",
    "// @ts-expect-error RegroupStatus<String>.value is not a number.",
    "const invalidStatusValue: number = status.value;",
    "// @ts-expect-error RegroupResult<Int, String, Bool>.output is not a number.",
    "const invalidResultOutput: number = result.output;",
    "void statusValue; void resultInput; void resultOutput; void resultQuality;",
    "void invalidStatusValue; void invalidResultOutput;",
    "export {};",
    ""
  ].join("\n")
);

// Haxe can retain a generic call-site parameter in an inferred static method
// even though that method did not declare the parameter in source. This
// consumer proves the generated method owns a usable generic scope and that an
// ordinary declared method parameter was not duplicated.
writeFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/StaticCallableSignatureConsumer.ts"),
  [
    'import {InferredStaticFactory, InferredStaticPayload, StaticCallableSignatureApi} from "./tests/staticcallable/InferredStaticFactory.js";',
    'import {ConstrainedStaticFactory, ConstrainedStaticSignatureApi} from "./tests/staticcallable/ConstrainedStaticFactory.js";',
    'import {StructureFieldConstraintOnly} from "./tests/staticcallable/StructureFieldConstraintOnly.js";',
    'import {StructureFieldGenericApi} from "./tests/staticcallable/StructureFieldGenericApi.js";',
    'import type {StaticConstraint} from "./tests/staticcallable/StaticConstraint.js";',
    'const wrapped: InferredStaticFactory<string> = InferredStaticFactory.wrap(new InferredStaticPayload("typed"));',
    "const ordinary: number = StaticCallableSignatureApi.ordinary(7);",
    'const constrainedValue: StaticConstraint<string> = {get: () => "closed"};',
    "const constrained: ConstrainedStaticFactory<StaticConstraint<string>> =",
    "  ConstrainedStaticSignatureApi.create<string, StaticConstraint<string>>(constrainedValue);",
    "const fieldGeneric: number = StructureFieldGenericApi.call({sel: <U>(item: U) => item}, 7);",
    "const fieldWide: number = StructureFieldGenericApi.wide({sel: <W extends {w: number}>(item: W) => item.w + 1});",
    "const fieldImported: string = StructureFieldGenericApi.importedConstraint({sel: <W extends StaticConstraint<string>>(item: W) => item.get()}, constrainedValue);",
    "const fieldOuter: string = StructureFieldGenericApi.outerFromConstraint<string>({sel: <W extends StaticConstraint<string>>(item: W) => item.get()}, constrainedValue);",
    "const fieldOptional: number = StructureFieldGenericApi.optionalField({sel: <U>(item: U) => item}, 9);",
    "const fieldOptionalOmitted: number = StructureFieldGenericApi.optionalField({}, 9);",
    "const fieldTsOptional: number = StructureFieldGenericApi.tsOptionalField({sel: <U>(item: U) => item}, 11);",
    "const fieldTsOptionalOmitted: number = StructureFieldGenericApi.tsOptionalField({}, 11);",
    'const fieldSameNameOuter: string = StructureFieldGenericApi.sameNameOuter<string>({sel: <T_1>(_item: T_1, fallback: string) => fallback, tag: 3}, "outer");',
    'const fieldTone: "calm" | "loud" = StructureFieldGenericApi.enumAbstractConstraint({sel: <W extends {tone: "calm" | "loud"}>(item: W) => item.tone});',
    "const fieldConstraintOnly: number = StructureFieldConstraintOnly.check({sel: <W extends StaticConstraint<string>>(item: W) => item.get().length}, true);",
    "// @ts-expect-error call must not acquire an outer <U> type parameter from its structure field",
    "const invalidFieldCallGeneric: number = StructureFieldGenericApi.call<number>({sel: <U>(item: U) => item}, 7);",
    "// @ts-expect-error wide must not acquire an outer <W> type parameter from its structure field",
    "const invalidFieldWideGeneric: number = StructureFieldGenericApi.wide<{w: number}>({sel: <W extends {w: number}>(item: W) => item.w});",
    "// @ts-expect-error the structure field's inner constraint requires `{w: number}`",
    "const invalidFieldWideConstraint: number = StructureFieldGenericApi.wide({sel: (item: {w: string}) => item.w.length});",
    "// @ts-expect-error sameNameOuter returns Outer (string), not number",
    'const invalidFieldSameNameOuter: number = StructureFieldGenericApi.sameNameOuter<string>({sel: <T_1>(_item: T_1, fallback: string) => fallback, tag: 3}, "outer");',
    "// @ts-expect-error the projected wrap parameter remains string, not number",
    'const invalidWrapped: InferredStaticFactory<number> = InferredStaticFactory.wrap(new InferredStaticPayload("wrong"));',
    "// @ts-expect-error the ordinary declared method generic remains precise",
    'const invalidOrdinary: number = StaticCallableSignatureApi.ordinary("wrong");',
    "void wrapped; void ordinary; void constrained;",
    "void fieldGeneric; void fieldWide; void fieldImported; void fieldOuter; void fieldConstraintOnly;",
    "void fieldOptional; void fieldOptionalOmitted; void fieldTsOptional; void fieldTsOptionalOmitted; void fieldSameNameOuter; void fieldTone;",
    "void invalidFieldCallGeneric; void invalidFieldWideGeneric; void invalidFieldWideConstraint; void invalidFieldSameNameOuter;",
    "void invalidWrapped; void invalidOrdinary;",
    "export {};",
    ""
  ].join("\n")
);

// Nullish contracts need negative programs under exact optional-property
// semantics. Ordinary `strict` compilation would still accept explicit
// `undefined` assignments to every `?` property and could not distinguish the
// `@:ts.optional` projection from an explicit `Undefinable<T>` value union.
mkdirSync(
  path.join(repoRoot, "tests/genes-ts/full/out/nullish-consumer"),
  { recursive: true }
);
writeFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/nullish-consumer/consumer.ts"),
  [
    // Check the declarations an external consumer receives. TestAbstractClass.hx
    // separately exercises the same calls in generated source and at runtime.
    'import {AbstractClass, ConcreteClass} from "../dist/tests/TestAbstractClass.js";',
    "const base: AbstractClass = new ConcreteClass();",
    "const text: string = base.foo();",
    "const value: number = base.identity(37);",
    'const label: string = base.identity<string>("label");',
    'const calm: "calm" | "loud" = base.choose("calm");',
    'const loud: "calm" | "loud" = base.choose("loud");',
    "// @ts-expect-error a closed enum abstract excludes other strings",
    'base.choose("outside");',
    "// @ts-expect-error the result keeps the type of the argument",
    "const wrong: string = base.identity(37);",
    "// @ts-expect-error only concrete subclasses can be constructed",
    "new AbstractClass();",
    "// @ts-expect-error a concrete subclass must supply the abstract methods",
    "class Incomplete extends AbstractClass {}",
    "void text; void value; void label; void calm; void loud; void wrong;",
    "",
    'import {NullishMatrix, type NullishMatrixShape} from "../dist/tests/nullish/NullishMatrix.js";',
    "const required = {nullable: null, undefinable: undefined} as const;",
    "const valid: NullishMatrixShape = {...required, typescriptOptional: undefined, optionalUndefinable: undefined};",
    "const nullable: string | null = valid.nullable;",
    "const undefinable: string | undefined = valid.undefinable;",
    "const ordinaryOptional: string | null | undefined = valid.ordinaryOptional;",
    "const typescriptOptional: string | undefined = valid.typescriptOptional;",
    "const optionalUndefinable: string | undefined = valid.optionalUndefinable;",
    "const omittedParameter: string | undefined = NullishMatrix.optionalUndefined();",
    "declare const iterator: IterableIterator<string>;",
    "const step: IteratorResult<string, undefined> = NullishMatrix.next(iterator);",
    "// @ts-expect-error Haxe Null<T> does not include JavaScript undefined.",
    "const invalidNullable: NullishMatrixShape = {...required, nullable: undefined};",
    "// @ts-expect-error Undefinable<T> deliberately excludes null.",
    "const invalidUndefinable: NullishMatrixShape = {...required, undefinable: null};",
    "// @ts-expect-error the TS optional projection permits undefined but rejects null.",
    "const invalidTsOptional: NullishMatrixShape = {...required, typescriptOptional: null};",
    "// @ts-expect-error ordinary optional T | null also rejects an explicit undefined write.",
    "const invalidOrdinaryOptional: NullishMatrixShape = {...required, ordinaryOptional: undefined};",
    "// @ts-expect-error an explicit undefined parameter must not silently acquire null.",
    "NullishMatrix.optionalUndefined(null);",
    "void nullable; void undefinable; void ordinaryOptional;",
    "void typescriptOptional; void optionalUndefinable; void omittedParameter; void step;",
    "void invalidNullable; void invalidUndefinable; void invalidTsOptional;",
    "void invalidOrdinaryOptional;",
    "export {};",
    ""
  ].join("\n")
);

/**
 * Gives a small, named group of generated files one documented audit role.
 *
 * The full profile deliberately compiles standard-library, host-library, and
 * third-party APIs that already use Haxe `Dynamic`. Genes must preserve those
 * source contracts; silently replacing them with a made-up narrower type would
 * be incorrect. Grouping the exact owned files here keeps that exception easy
 * to review and makes a renamed or removed file fail the gate as stale.
 */
function classifyOwnedSurfaceFiles(
  files: ReadonlyArray<string>,
  disposition: "runtime-boundary" | "fixture-boundary",
  reason: string
): ReadonlyArray<ExportedSurfaceOwnedFileClassification> {
  return files.map(file => ({ file, disposition, reason }));
}

// These modules implement Haxe's JavaScript runtime behavior. Reflection,
// exceptions, and map lookups genuinely receive values whose concrete type is
// known only while the program runs. The compiler may contain that boundary,
// but it must not invent a stronger public contract than the Haxe standard
// library declares.
const fullProfileHaxeRuntimeBoundaryFiles = [
  "Reflect.ts",
  "Std.ts",
  "Type.ts",
  "haxe/Exception.ts",
  "haxe/PosInfos.ts",
  "haxe/ValueException.ts",
  "haxe/ds/EnumValueMap.ts",
  "js/Boot.ts"
] as const;

// These files intentionally exercise raw interop or legacy Dynamic behavior.
// Their runtime and negative assertions are the evidence; their deliberately
// weak fixture signatures must not grant an exemption to unrelated modules.
const fullProfileRegressionFixtureFiles = [
  "ANSI.ts",
  "tests/TestAsyncAwait.ts",
  "tests/TestImportModule.ts",
  "tests/TestTsTypes.ts"
] as const;

// Tink is compiled here as a demanding third-party compatibility fixture.
// Its source-level `Any`/`Dynamic` contracts belong to Tink. This gate proves
// that Genes preserves and compiles them; it does not silently rewrite that
// external library's published API.
const fullProfileTinkFixtureFiles = [
  "tink/CoreApi.ts",
  "tink/core/Any.ts",
  "tink/core/Error.ts",
  "tink/core/Future.ts",
  "tink/core/Promise.ts",
  "tink/core/Signal.ts",
  "tink/streams/IdealStream.ts",
  "tink/streams/Stream.ts",
  "tink/streams/nodejs/NodejsStream.ts",
  "tink/streams/nodejs/WrappedReadable.ts",
  "tink/testrunner/Assertion.ts",
  "tink/testrunner/Assertions.ts",
  "tink/testrunner/Case.ts",
  "tink/testrunner/Reporter.ts",
  "tink/testrunner/Result.ts",
  "tink/testrunner/Runner.ts",
  "tink/testrunner/Suite.ts",
  "tink/unit/AssertionBuffer.ts",
  "tink/unit/TestCase.ts"
] as const;

// The external negative consumers prove important APIs reject invalid access.
// The semantic audit separately enrolls every compiler-owned TypeScript module
// from the output manifest, so a future file cannot evade inspection merely
// because this script did not know its path yet.
assertExportedSurfacePolicy({
  repoRoot,
  tsconfigPath: "tests/genes-ts/full/tsconfig.json",
  ownershipInventories: [{
    outputRoot: "tests/genes-ts/full/out/src-gen",
    outputIdentity: "index.ts",
    classifications: [
      ...classifyOwnedSurfaceFiles(
        fullProfileHaxeRuntimeBoundaryFiles,
        "runtime-boundary",
        "Haxe's JavaScript runtime intentionally accepts values whose concrete type is known only at runtime."
      ),
      ...classifyOwnedSurfaceFiles(
        fullProfileRegressionFixtureFiles,
        "fixture-boundary",
        "This regression module deliberately exercises raw interop or Dynamic behavior and is bounded by its focused compile/runtime assertions."
      ),
      ...classifyOwnedSurfaceFiles(
        fullProfileTinkFixtureFiles,
        "fixture-boundary",
        "Tink is a third-party compatibility fixture; Genes preserves its declared Any/Dynamic API instead of inventing a different contract."
      )
    ]
  }],
  scope: "genes-ts-full-owned-surfaces",
  boundaryManifestPath: "tests/typing-policy/exported-surface-boundaries.json"
});

const dynamicImportOutput = readFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/tests/TestImportModule.ts"),
  "utf8"
);
if (/function \((module|modules): any/.test(dynamicImportOutput)) {
  throw new Error("Genes.dynamicImport emitted an unsafe `any` callback parameter.");
}
if (!dynamicImportOutput.includes('as typeof import("./ExternalClass.js")')) {
  throw new Error("Genes.dynamicImport did not emit a typed import cast for module reads.");
}

// The assertion macro supplies `tink.Error` only as an inferred enum type
// argument inside executable code. TypeScript has a global `Error`, so a
// missing import still compiles while meaning the wrong type. Require both the
// explicit type-only alias and its use to prove dependency planning follows the
// typed Haxe result instead of accidentally accepting the host global.
const abstractOutput = readFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/tests/TestAbstract.ts"),
  "utf8"
);
if (!abstractOutput.includes('import type {Error as Error__1} from "../tink/CoreApi.js"')) {
  throw new Error("Inferred enum type arguments did not retain the authored tink.Error import.");
}
if (!abstractOutput.includes("Yield.Data<Assertion, Error__1>")) {
  throw new Error("Inferred enum type arguments resolved through the JavaScript Error global.");
}

const regroupApiOutput = readFileSync(
  path.join(
    repoRoot,
    "tests/genes-ts/full/out/src-gen/tests/regroupidentity/RegroupIdentityApi.ts"
  ),
  "utf8"
);
if (
  !regroupApiOutput.includes("export type Status<T> = RegroupStatus<T>") ||
  !regroupApiOutput.includes(
    "export type Result<Input, Output, Quality> = RegroupResult<Input, Output, Quality>"
  ) ||
  !regroupApiOutput.includes(
    "return MixedNullableStep.Mixed<T>(value)"
  )
) {
  throw new Error(
    "Regroup identity output lost exact generics or added an unnecessary mixed-payload assertion."
  );
}
if (/unsafeCast<MixedNullable<T>>\(value\)/.test(regroupApiOutput)) {
  throw new Error(
    "An unchanged mixed nullable/plain payload received an over-broad assertion."
  );
}
if (
  !regroupApiOutput.includes(
    "ConcreteBoundaryStep.Concrete(Register.unsafeCast<number>(value))"
  )
) {
  throw new Error(
    "A concrete nullable enum payload did not receive its exact planned boundary."
  );
}
if (
  !regroupApiOutput.includes(
    "ConcreteBoundaryStep.Concrete(Register.unsafeCast<number>((source.value ?? null)))"
  )
) {
  throw new Error(
    "An optional enum payload did not preserve Haxe null normalization before its planned boundary."
  );
}
if (
  !regroupApiOutput.includes(
    "RegroupIdentityApi.acceptConcrete(Register.unsafeCast<number>(value))"
  )
) {
  throw new Error(
    "An ordinary nullable call argument did not receive its exact planned boundary."
  );
}
const guardedArgumentCall = regroupApiOutput
  .split("\n")
  .find((line) =>
    line.includes("return RegroupIdentityApi.acceptConcrete(value)")
  );
if (guardedArgumentCall == null || guardedArgumentCall.includes("unsafeCast")) {
  throw new Error(
    "A direct null guard received an unnecessary TypeScript assertion."
  );
}
for (const expectedBoundary of [
  "const concrete: number = Register.unsafeCast<number>(value)",
  "concrete = Register.unsafeCast<number>(value)",
  "new ConcreteHolder(Register.unsafeCast<number>(value))"
]) {
  if (!regroupApiOutput.includes(expectedBoundary)) {
    throw new Error(
      `A planned initializer, assignment, or constructor boundary is missing: ${expectedBoundary}`
    );
  }
}
if (
  !regroupApiOutput.includes(
    'import type {BoundaryCarrier, BoundaryOnlyTarget} from "./BoundaryImportFixture.js"'
  ) ||
  !regroupApiOutput.includes(
    "BoundaryImportFactory.accept(Register.unsafeCast<BoundaryCarrier<BoundaryOnlyTarget>>(BoundaryImportFactory.nullable()))"
  )
) {
  throw new Error(
    "A planned class-to-parent boundary did not reserve its otherwise unreferenced type-only imports."
  );
}

const tinkStreamOutput = readFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/tink/streams/Stream.ts"),
  "utf8"
);
if (
  !tinkStreamOutput.includes(
    "status: RegroupStatus<Quality>) => Future__1<RegroupResult<In, Out, Quality>>"
  )
) {
  throw new Error("Tink RegrouperBase still contains a weakened helper reference.");
}

const staticCallableOutput = readFileSync(
  path.join(
    repoRoot,
    "tests/genes-ts/full/out/src-gen/tests/staticcallable/InferredStaticFactory.ts"
  ),
  "utf8"
);
if (
  !staticCallableOutput.includes(
    "static wrap<T>(payload: InferredStaticPayload<T>): InferredStaticFactory<T>"
  )
) {
  throw new Error(
    "An inferred static callable did not declare its retained free type parameter."
  );
}
if (
  !staticCallableOutput.includes("static ordinary<T>(value: T): T") ||
  /static ordinary<T,\s*T>/.test(staticCallableOutput)
) {
  throw new Error(
    "An ordinary declared static method parameter was lost or declared twice."
  );
}
const constrainedStaticCallableOutput = readFileSync(
  path.join(
    repoRoot,
    "tests/genes-ts/full/out/src-gen/tests/staticcallable/ConstrainedStaticFactory.ts"
  ),
  "utf8"
);
if (
  !constrainedStaticCallableOutput.includes(
    'import type {StaticConstraint} from "./StaticConstraint.js"'
  ) ||
  !constrainedStaticCallableOutput.includes(
    "static wrap<Value extends StaticConstraint<Element>, Element>(value: Value): ConstrainedStaticFactory<Value>"
  )
) {
  throw new Error(
    "A projected static parameter lost its transitive constraint or planned type import."
  );
}

const structureFieldGenericOutput = readFileSync(
  path.join(
    repoRoot,
    "tests/genes-ts/full/out/src-gen/tests/staticcallable/StructureFieldGenericApi.ts"
  ),
  "utf8"
);
for (const expectedSnippet of [
  'import type {StaticConstraint} from "./StaticConstraint.js"',
  "static call(api: {",
  "sel: <U>(item: U) => U",
  "static wide(api: {",
  "sel: <W extends {",
  "static importedConstraint(api: {",
  "sel: <W extends StaticConstraint<string>>(item: W) => string",
  "static outerFromConstraint<Outer>(api: {",
  "sel: <W extends StaticConstraint<Outer>>(item: W) => Outer",
  "static optionalField(api: {",
  "sel?: (<U>(item: U) => U) | null",
  "static tsOptionalField(api: {",
  "sel?: (<U>(item: U) => U) | undefined",
  "static sameNameOuter<T>(api: {",
  "sel: <T_1>(item: T_1, fallback: T) => T",
  "export type StructureFieldAction<T> =",
  "export type ToneConstraintApi = {",
  'tone: "calm" | "loud"'
]) {
  if (!structureFieldGenericOutput.includes(expectedSnippet)) {
    throw new Error(
      `StructureFieldGenericApi.ts lost expected structure-field generic shape: ${expectedSnippet}`
    );
  }
}
if (/static (?:call|wide|importedConstraint|optionalField|tsOptionalField|enumAbstractConstraint|typedefEnumAbstractConstraint)</.test(structureFieldGenericOutput)) {
  throw new Error(
    "StructureFieldGenericApi.ts leaked a structure-field type parameter onto its enclosing static."
  );
}
if (structureFieldGenericOutput.includes("outerFromConstraint<Outer = never")) {
  throw new Error(
    "StructureFieldGenericApi.ts treated Outer as unused despite its reference in a structure-field constraint."
  );
}
if (structureFieldGenericOutput.includes("StructureFieldAction<T = never")) {
  throw new Error(
    "StructureFieldGenericApi.ts masked same-module enum parameter T with structure-field parameter T."
  );
}
const structureFieldConstraintOnlyOutput = readFileSync(
  path.join(
    repoRoot,
    "tests/genes-ts/full/out/src-gen/tests/staticcallable/StructureFieldConstraintOnly.ts"
  ),
  "utf8"
);
if (
  !structureFieldConstraintOnlyOutput.includes(
    'import type {StaticConstraint} from "./StaticConstraint.js"'
  ) ||
  !structureFieldConstraintOnlyOutput.includes("static check(api: {") ||
  !structureFieldConstraintOnlyOutput.includes(
    "sel: <W extends StaticConstraint<string>>(item: W) => number"
  )
) {
  throw new Error(
    "StructureFieldConstraintOnly.ts lost its constraint-only type import or generic constraint."
  );
}

const tinkNodeStreamOutput = readFileSync(
  path.join(
    repoRoot,
    "tests/genes-ts/full/out/src-gen/tink/streams/nodejs/NodejsStream.ts"
  ),
  "utf8"
);
if (
  !tinkNodeStreamOutput.includes(
    "Register.unsafeCast<StreamObject<T | null, Error__1>>(new NodejsStream<T>(target))"
  )
) {
  throw new Error(
    "Haxe's checked T-to-Null<T> generic conversion lost its narrow TS boundary."
  );
}

const reflectOutput = readFileSync(path.join(repoRoot, "tests/genes-ts/full/out/src-gen/Reflect.ts"), "utf8");
if (/unsafeCast<Rest</.test(reflectOutput)) {
  throw new Error("Reflect.fields emitted an unresolved Rest<T> cast instead of an array type.");
}

// Registry names come from runtime metadata and are not limited to friendly
// identifiers. The implementation must therefore use a prototype-free map,
// while its generated API keeps the heterogeneous values behind HxRegistry.
const registerOutput = readFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/genes/Register.ts"),
  "utf8"
);
if (!registerOutput.includes("declare static globals: {[key: string]: HxRegistry};")) {
  throw new Error("The runtime registry index lost its HxRegistry value type.");
}
if (!registerOutput.includes("Object.create(null)")) {
  throw new Error("The runtime registry no longer uses a prototype-free dictionary.");
}
if (
  registerOutput.includes("Register.globals = {}") ||
  /(?:const|let) created: HxRegistry = \{\}/.test(registerOutput)
) {
  throw new Error("The runtime registry regressed to an inherited JavaScript object.");
}

// `Register.bind` remains one documented dynamic runtime boundary, but the
// compiler must recover the precise callable type at every user-module use.
// A visually narrower Object/Function helper signature would not prove that.
for (const relativeFile of ["TestBind.ts", "TestRuntimeRegistry.ts"]) {
  const userOutput = readFileSync(
    path.join(repoRoot, "tests/genes-ts/full/out/src-gen/tests", relativeFile),
    "utf8"
  );
  if (/\b(?:any|unknown)\b/.test(userOutput)) {
    throw new Error(`${relativeFile} leaked the runtime registry/bind boundary into user typing.`);
  }
}

// `IReadable` is a secondary extern declared in the same Haxe module as the
// `@:jsRequire("stream", "Readable")` owner. Its use in a signature must reuse
// that package export as a type-only alias instead of becoming an unresolved
// bare identifier (the generic form of genes-ast).
const wrappedReadableOutput = readFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/tink/streams/nodejs/WrappedReadable.ts"),
  "utf8"
);
if (!wrappedReadableOutput.includes('import type {Readable as IReadable} from "stream"')) {
  throw new Error("Secondary extern signature type did not reuse its module owner's package import.");
}

// `Undefinable.orNull()` lowers to `{0} ?? null`, and `@:ts.optional` object
// fields normalize nullable initializers with `?? undefined`. Both boundaries
// must preserve JavaScript/TypeScript precedence without adding redundant
// parentheses or unreachable `?? undefined` suffixes on non-null conditionals.
const unknownNarrowingOutput = readFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/tests/TestUnknownNarrowing.ts"),
  "utf8"
);
for (const expectedSnippet of [
  'return "value:" + (value ?? null);',
  'return (value ?? null) + ":tail";',
  'const lh4: string = (present ?? null) + ":grouped";',
  "if ((a ?? null) == true) {",
  "return (b ?? null) != true;",
  "if ((a ?? null) == true && (b ?? null) == true) {",
  "const lh9: boolean = !(absentBool ?? null);",
  'return {"size": (title) ? 28.0 : (heading) ? 22.0 : 17.0, "align": (centered) ? OptionalStyleAlign.Center : (custom) ? OptionalStyleAlign.Custom(4) : OptionalStyleAlign.Left};',
  'return {"size": (((useNull) ? null : 17.0) ?? undefined)};',
  'return {"size": (((useMaybe) ? maybeSize : 17.0) ?? undefined)};'
]) {
  if (!unknownNarrowingOutput.includes(expectedSnippet)) {
    throw new Error(
      `TestUnknownNarrowing.ts lost expected nullish grouping shape: ${expectedSnippet}`
    );
  }
}
if (unknownNarrowingOutput.includes("17.0 ?? undefined")) {
  throw new Error(
    "TestUnknownNarrowing.ts emitted an ungrouped or unreachable `17.0 ?? undefined`."
  );
}

const syntaxOutput = readFileSync(
  path.join(repoRoot, "tests/genes-ts/full/out/src-gen/tests/TestSyntax.ts"),
  "utf8"
);
for (const expectedSnippet of [
  "(typeof(x)).length",
  "2 * (3 + 4)",
  "(3 + 4) * 2",
  "-(3 + 4)",
  "('a' + 'b').length",
  "(useFloor ? Math.floor : Math.abs)(-6)",
  "(yes ? TestSyntax.nullablePickFirst : TestSyntax.nullablePickSecond)(null)",
  '(yes ? false : true) ? "wrong" : "right"',
  "(TestSyntax.precedenceStep(), 20)",
  '(emptyRec || fallbackRec)["k"]',
  'delete((emptyRec || delBox)["k"])',
  'new (useFloor ? TestSyntaxBoxA : TestSyntaxBoxB)("ok")',
  "((constructed) instanceof (nullCtor || TestSyntaxBoxB))"
]) {
  if (!syntaxOutput.includes(expectedSnippet)) {
    throw new Error(`TestSyntax.ts lost expected unmarked js.Syntax grouping: ${expectedSnippet}`);
  }
}

// Runtime fixtures needed for dynamic `@:jsRequire('../../tests/…')` modules.
// These must be present both for `tsc` module resolution and for Node at runtime.
const outRoot = path.join(repoRoot, "tests/genes-ts/full/out");
mkdirSync(path.join(outRoot, "tests"), { recursive: true });
cpSync(path.join(repoRoot, "tests/genes-ts/full/tests"), path.join(outRoot, "tests"), {
  recursive: true
});

runGeneratedTypeScriptMatrix("tests/genes-ts/full/tsconfig.json");
runGeneratedTypeScriptMatrix("tests/genes-ts/full/tsconfig.nullish.json", {
  emit: false
});

run("node", ["tests/genes-ts/full/out/dist/index.js"]);
