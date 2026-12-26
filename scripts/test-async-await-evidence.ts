import { deepStrictEqual, ok, strictEqual } from "node:assert";
import { execFileSync, spawnSync, type ExecFileSyncOptions } from "node:child_process";
import {
  existsSync,
  mkdirSync,
  readFileSync,
  rmSync,
  writeFileSync
} from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { SourceMapConsumer, type RawSourceMap } from "source-map";
import {
  hashTree,
  OwnedHaxeCompilerServer,
  selectedHaxeCompiler
} from "./compiler-server-lifecycle.js";
import { runGeneratedTypeScriptMatrix } from "./toolchains.js";

/**
 * Proves the typed async authoring layer rather than its generated appearance.
 *
 * Why: the Reflaxe.Elixir fork recognized a magic local variable and removed
 * it in the classic printer. Modern Genes instead owns async intent in a build
 * macro, but that design is only superior when both output profiles preserve
 * ordering, typing, diagnostics, and provenance.
 *
 * What: one source module runs through classic Genes and genes-ts/TypeScript
 * 5, 6, and 7. Standard-Haxe builds prove that anonymous functions retain
 * their explicit syntax lowering while named async methods fail clearly before
 * replacing output when the Genes generator is absent.
 *
 * How: source assertions require native async/await and no marker, runtime
 * JSON reports must match exactly, and each implementation source map must map
 * an emitted await back to the corresponding Haxe expression. A warm compiler
 * server must answer editor requests inside rewritten fields like a cold
 * compile (see `assertWarmDisplayAnswers`).
 */

const scriptFile = fileURLToPath(import.meta.url);
const repoRoot = path.resolve(path.dirname(scriptFile), "../..");
const fixtureRoot = path.join(repoRoot, "tests/async-await-evidence");

function run(
  command: string,
  args: ReadonlyArray<string>,
  options: ExecFileSyncOptions = {}
): void {
  execFileSync(command, [...args], {
    cwd: repoRoot,
    stdio: "inherit",
    ...options
  });
}

function capture(command: string, args: ReadonlyArray<string>): string {
  return execFileSync(command, [...args], {
    cwd: repoRoot,
    encoding: "utf8"
  });
}

function parseReport(output: string): unknown {
  const last = output
    .split(/\r?\n/)
    .map(line => line.trim())
    .filter(line => line.length > 0)
    .at(-1);
  if (last === undefined) throw new Error("async fixture produced no report");
  const report: unknown = JSON.parse(last);
  return report;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function parseSourceMap(file: string): RawSourceMap {
  const parsed: unknown = JSON.parse(readFileSync(file, "utf8"));
  ok(isRecord(parsed), `${file}: expected a source-map object`);
  ok(parsed.version === 3, `${file}: expected source-map version 3`);
  ok(typeof parsed.file === "string", `${file}: expected file`);
  ok(typeof parsed.sourceRoot === "string", `${file}: expected sourceRoot`);
  ok(Array.isArray(parsed.sources) && parsed.sources.every(value => typeof value === "string"),
    `${file}: expected string sources`);
  ok(Array.isArray(parsed.names) && parsed.names.every(value => typeof value === "string"),
    `${file}: expected string names`);
  ok(typeof parsed.mappings === "string", `${file}: expected mappings`);
  return {
    // source-map@0.6 types the JSON version as a string even though the v3
    // wire format stores the number 3. The value was validated above; this
    // conversion satisfies that legacy library type without a type assertion.
    version: "3",
    file: parsed.file,
    sourceRoot: parsed.sourceRoot,
    sources: parsed.sources,
    names: parsed.names,
    mappings: parsed.mappings
  };
}

function lineContaining(
  source: string,
  needle: string,
  token = "await"
): { line: number; column: number } {
  const lines = source.split(/\r?\n/);
  const index = lines.findIndex(line => line.includes(needle));
  if (index < 0) throw new Error(`missing source line containing ${needle}`);
  return { line: index + 1, column: lines[index].indexOf(token) };
}

function assertAwaitMapping(
  generatedFile: string,
  mapFile: string,
  generatedNeedle: string,
  originalNeedle: string,
  token = "await"
): void {
  const generated = readFileSync(generatedFile, "utf8");
  const original = readFileSync(
    path.join(fixtureRoot, "src/asyncawaitevidence/Main.hx"),
    "utf8"
  );
  const generatedPosition = lineContaining(generated, generatedNeedle, token);
  const originalPosition = lineContaining(original, originalNeedle, token);
  const consumer = new SourceMapConsumer(parseSourceMap(mapFile));
  const mapped = consumer.originalPositionFor(generatedPosition);
  ok(mapped.source?.endsWith("src/asyncawaitevidence/Main.hx"),
    `${mapFile}: await mapped to ${mapped.source ?? "no source"}`);
  strictEqual(mapped.line, originalPosition.line,
    `${mapFile}: await no longer maps to its Haxe expression`);
}

function assertNativeAsync(profile: string, source: string): void {
  ok(/\basync\b/.test(source), `${profile}: missing native async`);
  ok(/\bawait\b/.test(source), `${profile}: missing native await`);
  strictEqual(source.includes("__async_marker__"), false,
    `${profile}: leaked the vendored marker protocol`);
  strictEqual(source.includes("genes.asyncContext"), false,
    `${profile}: leaked compiler-only async ownership metadata`);
  strictEqual(source.includes("genes/internal/NativeAsyncMarker"), false,
    `${profile}: imported the compiler-only native-async carrier`);
  strictEqual(source.includes("NativeAsyncMarker.returnValue"), false,
    `${profile}: leaked the compiler-only return bridge`);
  strictEqual(source.includes("Promise.resolve().then"), false,
    `${profile}: emitted Promise-chain simulation instead of native await`);
}

type WarmProfile = {
  readonly name: "ts" | "classic" | "tsx";
  readonly extension: "ts" | "js" | "tsx";
  readonly defines: ReadonlyArray<string>;
  readonly coldRoot: string;
  readonly warmRoot: string;
};

function comparableTree(root: string): ReturnType<typeof hashTree> {
  return hashTree(root).filter(entry => !entry.path.includes(".genes-output-index"));
}

function warmArguments(profile: WarmProfile): string[] {
  return [
    "-lib", "genes-ts",
    "-cp", "tests/async-await-evidence/src",
    "-main", "asyncawaitevidence.Main",
    "-js", `${profile.warmRoot}/index.${profile.extension}`,
    "-D", "js-es=6",
    "-dce", "full",
    "-debug",
    "--macro", "asyncawaitevidence.NativeAsyncInventoryProbe.install()",
    ...profile.defines.flatMap(define => ["-D", define])
  ];
}

async function assertCompilerServerReuse(): Promise<void> {
  const profiles: ReadonlyArray<WarmProfile> = [
    {
      name: "ts",
      extension: "ts",
      defines: ["genes.ts"],
      coldRoot: path.join(fixtureRoot, "out/ts/src-gen"),
      warmRoot: path.join(fixtureRoot, "out/warm-ts/src-gen")
    },
    {
      name: "classic",
      extension: "js",
      defines: ["dts"],
      coldRoot: path.join(fixtureRoot, "out/classic"),
      warmRoot: path.join(fixtureRoot, "out/warm-classic")
    },
    {
      name: "tsx",
      extension: "tsx",
      defines: ["genes.ts"],
      coldRoot: path.join(fixtureRoot, "out/tsx/src-gen"),
      warmRoot: path.join(fixtureRoot, "out/warm-tsx/src-gen")
    }
  ];
  const compiler = selectedHaxeCompiler(repoRoot);
  const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
  server.installSignalCleanup();
  try {
    for (const profile of profiles) {
      const result = await server.compile(
        warmArguments(profile),
        `Warm native-async ${profile.name}`,
        120_000
      );
      strictEqual(result.code, 0,
        `warm ${profile.name} failed:\n${result.stdout}\n${result.stderr}\n${server.logs}`);
      deepStrictEqual(
        comparableTree(profile.warmRoot),
        comparableTree(profile.coldRoot),
        `warm ${profile.name} output differs from its cold tree`
      );
    }

    const classic = profiles[1];
    const warmClassicRoot = classic.warmRoot;
    const lastGood = comparableTree(warmClassicRoot);
    const failed = await server.compile([
      "-lib", "genes-ts",
      "-cp", "tests/async-await-evidence/src",
      "-main", "asyncawaitinvalid.NonFunctionMarker",
      "-js", `${warmClassicRoot}/index.js`,
      "-D", "js-es=6"
    ], "Warm native-async rollback", 120_000);
    ok(failed.code !== 0,
      "warm compiler server accepted a detached function marker");
    ok(`${failed.stdout}${failed.stderr}`.includes("GENES-NATIVE-ASYNC-PLAN-001"),
      "warm compiler server missed the marker diagnostic");
    deepStrictEqual(comparableTree(warmClassicRoot), lastGood,
      "failed warm native-async request replaced the last-good tree");

    const recovered = await server.compile(
      warmArguments(classic),
      "Warm native-async recovery",
      120_000
    );
    strictEqual(recovered.code, 0,
      `warm recovery failed:\n${recovered.stdout}\n${recovered.stderr}\n${server.logs}`);
    deepStrictEqual(comparableTree(warmClassicRoot), lastGood,
      "warm recovery changed the deterministic classic tree");
  } finally {
    await server.stop();
  }
}

const displayFixture =
  "tests/async-await-evidence/src/asyncawaitevidence/DisplayPositions.hx";
const displayLibFixture =
  "tests/async-await-evidence/src/asyncawaitevidence/DisplayLib.hx";

/** Types `DisplayPositions` without writing output. */
const displayArguments: ReadonlyArray<string> = [
  "-lib", "genes-ts",
  "-cp", "tests/async-await-evidence/src",
  "-main", "asyncawaitevidence.DisplayPositions",
  "-js", "tests/async-await-evidence/out/display/index.ts",
  "-D", "genes.ts",
  "-D", "js-es=6",
  "--no-output"
];

/** Returns the answer (`result.result`) of a Haxe JSON-RPC display output. */
function displayAnswer(label: string, output: string): unknown {
  const line = output
    .split(/\r?\n/)
    .find(entry => entry.startsWith("{\"jsonrpc\""));
  ok(line !== undefined, `${label}: no JSON-RPC answer:\n${output}`);
  const response: unknown = JSON.parse(line);
  ok(isRecord(response) && isRecord(response.result),
    `${label}: no result:\n${line}`);
  return response.result.result;
}

/** Requires a hover answer that names the local `name`. */
function assertHoverNamesLocal(label: string, answer: unknown, name: string): void {
  ok(isRecord(answer) && isRecord(answer.item) && isRecord(answer.item.args),
    `${label}: expected a hover item, got ${JSON.stringify(answer)}`);
  strictEqual(answer.item.kind, "Local", `${label}: expected a local`);
  strictEqual(answer.item.args.name, name, `${label}: named another local`);
}

/** Requires a hover answer that names the class field `name`. */
function assertHoverNamesClassField(label: string, answer: unknown, name: string): void {
  ok(isRecord(answer) && isRecord(answer.item) && isRecord(answer.item.args)
    && isRecord(answer.item.args.field),
  `${label}: expected a class-field hover item, got ${JSON.stringify(answer)}`);
  strictEqual(answer.item.kind, "ClassField", `${label}: expected a class field`);
  strictEqual(answer.item.args.field.name, name, `${label}: named another class field`);
}

/** Requires one definition that points at `fileSuffix` on the zero-based `line`. */
function assertDefinitionLocation(
  label: string,
  answer: unknown,
  fileSuffix: string,
  line: number
): void {
  ok(Array.isArray(answer) && answer.length === 1,
    `${label}: expected one location, got ${JSON.stringify(answer)}`);
  const location: unknown = answer[0];
  ok(isRecord(location) && typeof location.file === "string"
    && isRecord(location.range) && isRecord(location.range.start),
  `${label}: expected a location with file and range, got ${JSON.stringify(location)}`);
  ok(location.file.replaceAll("\\", "/").endsWith(fileSuffix),
    `${label}: expected file ending with ${fileSuffix}, got ${location.file}`);
  strictEqual(location.range.start.line, line,
    `${label}: points at another line`);
}

/**
 * Proves that editor requests still answer inside the fields that the async
 * build macro changes, after a warm compiler server has cached the module.
 *
 * Why: Haxe 4.3.7 answers an editor request in an unchanged module from its
 * cache. It finds the parsed declaration of each cached field through the
 * position of the field's name (`displayTexpr.ml`). When a build macro returns
 * a field as a new object, that object has no hidden `name_pos`, so Haxe uses
 * the position of the whole field as the name position (`macroApi.ml`). The
 * lookup then fails and hover and go-to-definition answer `null`. A cold
 * compile does not use the cache, so it still answers.
 *
 * What: one warm request types `DisplayPositions`. Then a hover and a
 * definition request ask about one local in each field shape that
 * `genes.js.Async.build` changes.
 *
 * How: each request goes to a cold process first, as a control, and then to
 * the warm server. Both hovers must name the local, and both definitions must
 * start on the line that declares it. The two answers are not compared whole:
 * Haxe gives the local another id in each process, and a warm answer gives
 * the span of the local's name where a cold answer gives its declaration,
 * also in a function that no macro changes.
 */
async function assertWarmDisplayAnswers(): Promise<void> {
  const source = readFileSync(path.join(repoRoot, displayFixture), "utf8");
  const libSource = readFileSync(path.join(repoRoot, displayLibFixture), "utf8");
  const locals = [
    { field: "withNestedFunction", name: "nestedFound" },
    { field: "asyncMethod", name: "asyncFound" },
    { field: "asyncMethod", name: "doubled" },
    { field: "asyncFunctionValue", name: "anonAsyncFound" },
    { field: "functionValue", name: "valueFound" },
    { field: "functionProperty", name: "propertyFound" }
  ];
  const compiler = selectedHaxeCompiler(repoRoot);
  const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
  server.installSignalCleanup();
  try {
    const build = await server.compile(displayArguments,
      "Warm display fixture", 120_000);
    strictEqual(build.code, 0,
      `warm display fixture failed:\n${build.stdout}\n${build.stderr}\n${server.logs}`);
    for (const local of locals) {
      const declaration = source.indexOf(`final ${local.name} =`);
      const use = source.lastIndexOf(local.name);
      ok(declaration >= 0 && use > declaration,
        `${displayFixture}: lost the local ${local.name}`);
      const declarationLine = source.slice(0, declaration).split("\n").length - 1;
      for (const method of ["display/hover", "display/definition"]) {
        const label = `${method} on ${local.name} in ${local.field}`;
        const request = JSON.stringify({
          jsonrpc: "2.0",
          id: 1,
          method,
          params: { file: displayFixture, offset: use, wasAutoTriggered: false }
        });
        const cold = spawnSync(compiler.binary,
          [...displayArguments, "--display", request],
          { cwd: repoRoot, encoding: "utf8" });
        const warm = await server.compile(
          [...displayArguments, "--display", request],
          `Warm ${label}`,
          120_000
        );
        for (const [kind, output] of [
          ["cold", `${cold.stdout}${cold.stderr}`],
          ["warm", `${warm.stdout}${warm.stderr}`]
        ]) {
          const answer = displayAnswer(`${kind} ${label}`, output);
          if (method === "display/hover")
            assertHoverNamesLocal(`${kind} ${label}`, answer, local.name);
          else
            assertDefinitionLocation(`${kind} ${label}`, answer, "DisplayPositions.hx", declarationLine);
        }
      }
    }
    // genes-562s.21: `return find(id);` inside an `@:async` method must resolve
    // both `find` (imported static method) and `id` (argument local) for hover
    // and go-to-definition, cold and warm.
    const returnCallIndex = source.lastIndexOf("return find(id);");
    ok(returnCallIndex >= 0, `${displayFixture}: lost return find(id);`);
    const findUse = returnCallIndex + "return ".length;
    const idUse = returnCallIndex + "return find(".length;
    const findDecl = libSource.indexOf("public static function find(");
    ok(findDecl >= 0, `${displayLibFixture}: lost DisplayLib.find declaration`);
    const findDeclLine = libSource.slice(0, findDecl).split("\n").length - 1;
    const idDecl = source.indexOf("function asyncReturnCall(id: String)");
    ok(idDecl >= 0, `${displayFixture}: lost asyncReturnCall declaration`);
    const idDeclLine = source.slice(0, idDecl).split("\n").length - 1;
    for (const target of [
      { kind: "field" as const, name: "find", offset: findUse, file: "DisplayLib.hx", line: findDeclLine },
      { kind: "local" as const, name: "id", offset: idUse, file: "DisplayPositions.hx", line: idDeclLine }
    ]) {
      for (const method of ["display/hover", "display/definition"]) {
        const label = `${method} on ${target.name} in return find(id) of asyncReturnCall`;
        const request = JSON.stringify({
          jsonrpc: "2.0",
          id: 1,
          method,
          params: { file: displayFixture, offset: target.offset, wasAutoTriggered: false }
        });
        const cold = spawnSync(compiler.binary,
          [...displayArguments, "--display", request],
          { cwd: repoRoot, encoding: "utf8" });
        const warm = await server.compile(
          [...displayArguments, "--display", request],
          `Warm ${label}`,
          120_000
        );
        for (const [kind, output] of [
          ["cold", `${cold.stdout}${cold.stderr}`],
          ["warm", `${warm.stdout}${warm.stderr}`]
        ]) {
          const answer = displayAnswer(`${kind} ${label}`, output);
          if (method === "display/hover") {
            if (target.kind === "field")
              assertHoverNamesClassField(`${kind} ${label}`, answer, target.name);
            else
              assertHoverNamesLocal(`${kind} ${label}`, answer, target.name);
          } else {
            assertDefinitionLocation(`${kind} ${label}`, answer, target.file, target.line);
          }
        }
      }
    }
    // genes-562s.21: synthetic wrapper nodes (`NativeAsyncMarker.*`,
    // `js.Syntax.code('undefined')`, `null`, expected-type check) must use
    // empty sentinel positions so `display/definition` and
    // `display/typeDefinition` at `|return`, `re|turn`, bare `|return;`, and
    // `@:async |function` return `[]` without crashing with
    // `Unknown identifier : genes`/`js` or jumping into `NativeAsyncMarker.hx`.
    const bareReturnIndex = source.lastIndexOf("return;");
    ok(bareReturnIndex >= 0, `${displayFixture}: lost bare return;`);
    const asyncFnExprIndex = source.lastIndexOf("@:async function(value: Int)");
    ok(asyncFnExprIndex >= 0, `${displayFixture}: lost @:async function`);
    const asyncFnKeywordOffset = asyncFnExprIndex + "@:async ".length;
    for (const boundary of [
      { label: "|return in return find(id)", offset: returnCallIndex },
      { label: "re|turn in return find(id)", offset: returnCallIndex + 2 },
      { label: "|return; in asyncVoidReturn", offset: bareReturnIndex },
      { label: "re|turn; in asyncVoidReturn", offset: bareReturnIndex + 2 },
      { label: "@:async |function in asyncFunctionValue", offset: asyncFnKeywordOffset }
    ]) {
      for (const method of ["display/definition", "display/typeDefinition"]) {
        const label = `${method} at ${boundary.label}`;
        const request = JSON.stringify({
          jsonrpc: "2.0",
          id: 1,
          method,
          params: { file: displayFixture, offset: boundary.offset, wasAutoTriggered: false }
        });
        const cold = spawnSync(compiler.binary,
          [...displayArguments, "--display", request],
          { cwd: repoRoot, encoding: "utf8" });
        const warm = await server.compile(
          [...displayArguments, "--display", request],
          `Warm ${label}`,
          120_000
        );
        for (const [kind, output] of [
          ["cold", `${cold.stdout}${cold.stderr}`],
          ["warm", `${warm.stdout}${warm.stderr}`]
        ]) {
          strictEqual(output.includes("Unknown identifier"), false,
            `${kind} ${label}: crashed with Unknown identifier:\n${output}`);
          strictEqual(output.includes("NativeAsyncMarker"), false,
            `${kind} ${label}: leaked internal NativeAsyncMarker:\n${output}`);
          const answer = displayAnswer(`${kind} ${label}`, output);
          if (method === "display/definition")
            deepStrictEqual(answer, [],
              `${kind} ${label}: expected empty locations, got ${JSON.stringify(answer)}`);
          else
            ok(Array.isArray(answer),
              `${kind} ${label}: expected location array, got ${JSON.stringify(answer)}`);
        }
      }
    }
  } finally {
    await server.stop();
  }
}

rmSync(path.join(fixtureRoot, "out"), { recursive: true, force: true });
const standardSourcePath = path.join(fixtureRoot, "out/standard/index.cjs");
mkdirSync(path.dirname(standardSourcePath), { recursive: true });
writeFileSync(standardSourcePath, "sentinel\n");
const standardResult = spawnSync(
  "haxe",
  ["tests/async-await-evidence/build-standard.hxml"],
  { cwd: repoRoot, encoding: "utf8" }
);
strictEqual(standardResult.status, 1,
  "standard Haxe unexpectedly accepted Genes async authoring helpers");
const standardDiagnostics = `${standardResult.stdout}${standardResult.stderr}`;
ok(standardDiagnostics.includes("[GENES-ASYNC-TARGET-001]"),
  `standard Haxe missed the target diagnostic:\n${standardDiagnostics}`);
strictEqual(readFileSync(standardSourcePath, "utf8"), "sentinel\n",
  "failed standard-Haxe build replaced prior output");

run("haxe", ["tests/async-await-evidence/build-standard-anonymous.hxml"]);
run("haxe", ["tests/async-await-evidence/build-classic.hxml"]);
run("haxe", ["tests/async-await-evidence/build-ts.hxml"]);
run("haxe", ["tests/async-await-evidence/build-tsx.hxml"]);

const standardAnonymousSourcePath = path.join(
  fixtureRoot,
  "out/standard-anonymous/index.cjs"
);
const classicSourcePath = path.join(
  fixtureRoot,
  "out/classic/asyncawaitevidence/Main.js"
);
const tsSourcePath = path.join(
  fixtureRoot,
  "out/ts/src-gen/asyncawaitevidence/Main.ts"
);
const tsxSourcePath = path.join(
  fixtureRoot,
  "out/tsx/src-gen/asyncawaitevidence/Main.tsx"
);
const classicSource = readFileSync(classicSourcePath, "utf8");
const tsSource = readFileSync(tsSourcePath, "utf8");
const tsxSource = readFileSync(tsxSourcePath, "utf8");

assertNativeAsync(
  "standard Haxe anonymous function",
  readFileSync(standardAnonymousSourcePath, "utf8")
);
assertNativeAsync("classic Genes", classicSource);
assertNativeAsync("genes-ts", tsSource);
assertNativeAsync("genes-ts TSX", tsxSource);
ok(tsSource.includes(
  "static async staticAsync(value: number): globalThis.Promise<number>"
));
ok(tsSource.includes(
  "async instanceAsync(value: number): globalThis.Promise<number>"
));
ok(tsSource.includes("async function (value: number)"));
strictEqual(
  tsSource.match(/return globalThis\.Promise\.resolve\(value\)/g)?.length,
  3,
  "the thenable helper and named and anonymous async functions retain direct promised returns"
);
for (const [profile, source] of [
  ["classic Genes", classicSource],
  ["genes-ts", tsSource],
  ["genes-ts TSX", tsxSource]
] as const) {
  strictEqual(
    source.match(/return Main\.promisedAsThenable\(value\)/g)?.length,
    2,
    `${profile}: named and anonymous async functions retain direct thenable returns`
  );
}
ok(tsSource.includes(
  "static async widenedAsync(): globalThis.Promise<number>"
), "native async preserves Haxe's valid Int-to-Float return widening");
ok(tsSource.includes(
  "static async overloadedCallbackSnapshot(handle: OverloadedElementHandle): globalThis.Promise<PrivateElementSnapshot | null>"
), "native async preserves strong final-field typedef return types for awaited overloaded callbacks");
ok(tsSource.includes("return await handle.evaluate(function (element: HTMLElement, args: OverloadedEvalArgs)"),
  "awaited overloaded callback did not preserve strong DOM and named-record callback parameter types");
ok(tsSource.includes("let holder_pending: globalThis.Promise<OverloadedElementSnapshot> | null = null;"),
  "expected-first await typing polluted an outer unbound Promise monomorph");
ok(tsSource.includes("NativeAsyncMarker.functionValue(value)"),
  "a same-named user member was incorrectly erased as compiler evidence");
ok(tsSource.includes("const raw: (() => globalThis.Promise<number>) = async function"),
  "the copied raw async template did not remain ordinary authored syntax");
ok(tsSource.includes("(await Main.tracked(\"property\", 10)).label"));
ok(tsSource.includes("(await Main.tracked(\"index\", 20)).values[1]"));
// `.`, `[]` and a call bind more tightly than `await`. An enum switch or
// `match` and a call of the awaited value must keep `await` grouped, or they
// read `_hx_index` from the Promise or call the Promise.
for (const [profile, source] of [
  ["classic Genes", classicSource],
  ["genes-ts", tsSource],
  ["genes-ts TSX", tsxSource]
] as const) {
  strictEqual(
    source.match(/switch \(\(await Main\.loadDecision\(decision\)\)\._hx_index\)/g)?.length,
    2,
    `${profile}: a switch statement and a switch expression must read the index of the awaited value`
  );
  ok(source.includes("(await Main.loadDecision(decision))._hx_index == 1"),
    `${profile}: match must read the index of the awaited value`);
  ok(source.includes("(await Main.loadIncrement())(41)"),
    `${profile}: a call must call the awaited value`);
  strictEqual(
    source.match(/\(await Main\.loadSelfCall\(\)\)\(41\)/g)?.length,
    2,
    `${profile}: direct and inline-wrapped awaited @:selfCall must both group await and invoke directly`
  );
  strictEqual(/\.call\(41\)|\.invoke\(41\)/.test(source), false,
    `${profile}: @:selfCall emitted a property call instead of direct invocation`);
  strictEqual(/JsRequireSelfCall|OverloadedHandle_Fields_/.test(source), false,
    `${profile}: static @:selfCall leaked its extern or module-fields container instead of lowering via ExprEmitter`);
  strictEqual(/await Main\.loadSelfCall\(\)\(41\)/.test(source), false,
    `${profile}: @:selfCall invoked the Promise before awaiting`);
  strictEqual(/await Main\.loadDecision\(decision\)\._hx_index/.test(source), false,
    `${profile}: read _hx_index from the Promise`);
}
for (const [profile, source] of [
  ["genes-ts", tsSource],
  ["genes-ts TSX", tsxSource]
] as const) {
  ok(source.includes("(nullableCall!)(41)"),
    `${profile}: nullable @:selfCall must assert non-null and invoke directly`);
  ok(source.includes("nullableCall(41)"),
    `${profile}: narrowed nullable @:selfCall must invoke directly without ! or .call`);
  ok(source.includes("(nullableInvoke!)(41)"),
    `${profile}: nullable @:selfCall invoke must assert non-null and invoke directly`);
  ok(source.includes("(holder.optCall!)(41)"),
    `${profile}: optional-field @:selfCall must assert non-null and invoke directly`);
  strictEqual(
    source.match(/\(\(await Main\.loadNullableSelfCall\(\)\)!\)\(41\)/g)?.length,
    2,
    `${profile}: direct and inline-wrapped awaited nullable @:selfCall must group await, assert non-null, and invoke directly`
  );
}
strictEqual(
  classicSource.match(/\(await Main\.loadNullableSelfCall\(\)\)\(41\)/g)?.length,
  2,
  "classic Genes: direct and inline-wrapped awaited nullable @:selfCall must group await and invoke directly"
);
strictEqual(/\b(?:any|unknown)\b/.test(tsSource), false,
  "genes-ts weakened the generated user module");

runGeneratedTypeScriptMatrix("tests/async-await-evidence/tsconfig.json");
runGeneratedTypeScriptMatrix("tests/async-await-evidence/tsconfig-tsx.json");
for (const markerFile of [
  path.join(fixtureRoot, "out/classic/genes/internal/NativeAsyncMarker.js"),
  path.join(fixtureRoot, "out/ts/src-gen/genes/internal/NativeAsyncMarker.ts"),
  path.join(fixtureRoot, "out/tsx/src-gen/genes/internal/NativeAsyncMarker.tsx")
]) {
  strictEqual(existsSync(markerFile), false,
    `${markerFile}: DCE retained the compiler-only native-async owner`);
}
for (const declarationFile of [
  path.join(fixtureRoot, "out/classic/asyncawaitevidence/Main.d.ts"),
  path.join(fixtureRoot, "out/ts/dist/asyncawaitevidence/Main.d.ts"),
  path.join(fixtureRoot, "out/tsx/dist/asyncawaitevidence/Main.d.ts")
]) {
  const declaration = readFileSync(declarationFile, "utf8");
  strictEqual(declaration.includes("NativeAsyncMarker.returnValue"), false,
    `${declarationFile}: declaration leaked the return carrier`);
  strictEqual(declaration.includes("genes/internal/NativeAsyncMarker"), false,
    `${declarationFile}: declaration imported the compiler-only marker`);
}
await assertCompilerServerReuse();
await assertWarmDisplayAnswers();

const expected = {
  staticValue: 42,
  instanceValue: 42,
  anonymousValue: 42,
  nestedValue: 42,
  promisedValue: 42,
  anonymousPromisedValue: 42,
  widenedValue: 42,
  widenedLocalPromiseValue: 42,
  thenableValue: 42,
  anonymousThenableValue: 42,
  overloadedCallbackValue: "model:true:true",
  overloadedCallbackNull: true,
  overloadedMetaAwaitValue: "model:true:true",
  overloadedAnonymousValue: "model:true:true",
  expectedLiteralValue: "guided:model:true:true:0",
  nestedPromiseOverloadValue: "model:true:true",
  outerMonoPromiseValue: "mono:true:true",
  privateCrossModuleValue: "hidden:true|produced:true",
  // A targetless Haxe cast is an erased assertion, not a runtime conversion.
  authoredCastValue: "42",
  nestedSyncValue: "42",
  defaultValue: 42,
  copiedNameValue: 42,
  copiedRawValue: 42,
  propertyAndIndex: "property:21",
  // `Denied` must reach its own branch; "allowed|allowed" is a check that
  // fails open.
  awaitedEnumStatement: "allowed|denied",
  awaitedEnumExpression: "allowed|denied",
  awaitedEnumMatch: "false|true",
  awaitedEnumPayload: "7|-1",
  awaitedCallee: 42,
  selfCallNullableAndAwaited: "42:42:42:42:42:42:42:42:42:42",
  awaitedOperands: "1,2,3:4:no",
  recoveredError: "async-error",
  voidCompleted: true,
  evaluations: 2,
  events: [
    "static:before",
    "static:after",
    "evaluate:property",
    "between:property:index",
    "evaluate:index",
    "void:effect"
  ]
};
strictEqual(capture("node", [standardAnonymousSourcePath]).trim(), "42");
deepStrictEqual(
  parseReport(capture("node", [path.join(fixtureRoot, "out/classic/index.js")])),
  expected
);
deepStrictEqual(
  parseReport(capture("node", [path.join(fixtureRoot, "out/ts/dist/index.js")])),
  expected
);

assertAwaitMapping(
  tsSourcePath,
  `${tsSourcePath}.map`,
  "(await Main.tracked(\"index\", 20)).values[1]",
  "await(tracked(\"index\", 20))"
);
assertAwaitMapping(
  tsSourcePath,
  `${tsSourcePath}.map`,
  "async function (value: number)",
  "final increment = @:async function",
  "async"
);
assertAwaitMapping(
  tsSourcePath,
  `${tsSourcePath}.map`,
  "return await handle.evaluate(function (element: HTMLElement, args: OverloadedEvalArgs)",
  "return await(handle.evaluate((element: Element,"
);
assertAwaitMapping(
  classicSourcePath,
  `${classicSourcePath}.map`,
  "(await Main.tracked(\"index\", 20)).values[1]",
  "await(tracked(\"index\", 20))"
);

type InvalidCase = {
  readonly main: string;
  readonly diagnostic: string;
  readonly standardDiagnostic?: string;
  readonly genesOnly?: boolean;
  readonly extraArgs?: ReadonlyArray<string>;
};

const invalidCases: ReadonlyArray<InvalidCase> = [
  {
    main: "asyncawaitinvalid.MetadataOutside",
    diagnostic: "[GENES-ASYNC-CONTEXT-001]"
  },
  {
    main: "asyncawaitinvalid.DirectOutside",
    diagnostic: "[GENES-ASYNC-CONTEXT-001]"
  },
  {
    main: "asyncawaitinvalid.NestedSynchronous",
    diagnostic: "[GENES-ASYNC-CONTEXT-001]",
    standardDiagnostic: "[GENES-ASYNC-TARGET-001]"
  },
  {
    main: "asyncawaitinvalid.Constructor",
    diagnostic: "[GENES-ASYNC-CONSTRUCTOR-001]"
  },
  {
    main: "asyncawaitinvalid.MissingReturn",
    diagnostic: "[GENES-ASYNC-RETURN-001]"
  },
  {
    main: "asyncawaitinvalid.WrongReturnType",
    diagnostic: "String should be Int",
    standardDiagnostic: "[GENES-ASYNC-TARGET-001]"
  },
  {
    main: "asyncawaitinvalid.WrongOverloadCallbackFieldType",
    diagnostic: "Int should be String",
    standardDiagnostic: "[GENES-ASYNC-TARGET-001]"
  },
  {
    main: "asyncawaitinvalid.WrongLocalFinalRecordFieldType",
    diagnostic: "Int should be String",
    standardDiagnostic: "[GENES-ASYNC-TARGET-001]"
  },
  {
    main: "asyncawaitinvalid.MissingOverloadCallbackField",
    diagnostic: "has no field active",
    standardDiagnostic: "[GENES-ASYNC-TARGET-001]"
  },
  {
    main: "asyncawaitinvalid.InvalidAuthoring",
    diagnostic: "[GENES-ASYNC-AUTHORING-001]"
  },
  {
    main: "asyncawaitinvalid.DetachedReturnMarker",
    diagnostic: "GENES-NATIVE-ASYNC-PLAN-002",
    genesOnly: true
  },
  {
    main: "asyncawaitinvalid.NonFunctionMarker",
    diagnostic: "GENES-NATIVE-ASYNC-PLAN-001",
    genesOnly: true
  },
  {
    main: "asyncawaitinvalid.EffectfulReturnWitness",
    diagnostic: "GENES-NATIVE-ASYNC-PLAN-002",
    genesOnly: true
  },
  {
    main: "asyncawaitinvalid.DetachedAwaitMarker",
    diagnostic: "GENES-NATIVE-ASYNC-PLAN-002",
    genesOnly: true
  },
  {
    main: "asyncawaitinvalid.NullSafetyNonNullReturn",
    diagnostic: "Null safety: Cannot pass nullable value",
    genesOnly: true,
    extraArgs: ["--macro", "haxe.macro.Compiler.nullSafety(\"asyncawaitinvalid\", Loose, true)"]
  },
  {
    main: "asyncawaitinvalid.NullSafetyAwaitArg",
    diagnostic: "Null safety: Cannot pass nullable value",
    genesOnly: true,
    extraArgs: ["--macro", "haxe.macro.Compiler.nullSafety(\"asyncawaitinvalid\", Loose, true)"]
  }
];

const invalidProfiles = [
  { id: "standard", extension: "cjs", defines: ["-D", "genes.disable"] },
  { id: "classic", extension: "js", defines: [] },
  { id: "ts", extension: "ts", defines: ["-D", "genes.ts"] }
] as const;

for (const profile of invalidProfiles) {
  for (const invalidCase of invalidCases) {
    if (profile.id === "standard" && invalidCase.genesOnly === true) continue;
    const caseName = invalidCase.main.split(".").at(-1) ?? "invalid";
    const output = path.join(
      fixtureRoot,
      "out/invalid",
      profile.id,
      caseName,
      `index.${profile.extension}`
    );
    mkdirSync(path.dirname(output), { recursive: true });
    writeFileSync(output, "sentinel\n");
    const result = spawnSync("haxe", [
      "-lib", "genes-ts",
      "-cp", "tests/async-await-evidence/src",
      "-main", invalidCase.main,
      "-js", path.relative(repoRoot, output),
      "-D", "js-es=6",
      ...(invalidCase.extraArgs ?? []),
      ...profile.defines
    ], { cwd: repoRoot, encoding: "utf8" });
    strictEqual(result.status, 1,
      `${profile.id}/${caseName}: invalid async authoring compiled`);
    const diagnostics = `${result.stdout}${result.stderr}`;
    const expectedDiagnostic = profile.id === "standard"
      ? (invalidCase.standardDiagnostic ?? invalidCase.diagnostic)
      : invalidCase.diagnostic;
    ok(diagnostics.includes(expectedDiagnostic),
      `${profile.id}/${caseName}: missing ${expectedDiagnostic}:\n${diagnostics}`);
    strictEqual(readFileSync(output, "utf8"), "sentinel\n",
      `${profile.id}/${caseName}: failed build replaced prior output`);
  }
}

for (const profile of [
  { id: "classic", extension: "js", defines: [] as string[] },
  { id: "ts", extension: "ts", defines: ["-D", "genes.ts"] }
]) {
  const output = path.join(fixtureRoot, "out/null-safety", profile.id, `index.${profile.extension}`);
  mkdirSync(path.dirname(output), { recursive: true });
  run("haxe", [
    "-lib", "genes-ts",
    "-cp", "tests/async-await-evidence/src",
    "-main", "asyncawaitevidence.NullSafetyPositive",
    "--macro", "haxe.macro.Compiler.nullSafety(\"asyncawaitevidence\", Loose, true)",
    "-js", path.relative(repoRoot, output),
    "-D", "js-es=6",
    "-dce", "full",
    ...profile.defines
  ]);
  if (profile.id === "classic") {
    const out = capture("node", [path.relative(repoRoot, output)]).trim();
    strictEqual(out, "none:ok", "NullSafetyPositive classic output mismatch");
  }
}

console.log("async-await-evidence:ok (classic declarations + TS/TSX 5/6/7 + cold/warm rollback + warm editor answers + stock anonymous + null-safety + diagnostics)");
