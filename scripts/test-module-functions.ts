import {
  deepStrictEqual,
  ok,
  strictEqual
} from "node:assert";
import { execFileSync, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import {
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync
} from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { SourceMapConsumer, type RawSourceMap } from "source-map";
import { runGeneratedTypeScriptMatrix } from "./toolchains.js";
import { chromium } from "@playwright/test";
import { createServer } from "node:http";

const scriptDir = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(scriptDir, "../..");
const fixtureRoot = path.join(repoRoot, "tests/module-functions");
const outputRoot = path.join(fixtureRoot, "out");

function run(command: string, args: ReadonlyArray<string>): void {
  execFileSync(command, [...args], { cwd: repoRoot, stdio: "inherit" });
}

function files(root: string): string[] {
  if (!existsSync(root)) return [];
  return readdirSync(root, { withFileTypes: true })
    .flatMap((entry) => {
      const child = path.join(root, entry.name);
      return entry.isDirectory() ? files(child) : [child];
    })
    .sort((left, right) => left.localeCompare(right));
}

function digestTree(root: string): string[] {
  return files(root).map((file) => {
    const relative = path.relative(root, file).replaceAll("\\", "/");
    const digest = createHash("sha256").update(readFileSync(file)).digest("hex");
    return `${relative}:${digest}`;
  });
}

function sourceLine(source: string, needle: string): number {
  const offset = source.indexOf(needle);
  ok(offset !== -1, `source contains ${needle}`);
  return source.slice(0, offset).split("\n").length;
}

function sourcePoint(source: string, needle: string): { line: number; column: number } {
  const offset = source.indexOf(needle);
  ok(offset !== -1, `source contains ${needle}`);
  const before = source.slice(0, offset);
  const lines = before.split("\n");
  return { line: lines.length, column: lines.at(-1)?.length ?? 0 };
}

function generatedPoint(source: string, needle: string): { line: number; column: number } {
  const offset = source.indexOf(needle);
  ok(offset !== -1, `generated source contains ${needle}`);
  const before = source.slice(0, offset);
  const lines = before.split("\n");
  return { line: lines.length, column: lines.at(-1)?.length ?? 0 };
}

function assertSourceMap(profile: "classic" | "ts" | "tsx",
  extension: "js" | "ts" | "tsx"): void {
  const generated = path.join(outputRoot, profile,
    ...(profile === "classic" ? [] : ["src-gen"]),
    `module_functions/Selected.${extension}`);
  const source = readFileSync(generated, "utf8");
  const haxePath = path.join(fixtureRoot,
    "src/module_functions/Selected.hx");
  const haxeSource = readFileSync(haxePath, "utf8");
  const functionPoint = generatedPoint(source, "function useSemantic");
  // source-map@0.6 declares a stricter constructor input than the v3 JSON
  // object it accepts at runtime. Validate JSON parsing at the file boundary,
  // then keep this assertion confined to the library's inaccurate type seam.
  const map = new SourceMapConsumer(JSON.parse(
    readFileSync(`${generated}.map`, "utf8")) as RawSourceMap);
  const original = map.originalPositionFor(functionPoint);
  ok(original.source?.endsWith("src/module_functions/Selected.hx"),
    `${profile} module function maps to Selected.hx`);
  strictEqual(original.line,
    sourceLine(haxeSource, "public static function selected"),
    `${profile} module function name maps to the Haxe method declaration`);

  const seedLine = generatedPoint(source, "static selected()").line;
  const assignmentLine = generatedPoint(source,
    "Selected.selected = useSemantic").line;
  const mappedLines = new Set<number>();
  map.eachMapping((mapping) => mappedLines.add(mapping.generatedLine));
  ok(!mappedLines.has(assignmentLine),
    `${profile} compiler-owned assignment has no invented Haxe position`);
  ok(!mappedLines.has(seedLine),
    `${profile} compiler-owned descriptor seed has no invented Haxe position`);

  const bodyPoint = generatedPoint(source,
    "return value.label + suffix + rest.length");
  const bodyOriginal = map.originalPositionFor(bodyPoint);
  strictEqual(bodyOriginal.line,
    sourceLine(haxeSource, "return value.label + suffix + rest.length"),
    `${profile} moved body keeps its exact Haxe source line`);

  const presentReturn = profile === "classic"
    ? "return (value);"
    : "return ((value)! as string | null);";
  const presentPoint = generatedPoint(source, presentReturn);
  const presentValuePoint = {
    line: presentPoint.line,
    column: presentPoint.column
      + (profile === "classic" ? "return (".length : "return ((".length)
  };
  const presentOriginal = map.originalPositionFor(presentValuePoint);
  const expectedPresent = sourcePoint(haxeSource, "value.assumePresent()");
  strictEqual(presentOriginal.line, expectedPresent.line,
    `${profile} relocated presence proof keeps its exact Haxe source line`);
  strictEqual(presentOriginal.column, expectedPresent.column,
    `${profile} relocated presence proof keeps its exact Haxe source column`);

  const publicPoint = generatedPoint(source, "function publicIdentity");
  const publicOriginal = map.originalPositionFor(publicPoint);
  strictEqual(publicOriginal.line,
    sourceLine(haxeSource, "public static function publicIdentity"),
    `${profile} public module function maps to its Haxe method declaration`);
}

function assertTopLevelSourceMap(profile: "classic" | "ts" | "tsx",
  extension: "js" | "ts" | "tsx"): void {
  const generated = path.join(outputRoot, profile,
    ...(profile === "classic" ? [] : ["src-gen"]),
    `module_functions/TopLevel.${extension}`);
  const source = readFileSync(generated, "utf8");
  const haxePath = path.join(fixtureRoot,
    "src/module_functions/TopLevel.hx");
  const haxeSource = readFileSync(haxePath, "utf8");
  const map = new SourceMapConsumer(JSON.parse(
    readFileSync(`${generated}.map`, "utf8")) as RawSourceMap);

  const functionOriginal = map.originalPositionFor(
    generatedPoint(source, "function topLevelIdentity"));
  ok(functionOriginal.source?.endsWith(
    "src/module_functions/TopLevel.hx"),
    `${profile} direct module function maps to TopLevel.hx`);
  strictEqual(functionOriginal.line,
    sourceLine(haxeSource, "function topLevelIdentity"),
    `${profile} direct module function name maps to its Haxe declaration`);

  const returnOriginal = map.originalPositionFor(
    generatedPoint(source, "return value"));
  strictEqual(returnOriginal.line,
    sourceLine(haxeSource, "return value"),
    `${profile} direct module function body maps to its Haxe return`);

  const metadataOriginal = map.originalPositionFor(
    generatedPoint(source, "export const metadata"));
  strictEqual(metadataOriginal.line,
    sourceLine(haxeSource, "final metadata: ModuleMetadata"),
    `${profile} direct module value maps to its Haxe declaration`);
  const titleOriginal = map.originalPositionFor(
    generatedPoint(source, '"direct module value"'));
  strictEqual(titleOriginal.line,
    sourceLine(haxeSource, 'title: "direct module value"'),
    `${profile} direct module value keeps its literal source line`);
}

function assertClosureSourceMaps(profile: "classic" | "ts" | "tsx",
  extension: "js" | "ts" | "tsx"): void {
  const prefix = path.join(outputRoot, profile,
    ...(profile === "classic" ? [] : ["src-gen"]), "module_functions");
  const cases = [
    {
      file: "RenamedCollisionConsumer",
      generatedNeedle: "function renamedBinding",
      sourceNeedle: "function authoredLocalName"
    },
    {
      file: "DirectShadowing",
      generatedNeedle: "shadowedDirect();",
      sourceNeedle: "final before = shadowedDirect()"
    },
    {
      file: "DirectShadowing",
      generatedNeedle: "selectedParameter_1",
      sourceNeedle: "selectedParameter: String"
    }
  ] as const;
  for (const current of cases) {
    const generated = path.join(prefix, `${current.file}.${extension}`);
    const generatedSource = readFileSync(generated, "utf8");
    const haxePath = path.join(fixtureRoot, "src/module_functions",
      `${current.file}.hx`);
    const haxeSource = readFileSync(haxePath, "utf8");
    const map = new SourceMapConsumer(JSON.parse(
      readFileSync(`${generated}.map`, "utf8")) as RawSourceMap);
    const original = map.originalPositionFor({
      ...generatedPoint(generatedSource, current.generatedNeedle),
      bias: SourceMapConsumer.GREATEST_LOWER_BOUND
    });
    ok(original.source?.endsWith(
      `src/module_functions/${current.file}.hx`),
    `${profile} ${current.generatedNeedle} maps to ${current.file}.hx`);
    strictEqual(original.line, sourceLine(haxeSource, current.sourceNeedle),
      `${profile} ${current.generatedNeedle} keeps its authored source line`);
  }
}

function assertImplementationShape(relative: string): void {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  const code = source.replace(/\/\*[\s\S]*?\*\//g, "");
  let assertionFreeCode = code;
  const functionIndex = source.indexOf("function useSemantic");
  const classIndex = source.indexOf("class Selected");
  const assignmentIndex = source.indexOf("Selected.selected = useSemantic");
  const registrationIndex = source.indexOf(relative.startsWith("classic/")
    ? "Register.hxClasses()[\"module_functions.Selected\"]"
    : "Register.setHxClass(\"module_functions.Selected\"");
  ok(functionIndex !== -1 && functionIndex < classIndex,
    `${relative} emits the real module function before its owner`);
  ok(assignmentIndex > classIndex && assignmentIndex < registrationIndex,
    `${relative} installs the function immediately before registration`);
  strictEqual(source.split("return value.label + suffix + rest.length").length - 1, 1,
    `${relative} emits the selected body exactly once`);
  ok(source.includes("static selected(): never" ) ||
    source.includes("static selected() {"),
    `${relative} keeps a descriptor seed in the original class slot`);
  ok(!source.includes("export function useSemantic"),
    `${relative} does not broaden the ESM API`);
  ok(source.includes("export function publicIdentity"),
    `${relative} publishes the selected public module function directly`);
  ok(source.includes("Selected.publicIdentity = publicIdentity"),
    `${relative} keeps one exact Haxe/native public function identity`);
  ok(source.includes("export function publicByFieldName"),
    `${relative} supports zero-argument @:expose by field name`);
  ok(source.includes("function sameName")
    && source.includes("Selected.sameName = sameName"),
    `${relative} accepts an exact module name equal to its Haxe field`);
  for (const name of ["browserOrigin", "browserTitleReader"]) {
    ok(source.indexOf(`function ${name}(`) >= 0
      && source.indexOf(`function ${name}(`) < classIndex
      && source.indexOf(`Selected.${name} = ${name}`) > classIndex,
      `${relative} relocates the browser read and keeps its exact owner identity`);
  }
  ok(source.indexOf("function secondaryModuleFunction")
    < source.indexOf("class SecondarySelected")
    && source.indexOf("SecondarySelected.selected = secondaryModuleFunction")
      > source.indexOf("class SecondarySelected"),
    `${relative} plans a second retained owner in stable module order`);
  ok(source.includes("function Ready")
    && source.includes("Selected.enumConstructorName = Ready"),
    `${relative} allows a module binding that matches an enum member`);
  if (!relative.startsWith("classic/")) {
    ok(source.includes(
      "function nullableDefaultModuleFunction(value: string | null = null)"),
    `${relative} keeps the nullable default on the real module function`);
    ok(source.includes(
      "static nullableDefault(value?: string | null): string;"),
    `${relative} emits a type-only descriptor overload`);
    ok(source.includes(
      "return ((value)! as string | null);"),
    `${relative} preserves nested null in the presence assertion`);
    assertionFreeCode = assertionFreeCode.replace(
      "((value)! as string | null)",
      "value"
    );
  } else {
    ok(
      source.includes("return (value);"),
      `${relative} erases the presence proof to a classic identity`);
  }
  ok(!/\b(?:any|unknown|Dynamic|untyped)\b|unsafeCast|\sas\s/.test(
    assertionFreeCode
  ),
    `${relative} introduces no broad type or target assertion`);
  ok(!source.includes("DeadSelected"),
    `${relative} proves metadata does not root dead code`);
  ok(!source.includes("UndefinablePresentMarker"),
    `${relative} leaked the compiler-owned presence marker`);
  ok(!source.includes("module-function-import"),
    `${relative} proves a dead selected body adds no runtime import edge`);
}

function assertTopLevelImplementationShape(relative: string): void {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  const sibling = relative.includes("TopLevelSibling");
  ok(source.includes(relative.endsWith(".js")
    ? "export function topLevelIdentity(value)"
    : "export function topLevelIdentity<T>(value: T): T"),
    `${relative} emits the Haxe module function as one direct ESM function`);
  ok(!source.includes("TopLevel_Fields_"),
    `${relative} omits the compiler-synthetic module-fields class`);
  ok(source.includes('import {Register} from "../genes/Register.js"'),
    `${relative} retains Register when the project-wide global feature emits its prelude`);
  ok(source.includes("const $global = Register.$global"),
    `${relative} emits the global compatibility alias with its planned helper`);
  ok(source.includes("export const metadata")
    && source.includes(sibling
      ? '"title": "sibling module value"'
      : '"title": "direct module value"'),
    `${relative} emits closed data as one direct constant`);
  if (!sibling) {
    ok(source.includes('"tags": ["typed", "esm"]')
      && source.includes('"featured": true'),
      `${relative} preserves nested arrays and objects`);
    ok(source.includes("export const metadataAlias")
      && source.includes("= metadata"),
      `${relative} emits an exact earlier-value reference`);
    ok(!source.includes("deadMetadata")
      && !source.includes("must not reach output"),
      `${relative} proves that the annotation does not retain dead data`);
  }
}

function assertTopLevelBindImplementationShape(relative: string): void {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  ok(source.includes("export function extractTopLevelValue"),
    `${relative} emits the method-extracting module function directly`);
  ok(source.includes('import {Register} from "../genes/Register.js"'),
    `${relative} retains the runtime helper required by its relocated body`);
  ok(source.includes("Register.bind(receiver, receiver.value)"),
    `${relative} emits the Haxe method-extraction helper`);
  ok(!source.includes("TopLevelBind_Fields_"),
    `${relative} still omits the compiler-synthetic module owner`);
}

function assertTopLevelMixedImplementationShape(relative: string): void {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  ok(source.includes("export function mixedSelected"),
    `${relative} emits the selected function as a direct ESM binding`);
  ok(source.includes("export const mixedOrdinary"),
    `${relative} retains the ordinary module value export`);
  ok(source.includes("TopLevelMixed_Fields_.mixedOrdinary"),
    `${relative} keeps the ordinary value on its synthetic runtime owner`);
  ok(source.includes('import {Register} from "../genes/Register.js"'),
    `${relative} retains registration for the mixed synthetic owner`);
}

function assertTopLevelCollisionImplementationShape(relative: string): void {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  ok(source.includes(
    'import {collisionName as collisionName__1} from "./TopLevelCollisionSource.js"'),
    `${relative} aliases a direct import away from its own module field`);
  ok(source.includes("export const collisionName"),
    `${relative} retains the ordinary local module export`);
  ok(source.includes("collisionName__1()"),
    `${relative} calls the collision-safe imported binding`);
}

function assertRenamedCollisionImplementationShape(relative: string): void {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  ok(source.includes(
    'import {renamedBinding as renamedBinding__1} from "./RenamedCollisionSource.js"'),
    `${relative} aliases a foreign import away from the fixed renamed binding`);
  ok(source.includes("export function renamedBinding"),
    `${relative} emits the explicitly renamed local binding unchanged`);
  ok(source.includes("renamedBinding() + \":\" + renamedBinding__1()"),
    `${relative} calls the exact local and aliased foreign bindings`);
}

function assertDirectShadowingImplementationShape(relative: string): void {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  ok(source.includes("export function shadowedDirect"),
    `${relative} emits the fixed direct binding`);
  ok(source.includes("const before")
    && source.includes("= shadowedDirect()"),
    `${relative} keeps the direct call at its original evaluation point`);
  ok(source.includes("const shadowedDirect_1")
    && source.includes('= "local"'),
    `${relative} aliases the later Haxe local away from the direct binding`);
  ok(source.includes("parameterTranscript(selectedParameter_1"),
    `${relative} reserves the renamed direct binding before parameter allocation`);
  ok(source.includes("selectedParameter()")
    && source.includes("selectedParameter_1"),
    `${relative} keeps the direct call and parameter as distinct bindings`);
  ok(source.includes("export function _g"),
    `${relative} emits the fixed _g direct binding`);
  ok(source.includes("= _g()"),
    `${relative} keeps the exact _g direct call`);
  ok(relative.startsWith("classic/")
    ? source.includes("let _g_1")
    : source.includes("let _g_1:"),
  `${relative} aliases the Haxe-generated loop local away from _g`);
}

function assertDependencyOccurrenceOrder(relative: string): void {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  const ordinary = source.indexOf('from "./DependencyOrderOrdinary.js"');
  const direct = source.indexOf('from "./DependencyOrderDirect.js"');
  ok(ordinary !== -1 && direct !== -1 && ordinary < direct,
    `${relative} keeps ordinary-before-direct dependency occurrence order`);
}

interface RuntimeEvidence {
  readonly descriptor: {
    readonly configurable: boolean;
    readonly enumerable: boolean;
    readonly writable: boolean;
  };
  readonly functionName: string;
  readonly isConstructable: boolean;
  readonly order: ReadonlyArray<string>;
  readonly recursiveAfterReassignment: number;
  readonly registered: boolean;
  readonly mappedValues: ReadonlyArray<number>;
  readonly enumConstructorCall: number;
  readonly nullableDefault: string;
  readonly safeAbsent: null;
  readonly safePresent: string;
  readonly provedNull: null;
  readonly provedPresent: string;
  readonly staticInitialized: string;
  readonly classInitialized: string;
  readonly crossModuleInitialized: number;
  readonly crossModuleCall: number;
  readonly subclassInitialized: number;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object"
    && value !== null
    && !Array.isArray(value);
}

function isRuntimeEvidence(value: unknown): value is RuntimeEvidence {
  if (!isRecord(value)) return false;
  const record = value;
  const descriptor = record.descriptor;
  return typeof record.functionName === "string"
    && typeof record.isConstructable === "boolean"
    && Array.isArray(record.order)
    && record.order.every((entry) => typeof entry === "string")
    && typeof record.recursiveAfterReassignment === "number"
    && typeof record.registered === "boolean"
    && Array.isArray(record.mappedValues)
    && record.mappedValues.every((entry) => typeof entry === "number")
    && typeof record.enumConstructorCall === "number"
    && typeof record.nullableDefault === "string"
    && record.safeAbsent === null
    && typeof record.safePresent === "string"
    && record.provedNull === null
    && typeof record.provedPresent === "string"
    && typeof record.staticInitialized === "string"
    && typeof record.classInitialized === "string"
    && typeof record.crossModuleInitialized === "number"
    && typeof record.crossModuleCall === "number"
    && typeof record.subclassInitialized === "number"
    && isRecord(descriptor)
    && typeof descriptor.configurable === "boolean"
    && typeof descriptor.enumerable === "boolean"
    && typeof descriptor.writable === "boolean";
}

function runtimeEvidence(): RuntimeEvidence {
  const program = `
import {Selected} from "./tests/module-functions/out/classic/module_functions/Selected.js";
import {CrossModule} from "./tests/module-functions/out/classic/module_functions/CrossModule.js";
import {ModuleFunctionChild} from "./tests/module-functions/out/classic/module_functions/Inheritance.js";
import {Register} from "./tests/module-functions/out/classic/genes/Register.js";
const descriptor = Object.getOwnPropertyDescriptor(Selected, "selected");
if (descriptor === undefined) throw new Error("missing selected descriptor");
const originalRecursive = Selected.recursive;
Selected.recursive = () => 100;
const recursiveAfterReassignment = originalRecursive(2);
Selected.recursive = originalRecursive;
let isConstructable = true;
try { new Selected.selected({label: "constructed"}); } catch { isConstructable = false; }
console.log(JSON.stringify({
  descriptor: {
    configurable: descriptor.configurable,
    enumerable: descriptor.enumerable,
    writable: descriptor.writable
  },
  functionName: Selected.selected.name,
  isConstructable,
  order: Object.getOwnPropertyNames(Selected),
  recursiveAfterReassignment,
  registered: Register.hxClasses()["module_functions.Selected"] === Selected,
  mappedValues: Selected.mapValues([1, 3]),
  enumConstructorCall: Selected.enumConstructorName(2),
  nullableDefault: Selected.nullableDefault(),
  safeAbsent: Selected.safeOptional(undefined),
  safePresent: Selected.safeOptional("present"),
  provedNull: Selected.safePresent(null),
  provedPresent: Selected.safePresent("proved"),
  staticInitialized: Selected.initialized,
  classInitialized: Selected.classInitialized,
  crossModuleInitialized: CrossModule.initialized,
  crossModuleCall: Selected.callsCross(1),
  subclassInitialized: ModuleFunctionChild.inherited
}));`;
  const output = execFileSync(process.execPath,
    ["--input-type=module", "--eval", program], {
      cwd: repoRoot,
      encoding: "utf8"
    }).trim();
  const parsed: unknown = JSON.parse(output);
  if (!isRuntimeEvidence(parsed)) {
    throw new Error(`invalid module-function runtime evidence: ${output}`);
  }
  return parsed;
}

function exactRuntimeIdentity(): boolean {
  const generated = path.join(outputRoot,
    "classic/module_functions/Selected.js");
  const instrumented = path.join(outputRoot,
    "classic/module_functions/Selected.instrumented.js");
  const source = readFileSync(generated, "utf8");
  writeFileSync(instrumented,
    `${source}\nexport {useSemantic as __testUseSemantic}\n`, "utf8");
  try {
    const program = `
import {Selected, __testUseSemantic} from "./tests/module-functions/out/classic/module_functions/Selected.instrumented.js";
console.log(Selected.selected === __testUseSemantic ? "true" : "false");`;
    return execFileSync(process.execPath,
      ["--input-type=module", "--eval", program], {
        cwd: repoRoot,
        encoding: "utf8"
      }).trim() === "true";
  } finally {
    rmSync(instrumented, { force: true });
  }
}

function exactPublicRuntimeIdentity(): boolean {
  const program = `
import {Selected, publicIdentity as ownerPublicIdentity} from "./tests/module-functions/out/classic/module_functions/Selected.js";
import {publicIdentity as rootPublicIdentity} from "./tests/module-functions/out/classic/index.js";
const value = {label: "public", detail: 42};
console.log(
  Selected.publicIdentity === ownerPublicIdentity
  && ownerPublicIdentity === rootPublicIdentity
  && rootPublicIdentity(value) === value
  ? "true"
  : "false"
);`;
  return execFileSync(process.execPath,
    ["--input-type=module", "--eval", program], {
      cwd: repoRoot,
      encoding: "utf8"
    }).trim().split(/\r?\n/).at(-1) === "true";
}

function topLevelDependencyRuntimeEvidence(): ReadonlyArray<number> {
  const program = `
import {extractTopLevelValue} from "./tests/module-functions/out/classic/module_functions/TopLevelBind.js";
import {mixedOrdinary, mixedSelected} from "./tests/module-functions/out/classic/module_functions/TopLevelMixed.js";
import {TopLevelReceiver} from "./tests/module-functions/out/classic/module_functions/TopLevelReceiver.js";
const receiver = new TopLevelReceiver(7);
console.log(JSON.stringify([
  extractTopLevelValue(receiver)(),
  mixedSelected() + mixedOrdinary
]));`;
  const output = execFileSync(process.execPath,
    ["--input-type=module", "--eval", program], {
      cwd: repoRoot,
      encoding: "utf8"
    }).trim();
  const parsed: unknown = JSON.parse(output);
  ok(Array.isArray(parsed)
    && parsed.every((value) => typeof value === "number"),
    `invalid top-level dependency runtime evidence: ${output}`);
  return parsed;
}

function topLevelPublicRuntimeEvidence(): ReadonlyArray<string> {
  const program = `
import {collisionTranscript} from "./tests/module-functions/out/classic/module_functions/TopLevelCollisionConsumer.js";
import {exposedTopLevel as moduleBinding} from "./tests/module-functions/out/classic/module_functions/TopLevelExposed.js";
import {exposedTopLevel as rootBinding} from "./tests/module-functions/out/classic/index.js";
console.log(JSON.stringify([
  collisionTranscript(),
  moduleBinding === rootBinding ? rootBinding("exposed") : "wrong-identity"
]));`;
  const output = execFileSync(process.execPath,
    ["--input-type=module", "--eval", program], {
      cwd: repoRoot,
      encoding: "utf8"
    }).trim();
  const parsed: unknown = JSON.parse(output.split(/\r?\n/).at(-1) ?? "");
  ok(Array.isArray(parsed)
    && parsed.every((value) => typeof value === "string"),
    `invalid top-level public runtime evidence: ${output}`);
  return parsed;
}

function directBindingCollisionRuntimeEvidence(): ReadonlyArray<string> {
  const program = `
import {renamedCollisionTranscript} from "./tests/module-functions/out/classic/module_functions/RenamedCollisionConsumer.js";
import {generatedLocalTranscript, laterLocalTranscript, parameterTranscript} from "./tests/module-functions/out/classic/module_functions/DirectShadowing.js";
console.log(JSON.stringify([
  renamedCollisionTranscript(),
  laterLocalTranscript(),
  parameterTranscript("parameter"),
  generatedLocalTranscript([1, 2])
]));`;
  const output = execFileSync(process.execPath,
    ["--input-type=module", "--eval", program], {
      cwd: repoRoot,
      encoding: "utf8"
    }).trim();
  const parsed: unknown = JSON.parse(output.split(/\r?\n/).at(-1) ?? "");
  ok(Array.isArray(parsed)
    && parsed.every((value) => typeof value === "string"),
    `invalid direct-binding collision runtime evidence: ${output}`);
  return parsed;
}

function noMainPublicRuntimeEvidence(): boolean {
  const program = `
import {exposedTopLevel as moduleBinding} from "./tests/module-functions/out/classic-no-main/module_functions/TopLevelExposed.js";
import {exposedTopLevel as rootBinding} from "./tests/module-functions/out/classic-no-main/index.js";
console.log(
  moduleBinding === rootBinding && rootBinding("library-only") === "library-only"
  ? "true"
  : "false"
);`;
  return execFileSync(process.execPath,
    ["--input-type=module", "--eval", program], {
      cwd: repoRoot,
      encoding: "utf8"
    }).trim() === "true";
}

function moduleInitializerRuntimeEvidence(): string {
  const program = `
import {moduleInitValue} from "./tests/module-functions/out/classic/module_functions/ModuleInit.js";
console.log(moduleInitValue());`;
  return execFileSync(process.execPath,
    ["--input-type=module", "--eval", program], {
      cwd: repoRoot,
      encoding: "utf8"
    }).trim();
}

const negativeCases = [
  ["module_function_arity", "GENES-MODULE-FUNCTION-ARITY-001"],
  ["module_function_arity_multiple", "GENES-MODULE-FUNCTION-ARITY-001"],
  ["module_function_nonliteral", "GENES-MODULE-FUNCTION-LITERAL-002"],
  ["module_function_empty", "GENES-MODULE-FUNCTION-EMPTY-003"],
  ["module_function_identifier", "GENES-MODULE-FUNCTION-IDENTIFIER-004"],
  ["module_function_object_global", "GENES-MODULE-FUNCTION-IDENTIFIER-004"],
  ["module_function_undefined_global", "GENES-MODULE-FUNCTION-IDENTIFIER-004"],
  ["module_function_window_global", "GENES-MODULE-FUNCTION-IDENTIFIER-004"],
  ["module_function_collision", "GENES-MODULE-FUNCTION-COLLISION-005"],
  ["module_function_duplicate", "GENES-MODULE-FUNCTION-COLLISION-005"],
  ["module_function_instance", "GENES-MODULE-FUNCTION-SHAPE-006"],
  ["module_function_inline", "GENES-MODULE-FUNCTION-SHAPE-006"],
  ["module_function_dynamic", "GENES-MODULE-FUNCTION-SHAPE-006"],
  ["module_function_generic_owner", "GENES-MODULE-FUNCTION-OWNER-007"],
  ["module_function_extern", "GENES-MODULE-FUNCTION-OWNER-007"],
  ["module_function_overload", "GENES-MODULE-FUNCTION-OVERLOAD-009"],
  ["module_function_raw_syntax", "GENES-MODULE-FUNCTION-LEXICAL-010"],
  // `Genes.dynamicImport` itself can move; target code in its callback cannot.
  ["module_function_lazy_raw_syntax", "GENES-MODULE-FUNCTION-LEXICAL-010"],
  ["module_function_property", "GENES-MODULE-FUNCTION-SHAPE-006"],
  ["module_function_prototype", "GENES-MODULE-FUNCTION-SHAPE-006"],
  ["module_function_duplicate_native", "GENES-MODULE-FUNCTION-SHAPE-006"],
  [
    "module_function_import_collision",
    "GENES-MODULE-FUNCTION-COLLISION-005"
  ],
  [
    "module_function_module_field_collision",
    "GENES-MODULE-FUNCTION-COLLISION-005"
  ],
  [
    "module_function_renamed_unaliasable_collision",
    "GENES-MODULE-FUNCTION-COLLISION-005"
  ],
  [
    "module_function_global_collision",
    "GENES-MODULE-FUNCTION-COLLISION-005"
  ],
  [
    "module_function_expose_mismatch",
    "GENES-MODULE-FUNCTION-EXPOSE-NAME-016"
  ],
  [
    "module_function_module_field_rename",
    "GENES-MODULE-FUNCTION-EXPOSE-NAME-016"
  ],
  [
    // The marker of a compiler-internal module field is checked by the
    // generator's root-export loop: no module request plan holds the field.
    "module_function_compiler_internal",
    "GENES-MODULE-FUNCTION-IDENTIFIER-004"
  ],
  [
    "module_function_expose_arity",
    "GENES-MODULE-FUNCTION-EXPOSE-ARITY-011"
  ],
  [
    "module_function_expose_nonliteral",
    "GENES-MODULE-FUNCTION-EXPOSE-LITERAL-012"
  ],
  [
    "module_function_expose_empty",
    "GENES-MODULE-FUNCTION-EXPOSE-EMPTY-013"
  ],
  [
    "module_function_expose_identifier",
    "GENES-MODULE-FUNCTION-EXPOSE-IDENTIFIER-014"
  ],
  ["module_value_arity", "GENES-MODULE-VALUE-ARITY-001"],
  ["module_value_arity_multiple", "GENES-MODULE-VALUE-ARITY-001"],
  ["module_value_nonliteral", "GENES-MODULE-VALUE-LITERAL-002"],
  ["module_value_empty", "GENES-MODULE-VALUE-EMPTY-003"],
  ["module_value_identifier", "GENES-MODULE-VALUE-IDENTIFIER-004"],
  ["module_value_class_static", "GENES-MODULE-VALUE-OWNER-006"],
  ["module_value_mutable", "GENES-MODULE-VALUE-MUTABLE-009"],
  ["module_value_function", "GENES-MODULE-VALUE-SHAPE-007"],
  ["module_value_public_name", "GENES-MODULE-VALUE-PUBLIC-NAME-010"],
  ["module_value_native_name", "GENES-MODULE-VALUE-NATIVE-NAME-011"],
  ["module_value_dual_marker", "GENES-DIRECT-MODULE-BINDING-CONFLICT-001"],
  ["module_value_mixed", "GENES-MODULE-VALUE-MIXED-OWNER-013"],
  ["module_value_call", "GENES-MODULE-VALUE-CLOSED-001"],
  ["module_value_constructor", "GENES-MODULE-VALUE-CLOSED-001"],
  ["module_value_operator", "GENES-MODULE-VALUE-CLOSED-001"],
  ["module_value_local", "GENES-MODULE-VALUE-CLOSED-001"],
  ["module_value_control_flow", "GENES-MODULE-VALUE-CLOSED-001"],
  ["module_value_function_value", "GENES-MODULE-VALUE-CLOSED-001"],
  ["module_value_property", "GENES-MODULE-VALUE-CLOSED-001"],
  ["module_value_enum", "GENES-MODULE-VALUE-CLOSED-001"],
  ["module_value_explicit_cast", "GENES-MODULE-VALUE-CLOSED-001"],
  ["module_value_later_reference", "GENES-MODULE-VALUE-CLOSED-001"]
] as const;

/** Requires a failed build with `diagnostic` at a source position; returns its output. */
function assertCompileFailure(profile: "classic" | "ts",
  define: string, diagnostic: string,
  extraDefines: ReadonlyArray<string> = [],
  extraArguments: ReadonlyArray<string> = []): string {
  const extension = profile === "ts" ? "ts" : "js";
  const directory = path.join(outputRoot, "invalid", `${profile}-${define}`);
  const output = path.join(directory, `index.${extension}`);
  const sentinel = `preserved:${profile}:${define}\n`;
  rmSync(directory, { recursive: true, force: true });
  mkdirSync(directory, { recursive: true });
  writeFileSync(output, sentinel, "utf8");
  const result = spawnSync("haxe", [
    "-lib", "genes-ts",
    "-cp", "tests/module-functions/src",
    "--main", "module_function_invalid.Main",
    "-js", path.relative(repoRoot, output),
    "-D", define,
    "-D", "no-deprecation-warnings",
    "-D", "js-es=6",
    "-dce", "full",
    ...extraDefines.flatMap((value) => ["-D", value]),
    ...extraArguments,
    ...(profile === "ts" ? ["-D", "genes.ts"] : ["-D", "dts"])
  ], { cwd: repoRoot, encoding: "utf8" });
  ok(result.status !== null && result.status !== 0,
    `${profile}/${define} must fail`);
  const diagnostics = `${result.stdout ?? ""}${result.stderr ?? ""}`;
  ok(diagnostics.includes(diagnostic),
    `${profile}/${define} reports ${diagnostic}\n${diagnostics}`);
  ok(/module_function_invalid\/(?:Main|ModuleValueInvalid)\.hx:\d+:/.test(diagnostics),
    `${profile}/${define} reports a Haxe source position\n${diagnostics}`);
  strictEqual(readFileSync(output, "utf8"), sentinel,
    `${profile}/${define} preserves prior public output`);
  deepStrictEqual(files(directory), [output],
    `${profile}/${define} publishes no partial artifacts`);
  return diagnostics;
}

function assertDirectBindingInventoryBoundary(): void {
  const result = spawnSync("haxe", [
    "tests/module-functions/build-classic-helper-free.hxml",
    "-D", "genes.direct_binding_inventory"
  ], { cwd: repoRoot, encoding: "utf8" });
  strictEqual(result.status, 0,
    `direct-binding inventory probe compiles\n${result.stdout ?? ""}${result.stderr ?? ""}`);
  const diagnostics = `${result.stdout ?? ""}${result.stderr ?? ""}`;
  const inventories = diagnostics.split(/\r?\n/).filter((line) =>
    line.startsWith("[GTS-DIRECT-BINDING-INVENTORY] "));
  ok(inventories.includes(
    "[GTS-DIRECT-BINDING-INVENTORY] module_functions.TopLevel"),
    "metadata-bearing modules retain complete direct-binding validation");
  ok(!inventories.includes(
    "[GTS-DIRECT-BINDING-INVENTORY] module_functions.TopLevelReceiver"),
    "ordinary modules do not build the direct-binding collision inventory");
}

rmSync(outputRoot, { recursive: true, force: true });
assertDirectBindingInventoryBoundary();
run("haxe", ["tests/module-functions/build-classic.hxml"]);
const classicDigest = digestTree(path.join(outputRoot, "classic"));
run("haxe", ["tests/module-functions/build-classic.hxml"]);
deepStrictEqual(digestTree(path.join(outputRoot, "classic")), classicDigest,
  "classic module-function output is deterministic");

run("haxe", ["tests/module-functions/build-ts.hxml"]);
const tsDigest = digestTree(path.join(outputRoot, "ts/src-gen"));
run("haxe", ["tests/module-functions/build-ts.hxml"]);
deepStrictEqual(digestTree(path.join(outputRoot, "ts/src-gen")), tsDigest,
  "TypeScript module-function output is deterministic");

run("haxe", ["tests/module-functions/build-tsx.hxml"]);
const tsxDigest = digestTree(path.join(outputRoot, "tsx/src-gen"));
run("haxe", ["tests/module-functions/build-tsx.hxml"]);
deepStrictEqual(digestTree(path.join(outputRoot, "tsx/src-gen")), tsxDigest,
  "TSX module-function output is deterministic");

run("haxe", ["tests/module-functions/build-classic-no-main.hxml"]);
run("haxe", ["tests/module-functions/build-ts-no-main.hxml"]);

run("haxe", ["tests/module-functions/build-classic-helper-free.hxml"]);
const helperFreeTopLevel = readFileSync(path.join(outputRoot,
  "classic-helper-free/module_functions/TopLevel.js"), "utf8");
ok(!helperFreeTopLevel.includes("genes/Register"),
  "a direct identity module without a helper feature keeps idiomatic imports");
ok(!helperFreeTopLevel.includes("$global"),
  "a build without js.Lib.global emits no global compatibility prelude");

runGeneratedTypeScriptMatrix("tests/module-functions/tsconfig.json");

for (const relative of [
  "classic/module_functions/TopLevelPrivate.js",
  "ts/src-gen/module_functions/TopLevelPrivate.ts",
  "tsx/src-gen/module_functions/TopLevelPrivate.tsx"
]) {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  ok(source.includes("function privateIdentity")
    && !source.includes("export function privateIdentity"),
    `${relative} retains the private helper without exporting it`);
}
run("node", ["--input-type=module", "-e", `
import {strictEqual} from "node:assert";
import * as helpers from "./tests/module-functions/out/classic/module_functions/TopLevelPrivate.js";
strictEqual(Object.hasOwn(helpers, "privateIdentity"), false);
strictEqual(helpers.publicIdentity("native call"), "native call");
`]);
for (const relative of [
  "classic/module_functions/TopLevelPrivate.d.ts",
  "ts/dist/out/ts/src-gen/module_functions/TopLevelPrivate.d.ts"
]) {
  ok(!readFileSync(path.join(outputRoot, relative), "utf8").includes("privateIdentity"),
    `${relative} keeps the private helper out of the declaration API`);
}

assertImplementationShape("classic/module_functions/Selected.js");
assertImplementationShape("ts/src-gen/module_functions/Selected.ts");
assertImplementationShape("tsx/src-gen/module_functions/Selected.tsx");
assertTopLevelImplementationShape(
  "classic/module_functions/TopLevel.js");
assertTopLevelImplementationShape(
  "ts/src-gen/module_functions/TopLevel.ts");
assertTopLevelImplementationShape(
  "tsx/src-gen/module_functions/TopLevel.tsx");
assertTopLevelImplementationShape(
  "classic/module_functions/TopLevelSibling.js");
assertTopLevelImplementationShape(
  "ts/src-gen/module_functions/TopLevelSibling.ts");
assertTopLevelImplementationShape(
  "tsx/src-gen/module_functions/TopLevelSibling.tsx");
for (const relative of [
  "classic/module_functions/TopLevelBind.js",
  "ts/src-gen/module_functions/TopLevelBind.ts",
  "tsx/src-gen/module_functions/TopLevelBind.tsx"
]) {
  assertTopLevelBindImplementationShape(relative);
}
for (const relative of [
  "classic/module_functions/TopLevelMixed.js",
  "ts/src-gen/module_functions/TopLevelMixed.ts",
  "tsx/src-gen/module_functions/TopLevelMixed.tsx"
]) {
  assertTopLevelMixedImplementationShape(relative);
}
for (const relative of [
  "classic/module_functions/TopLevelCollisionConsumer.js",
  "ts/src-gen/module_functions/TopLevelCollisionConsumer.ts",
  "tsx/src-gen/module_functions/TopLevelCollisionConsumer.tsx"
]) {
  assertTopLevelCollisionImplementationShape(relative);
}
for (const relative of [
  "classic/module_functions/RenamedCollisionConsumer.js",
  "ts/src-gen/module_functions/RenamedCollisionConsumer.ts",
  "tsx/src-gen/module_functions/RenamedCollisionConsumer.tsx"
]) {
  assertRenamedCollisionImplementationShape(relative);
}
for (const relative of [
  "classic/module_functions/DirectShadowing.js",
  "ts/src-gen/module_functions/DirectShadowing.ts",
  "tsx/src-gen/module_functions/DirectShadowing.tsx"
]) {
  assertDirectShadowingImplementationShape(relative);
}
for (const relative of [
  "classic/module_functions/DependencyOrderConsumer.js",
  "ts/src-gen/module_functions/DependencyOrderConsumer.ts",
  "tsx/src-gen/module_functions/DependencyOrderConsumer.tsx"
]) {
  assertDependencyOccurrenceOrder(relative);
}
for (const relative of [
  "classic/index.js",
  "ts/src-gen/index.ts",
  "tsx/src-gen/index.tsx"
]) {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  ok(source.includes(
    'export {exposedTopLevel} from "./module_functions/TopLevelExposed.js"'),
    `${relative} honors explicit @:expose on a direct module-level function`);
}
for (const relative of [
  "classic-no-main/index.js",
  "ts-no-main/src-gen/index.ts"
]) {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  ok(source.includes(
    'export {exposedTopLevel} from "./module_functions/TopLevelExposed.js"'),
    `${relative} retains the explicit root export without a --main entry point`);
}
for (const relative of [
  "classic/module_functions/Main.js",
  "ts/src-gen/module_functions/Main.ts",
  "tsx/src-gen/module_functions/Main.tsx"
]) {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  ok(source.includes('from "./TopLevel.js"')
    && source.includes("topLevelIdentity")
    && source.includes("metadata")
    && source.includes("metadataAlias"),
    `${relative} imports the direct module binding`);
  ok(source.includes('topLevelIdentity as topLevelIdentity__1')
    && source.includes('metadata as metadata__1'),
    `${relative} preserves same-named module-local ESM identity`);
  ok(source.includes('topLevelIdentity("top-level")'),
    `${relative} calls the direct module binding`);
  ok(source.includes('topLevelIdentity__1("top-level-sibling")'),
    `${relative} calls the aliased sibling module binding`);
  ok(source.includes("metadata.title")
    && source.includes("metadataAlias.title")
    && source.includes("metadata__1.title"),
    `${relative} reads direct module values through exact ESM bindings`);
  ok(source.includes(
    'import {extractTopLevelValue} from "./TopLevelBind.js"'),
    `${relative} imports the relocated method-extraction function directly`);
  ok(source.includes(
    'import {mixedSelected, TopLevelMixed_Fields_} from "./TopLevelMixed.js"'),
    `${relative} imports both the direct function and ordinary synthetic owner`);
  ok(source.includes(
    "extractTopLevelValue(new TopLevelReceiver(7))"),
    `${relative} calls the helper-bearing direct function`);
  ok(source.includes(
    "mixedSelected() + TopLevelMixed_Fields_.mixedOrdinary"),
    `${relative} uses both mixed-module dependency forms`);
  ok(!source.includes("TopLevel_Fields_"),
    `${relative} does not expose a synthetic owner to callers`);
}
for (const relative of [
  "classic/module_functions/CrossModule.js",
  "ts/src-gen/module_functions/CrossModule.ts",
  "tsx/src-gen/module_functions/CrossModule.tsx"
]) {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  ok(source.indexOf("function crossModuleFunction")
    < source.indexOf("class CrossModule"),
    `${relative} emits the cyclic body before its owner`);
  ok(source.indexOf("CrossModule.selected = crossModuleFunction")
    < source.indexOf(relative.startsWith("classic/")
      ? "Register.hxClasses()[\"module_functions.CrossModule\"]"
      : "Register.setHxClass(\"module_functions.CrossModule\""),
    `${relative} installs the selected function before registration`);
}
assertSourceMap("classic", "js");
assertSourceMap("ts", "ts");
assertSourceMap("tsx", "tsx");
assertTopLevelSourceMap("classic", "js");
assertTopLevelSourceMap("ts", "ts");
assertTopLevelSourceMap("tsx", "tsx");
assertClosureSourceMaps("classic", "js");
assertClosureSourceMaps("ts", "ts");
assertClosureSourceMaps("tsx", "tsx");

const runtime = runtimeEvidence();
strictEqual(exactRuntimeIdentity(), true,
  "the final class property is the exact module-function object");
strictEqual(exactPublicRuntimeIdentity(), true,
  "owner, public binding, and root re-export share one function identity");
deepStrictEqual(runtime.descriptor, {
  configurable: true,
  enumerable: false,
  writable: true
});
strictEqual(runtime.functionName, "useSemantic");
strictEqual(runtime.isConstructable, true,
  "the documented module-function intrinsic carve-out is observable");
ok(runtime.order.indexOf("before") < runtime.order.indexOf("selected")
  && runtime.order.indexOf("selected") < runtime.order.indexOf("after"),
  "descriptor seeding preserves the selected member's own-key position");
strictEqual(runtime.recursiveAfterReassignment, 101,
  "recursion continues through the mutable Owner.field property");
strictEqual(runtime.registered, true);
deepStrictEqual(runtime.mappedValues, [2, 4],
  "Haxe's typed Array.map constructor intrinsic survives relocation");
strictEqual(runtime.enumConstructorCall, 7,
  "an enum member name does not block the same top-level module binding");
strictEqual(runtime.nullableDefault, "missing",
  "the real module function retains nullable default-argument behavior");
strictEqual(runtime.safeAbsent, null,
  "a proved undefined helper retains its absence semantics after relocation");
strictEqual(runtime.safePresent, "present",
  "a proved undefined helper retains its present value after relocation");
strictEqual(runtime.provedNull, null,
  "the relocated presence marker retains a nested Haxe null");
strictEqual(runtime.provedPresent, "proved",
  "the relocated presence marker retains an ordinary present value");
strictEqual(runtime.staticInitialized, "static-init0");
strictEqual(runtime.classInitialized, "class-init0");
strictEqual(runtime.crossModuleInitialized, 13,
  "a cyclic module static initializer sees the installed selected function");
strictEqual(runtime.crossModuleCall, 13,
  "cross-module selected calls preserve the existing cyclic accessor");
strictEqual(runtime.subclassInitialized, 22,
  "a subclass initializer observes its base owner's installed function");
deepStrictEqual(topLevelDependencyRuntimeEvidence(), [7, 3],
  "direct helper imports and mixed direct/ordinary module imports execute");
deepStrictEqual(topLevelPublicRuntimeEvidence(), ["local:source", "exposed"],
  "collision-safe imports and explicit root exposure preserve runtime identity");
deepStrictEqual(directBindingCollisionRuntimeEvidence(),
  ["local:foreign", "direct:local", "direct:parameter", "direct:3"],
  "fixed direct bindings remain distinct from imports, later locals, and parameters");
strictEqual(noMainPublicRuntimeEvidence(), true,
  "a library-only build keeps the explicit root export and exact function identity");
strictEqual(moduleInitializerRuntimeEvidence(), "module-init",
  "a direct-function module retains and runs its hidden module initializer");
{
  const program = `
import {DependencyOrderConsumer} from "./tests/module-functions/out/classic/module_functions/DependencyOrderConsumer.js";
console.log(JSON.stringify([
  DependencyOrderConsumer.value(),
  DependencyOrderConsumer.events()
]));`;
  const output = execFileSync(process.execPath,
    ["--input-type=module", "--eval", program], {
      cwd: repoRoot,
      encoding: "utf8"
    }).trim();
  deepStrictEqual(JSON.parse(output), [3, "ordinary,direct"],
    "runtime module initialization follows ordinary-before-direct import order");
}

for (const relative of [
  "classic/module_functions/ModuleInit.js",
  "ts/src-gen/module_functions/ModuleInit.ts",
  "tsx/src-gen/module_functions/ModuleInit.tsx"
]) {
  const source = readFileSync(path.join(outputRoot, relative), "utf8");
  const owner = relative.startsWith("classic/")
    ? "class ModuleInit_Fields_"
    : "export class ModuleInit_Fields_";
  ok(source.includes("export function moduleInitValue")
    && source.includes(owner)
    && source.includes('ModuleInitState.value = "module-init"')
    && source.indexOf(owner)
      < source.lastIndexOf('ModuleInitState.value = "module-init"'),
    `${relative} keeps the synthetic owner and its module initializer`);
}

const classicDeclaration = readFileSync(path.join(outputRoot,
  "classic/module_functions/Selected.d.ts"), "utf8");
ok(classicDeclaration.includes("static selected"));
ok(classicDeclaration.includes("static sameName(value: number): number"));
ok(classicDeclaration.includes("static renamedSelected(value: number): number"));
ok(classicDeclaration.includes("export declare class SecondarySelected"));
ok(!/(?:declare\s+)?function\s+useSemantic/.test(classicDeclaration),
  "classic declarations expose only the existing class method");
ok(classicDeclaration.includes(
  "export declare const publicIdentity: typeof Selected.publicIdentity"),
  "classic declarations publish the generic binding from the class contract");
const classicRootDeclaration = readFileSync(path.join(outputRoot,
  "classic/index.d.ts"), "utf8");
ok(classicRootDeclaration.includes(
  'export {publicIdentity} from "./module_functions/Selected.js"'),
  "classic root declarations re-export the stable public binding");
ok(classicRootDeclaration.includes(
  'export {exposedTopLevel} from "./module_functions/TopLevelExposed.js"'),
  "classic root declarations honor explicit exposure on a direct module field");
const classicNoMainRootDeclaration = readFileSync(path.join(outputRoot,
  "classic-no-main/index.d.ts"), "utf8");
ok(classicNoMainRootDeclaration.includes(
  'export {exposedTopLevel} from "./module_functions/TopLevelExposed.js"'),
  "classic library-only declarations retain the explicit root export");
const classicExposedDeclaration = readFileSync(path.join(outputRoot,
  "classic/module_functions/TopLevelExposed.d.ts"), "utf8");
ok(classicExposedDeclaration.includes(
  "export const exposedTopLevel: (value: string) => string"),
  "classic declarations use the validated direct binding name");
ok(!classicExposedDeclaration.includes("authoredTopLevelName"),
  "classic declarations do not leak the replaced Haxe field name");
const classicTopLevelDeclaration = readFileSync(path.join(outputRoot,
  "classic/module_functions/TopLevel.d.ts"), "utf8");
ok(classicTopLevelDeclaration.includes(
  "export const topLevelIdentity: <T>(value: T) => T"),
  "classic declarations preserve the direct generic module field");
ok(classicTopLevelDeclaration.includes("export const metadata: ModuleMetadata")
  && classicTopLevelDeclaration.includes(
    "export const metadataAlias: ModuleMetadata"),
  "classic declarations keep the closed direct-value type");
const tsDeclaration = readFileSync(path.join(outputRoot,
  "ts/dist/out/ts/src-gen/module_functions/Selected.d.ts"), "utf8");
ok(tsDeclaration.includes("static selected"));
ok(tsDeclaration.includes("static sameName(value: number): number"));
ok(tsDeclaration.includes("static renamedSelected(value: number): number"));
ok(tsDeclaration.includes("export declare class SecondarySelected"));
ok(!/(?:declare\s+)?function\s+useSemantic/.test(tsDeclaration),
  "tsc declarations do not publish the private module function");
ok(tsDeclaration.includes("export declare function publicIdentity"),
  "tsc declarations publish the direct generic module function");
const tsRootDeclaration = readFileSync(path.join(outputRoot,
  "ts/dist/out/ts/src-gen/index.d.ts"), "utf8");
ok(tsRootDeclaration.includes(
  'export { publicIdentity } from "./module_functions/Selected.js"'),
  "tsc root declarations re-export the stable public binding");
ok(tsRootDeclaration.includes(
  'export { exposedTopLevel } from "./module_functions/TopLevelExposed.js"'),
  "tsc root declarations honor explicit exposure on a direct module field");
const tsNoMainRootDeclaration = readFileSync(path.join(outputRoot,
  "ts/dist/out/ts-no-main/src-gen/index.d.ts"), "utf8");
ok(tsNoMainRootDeclaration.includes(
  'export { exposedTopLevel } from "./module_functions/TopLevelExposed.js"'),
  "tsc library-only declarations retain the explicit root export");
const tsExposedDeclaration = readFileSync(path.join(outputRoot,
  "ts/dist/out/ts/src-gen/module_functions/TopLevelExposed.d.ts"), "utf8");
ok(tsExposedDeclaration.includes(
  "export declare function exposedTopLevel(value: string): string"),
  "tsc declarations use the validated direct binding name");
ok(!tsExposedDeclaration.includes("authoredTopLevelName"),
  "tsc declarations do not leak the replaced Haxe field name");
const tsTopLevelDeclaration = readFileSync(path.join(outputRoot,
  "ts/dist/out/ts/src-gen/module_functions/TopLevel.d.ts"), "utf8");
ok(tsTopLevelDeclaration.includes(
  "export declare function topLevelIdentity<T>(value: T): T"),
  "tsc declarations preserve the direct generic module function");
ok(tsTopLevelDeclaration.includes(
  "export declare const metadata: ModuleMetadata")
  && tsTopLevelDeclaration.includes(
    "export declare const metadataAlias: ModuleMetadata"),
  "tsc declarations keep the closed direct-value type");
const tsxDeclaration = readFileSync(path.join(outputRoot,
  "ts/dist/out/tsx/src-gen/module_functions/Selected.d.ts"), "utf8");
strictEqual(tsxDeclaration, tsDeclaration,
  "TS and TSX preserve the same public declaration surface");

for (const [define, diagnostic] of negativeCases) {
  assertCompileFailure("classic", define, diagnostic);
  assertCompileFailure("ts", define, diagnostic);
}
assertCompileFailure("ts", "module_function_private_helper_collision",
  "GENES-MODULE-FUNCTION-COLLISION-005",
  ["genes.ts.lower_private_helpers"]);

// A macro library may add a direct-binding request at Haxe's empty position
// (file `?`, offset -1), so that the added metadata answers no editor request.
// A diagnostic about the request must then point at the field, or at its
// class when the field has no position either. `EmptyPositionRequest` adds
// the requests; a `@:build` annotation cannot reach module-level fields, so
// the macro is installed on the whole fixture package.
const emptyPositionRequests = [
  "--macro",
  "addGlobalMetadata('module_function_invalid', "
    + "'@:build(module_function_invalid.EmptyPositionRequest.build())', "
    + "true, true, false)"
];
const emptyPositionCases = [
  {
    define: "module_function_empty_position_import_collision",
    extraDefines: [],
    diagnostic: "GENES-MODULE-FUNCTION-COLLISION-005",
    file: "Main.hx",
    line: "  public static function selected(value: Int): Int {"
  },
  {
    define: "module_function_empty_position_import_collision",
    extraDefines: ["empty_position_field"],
    diagnostic: "GENES-MODULE-FUNCTION-COLLISION-005",
    file: "Main.hx",
    line: "class Invalid {"
  },
  {
    define: "module_value_empty_position_public_name",
    extraDefines: [],
    diagnostic: "GENES-MODULE-VALUE-PUBLIC-NAME-010",
    file: "ModuleValueInvalid.hx",
    line: "final value = 1;"
  }
] as const;
for (const emptyCase of emptyPositionCases) {
  const sourceLines = readFileSync(path.join(repoRoot,
    "tests/module-functions/src/module_function_invalid", emptyCase.file),
  "utf8").split(/\r?\n/);
  for (const profile of ["classic", "ts"] as const) {
    const label = `${profile}/${emptyCase.define} `
      + `${emptyCase.extraDefines.join(" ")}`;
    const diagnostics = assertCompileFailure(profile, emptyCase.define,
      emptyCase.diagnostic, emptyCase.extraDefines, emptyPositionRequests);
    const reported = new RegExp(
      `module_function_invalid/${emptyCase.file.replace(".", "\\.")}:(\\d+):`)
      .exec(diagnostics);
    ok(reported !== null, `${label} reports a line of ${emptyCase.file}\n${diagnostics}`);
    strictEqual(sourceLines[Number(reported[1]) - 1], emptyCase.line,
      `${label} reports the line of the field or class\n${diagnostics}`);
  }
}

// Serve only the generated fixture. Browser globals must be observed in a real
// browser, with independent native reads and a later title change proving that
// relocation did not capture initialization-time values.
// Match the existing todoapp observer's pinned browser setup. The output shard
// otherwise has no browser installation, even though Playwright is a dependency.
if (process.env.CI || !existsSync(chromium.executablePath())) {
  run(process.execPath, [path.join(repoRoot, "node_modules/@playwright/test/cli.js"),
    "install", ...(process.env.CI ? ["--with-deps"] : []), "chromium"]);
}
const browserServer = createServer((request, response) => {
  const requested = new URL(request.url ?? "/", "http://localhost").pathname;
  if (requested === "/") {
    response.setHeader("Content-Type", "text/html");
    response.end("<!doctype html><title>First title</title>");
    return;
  }
  const file = path.resolve(outputRoot, `.${requested}`);
  if (!file.startsWith(`${outputRoot}${path.sep}`) || !file.endsWith(".js") || !existsSync(file)) {
    response.writeHead(404).end();
    return;
  }
  response.setHeader("Content-Type", "text/javascript");
  response.end(readFileSync(file));
});
await new Promise<void>((resolve, reject) => {
  browserServer.once("error", reject);
  browserServer.listen(0, "127.0.0.1", resolve);
});
let browser;
try {
  const address = browserServer.address();
  ok(address != null && typeof address !== "string");
  browser = await chromium.launch();
  const page = await browser.newPage();
  await page.goto(`http://127.0.0.1:${address.port}`);
  for (const modulePath of ["/classic/module_functions/Selected.js", "/ts/dist/out/ts/src-gen/module_functions/Selected.js"]) {
    const observed = await page.evaluate(async (url) => {
      // Generated module is a foreign boundary. Verify each callable result
      // against native browser values below; no product data uses this import.
      const {Selected} = await import(url);
      document.title = "First title";
      const readTitle: () => string = Selected.browserTitleReader("saved:");
      const first: string = readTitle();
      document.title = "Changed title";
      return {origin: Selected.browserOrigin(), expectedOrigin: location.origin,
        first, later: readTitle()};
    }, modulePath);
    deepStrictEqual(observed, {origin: `http://127.0.0.1:${address.port}`,
      expectedOrigin: `http://127.0.0.1:${address.port}`,
      first: "saved:First title", later: "saved:Changed title"});
  }
} finally {
  if (browser) await browser.close();
  await new Promise<void>((resolve, reject) => browserServer.close(error => error ? reject(error) : resolve()));
}

console.log(
  `module-functions:ok (TS/TSX/classic deterministic output + TS 5/6/7 + runtime identity/descriptor/order/init/registration/cycles + DCE/source maps/declarations + ${negativeCases.length * 2 + 1} rollback negatives)`
);
