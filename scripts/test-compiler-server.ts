import { deepStrictEqual, ok, strictEqual } from "node:assert";
import { spawn, type ChildProcess } from "node:child_process";
import {
  cpSync,
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  utimesSync,
  writeFileSync
} from "node:fs";
import { createServer, type Server } from "node:net";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { SourceMapConsumer, type RawSourceMap } from "source-map";
import {
  compilerOutputSentinel,
  hashTree,
  leakedOutputStages,
  OwnedHaxeCompilerServer,
  runBoundedProcess,
  selectedHaxeCompiler,
  terminateOwnedChild,
  type ProcessResult,
  type TreeEntry
} from "./compiler-server-lifecycle.js";
import {
  runGeneratedTypeScriptMatrix,
  runTypeScript,
  toolchains
} from "./toolchains.js";

const scriptFile = fileURLToPath(import.meta.url);
const scriptDir = path.dirname(scriptFile);
const repoRoot = path.resolve(scriptDir, "../..");
const fixtureRoot = path.join(repoRoot, "tests/compiler-server");
const tempRoot = path.join(fixtureRoot, ".tmp");
const outputRoot = path.join(tempRoot, "out");
const genesVersion = (
  JSON.parse(
    readFileSync(path.join(repoRoot, "haxelib.json"), "utf8")
  ) as { readonly version: string }
).version;

type ProjectName = "project-a" | "project-b";
type Mode = "cold" | "warm";
type ArtifactExtension = "ts" | "tsx" | "js" | "jsx" | "mjs";

type Profile = {
  readonly extension: ArtifactExtension;
  readonly defines: ReadonlyArray<string>;
};

type Scenario = {
  readonly id: string;
  readonly project: ProjectName;
  readonly profile: Profile;
  readonly defines?: ReadonlyArray<string>;
  readonly outputOverride?: boolean;
  readonly lateOutputOverride?: string;
  readonly lateTypeScriptProfile?: boolean;
  readonly repeatGeneratorUse?: boolean;
};

type CompilerClientDeadlines = {
  readonly successMs: number;
  readonly expectedFailureMs: number;
};

/**
 * Keeps slow successful compilation separate from deliberate failure probes.
 *
 * Background scheduling has produced valid stable clients just beyond the old
 * 60-second shared limit. Three minutes gives those clients bounded headroom;
 * diagnostics retain the old limit so a missing failure cannot hide as a slow
 * success. The advisory preview lane keeps the same two-to-one allowance it
 * had before this split.
 */
function compilerClientDeadlines(version: string): CompilerClientDeadlines {
  return version === toolchains.haxe.preview
    ? { successMs: 360_000, expectedFailureMs: 120_000 }
    : { successMs: 180_000, expectedFailureMs: 60_000 };
}

const tsProfile: Profile = {
  extension: "ts",
  defines: ["genes.ts"]
};
const tsxProfile: Profile = {
  extension: "tsx",
  defines: [
    "genes.ts",
    "genes.ts.jsx_import_source=react",
    "genes.react.inline_markup",
    "server_jsx"
  ]
};
const classicProfile: Profile = {
  extension: "mjs",
  defines: ["dts"]
};
const classicDeclarationProfile: Profile = {
  extension: "js",
  defines: ["dts"]
};
const classicJsxProfile: Profile = {
  extension: "jsx",
  defines: [
    "dts",
    "genes.ts.jsx_import_source=react",
    "genes.react.inline_markup",
    "server_jsx"
  ]
};

function workspace(project: ProjectName): string {
  return path.join(tempRoot, "workspace", project);
}

function scenarioRoot(mode: Mode, scenario: Scenario): string {
  return path.join(outputRoot, mode, scenario.id);
}

function scenarioOutput(mode: Mode, scenario: Scenario): string {
  return path.join(
    scenarioRoot(mode, scenario),
    `index.${scenario.profile.extension}`
  );
}

function haxeConfiguredOutput(mode: Mode, scenario: Scenario): string {
  if (!scenario.outputOverride) return scenarioOutput(mode, scenario);
  return path.join(
    outputRoot,
    mode,
    ".haxe-configured",
    scenario.id,
    "index.js"
  );
}

function configuredOutputMarker(mode: Mode, scenario: Scenario): string {
  return `hxml-owned:${mode}:${scenario.id}\n`;
}

/**
 * Seeds the HXML destination with user-owned bytes before an override build.
 *
 * Why: merely asserting that Haxe did not create a file misses the more
 * important rollback case where a host already has a valid tree at the
 * authored HXML destination. The override must leave those bytes untouched.
 */
function seedConfiguredOutput(mode: Mode, scenario: Scenario): void {
  if (!scenario.outputOverride) return;
  const output = haxeConfiguredOutput(mode, scenario);
  mkdirSync(path.dirname(output), { recursive: true });
  writeFileSync(output, configuredOutputMarker(mode, scenario), "utf8");
}

function moduleFile(mode: Mode, scenario: Scenario): string {
  return path.join(
    scenarioRoot(mode, scenario),
    "servercase",
    `Main.${scenario.profile.extension}`
  );
}

function projectTemplate(project: ProjectName): string {
  return path.join(fixtureRoot, "templates", project);
}

function resetProject(project: ProjectName): void {
  const target = workspace(project);
  rmSync(target, { recursive: true, force: true });
  cpSync(projectTemplate(project), target, { recursive: true });
}

/**
 * Restores authored files without replacing the active project directory.
 *
 * Why: a compiler-server request uses the project directory as its compilation
 * context. Editors replace or rewrite individual files; deleting that entire
 * directory while the server owns it is a different lifecycle operation.
 *
 * What/How: copy the reviewed template back over the live fixture. This
 * restores edited and deleted source files while preserving the exact `--cwd`
 * identity used by every request for that project.
 */
function restoreProject(project: ProjectName): void {
  cpSync(projectTemplate(project), workspace(project), {
    recursive: true,
    force: true
  });
}

function replaceInFile(
  file: string,
  before: string,
  after: string
): void {
  const source = readFileSync(file, "utf8");
  ok(source.includes(before), `${file} does not contain ${before}`);
  writeFileSync(file, source.replace(before, after), "utf8");
}

/** Copies test-owned runtime modules beside one generated Haxe module. */
function installRuntime(mode: Mode, scenario: Scenario): void {
  const target = path.join(
    scenarioRoot(mode, scenario),
    "servercase",
    "runtime"
  );
  mkdirSync(target, { recursive: true });
  cpSync(
    path.join(workspace(scenario.project), "runtime"),
    target,
    { recursive: true }
  );
}

function buildArguments(mode: Mode, scenario: Scenario): string[] {
  return [
    "-cp",
    path.join(repoRoot, "src"),
    "-lib",
    "helder.set",
    "-D",
    `genes-ts=${genesVersion}`,
    "--macro",
    // This harness loads Genes from the source classpath instead of through
    // haxelib, so Haxe does not read `extraParams.hxml` for us. Repeat the
    // production ordering explicitly: apply the package rule before
    // `Generator.use()` can load compiler-owned `genes.*` types. Every cold
    // and warm profile below therefore exercises the real null-safety policy.
    'haxe.macro.Compiler.nullSafety("genes", Loose, true)',
    "--macro",
    "genes.Generator.use()",
    ...(scenario.lateOutputOverride === undefined
      ? []
      : [
          "--macro",
          `haxe.macro.Compiler.define("genes.output", ${
            JSON.stringify(scenario.lateOutputOverride)
          })`
        ]),
    ...(scenario.lateTypeScriptProfile === true
      ? [
          "--macro",
          'haxe.macro.Compiler.define("genes.ts", "1")'
        ]
      : []),
    ...(scenario.repeatGeneratorUse === true
      ? ["--macro", "genes.Generator.use()"]
      : []),
    "--macro",
    "genes.js.Async.enable()",
    "--macro",
    "genes.react.InlineMarkup.enable()",
    "--macro",
    "genes.react.ReactDiagnosticsMacro.install()",
    "--macro",
    "addMetadata('@:genes.disableNativeAccessors', 'haxe.Exception')",
    "-cp",
    path.join(workspace(scenario.project), "src"),
    "--main",
    "servercase.Main",
    "-js",
    haxeConfiguredOutput(mode, scenario),
    "-D",
    "js-es=6",
    "-D",
    "no-deprecation-warnings",
    // Haxe's server selects native typed-module caches by compilation
    // signature, not by classpath identity. Keep the two same-name fixture
    // projects in separate Haxe caches so this test isolates Genes'
    // process-persistent macro state instead of exercising an upstream
    // cross-project module-name collision.
    "-D",
    `genes_server_fixture_project=${scenario.project}`,
    "-dce",
    "full",
    "-debug",
    ...[
      ...scenario.profile.defines,
      ...(scenario.outputOverride
        ? [`genes.output=${scenarioOutput(mode, scenario)}`]
        : []),
      ...(scenario.defines ?? [])
    ]
      .flatMap((define) => ["-D", define])
  ];
}

function resultText(result: ProcessResult): string {
  return `${result.stdout}${result.stderr}`;
}

function assertSuccess(result: ProcessResult, label: string, server = ""): void {
  ok(
    result.code === 0,
    `${label} failed with code ${String(result.code)}`
    + ` signal ${String(result.signal)}`
    + `\nstdout:\n${result.stdout}\nstderr:\n${result.stderr}`
    + (server.length === 0 ? "" : `\nserver:\n${server}`)
  );
}

function assertNoPrivateDebris(mode: Mode, scenario: Scenario): void {
  deepStrictEqual(
    leakedOutputStages(scenarioRoot(mode, scenario)),
    [],
    `${mode} ${scenario.id} left a private transaction stage`
  );
  strictEqual(
    existsSync(compilerOutputSentinel(scenarioOutput(mode, scenario))),
    false,
    `${mode} ${scenario.id} left its private Haxe output sentinel`
  );
  if (scenario.outputOverride) {
    strictEqual(
      readFileSync(haxeConfiguredOutput(mode, scenario), "utf8"),
      configuredOutputMarker(mode, scenario),
      `${mode} ${scenario.id} changed the HXML-configured output`
    );
  }
}

function assertManifest(mode: Mode, scenario: Scenario): void {
  const entries = readdirSync(scenarioRoot(mode, scenario));
  ok(
    entries.some((entry) =>
      entry.startsWith(".genes-output-") && entry.endsWith(".manifest")),
    `${mode} ${scenario.id} did not publish an ownership manifest`
  );
}

async function compileCold(
  compiler: ReturnType<typeof selectedHaxeCompiler>,
  scenario: Scenario,
  timeoutMs: number
): Promise<ProcessResult> {
  installRuntime("cold", scenario);
  const label = `Cold ${scenario.id}`;
  return await runBoundedProcess(
    compiler.binary,
    buildArguments("cold", scenario),
    {
      cwd: workspace(scenario.project),
      timeoutMs,
      label,
      reportProgress: true
    }
  );
}

async function compileWarm(
  server: OwnedHaxeCompilerServer,
  scenario: Scenario,
  timeoutMs: number
): Promise<ProcessResult> {
  installRuntime("warm", scenario);
  const label = `Warm ${scenario.id}`;
  return await server.compile(
    buildArguments("warm", scenario),
    label,
    timeoutMs,
    workspace(scenario.project)
  );
}

async function compilePair(
  compiler: ReturnType<typeof selectedHaxeCompiler>,
  server: OwnedHaxeCompilerServer,
  scenario: Scenario,
  timeoutMs: number,
  inspectResults?: (cold: ProcessResult, warm: ProcessResult) => void
): Promise<ReadonlyArray<TreeEntry>> {
  rmSync(scenarioRoot("cold", scenario), { recursive: true, force: true });
  rmSync(scenarioRoot("warm", scenario), { recursive: true, force: true });
  seedConfiguredOutput("cold", scenario);
  seedConfiguredOutput("warm", scenario);
  const cold = await compileCold(compiler, scenario, timeoutMs);
  assertSuccess(cold, `Cold ${scenario.id}`);
  const warm = await compileWarm(server, scenario, timeoutMs);
  assertSuccess(warm, `Warm ${scenario.id}`, server.logs);
  inspectResults?.(cold, warm);
  assertManifest("cold", scenario);
  assertManifest("warm", scenario);
  assertNoPrivateDebris("cold", scenario);
  assertNoPrivateDebris("warm", scenario);
  const coldTree = hashTree(scenarioRoot("cold", scenario));
  const warmTree = hashTree(scenarioRoot("warm", scenario));
  deepStrictEqual(
    warmTree,
    coldTree,
    `Warm ${scenario.id} output differs from its isolated cold build`
  );
  return warmTree;
}

/** Returns only this fixture module's stable indexed-plan descriptions. */
/**
 * Proves that generation does not make Haxe type unrelated modules again.
 *
 * Why: when a macro looks up a module by name, Haxe records that its current
 * module depends on that module, and keeps the record in the server. Genes
 * used to look up almost every emitted module by name during generation. The
 * next edit of any file then made Haxe type many unrelated modules again, on
 * every edit of a development session.
 *
 * What: after one complete generation, the test edits one module and
 * compiles again, three times with three different modules. Two of them are
 * modules that nothing imports; the third, `servercase.Extra`, is imported
 * and emitted, so the generator reads its import identity too. Each time,
 * Haxe must type again exactly the modules that it types again when
 * generation is off (`--no-output`). For a module that nothing imports, that
 * list must be the edited module alone. The typing-only run is the
 * independent oracle: it shows what the source itself requires.
 *
 * How: `RetypedModulesProbe` reports the modules that Haxe typed again. The
 * two runs use different values of the private fixture define, so each has
 * its own typed-module cache in the one server and the typing-only run cannot
 * inherit dependencies from a generation. Two modules are edited because Haxe
 * hangs the unwanted dependencies on one module of its own choice; an edit of
 * that module alone would not show them. Each edit moves the file time to a
 * later whole second, because Haxe 4.3.7 compares file times at one-second
 * precision. Before the first edit, each run repeats the request until Haxe
 * types nothing again, so the lists contain only what an edit caused.
 */
async function assertGenerationAddsNoModuleDependencies(
  server: OwnedHaxeCompilerServer,
  profile: Profile,
  profileId: string,
  timeoutMs: number
): Promise<void> {
  const targets = [
    { module: "servercase.UnimportedLeaf", text: "leaf", imported: false },
    {
      module: "servercase.UnimportedNeighbor",
      text: "neighbor",
      imported: false
    },
    { module: "servercase.Extra", text: "extra-a", imported: true }
  ] as const;
  const namedOnCommandLine = targets.filter((target) => !target.imported);
  const sourcePath = (module: string): string =>
    path.join(workspace("project-a"), "src", `${module.replaceAll(".", "/")}.hx`);
  const touch = (file: string): void => {
    const next = Math.max(
      Math.floor(Date.now() / 1000),
      Math.floor(statSync(file).mtimeMs / 1000)
    ) + 2;
    utimesSync(file, next, next);
  };
  const rewrite = (
    target: typeof targets[number],
    before: "v1" | "v2",
    after: "v1" | "v2"
  ): void => {
    const file = sourcePath(target.module);
    replaceInFile(
      file,
      `"${target.text}-${before}"`,
      `"${target.text}-${after}"`
    );
    touch(file);
  };
  const retypedAfterEdits = async (
    mode: "typing" | "generation"
  ): Promise<ReadonlyArray<ReadonlyArray<string>>> => {
    const scenario: Scenario = {
      id: `a-retyped-${profileId}-${mode}`,
      project: "project-a",
      profile
    };
    const report = path.join(tempRoot, `${scenario.id}.retyped.txt`);
    const args = [
      ...buildArguments("warm", scenario),
      "-D",
      `genes_server_fixture_project=project-a-retyped-${profileId}-${mode}`,
      "-cp",
      path.join(fixtureRoot, "probes"),
      "--macro",
      `RetypedModulesProbe.install(${JSON.stringify(report)})`,
      ...namedOnCommandLine.map((target) => target.module),
      ...(mode === "typing" ? ["--no-output"] : [])
    ];
    const request = async (label: string): Promise<ReadonlyArray<string>> => {
      rmSync(report, { force: true });
      installRuntime("warm", scenario);
      const result = await server.compile(
        args,
        `Warm ${scenario.id} ${label}`,
        timeoutMs,
        workspace(scenario.project)
      );
      assertSuccess(result, `Warm ${scenario.id} ${label}`, server.logs);
      ok(existsSync(report), `${scenario.id} ${label} wrote no retype report`);
      return readFileSync(report, "utf8").split("\n").filter(Boolean);
    };
    const first = await request("first request");
    ok(
      first.length > targets.length
      && targets.every((target) => first.includes(target.module)),
      `${scenario.id} did not type the whole project on its first request`
    );
    // Wait until a request with no edit types nothing again. A JSX profile
    // needs this: when the program itself does not load the intrinsic
    // element provider, the JSX checker loads it during the first
    // generation, and Haxe then meets those library modules for the first
    // time in the next request. That is one late load of library modules,
    // not a module that an edit made stale.
    let settled = false;
    for (let attempt = 1; attempt <= 4 && !settled; attempt += 1) {
      settled = (await request(`with no edit, ${attempt}`)).length === 0;
    }
    ok(settled, `${scenario.id} kept typing modules again with no edit`);
    const retyped: Array<ReadonlyArray<string>> = [];
    for (const target of targets) {
      rewrite(target, "v1", "v2");
      retyped.push(await request(`after an edit of ${target.module}`));
      // Put the text back, so the next edit and the next mode start equal.
      rewrite(target, "v2", "v1");
      await request(`after ${target.module} was restored`);
    }
    return retyped;
  };
  try {
    const typing = await retypedAfterEdits("typing");
    targets.forEach((target, index) => {
      const retyped = typing[index] ?? [];
      if (target.imported) {
        ok(
          retyped.includes(target.module) && retyped.length > 1,
          `Haxe alone did not type ${target.module} and its importer again`
        );
      } else {
        deepStrictEqual(
          retyped,
          [target.module],
          "Haxe alone typed more than the edited module again"
        );
      }
    });
    const generation = await retypedAfterEdits("generation");
    deepStrictEqual(
      generation,
      typing,
      `After a full ${profileId} generation, a one-file edit made Haxe type `
      + "more modules again than it does without generation. Generation "
      + "recorded module dependencies in Haxe; see "
      + "src/genes/TypedModuleInventory.hx"
    );
  } finally {
    restoreProject("project-a");
  }
}

/**
 * Proves that the module inventory lists each declaration once when
 * `Generator.use()` runs twice in one request.
 *
 * Why: `genes.TypedModuleInventory` replaces `Context.getModule` during
 * generation. Each `install()` registers one capture of the typed
 * declarations. If the second `Generator.use()` installed it again, two
 * captures would fill the same lists and every declaration would appear
 * twice. Generated files would not show that, because callers stop at the
 * first match, so this case compares the lists directly.
 *
 * How: one cold build with two `--macro genes.Generator.use()` and
 * `ModuleInventoryProbe`, which writes the inventory's list for
 * `servercase.Main` and Haxe's own list. Haxe's list is the oracle.
 */
async function assertRepeatedUseKeepsOneInventory(
  compiler: ReturnType<typeof selectedHaxeCompiler>,
  timeoutMs: number
): Promise<void> {
  const scenario: Scenario = {
    id: "a-repeated-use-inventory",
    project: "project-a",
    profile: tsProfile,
    repeatGeneratorUse: true
  };
  const report = path.join(tempRoot, `${scenario.id}.inventory.txt`);
  rmSync(report, { force: true });
  installRuntime("cold", scenario);
  const result = await runBoundedProcess(
    compiler.binary,
    [
      ...buildArguments("cold", scenario),
      "-cp",
      path.join(fixtureRoot, "probes"),
      "--macro",
      `ModuleInventoryProbe.install("servercase.Main", ${
        JSON.stringify(report)
      })`
    ],
    {
      cwd: workspace(scenario.project),
      timeoutMs,
      label: `Cold ${scenario.id}`,
      reportProgress: true
    }
  );
  assertSuccess(result, `Cold ${scenario.id}`);
  const [inventory, haxe] = readFileSync(report, "utf8").split("\n");
  ok(
    haxe !== undefined && haxe.split(",").includes("servercase.Main"),
    `${scenario.id} did not report the declarations of servercase.Main`
  );
  strictEqual(
    inventory,
    haxe,
    "After two Generator.use() calls the module inventory differs from "
    + "Context.getModule"
  );
}

function indexedInventory(result: ProcessResult): ReadonlyArray<string> {
  return [...resultText(result).matchAll(
    /\[GTS-INDEX-INVENTORY\] servercase\.Main:\d+:([^\r\n]+)/g
  )].map((match) => match[1]);
}

/**
 * Proves indexed decisions belong to one cold or warm compiler request.
 *
 * The safe request needs an exact concrete-slot assertion. The middle request
 * moves the same operation behind an explicit Dynamic boundary and must choose
 * the direct native operation instead. Returning to the safe request must
 * reproduce both the original decision inventory and generated bytes.
 */
async function assertIndexedAccessServerIsolation(
  compiler: ReturnType<typeof selectedHaxeCompiler>,
  server: OwnedHaxeCompilerServer,
  timeoutMs: number
): Promise<void> {
  const safe: Scenario = {
    id: "a-indexed-plan-server",
    project: "project-a",
    profile: tsProfile,
    defines: [
      "genes.ts.indexed_access_inventory",
      "server_indexed_plan"
    ]
  };
  let safeInventory: ReadonlyArray<string> = [];
  const safeTree = await compilePair(
    compiler,
    server,
    safe,
    timeoutMs,
    (cold, warm) => {
      safeInventory = indexedInventory(cold);
      ok(safeInventory.includes(
        "target:arithmetic-OpAdd:direct:assert-slot:wrappers=none:result=discarded"
      ), "safe indexed request records its concrete-slot decision");
      deepStrictEqual(
        indexedInventory(warm),
        safeInventory,
        "warm safe indexed inventory differs from its cold request"
      );
    }
  );

  const dynamic: Scenario = {
    ...safe,
    defines: [...(safe.defines ?? []), "server_indexed_dynamic"]
  };
  await compilePair(
    compiler,
    server,
    dynamic,
    timeoutMs,
    (cold, warm) => {
      const coldInventory = indexedInventory(cold);
      ok(coldInventory.includes(
        "target:arithmetic-OpAdd:direct:direct-rmw:wrappers=none:result=discarded"
      ), "Dynamic indexed request retains its explicit unchecked boundary");
      deepStrictEqual(
        indexedInventory(warm),
        coldInventory,
        "warm Dynamic indexed inventory differs from its cold request"
      );
    }
  );

  deepStrictEqual(
    await compilePair(
      compiler,
      server,
      safe,
      timeoutMs,
      (cold, warm) => {
        deepStrictEqual(indexedInventory(cold), safeInventory,
          "restored cold indexed inventory differs from the first request");
        deepStrictEqual(indexedInventory(warm), safeInventory,
          "restored warm indexed inventory differs from the first request");
      }
    ),
    safeTree,
    "safe indexed output changed after a warm Dynamic request"
  );
}

function assertContains(file: string, text: string): void {
  const source = readFileSync(file, "utf8");
  ok(source.includes(text), `${file} does not contain ${text}`);
}

function assertNotContains(file: string, text: string): void {
  const source = readFileSync(file, "utf8");
  ok(!source.includes(text), `${file} unexpectedly contains ${text}`);
}

function generatedPoint(source: string, needle: string): {
  readonly line: number;
  readonly column: number;
} {
  const offset = source.indexOf(needle);
  ok(offset >= 0, `Generated source does not contain ${needle}`);
  const lines = source.slice(0, offset).split("\n");
  return {
    line: lines.length,
    column: lines.at(-1)?.length ?? 0
  };
}

function sourceLine(source: string, needle: string): number {
  const offset = source.indexOf(needle);
  ok(offset >= 0, `Authored source does not contain ${needle}`);
  return source.slice(0, offset).split("\n").length;
}

function assertModuleFunctionSourceMap(scenario: Scenario): void {
  const sourcePath = moduleFile("cold", scenario);
  const source = readFileSync(sourcePath, "utf8");
  const needle = "function serverTransformA";
  const map = new SourceMapConsumer(JSON.parse(
    readFileSync(`${sourcePath}.map`, "utf8")
  ) as RawSourceMap);
  const original = map.originalPositionFor({
    ...generatedPoint(source, needle),
    bias: SourceMapConsumer.GREATEST_LOWER_BOUND
  });
  ok(
    original.source?.endsWith("src/servercase/Main.hx"),
    "Module-function token does not map to the current project source"
  );
  const authored = readFileSync(
    path.join(workspace("project-a"), "src/servercase/Main.hx"),
    "utf8"
  );
  strictEqual(
    original.line,
    sourceLine(authored, "public static function transform<T>"),
    "Module-function token maps to the wrong authored line"
  );
}

function writeTypeScriptConfigs(): {
  readonly matrix: string;
  readonly runtime: string;
} {
  const matrix = path.join(tempRoot, "tsconfig.matrix.json");
  const runtime = path.join(tempRoot, "tsconfig.runtime.json");
  const declarationConsumer = path.join(
    tempRoot,
    "classic-declaration-consumer.ts"
  );
  writeFileSync(declarationConsumer, `
import {LibraryApi as ProjectAApi} from "./out/cold/a-classic-library/servercase/Main.js";
import {SharedValue as ProjectAValue} from "./out/cold/a-classic-library/servercase/SharedValue.js";
import {LibraryApi as ProjectBApi} from "./out/cold/b-classic/servercase/Main.js";
import {SharedValue as ProjectBValue} from "./out/cold/b-classic/servercase/SharedValue.js";
import {Main as OverrideMain} from "./out/cold/a-output-override-classic-js/servercase/Main.js";

const projectAResult: string =
  new ProjectAApi().label(new ProjectAValue("current-a"));
const projectBResult: number =
  new ProjectBApi().count(new ProjectBValue(21));
const overrideResult: string = OverrideMain.transform("override");

// @ts-expect-error Project A must not inherit Project B's numeric value type.
new ProjectAValue(21);
// @ts-expect-error Project B must not inherit Project A's string value type.
new ProjectBValue("stale-b");

void [projectAResult, projectBResult, overrideResult];
`.trimStart(), "utf8");
  writeFileSync(matrix, JSON.stringify({
    compilerOptions: {
      target: "ES2022",
      module: "NodeNext",
      moduleResolution: "NodeNext",
      strict: true,
      noEmit: true,
      skipLibCheck: false,
      resolveJsonModule: true,
      verbatimModuleSyntax: true,
      allowSyntheticDefaultImports: true,
      jsx: "preserve",
      types: []
    },
    include: [
      "out/cold/a-ts-baseline/**/*.ts",
      "out/cold/a-output-override-ts/**/*.ts",
      "out/cold/a-output-override-tsx/**/*.tsx",
      "out/cold/a-tsx/**/*.tsx",
      "out/cold/a-library/**/*.ts",
      "out/cold/a-explicit-witness-int/**/*.ts",
      "out/cold/a-imports/**/*.ts",
      "out/cold/b-ts/**/*.ts",
      "out/cold/a-return-final/**/*.ts",
      "out/cold/a-classic-library/**/*.d.ts",
      "out/cold/a-output-override-classic-js/**/*.d.ts",
      "out/cold/b-classic/**/*.d.ts",
      "classic-declaration-consumer.ts"
    ]
  }, null, 2), "utf8");
  writeFileSync(runtime, JSON.stringify({
    compilerOptions: {
      target: "ES2022",
      module: "NodeNext",
      moduleResolution: "NodeNext",
      strict: true,
      skipLibCheck: false,
      rootDir: "out/cold/a-ts-baseline",
      outDir: "runtime-dist",
      sourceMap: true,
      verbatimModuleSyntax: true,
      types: []
    },
    include: ["out/cold/a-ts-baseline/**/*.ts"]
  }, null, 2), "utf8");
  return { matrix, runtime };
}

async function runRuntimeEvidence(
  classicScenario: Scenario,
  overriddenClassicScenario: Scenario,
  configs: ReturnType<typeof writeTypeScriptConfigs>
): Promise<void> {
  const classic = runBoundedProcess(
    process.execPath,
    [scenarioOutput("cold", classicScenario)],
    {
      cwd: repoRoot,
      timeoutMs: 60_000,
      label: "Classic compiler-server runtime"
    }
  );
  const overriddenClassic = runBoundedProcess(
    process.execPath,
    [scenarioOutput("cold", overriddenClassicScenario)],
    {
      cwd: repoRoot,
      timeoutMs: 60_000,
      label: "Classic overridden-output compiler-server runtime"
    }
  );
  const runtimeDist = path.join(tempRoot, "runtime-dist");
  rmSync(runtimeDist, { recursive: true, force: true });
  runTypeScript("legacyFloor", ["-p", configs.runtime]);
  const runtimeTarget = path.join(runtimeDist, "servercase", "runtime");
  mkdirSync(runtimeTarget, { recursive: true });
  cpSync(
    path.join(workspace("project-a"), "runtime"),
    runtimeTarget,
    { recursive: true }
  );
  const typed = runBoundedProcess(
    process.execPath,
    [path.join(runtimeDist, "index.js")],
    {
      cwd: repoRoot,
      timeoutMs: 60_000,
      label: "TypeScript compiler-server runtime"
    }
  );

  const results = await Promise.all([classic, overriddenClassic, typed]);
  for (const [index, result] of results.entries()) {
    assertSuccess(
      result,
      [
        "Classic compiler-server runtime",
        "Classic overridden-output compiler-server runtime",
        "TypeScript compiler-server runtime"
      ][index]
    );
    ok(
      resultText(result).includes(
        "project-a:a1:extra-a-v1:closed-module-data"),
      `Runtime ${index} did not execute the current Project A tree`
    );
  }
}

async function assertFailureRollback(
  compiler: ReturnType<typeof selectedHaxeCompiler>,
  server: OwnedHaxeCompilerServer,
  deadlines: CompilerClientDeadlines
): Promise<void> {
  const profiles = [
    { id: "ts", profile: tsProfile },
    { id: "classic", profile: classicDeclarationProfile }
  ] as const;
  const failures = [
    {
      id: "diagnostic",
      define: "genes.output_transaction_test_fail_before_commit",
      message: "Genes output transaction test failure before publication"
    },
    {
      id: "raw",
      define: "genes.output_transaction_test_raw_throw_before_commit",
      message: "Genes raw output transaction test failure before publication"
    }
  ] as const;

  for (const profile of profiles) {
    const good: Scenario = {
      id: `failure-state-${profile.id}`,
      project: "project-a",
      profile: profile.profile,
      outputOverride: true
    };
    rmSync(scenarioRoot("cold", good), { recursive: true, force: true });
    rmSync(scenarioRoot("warm", good), { recursive: true, force: true });
    seedConfiguredOutput("cold", good);
    seedConfiguredOutput("warm", good);
    const coldInitial = await compileCold(compiler, good, deadlines.successMs);
    const warmInitial = await compileWarm(server, good, deadlines.successMs);
    assertSuccess(coldInitial, `Cold ${profile.id} transaction baseline`);
    assertSuccess(
      warmInitial,
      `Warm ${profile.id} transaction baseline`,
      server.logs
    );
    assertManifest("cold", good);
    assertManifest("warm", good);
    assertNoPrivateDebris("cold", good);
    assertNoPrivateDebris("warm", good);
    const coldBefore = hashTree(scenarioRoot("cold", good));
    const warmBefore = hashTree(scenarioRoot("warm", good));
    if (compiler.version === toolchains.haxe.stable) {
      deepStrictEqual(
        warmBefore,
        coldBefore,
        `Stable warm ${profile.id} baseline differs from its cold build`
      );
    }

    for (const failure of failures) {
      const failing: Scenario = {
        ...good,
        defines: [failure.define]
      };
      const coldFailure = await runBoundedProcess(
        compiler.binary,
        buildArguments("cold", failing),
        {
          cwd: workspace(failing.project),
          timeoutMs: deadlines.expectedFailureMs,
          label: `Cold ${profile.id} ${failure.id} transaction failure`,
          reportProgress: true
        }
      );
      const warmFailure = await server.compile(
        buildArguments("warm", failing),
        `Warm ${profile.id} ${failure.id} transaction failure`,
        deadlines.expectedFailureMs,
        workspace(failing.project)
      );
      for (const [mode, result] of [
        ["cold", coldFailure],
        ["warm", warmFailure]
      ] as const) {
        ok(
          result.code !== 0,
          `${mode} ${profile.id} ${failure.id} failure succeeded`
        );
        ok(
          resultText(result).includes(failure.message),
          `${mode} ${profile.id} ${failure.id} failure omitted its diagnostic`
          + `:\n${resultText(result)}`
        );
      }
      deepStrictEqual(
        hashTree(scenarioRoot("cold", good)),
        coldBefore,
        `Cold ${profile.id} ${failure.id} failure changed the prior tree`
      );
      deepStrictEqual(
        hashTree(scenarioRoot("warm", good)),
        warmBefore,
        `Warm ${profile.id} ${failure.id} failure changed the prior tree`
      );
      assertNoPrivateDebris("cold", good);
      assertNoPrivateDebris("warm", good);
    }

    const coldRecovery = await compileCold(compiler, good, deadlines.successMs);
    const warmRecovery = await compileWarm(server, good, deadlines.successMs);
    assertSuccess(coldRecovery, `Cold ${profile.id} transaction recovery`);
    assertSuccess(
      warmRecovery,
      `Warm ${profile.id} transaction recovery`,
      server.logs
    );
    assertNoPrivateDebris("cold", good);
    assertNoPrivateDebris("warm", good);
    deepStrictEqual(
      hashTree(scenarioRoot("cold", good)),
      coldBefore,
      `Corrected cold ${profile.id} request differs from its last-good tree`
    );
    deepStrictEqual(
      hashTree(scenarioRoot("warm", good)),
      warmBefore,
      `Corrected warm ${profile.id} request differs from its last-good tree`
    );
    if (compiler.version === toolchains.haxe.stable) {
      deepStrictEqual(
        hashTree(scenarioRoot("warm", good)),
        hashTree(scenarioRoot("cold", good)),
        `Corrected warm ${profile.id} request differs from corrected cold output`
      );
    }
  }
}

/**
 * Proves request-local HXX props facts do not survive a warm shared-use edit.
 *
 * The forgeable candidate is safe in the first and third requests because its
 * carrier has one static consumer. The middle request adds a dynamic consumer,
 * so both cold and warm builds must retain the linked representation. Returning
 * to the safe request must reproduce the original bytes exactly.
 */
async function assertSourcePropsServerIsolation(
  compiler: ReturnType<typeof selectedHaxeCompiler>,
  server: OwnedHaxeCompilerServer,
  timeoutMs: number
): Promise<void> {
  const safe: Scenario = {
    id: "a-source-props-server",
    project: "project-a",
    profile: tsxProfile
  };
  const safeTree = await compilePair(compiler, server, safe, timeoutMs);
  for (const mode of ["cold", "warm"] as const) {
    assertContains(moduleFile(mode, safe),
      'const sourceProps = {"data-server-profile": "source" as const}');
    assertContains(moduleFile(mode, safe),
      '<section data-server-profile={sourceProps["data-server-profile"]}>server-jsx</section>');
  }

  const shared: Scenario = {
    ...safe,
    defines: ["server_shared_props"]
  };
  await compilePair(compiler, server, shared, timeoutMs);
  for (const mode of ["cold", "warm"] as const) {
    assertContains(moduleFile(mode, shared),
      'const sourceProps = {"__genesJsxPropName": "data-server-profile"');
    assertContains(moduleFile(mode, shared),
      'data-server-profile={sourceProps.__genesJsxPropValue}');
    assertContains(moduleFile(mode, shared),
      'createElement(runtimeTag, {"data-server-profile": sourceProps.__genesJsxPropValue}');
  }

  deepStrictEqual(
    await compilePair(compiler, server, safe, timeoutMs),
    safeTree,
    "Safe HXX source-props output changed after a warm shared-use request"
  );
}

/**
 * Proves that an edit of an intrinsic provider reaches every module that
 * uses one of its tags on a warm server (genes-gz0l).
 *
 * Why: `JsxContext` shares the contract of one intrinsic tag between the
 * modules of a compilation. The lookup also makes the module that Haxe is
 * typing depend on the provider's module (`Context.getType`). When only the
 * first module made that call, the server kept the second module after an
 * edit of the provider, and its callback kept the old payload type.
 *
 * What: `IntrinsicCompA` and `IntrinsicCompB` both use `x-box` of
 * `IntrinsicProvider`. After one request, the test changes the payload of
 * `onPing` from `PingA` to `PingB` and compiles again. Both trees must equal
 * cold, and both modules must name `PingB` only. Before the genes-gz0l fix,
 * `IntrinsicCompB.tsx` kept `PingA`.
 */
async function assertIntrinsicProviderEditServerIsolation(
  compiler: ReturnType<typeof selectedHaxeCompiler>,
  server: OwnedHaxeCompilerServer,
  timeoutMs: number
): Promise<void> {
  const scenario: Scenario = {
    id: "a-intrinsic-provider-edit",
    project: "project-a",
    profile: tsxProfile,
    defines: [
      "server_intrinsic_provider",
      "genes.react.jsx_intrinsic_providers="
        + "genes.react.IntrinsicElements,servercase.IntrinsicProvider"
    ]
  };
  const component = (mode: Mode, name: string): string =>
    path.join(scenarioRoot(mode, scenario), "servercase", `${name}.tsx`);
  const provider = path.join(workspace("project-a"), "src", "servercase",
    "IntrinsicProvider.hx");
  const touch = (file: string): void => {
    // Haxe 4.3.7 compares file times at one-second precision.
    const next = Math.max(
      Math.floor(Date.now() / 1000),
      Math.floor(statSync(file).mtimeMs / 1000)
    ) + 2;
    utimesSync(file, next, next);
  };
  await compilePair(compiler, server, scenario, timeoutMs);
  for (const mode of ["cold", "warm"] as const) {
    for (const name of ["IntrinsicCompA", "IntrinsicCompB"]) {
      assertContains(component(mode, name), "PingA");
      assertNotContains(component(mode, name), "PingB");
    }
  }
  replaceInFile(provider, "var onPing: PingA->Void",
    "var onPing: PingB->Void");
  touch(provider);
  try {
    // `compilePair` requires the warm tree to equal the cold tree.
    await compilePair(compiler, server, scenario, timeoutMs);
    for (const mode of ["cold", "warm"] as const) {
      for (const name of ["IntrinsicCompA", "IntrinsicCompB"]) {
        assertContains(component(mode, name), "PingB");
        assertNotContains(component(mode, name), "PingA");
      }
    }
  } finally {
    replaceInFile(provider, "var onPing: PingB->Void",
      "var onPing: PingA->Void");
    touch(provider);
  }
}

/**
 * Proves that an `@:rtti` class gets the same bytes on a warm server as in a
 * cold build.
 *
 * Why: Haxe prints the metadata of an `@:rtti` class into its `__rtti`
 * string after the `onGenerate` callbacks. Genes used to add
 * `:genes.generate(N)` there, where `N` is the request number of the macro
 * interpreter: 1 in a cold process, a larger number on a warm server.
 *
 * How: the warm server answers the same request once first, so that its
 * request number differs from the cold process; then the cold and warm trees
 * must be equal, and `__rtti` must not hold the stamp. `ServerRttiChild`
 * covers a subclass in another module, which inherits `__rtti` without its
 * own `@:rtti`.
 */
async function assertRttiServerIsolation(
  compiler: ReturnType<typeof selectedHaxeCompiler>,
  server: OwnedHaxeCompilerServer,
  timeoutMs: number
): Promise<void> {
  const scenario: Scenario = {
    id: "a-rtti-server",
    project: "project-a",
    profile: tsProfile,
    defines: ["server_rtti"]
  };
  rmSync(scenarioRoot("warm", scenario), { recursive: true, force: true });
  seedConfiguredOutput("warm", scenario);
  assertSuccess(await compileWarm(server, scenario, timeoutMs),
    `Warm ${scenario.id} priming request`, server.logs);
  await compilePair(compiler, server, scenario, timeoutMs);
  for (const mode of ["cold", "warm"] as const) {
    for (const name of ["ServerRtti", "ServerRttiChild"]) {
      const file = path.join(scenarioRoot(mode, scenario), "servercase",
        `${name}.ts`);
      assertContains(file, `${name}.__rtti = `);
      assertNotContains(file, ":genes.generate");
    }
  }
}

/**
 * Proves one warm request cannot reuse an earlier React State use inventory.
 *
 * The safe request uses only value/update and emits native bindings. The next
 * request observes the whole State and must restore the indexed representation.
 * A classic profile request consumes the same safe plan, then the original TS
 * request must reproduce its first cold and warm bytes.
 */
async function assertReactStateProjectionServerIsolation(
  compiler: ReturnType<typeof selectedHaxeCompiler>,
  server: OwnedHaxeCompilerServer,
  timeoutMs: number
): Promise<void> {
  const safe: Scenario = {
    id: "a-react-state-server",
    project: "project-a",
    profile: tsProfile,
    defines: ["server_state_projection"]
  };
  const safeTree = await compilePair(compiler, server, safe, timeoutMs);
  for (const mode of ["cold", "warm"] as const) {
    assertContains(moduleFile(mode, safe),
      "const [state, setState] = useState<number>(initial)");
    assertContains(moduleFile(mode, safe),
      "setState(function (previous: number)");
    assertContains(moduleFile(mode, safe),
      "function (setState_1: ((arg0: number) => void))");
    assertContains(moduleFile(mode, safe), "setState(initial + 3)");
    assertContains(moduleFile(mode, safe), "setState_1(initial + 4)");
  }

  const escaped: Scenario = {
    ...safe,
    defines: ["server_state_projection", "server_state_escape"]
  };
  await compilePair(compiler, server, escaped, timeoutMs);
  for (const mode of ["cold", "warm"] as const) {
    assertContains(moduleFile(mode, escaped),
      "const state: UseStateResult<number> = useState<number>(initial)");
    assertNotContains(moduleFile(mode, escaped), "const [state, setState]");
  }

  const classic: Scenario = {
    id: "a-react-state-server-classic",
    project: "project-a",
    profile: classicDeclarationProfile,
    defines: ["server_state_projection"]
  };
  await compilePair(compiler, server, classic, timeoutMs);
  for (const mode of ["cold", "warm"] as const) {
    assertContains(moduleFile(mode, classic),
      "const [state, setState] = useState(initial)");
    assertContains(moduleFile(mode, classic), "function (setState_1)");
    assertContains(moduleFile(mode, classic), "setState(initial + 3)");
    assertContains(moduleFile(mode, classic), "setState_1(initial + 4)");
  }

  deepStrictEqual(
    await compilePair(compiler, server, safe, timeoutMs),
    safeTree,
    "Safe React State output changed after warm escape and profile requests"
  );
}

async function assertCapabilityIsolation(
  compiler: ReturnType<typeof selectedHaxeCompiler>,
  server: OwnedHaxeCompilerServer,
  expectedFailureMs: number
): Promise<void> {
  const scenario: Scenario = {
    id: "capability-disabled",
    project: "project-a",
    profile: { extension: "mjs", defines: [] },
    defines: ["server_import_matrix", "genes.disable"]
  };
  rmSync(scenarioRoot("cold", scenario), { recursive: true, force: true });
  rmSync(scenarioRoot("warm", scenario), { recursive: true, force: true });
  const cold = await runBoundedProcess(
    compiler.binary,
    buildArguments("cold", scenario),
    {
      cwd: workspace(scenario.project),
      timeoutMs: expectedFailureMs,
      label: "Cold disabled capability",
      reportProgress: true
    }
  );
  const warm = await server.compile(
    buildArguments("warm", scenario),
    "Warm disabled capability",
    expectedFailureMs,
    workspace(scenario.project)
  );
  const authored = readFileSync(
    path.join(workspace("project-a"), "src/servercase/Main.hx"),
    "utf8"
  );
  const expectedLine = sourceLine(
    authored,
    'Imports.sideEffect("./runtime/side-effect.js")'
  );
  for (const [label, result] of [["cold", cold], ["warm", warm]] as const) {
    const output = resultText(result);
    ok(result.code !== 0, `${label} disabled capability unexpectedly compiled`);
    ok(
      output.includes("GENES-SIDE-EFFECT-IMPORT-TARGET-001"),
      `${label} disabled capability omitted its diagnostic:\n${output}`
    );
    ok(
      output.includes(`Main.hx:${expectedLine}:`),
      `${label} disabled capability lost the authored source range:\n${output}`
    );
  }
  ok(
    !existsSync(scenarioOutput("cold", scenario)),
    "Cold disabled capability published an entrypoint"
  );
  ok(
    !existsSync(scenarioOutput("warm", scenario)),
    "Warm disabled capability published an entrypoint"
  );
  assertNoPrivateDebris("cold", scenario);
  assertNoPrivateDebris("warm", scenario);
}

async function assertInvalidOutputOverride(
  compiler: ReturnType<typeof selectedHaxeCompiler>,
  server: OwnedHaxeCompilerServer,
  deadlines: CompilerClientDeadlines
): Promise<void> {
  const baseline: Scenario = {
    id: "invalid-output-override",
    project: "project-a",
    profile: tsProfile
  };
  await compilePair(compiler, server, baseline, deadlines.successMs);
  const coldBefore = hashTree(scenarioRoot("cold", baseline));
  const warmBefore = hashTree(scenarioRoot("warm", baseline));
  const invalidOutput = path.join(tempRoot, "invalid-output", "index.js");
  const uppercaseOutput = path.join(tempRoot, "uppercase-output", "index.MJS");
  const lateOutput = path.join(tempRoot, "late-output", "index.ts");
  // `-D genes.output_descriptor` names a file that holds the output path.
  // A request with both output defines, or with a descriptor that does not
  // exist, must fail before anything is written.
  const descriptorOutput = path.join(tempRoot, "descriptor-output", "index.ts");
  const descriptorFile = path.join(tempRoot, "descriptor", "genes-output.descriptor");
  mkdirSync(path.dirname(descriptorFile), { recursive: true });
  writeFileSync(
    descriptorFile,
    `genes.output-descriptor-v1\n${Buffer.from(descriptorOutput).toString("base64")}\n`
  );
  const missingDescriptor = path.join(tempRoot, "descriptor", "missing.descriptor");
  const malformedDescriptor = path.join(tempRoot, "descriptor", "malformed.descriptor");
  writeFileSync(malformedDescriptor, "genes.output-descriptor-v2\nnot base64\n");
  // A valid descriptor whose `.js` path does not match `-D genes.ts`: the
  // profile error must name the descriptor, not `-D genes.output`.
  const mismatchedDescriptor = path.join(tempRoot, "descriptor", "mismatched.descriptor");
  writeFileSync(
    mismatchedDescriptor,
    `genes.output-descriptor-v1\n${Buffer.from(invalidOutput).toString("base64")}\n`
  );
  // Optional 3rd line (published source-map anchor) negative checks.
  const emptyMapAnchorDescriptor = path.join(tempRoot, "descriptor", "empty-map-anchor.descriptor");
  writeFileSync(
    emptyMapAnchorDescriptor,
    `genes.output-descriptor-v1\n${Buffer.from(descriptorOutput).toString("base64")}\n\n`
  );
  const badBase64MapAnchorDescriptor = path.join(
    tempRoot,
    "descriptor",
    "bad-base64-map-anchor.descriptor"
  );
  writeFileSync(
    badBase64MapAnchorDescriptor,
    `genes.output-descriptor-v1\n${Buffer.from(descriptorOutput).toString("base64")}\nnot base64!\n`
  );
  const mismatchedMapAnchorDescriptor = path.join(
    tempRoot,
    "descriptor",
    "mismatched-map-anchor.descriptor"
  );
  writeFileSync(
    mismatchedMapAnchorDescriptor,
    `genes.output-descriptor-v1\n${Buffer.from(descriptorOutput).toString("base64")}\n${Buffer.from(invalidOutput).toString("base64")}\n`
  );
  const extraLineDescriptor = path.join(tempRoot, "descriptor", "extra-line.descriptor");
  writeFileSync(
    extraLineDescriptor,
    `genes.output-descriptor-v1\n${Buffer.from(descriptorOutput).toString("base64")}\n${Buffer.from(descriptorOutput).toString("base64")}\nextra\n`
  );
  const emptyStemMapAnchor = path.join(tempRoot, "descriptor-output", ".ts");
  const emptyStemMapAnchorDescriptor = path.join(
    tempRoot,
    "descriptor",
    "empty-stem-map-anchor.descriptor"
  );
  writeFileSync(
    emptyStemMapAnchorDescriptor,
    `genes.output-descriptor-v1\n${Buffer.from(descriptorOutput).toString("base64")}\n${Buffer.from(emptyStemMapAnchor).toString("base64")}\n`
  );
  const differentNameMapAnchor = path.join(tempRoot, "published-output", "other.ts");
  const differentNameMapAnchorDescriptor = path.join(
    tempRoot,
    "descriptor",
    "different-name-map-anchor.descriptor"
  );
  writeFileSync(
    differentNameMapAnchorDescriptor,
    `genes.output-descriptor-v1\n${Buffer.from(descriptorOutput).toString("base64")}\n${Buffer.from(differentNameMapAnchor).toString("base64")}\n`
  );
  const differentExtMapAnchor = path.join(tempRoot, "published-output", "index.tsx");
  const differentExtMapAnchorDescriptor = path.join(
    tempRoot,
    "descriptor",
    "different-ext-map-anchor.descriptor"
  );
  writeFileSync(
    differentExtMapAnchorDescriptor,
    `genes.output-descriptor-v1\n${Buffer.from(descriptorOutput).toString("base64")}\n${Buffer.from(differentExtMapAnchor).toString("base64")}\n`
  );
  const duplicatePrivateRootDescriptor = path.join(
    tempRoot,
    "descriptor",
    "dup-private-root.descriptor"
  );
  const privateRootB64 = Buffer.from(path.dirname(descriptorOutput)).toString("base64");
  writeFileSync(
    duplicatePrivateRootDescriptor,
    `genes.output-descriptor-v1\n${Buffer.from(descriptorOutput).toString("base64")}\n${Buffer.from(descriptorOutput).toString("base64")}\nprivate-root ${privateRootB64}\nprivate-root ${privateRootB64}\n`
  );
  const malformedAliasDescriptor = path.join(
    tempRoot,
    "descriptor",
    "malformed-alias.descriptor"
  );
  writeFileSync(
    malformedAliasDescriptor,
    `genes.output-descriptor-v1\n${Buffer.from(descriptorOutput).toString("base64")}\n${Buffer.from(descriptorOutput).toString("base64")}\nsource-alias only-one-arg\n`
  );
  const failures = [
    {
      label: "valueless",
      scenario: { ...baseline, defines: ["genes.output"] },
      diagnostic: "GENES-OUTPUT-TARGET-001",
      selectedOutput: null
    },
    {
      label: "profile mismatch",
      scenario: {
        ...baseline,
        defines: [`genes.output=${invalidOutput}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-002",
      selectedOutput: invalidOutput
    },
    {
      label: "uppercase extension",
      scenario: {
        ...baseline,
        profile: classicProfile,
        defines: [`genes.output=${uppercaseOutput}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-002",
      selectedOutput: uppercaseOutput
    },
    {
      label: "repeated generator validation",
      scenario: {
        ...baseline,
        profile: classicProfile,
        outputOverride: true,
        lateOutputOverride: uppercaseOutput,
        repeatGeneratorUse: true
      },
      diagnostic: "GENES-OUTPUT-TARGET-002",
      selectedOutput: uppercaseOutput
    },
    {
      label: "output and output descriptor",
      scenario: {
        ...baseline,
        defines: [
          `genes.output=${invalidOutput.replace(/\.js$/u, ".ts")}`,
          `genes.output_descriptor=${descriptorFile}`
        ]
      },
      diagnostic: "GENES-OUTPUT-TARGET-005",
      selectedOutput: descriptorOutput
    },
    {
      label: "missing output descriptor",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${missingDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-005",
      selectedOutput: null
    },
    {
      label: "malformed output descriptor",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${malformedDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-005",
      selectedOutput: null
    },
    {
      label: "output descriptor profile mismatch",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${mismatchedDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-002] The path",
      selectedOutput: invalidOutput
    },
    {
      label: "output descriptor empty source-map anchor",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${emptyMapAnchorDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-005",
      selectedOutput: descriptorOutput
    },
    {
      label: "output descriptor invalid base64 source-map anchor",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${badBase64MapAnchorDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-005",
      selectedOutput: descriptorOutput
    },
    {
      label: "output descriptor source-map anchor profile mismatch",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${mismatchedMapAnchorDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-002] The path",
      selectedOutput: descriptorOutput
    },
    {
      label: "output descriptor extra fourth line",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${extraLineDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-005",
      selectedOutput: descriptorOutput
    },
    {
      label: "output descriptor empty stem source-map anchor",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${emptyStemMapAnchorDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-001",
      selectedOutput: descriptorOutput
    },
    {
      label: "output descriptor mismatched filename source-map anchor",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${differentNameMapAnchorDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-005",
      selectedOutput: descriptorOutput
    },
    {
      label: "output descriptor mismatched extension source-map anchor",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${differentExtMapAnchorDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-005",
      selectedOutput: descriptorOutput
    },
    {
      label: "output descriptor duplicate private-root directive",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${duplicatePrivateRootDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-005",
      selectedOutput: descriptorOutput
    },
    {
      label: "output descriptor malformed source-alias directive",
      scenario: {
        ...baseline,
        defines: [`genes.output_descriptor=${malformedAliasDescriptor}`]
      },
      diagnostic: "GENES-OUTPUT-TARGET-005",
      selectedOutput: descriptorOutput
    },
    {
      label: "late macro mutation",
      scenario: { ...baseline, lateOutputOverride: lateOutput },
      diagnostic: "GENES-OUTPUT-TARGET-003",
      selectedOutput: lateOutput
    },
    {
      label: "late TypeScript profile mutation",
      scenario: {
        ...baseline,
        profile: classicDeclarationProfile,
        lateTypeScriptProfile: true
      },
      diagnostic: "GENES-OUTPUT-TARGET-003",
      selectedOutput: null
    }
  ] as const;

  for (const failure of failures) {
    seedConfiguredOutput("cold", failure.scenario);
    seedConfiguredOutput("warm", failure.scenario);
    const cold = await compileCold(
      compiler,
      failure.scenario,
      deadlines.expectedFailureMs
    );
    const warm = await compileWarm(
      server,
      failure.scenario,
      deadlines.expectedFailureMs
    );
    for (const [mode, result] of [["cold", cold], ["warm", warm]] as const) {
      ok(
        result.code !== 0,
        `${mode} ${failure.label} override succeeded`
        + `\nstdout:\n${result.stdout}\nstderr:\n${result.stderr}`
        + (mode === "warm" ? `\nserver:\n${server.logs}` : "")
      );
      ok(
        resultText(result).includes(failure.diagnostic),
        `${mode} ${failure.label} override omitted ${failure.diagnostic}:\n`
        + resultText(result)
      );
    }
    deepStrictEqual(
      hashTree(scenarioRoot("cold", baseline)),
      coldBefore,
      `${failure.label} cold override changed the HXML-owned tree`
    );
    deepStrictEqual(
      hashTree(scenarioRoot("warm", baseline)),
      warmBefore,
      `${failure.label} warm override changed the HXML-owned tree`
    );
    assertNoPrivateDebris("cold", failure.scenario);
    assertNoPrivateDebris("warm", failure.scenario);
    if (failure.selectedOutput !== null) {
      strictEqual(
        existsSync(failure.selectedOutput),
        false,
        `${failure.label} override published its selected entrypoint`
      );
      strictEqual(
        existsSync(compilerOutputSentinel(failure.selectedOutput)),
        false,
        `${failure.label} override left a private Haxe sentinel`
      );
    }
  }

  // Warm-server line-3 depth change while line-2 stays fixed (genes-f8vc.16):
  // rewriting line 3 of the same output descriptor file from depth 1 to depth
  // 2 must update emitted source-map relative paths and match cold output.
  const projectA = workspace("project-a");
  const depthDescriptor = path.join(tempRoot, "descriptor", "depth-change.descriptor");
  const fixedWarmOut = path.join(tempRoot, "descriptor-depth-warm", "index.ts");
  const fixedColdOut = path.join(tempRoot, "descriptor-depth-cold", "index.ts");
  for (const [label, anchorRel, expectedSource] of [
    ["depth-1", "anchor-a/index.ts", "../../src/servercase/Main.hx"],
    ["depth-2", "anchor-a/deeper/index.ts", "../../../src/servercase/Main.hx"]
  ] as const) {
    const anchorAbs = path.join(projectA, anchorRel);
    writeFileSync(
      depthDescriptor,
      `genes.output-descriptor-v1\n${Buffer.from(fixedColdOut).toString("base64")}\n${Buffer.from(anchorAbs).toString("base64")}\n`
    );
    const depthScenario: Scenario = {
      ...baseline,
      id: `descriptor-depth-${label}`,
      defines: ["debug", `genes.output_descriptor=${depthDescriptor}`]
    };
    const coldRes = await compileCold(compiler, depthScenario, deadlines.successMs);
    strictEqual(coldRes.code, 0, `${label} cold depth-change failed:\n${resultText(coldRes)}`);
    writeFileSync(
      depthDescriptor,
      `genes.output-descriptor-v1\n${Buffer.from(fixedWarmOut).toString("base64")}\n${Buffer.from(anchorAbs).toString("base64")}\n`
    );
    const warmRes = await compileWarm(server, depthScenario, deadlines.successMs);
    strictEqual(warmRes.code, 0, `${label} warm depth-change failed:\n${resultText(warmRes)}`);
    const coldMap = readFileSync(path.join(path.dirname(fixedColdOut), "servercase/Main.ts.map"), "utf8");
    const warmMap = readFileSync(path.join(path.dirname(fixedWarmOut), "servercase/Main.ts.map"), "utf8");
    strictEqual(warmMap, coldMap, `${label} warm source map drifted from cold`);
    const parsed = JSON.parse(warmMap) as { readonly sources: ReadonlyArray<string | null> };
    ok(
      parsed.sources.includes(expectedSource),
      `${label} warm map missing ${expectedSource}: ${JSON.stringify(parsed.sources)}`
    );
  }
}

type UnrelatedListener = {
  readonly server: Server;
  readonly connections: () => number;
};

async function listeningServer(): Promise<UnrelatedListener> {
  const server = createServer();
  let connections = 0;
  server.on("connection", (socket) => {
    connections++;
    socket.destroy();
  });
  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  return { server, connections: () => connections };
}

async function closeServer(server: Server): Promise<void> {
  await new Promise<void>((resolve, reject) => {
    server.close((error) => error === undefined ? resolve() : reject(error));
  });
}

async function assertBoundedClientTimeout(): Promise<void> {
  let failed = false;
  try {
    await runBoundedProcess(
      process.execPath,
      ["-e", "setInterval(() => {}, 1000)"],
      {
        cwd: repoRoot,
        timeoutMs: 100,
        label: "Lifecycle timeout probe"
      }
    );
  } catch (error: unknown) {
    failed = true;
    ok(String(error).includes("timed out after 100ms"));
  }
  ok(failed, "Bounded process helper did not time out a hung client");
}

async function killSignalProbeGroup(
  child: ChildProcess,
  label: string,
  ownsPrivateProcessGroup: boolean
): Promise<void> {
  const pid = child.pid;
  ok(pid !== undefined, `${label} has no process ID`);
  if (ownsPrivateProcessGroup) {
    try {
      // The probe is its own process-group leader. Haxe inherits that group,
      // so this path cannot bypass the probe's handler and orphan Haxe.
      process.kill(-pid, "SIGKILL");
    } catch (error: unknown) {
      const code = (error as NodeJS.ErrnoException).code;
      if (code !== "ESRCH") throw error;
    }
  }
  // The shared bounded terminator reaps and proves death of the Node root. If
  // acceptance owns the outer group, a failed gate also cleans any grandchild.
  await terminateOwnedChild(child, label);
}

function waitForSignalProbe(
  child: ChildProcess,
  ownsPrivateProcessGroup: boolean
): Promise<number> {
  return new Promise((resolve, reject) => {
    let stdout = "";
    let stderr = "";
    const timeout = setTimeout(() => {
      void killSignalProbeGroup(
        child,
        "Signal cleanup startup probe",
        ownsPrivateProcessGroup
      ).then(
        () => reject(new Error(
          `Signal cleanup probe did not report its server PID`
          + `\nstdout:\n${stdout}\nstderr:\n${stderr}`
        )),
        reject
      );
    }, 10_000);
    child.stdout?.on("data", (chunk: Buffer) => {
      stdout += chunk.toString("utf8");
      const match = /SERVER_PID=(\d+)/.exec(stdout);
      if (match === null) return;
      clearTimeout(timeout);
      resolve(Number(match[1]));
    });
    child.stderr?.on("data", (chunk: Buffer) => {
      stderr += chunk.toString("utf8");
    });
    child.once("error", (error) => {
      clearTimeout(timeout);
      reject(error);
    });
  });
}

function waitForChildExit(
  child: ChildProcess,
  ownsPrivateProcessGroup: boolean
): Promise<{
  readonly code: number | null;
  readonly signal: NodeJS.Signals | null;
}> {
  return new Promise((resolve, reject) => {
    const timeout = setTimeout(() => {
      void killSignalProbeGroup(
        child,
        "Signal cleanup exit probe",
        ownsPrivateProcessGroup
      ).then(
        () => reject(new Error("Signal cleanup probe did not exit")),
        reject
      );
    }, 10_000);
    child.once("exit", (code, signal) => {
      clearTimeout(timeout);
      resolve({ code, signal });
    });
  });
}

async function assertSignalCleanup(): Promise<void> {
  if (process.platform === "win32") return;
  const ownsPrivateProcessGroup = process.env.GENES_ACCEPTANCE_PROCESS_OWNER !== "1";
  const child = spawn(process.execPath, [scriptFile, "--signal-probe"], {
    cwd: repoRoot,
    // A standalone run gives the probe a private group for exact cleanup. An
    // outer acceptance owner already owns the complete gate group, so nested
    // processes must remain in that group instead.
    detached: ownsPrivateProcessGroup,
    stdio: ["ignore", "pipe", "pipe"]
  });
  const serverPid = await waitForSignalProbe(child, ownsPrivateProcessGroup);
  child.kill("SIGTERM");
  const exit = await waitForChildExit(child, ownsPrivateProcessGroup);
  ok(
    exit.signal === "SIGTERM" || exit.code === 143,
    `Signal probe exited with code ${String(exit.code)}`
    + ` signal ${String(exit.signal)}`
  );
  let serverAlive = true;
  try {
    process.kill(serverPid, 0);
  } catch {
    serverAlive = false;
  }
  ok(!serverAlive, `Signal cleanup left Haxe server ${serverPid} alive`);
}

async function runSignalProbe(): Promise<void> {
  const server = await OwnedHaxeCompilerServer.start(repoRoot);
  server.installSignalCleanup();
  process.stdout.write(`SERVER_PID=${String(server.process.pid)}\n`);
  await new Promise(() => {
    // The parent sends SIGTERM after it has captured the exact server PID.
  });
}

/**
 * Runs only the generation-failure contract on the selected Haxe lane.
 *
 * Why: Haxe preview currently has a separately documented cold/warm typed-AST
 * variance in `genes/Register.ts`. The complete server matrix must keep
 * reporting that difference, but it should not prevent us from observing
 * whether preview wraps a raw thrown value and lets Genes restore each
 * process's own last-good output.
 *
 * What/How: both TS and classic declaration profiles establish independent
 * cold and warm baselines, fail after private staging, compare each tree with
 * its own baseline, then compile successfully again. Stable Haxe additionally
 * requires cold and warm trees to be identical.
 */
async function runRollbackProbe(): Promise<void> {
  rmSync(tempRoot, { recursive: true, force: true });
  resetProject("project-a");
  const compiler = selectedHaxeCompiler(repoRoot);
  const deadlines = compilerClientDeadlines(compiler.version);
  const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
  server.installSignalCleanup();
  try {
    await assertFailureRollback(compiler, server, deadlines);
  } finally {
    await server.stop();
  }
  deepStrictEqual(
    leakedOutputStages(outputRoot),
    [],
    "Rollback probe left a private output stage"
  );
  process.stdout.write(
    `compiler-server-rollback:ok (Haxe ${compiler.version}; `
    + "TS/classic, structured/raw throws, cold/warm recovery)\n"
  );
}

async function main(): Promise<void> {
  rmSync(tempRoot, { recursive: true, force: true });
  resetProject("project-a");
  resetProject("project-b");
  await assertBoundedClientTimeout();
  await assertSignalCleanup();

  const compiler = selectedHaxeCompiler(repoRoot);
  const deadlines = compilerClientDeadlines(compiler.version);
  const timeoutMs = deadlines.successMs;
  const unrelated = await listeningServer();
  const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
  server.installSignalCleanup();

  const baseline: Scenario = {
    id: "a-ts-baseline",
    project: "project-a",
    profile: tsProfile
  };
  let baselineTree: ReadonlyArray<TreeEntry> = [];
  let classicRuntime: Scenario | null = null;
  let overriddenClassicRuntime: Scenario | null = null;
  try {
    baselineTree = await compilePair(compiler, server, baseline, timeoutMs);
    assertContains(moduleFile("cold", baseline), '"server-project-a-v1"');
    assertContains(moduleFile("cold", baseline), "function serverTransformA");
    assertContains(moduleFile("cold", baseline), "identity<string>");
    assertContains(moduleFile("cold", baseline), "useState<ServerAnimal>");
    assertModuleFunctionSourceMap(baseline);

    deepStrictEqual(
      await compilePair(compiler, server, baseline, timeoutMs),
      baselineTree,
      "Identical warm TypeScript request changed generated bytes"
    );

    await assertRepeatedUseKeepsOneInventory(compiler, timeoutMs);
    await assertGenerationAddsNoModuleDependencies(
      server,
      tsxProfile,
      "tsx",
      timeoutMs
    );
    await assertGenerationAddsNoModuleDependencies(
      server,
      classicJsxProfile,
      "classic-jsx",
      timeoutMs
    );

    const overriddenProfiles = [
      { id: "ts", profile: tsProfile },
      { id: "tsx", profile: tsxProfile },
      { id: "classic-js", profile: classicDeclarationProfile },
      { id: "classic-jsx", profile: classicJsxProfile },
      { id: "classic-mjs", profile: classicProfile }
    ] as const;
    for (const overriddenProfile of overriddenProfiles) {
      const overridden: Scenario = {
        id: `a-output-override-${overriddenProfile.id}`,
        project: "project-a",
        profile: overriddenProfile.profile,
        outputOverride: true
      };
      await compilePair(compiler, server, overridden, timeoutMs);
      const importExtension = overriddenProfile.id === "classic-mjs"
        ? ".mjs"
        : ".js";
      ok(
        existsSync(scenarioOutput("cold", overridden)),
        `Cold ${overriddenProfile.id} request did not publish its override`
      );
      ok(
        existsSync(scenarioOutput("warm", overridden)),
        `Warm ${overriddenProfile.id} request did not publish its override`
      );
      assertContains(
        moduleFile("cold", overridden),
        `from "./Extra${importExtension}"`
      );
      if (overriddenProfile.id === "tsx"
        || overriddenProfile.id === "classic-jsx") {
        assertContains(
          moduleFile("cold", overridden),
          '<section data-server-profile={sourceProps["data-server-profile"]}>'
        );
        assertContains(
          moduleFile("cold", overridden),
          ">server-jsx</section>"
        );
      }
      assertModuleFunctionSourceMap(overridden);
      if (overriddenProfile.profile.defines.includes("dts")) {
        ok(
          existsSync(path.join(
            scenarioRoot("cold", overridden),
            "servercase",
            "Main.d.ts"
          )),
          `Cold ${overriddenProfile.id} override emitted no declaration`
        );
      }
      if (overriddenProfile.id === "classic-mjs")
        overriddenClassicRuntime = overridden;
    }
    await assertInvalidOutputOverride(compiler, server, deadlines);

    classicRuntime = {
      id: "a-classic",
      project: "project-a",
      profile: classicProfile
    };
    await compilePair(compiler, server, classicRuntime, timeoutMs);
    assertContains(moduleFile("cold", classicRuntime), '"server-project-a-v1"');
    assertContains(moduleFile("cold", classicRuntime), "useState(function ()");
    assertNotContains(moduleFile("cold", classicRuntime), "useState<");
    assertContains(
      path.join(
        scenarioRoot("cold", classicRuntime),
        "servercase",
        "Main.d.ts"
      ),
      "transform<T>(value: T): T"
    );

    const tsx: Scenario = {
      id: "a-tsx",
      project: "project-a",
      profile: tsxProfile
    };
    await compilePair(compiler, server, tsx, timeoutMs);
    ok(existsSync(moduleFile("cold", tsx)), "TSX request emitted no .tsx module");
    await assertSourcePropsServerIsolation(compiler, server, timeoutMs);
    await assertIntrinsicProviderEditServerIsolation(compiler, server,
      timeoutMs);
    await assertRttiServerIsolation(compiler, server, timeoutMs);
    await assertReactStateProjectionServerIsolation(compiler, server,
      timeoutMs);
    await assertIndexedAccessServerIsolation(compiler, server, timeoutMs);

    const moved: Scenario = {
      id: "a-ts-moved-root",
      project: "project-a",
      profile: tsProfile
    };
    await compilePair(compiler, server, moved, timeoutMs);

    const mainPath = path.join(
      workspace("project-a"),
      "src/servercase/Main.hx"
    );
    const extraPath = path.join(
      workspace("project-a"),
      "src/servercase/Extra.hx"
    );
    replaceInFile(mainPath, "server-project-a-v1", "server-project-a-v2");
    replaceInFile(mainPath, "serverTransformA", "serverTransformZ");
    replaceInFile(mainPath, 'REVISION = "a1"', 'REVISION = "a2"');
    replaceInFile(extraPath, "extra-a-v1", "extra-a-v2");
    const edited: Scenario = {
      id: "a-edited",
      project: "project-a",
      profile: tsProfile
    };
    await compilePair(compiler, server, edited, timeoutMs);
    assertContains(moduleFile("cold", edited), '"server-project-a-v2"');
    assertContains(moduleFile("cold", edited), "function serverTransformZ");
    assertContains(
      path.join(scenarioRoot("cold", edited), "servercase", "Extra.ts"),
      '"extra-a-v2"'
    );
    assertNotContains(moduleFile("cold", edited), "serverTransformA");

    restoreProject("project-a");
    const withRemoved: Scenario = {
      id: "a-with-removed",
      project: "project-a",
      profile: tsProfile,
      defines: ["server_removed"]
    };
    await compilePair(compiler, server, withRemoved, timeoutMs);
    ok(
      existsSync(path.join(
        scenarioRoot("cold", withRemoved),
        "servercase",
        "Removed.ts"
      )),
      "Referenced removable module was not emitted"
    );
    rmSync(
      path.join(workspace("project-a"), "src/servercase/Removed.hx")
    );
    const afterDelete: Scenario = {
      id: "a-after-delete",
      project: "project-a",
      profile: tsProfile
    };
    await compilePair(compiler, server, afterDelete, timeoutMs);
    ok(
      !existsSync(path.join(
        scenarioRoot("warm", afterDelete),
        "servercase",
        "Removed.ts"
      )),
      "Warm request retained a deleted, unreachable module"
    );

    restoreProject("project-a");
    const alternateWitness: Scenario = {
      id: "a-explicit-witness-int",
      project: "project-a",
      profile: tsProfile,
      defines: ["server_numeric_witness"]
    };
    await compilePair(compiler, server, alternateWitness, timeoutMs);
    assertContains(
      moduleFile("cold", alternateWitness),
      "identity<number>"
    );
    assertNotContains(
      moduleFile("cold", alternateWitness),
      "identity<string>"
    );

    const restored: Scenario = {
      ...baseline,
      id: "a-restored"
    };
    deepStrictEqual(
      await compilePair(compiler, server, restored, timeoutMs),
      baselineTree,
      "Edit/delete/restore did not reproduce the first generated tree"
    );

    const library: Scenario = {
      id: "a-library",
      project: "project-a",
      profile: tsProfile,
      defines: ["genes.library"]
    };
    await compilePair(compiler, server, library, timeoutMs);
    assertContains(
      moduleFile("cold", library),
      "export class LibraryApi"
    );
    assertContains(
      path.join(
        scenarioRoot("cold", library),
        "servercase",
        "SharedValue.ts"
      ),
      "declare label: string"
    );

    const classicLibrary: Scenario = {
      id: "a-classic-library",
      project: "project-a",
      profile: classicDeclarationProfile,
      defines: ["genes.library"]
    };
    await compilePair(compiler, server, classicLibrary, timeoutMs);
    assertContains(
      path.join(
        scenarioRoot("cold", classicLibrary),
        "servercase",
        "SharedValue.d.ts"
      ),
      "label: string"
    );

    const imports: Scenario = {
      id: "a-imports",
      project: "project-a",
      profile: tsProfile,
      defines: ["server_import_matrix"]
    };
    await compilePair(compiler, server, imports, timeoutMs);
    const importSource = readFileSync(moduleFile("cold", imports), "utf8");
    ok(importSource.includes(
      'import * as DefaultMarker from "./runtime/package.js"'
    ));
    ok(importSource.includes(
      'import {identity, NamedMarker} from "./runtime/package.js"'
    ));
    ok(importSource.includes(
      'import ConfigMarker from "./runtime/config.json" with { type: "json" }'
    ));
    ok(importSource.includes('import "./runtime/side-effect.js"'));

    const projectB: Scenario = {
      id: "b-ts",
      project: "project-b",
      profile: tsProfile,
      defines: ["genes.library"]
    };
    await compilePair(compiler, server, projectB, timeoutMs);
    assertContains(moduleFile("cold", projectB), '"server-project-b-v1"');
    assertContains(moduleFile("cold", projectB), "function serverTransformB");
    assertContains(moduleFile("cold", projectB), "identity<number>");
    assertContains(
      path.join(
        scenarioRoot("cold", projectB),
        "servercase",
        "SharedValue.ts"
      ),
      "declare count: number"
    );
    assertNotContains(moduleFile("cold", projectB), "server-project-a");

    const projectBClassic: Scenario = {
      id: "b-classic",
      project: "project-b",
      profile: classicDeclarationProfile,
      defines: ["genes.library"]
    };
    await compilePair(compiler, server, projectBClassic, timeoutMs);

    await assertFailureRollback(compiler, server, deadlines);
    await assertCapabilityIsolation(
      compiler,
      server,
      deadlines.expectedFailureMs
    );

    const finalReturn: Scenario = {
      ...baseline,
      id: "a-return-final"
    };
    deepStrictEqual(
      await compilePair(compiler, server, finalReturn, timeoutMs),
      baselineTree,
      "Project B or failed requests contaminated the final Project A tree"
    );
  } finally {
    await server.stop();
    ok(
      unrelated.server.listening,
      "Owned Haxe cleanup terminated the unrelated listener"
    );
    strictEqual(
      unrelated.connections(),
      0,
      "Compiler-server harness contacted an unrelated local listener"
    );
    await closeServer(unrelated.server);
  }

  ok(classicRuntime !== null, "Classic runtime scenario was not built");
  ok(
    overriddenClassicRuntime !== null,
    "Classic overridden-output runtime scenario was not built"
  );
  const configs = writeTypeScriptConfigs();
  runGeneratedTypeScriptMatrix(
    path.relative(repoRoot, configs.matrix),
    { emit: false }
  );
  await runRuntimeEvidence(classicRuntime, overriddenClassicRuntime, configs);
  deepStrictEqual(
    leakedOutputStages(outputRoot),
    [],
    "Compiler-server fixture left a private output stage"
  );
  process.stdout.write(
    `compiler-server:ok (Haxe ${compiler.version}; `
    + "cold/warm profiles, output overrides, typed witnesses, edits, "
    + "projects, rollback, capability, cleanup)\n"
  );
}

if (process.argv.includes("--signal-probe")) {
  await runSignalProbe();
} else if (process.argv.includes("--rollback-only")) {
  await runRollbackProbe();
} else {
  await main();
}
