import {deepStrictEqual, ok, strictEqual} from "node:assert";
import {execFileSync, spawnSync} from "node:child_process";
import {createHash} from "node:crypto";
import {
  copyFileSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync
} from "node:fs";
import os from "node:os";
import path from "node:path";
import {fileURLToPath} from "node:url";
import {SourceMapConsumer, type RawSourceMap} from "source-map";
import {OwnedHaxeCompilerServer} from "./compiler-server-lifecycle.js";
import {runGeneratedTypeScriptMatrix} from "./toolchains.js";

const scriptDirectory = path.dirname(fileURLToPath(import.meta.url));
const repositoryRoot = path.resolve(scriptDirectory, "../..");
const fixtureRoot = path.join(repositoryRoot, "tests/react-hooks");

function run(command: string, arguments_: ReadonlyArray<string>): void {
  execFileSync(command, [...arguments_], {
    cwd: repositoryRoot,
    stdio: "inherit"
  });
}

function source(relativePath: string): string {
  return readFileSync(path.join(fixtureRoot, relativePath), "utf8");
}

function files(root: string): string[] {
  if (!existsSync(root)) return [];
  return readdirSync(root, {withFileTypes: true})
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

function sourceLine(value: string, needle: string): number {
  const offset = value.indexOf(needle);
  ok(offset !== -1, `source contains ${needle}`);
  return value.slice(0, offset).split("\n").length;
}

function generatedPoint(value: string, needle: string): {
  readonly line: number;
  readonly column: number;
} {
  const offset = value.indexOf(needle);
  ok(offset !== -1, `generated source contains ${needle}`);
  const before = value.slice(0, offset);
  const lines = before.split("\n");
  return {line: lines.length, column: lines.at(-1)?.length ?? 0};
}

function assertMappedFunction(
  profile: "ts/src-gen" | "tsx/src-gen" | "classic" | "jsx",
  modulePath: string,
  generatedNeedle: string,
  haxeNeedle: string
): void {
  const extension = {
    "ts/src-gen": "ts",
    "tsx/src-gen": "tsx",
    "classic": "js",
    "jsx": "jsx"
  }[profile];
  const generatedPath = path.join(
    fixtureRoot,
    "out",
    profile,
    `${modulePath}.${extension}`
  );
  const generated = readFileSync(generatedPath, "utf8");
  const haxePath = path.join(fixtureRoot, "src", `${modulePath}.hx`);
  const haxe = readFileSync(haxePath, "utf8");
  // source-map@0.6's constructor type is narrower than the v3 JSON object it
  // accepts at runtime. Keep the assertion at this one decoded file boundary.
  const map = new SourceMapConsumer(JSON.parse(
    readFileSync(`${generatedPath}.map`, "utf8")
  ) as RawSourceMap);
  const original = map.originalPositionFor(
    generatedPoint(generated, generatedNeedle)
  );
  ok(original.source?.endsWith(`src/${modulePath}.hx`),
    `${profile} ${generatedNeedle} maps to its Haxe module`);
  strictEqual(
    original.line,
    sourceLine(haxe, haxeNeedle),
    `${profile} ${generatedNeedle} maps to its Haxe declaration`
  );
}

function expectHaxeFailure(
  arguments_: ReadonlyArray<string>,
  diagnostic: string,
  sourceNeedle: string
): void {
  const result = spawnSync("haxe", [...arguments_], {
    cwd: repositoryRoot,
    encoding: "utf8"
  });
  strictEqual(result.status, 1, `${diagnostic} fixture must fail`);
  const output = `${result.stdout}${result.stderr}`;
  ok(output.includes(diagnostic), `fixture reports ${diagnostic}`);
  ok(output.includes(sourceNeedle), `fixture reports authored source`);
}

/**
 * One `GTS-REACT-KEY-001` location in Haxe's classic diagnostic format,
 * `ListKeysNegative.hx:12: characters 5-7 : Warning : [GTS-REACT-KEY-001] ...`.
 * The start column is one-based and the end column is exclusive.
 */
type ListKeyLocation = {
  readonly line: number;
  readonly start: number;
  readonly end: number;
};

function listKeyLocations(output: string): ListKeyLocation[] {
  return [...output.matchAll(
    /ListKeysNegative\.hx:(\d+): characters (\d+)-(\d+) :[^\n]*\[GTS-REACT-KEY-001\]/g
  )].map((match) => ({
    line: Number(match[1]),
    start: Number(match[2]),
    end: Number(match[3])
  }));
}

function haxeResult(arguments_: ReadonlyArray<string>): {
  readonly status: number | null;
  readonly output: string;
} {
  const result = spawnSync("haxe", [...arguments_], {
    cwd: repositoryRoot,
    encoding: "utf8"
  });
  return {status: result.status, output: `${result.stdout}${result.stderr}`};
}

/**
 * Proves `GTS-REACT-KEY-001` (a list item without a key) in all severities.
 *
 * `ListKeysNegative.hx` marks every element or fragment that lacks a key with
 * a trailing `// expect <tag>` comment. The source is the expected answer:
 *
 * - the default severity, `warning`, must compile and warn exactly once for
 *   each marked line, with the reported range on the marked tag (or on the
 *   whole `<>...</>`);
 * - `error` must stop at the first marked item in both the classic and the
 *   TypeScript profile, and publish no output;
 * - `off` must compile without the diagnostic. React then renders every
 *   function that holds a marker and must print its own missing-key warning
 *   for each one, which shows that the compile-time rule matches React;
 * - an unknown severity must fail instead of being ignored.
 */
type ListKeyExpectation = {
  readonly line: number;
  readonly tag: string;
  readonly owner: string;
};

const listKeyBuild = "tests/react-hooks/build-list-keys-negative.hxml";

/** Reads the `// expect <tag>` markers of `ListKeysNegative.hx`, in order. */
function listKeyExpectations(lines: ReadonlyArray<string>): ListKeyExpectation[] {
  const expected: ListKeyExpectation[] = [];
  let owner = "";
  for (const [index, line] of lines.entries()) {
    const declaration = /public static function (\w+)/.exec(line);
    if (declaration !== null) owner = declaration[1];
    const marker = /\/\/ expect (\S+)$/.exec(line);
    if (marker !== null) expected.push({line: index + 1, tag: marker[1], owner});
  }
  ok(expected.length >= 15, "the negative list-key fixture marks its cases");
  return expected;
}

/**
 * Requires one `GTS-REACT-KEY-001` warning for each marked item of
 * `ListKeysNegative.hx`, and no other: a missing or a repeated report fails.
 * Each reported range must cover the marked tag, or the whole `<>...</>`.
 */
function assertWarnsEachMarkedItem(
  label: string,
  output: string,
  lines: ReadonlyArray<string>,
  expected: ReadonlyArray<ListKeyExpectation>
): void {
  const reported = listKeyLocations(output)
    .sort((left, right) => left.line - right.line);
  deepStrictEqual(reported.map((location) => location.line),
    expected.map((item) => item.line),
    `${label}: warnings name exactly the marked list items, once each:\n${output}`);
  for (const location of reported) {
    const item = expected.find((value) => value.line === location.line);
    ok(item !== undefined, `line ${location.line} is marked`);
    const text = lines[location.line - 1].slice(location.start - 1,
      location.end - 1);
    if (item.tag === "<>") {
      ok(text.startsWith("<>") && text.endsWith("</>"),
        `line ${location.line} points at the whole fragment, not ${text}`);
    } else {
      strictEqual(text, item.tag,
        `line ${location.line} points at the tag of the unkeyed item`);
    }
  }
  ok(output.includes("Warning"), "the warning severity reports warnings");
}

function assertListKeyDiagnostics(): void {
  const lines = source("src/react_hooks/ListKeysNegative.hx").split("\n");
  const expected = listKeyExpectations(lines);
  const build = listKeyBuild;
  const outputRoot = path.join(fixtureRoot, "out/list-keys-negative");

  rmSync(outputRoot, {recursive: true, force: true});
  // No define: `warning` is the default severity.
  const warned = haxeResult([build]);
  strictEqual(warned.status, 0,
    `list-key warnings must not stop the build:\n${warned.output}`);
  assertWarnsEachMarkedItem("the full React audit", warned.output, lines,
    expected);

  for (const profile of [
    [],
    [
      "-D", "genes.ts",
      "-D", "genes.ts.jsx_import_source=react",
      "-D", "genes.output=tests/react-hooks/out/list-keys-negative-ts/index.tsx"
    ]
  ]) {
    rmSync(outputRoot, {recursive: true, force: true});
    rmSync(path.join(fixtureRoot, "out/list-keys-negative-ts"),
      {recursive: true, force: true});
    const failed = haxeResult([build, "-D", "genes.react.list_keys=error",
      ...profile]);
    strictEqual(failed.status, 1,
      `-D genes.react.list_keys=error makes a list item without a key an error:\n${failed.output}`);
    const locations = listKeyLocations(failed.output);
    strictEqual(locations.length, 1,
      `the error names one list item:\n${failed.output}`);
    strictEqual(locations[0].line, expected[0].line,
      "the error names the first unkeyed item of the module");
    ok(failed.output.includes("key={item.id}")
      && failed.output.includes(
        "-D genes.react.list_keys selects how Genes reports this"),
    "the error says how to add a key and names the severity define");
    deepStrictEqual(files(outputRoot), [], "a failed check publishes no classic output");
    deepStrictEqual(files(path.join(fixtureRoot, "out/list-keys-negative-ts")), [],
      "a failed check publishes no TypeScript output");
  }

  rmSync(outputRoot, {recursive: true, force: true});
  const silent = haxeResult([build, "-D", "genes.react.list_keys=off"]);
  strictEqual(silent.status, 0, `the off severity compiles:\n${silent.output}`);
  ok(!silent.output.includes("GTS-REACT-KEY-001"),
    "the off severity reports nothing");
  const runtime = execFileSync("node",
    ["tests/react-hooks/list-keys-runtime.mjs", "negative"],
    {cwd: repositoryRoot, encoding: "utf8"});
  process.stdout.write(runtime);
  const warnedCases = /^cases: (.*)$/m.exec(runtime)?.[1].split(",").sort();
  deepStrictEqual(warnedCases,
    [...new Set(expected.map((item) => item.owner))].sort(),
    "React warns for exactly the functions that the compile-time rule reports");

  const invalid = haxeResult([build, "-D", "genes.react.list_keys=loud"]);
  strictEqual(invalid.status, 1, "an unknown list-key severity fails");
  ok(invalid.output.includes("genes.react.list_keys")
    && invalid.output.includes("warning, error, or off"),
  `the unknown severity names the accepted values:\n${invalid.output}`);
}

/**
 * The build of `ListKeysNegative.hx` without the full React audit, as
 * `build-without-react-audit.hxml` describes. `passes` adds the install
 * calls, for example `listKeyPass`.
 */
function buildWithoutAudit(output: string,
  ...passes: ReadonlyArray<string>): string[] {
  return [
    "tests/react-hooks/build-without-react-audit.hxml",
    "--main", "react_hooks.ListKeysNegative",
    "-js", `tests/react-hooks/out/${output}/index.js`,
    ...passes
  ];
}

/** Installs the standalone list-key pass. */
const listKeyPass = ["--macro", "genes.react.ReactListKeysMacro.install()"];

/** Installs the full React audit, as `extraParams.hxml` does. */
const fullReactAudit = ["--macro", "genes.react.ReactDiagnosticsMacro.install()"];

/**
 * Proves that a project can install the list-key check without the full
 * React audit, and that a project that installs both sees each item once.
 *
 * Why: `-D genes.react.list_keys` took effect only inside
 * `genes.react.ReactDiagnosticsMacro`, which `extraParams.hxml` installs as
 * one unit with the Hook and component rules. A framework that replaces those
 * rules with its own leaves the audit out. Its unkeyed lists then compiled
 * without a diagnostic, and even an unknown severity was accepted.
 *
 * What: `build-without-react-audit.hxml` installs Genes without the audit.
 *
 * - With no pass added, nothing reports `GTS-REACT-KEY-001`. This control
 *   shows that the build has no hidden check.
 * - With `genes.react.ReactListKeysMacro.install()` alone, the default
 *   severity warns once for each marked item, at the same span as the audit;
 *   `error` stops at the first item and publishes no output; `off` reports
 *   nothing; an unknown severity fails with `GTS-REACT-KEY-002`. The `Main`
 *   fixture, which renders every keyed list of `ListKeys`, compiles with
 *   `error`, so the pass reports no keyed list.
 * - With the audit and the pass, installed in either order, the default
 *   severity warns exactly once for each marked item, and `error` names only
 *   the first item.
 */
function assertStandaloneListKeyPass(): void {
  const lines = source("src/react_hooks/ListKeysNegative.hx").split("\n");
  const expected = listKeyExpectations(lines);

  const neither = haxeResult(buildWithoutAudit("list-keys-neither"));
  strictEqual(neither.status, 0, neither.output);
  ok(!neither.output.includes("GTS-REACT-KEY-001"),
    `without a list-key pass nothing checks list keys:\n${neither.output}`);

  const standalone = haxeResult(
    buildWithoutAudit("list-keys-pass", ...listKeyPass));
  strictEqual(standalone.status, 0,
    `list-key warnings of the standalone pass must not stop the build:\n${standalone.output}`);
  assertWarnsEachMarkedItem("the standalone list-key pass", standalone.output,
    lines, expected);

  const outputRoot = path.join(fixtureRoot, "out/list-keys-pass-error");
  rmSync(outputRoot, {recursive: true, force: true});
  const failed = haxeResult([
    ...buildWithoutAudit("list-keys-pass-error", ...listKeyPass),
    "-D", "genes.react.list_keys=error"
  ]);
  strictEqual(failed.status, 1,
    `the standalone pass makes an unkeyed item an error:\n${failed.output}`);
  deepStrictEqual(listKeyLocations(failed.output).map((item) => item.line),
    [expected[0].line],
    "the standalone pass stops at the first unkeyed item of the module");
  deepStrictEqual(files(outputRoot), [],
    "a failed standalone check publishes no output");

  const silent = haxeResult([
    ...buildWithoutAudit("list-keys-pass-off", ...listKeyPass),
    "-D", "genes.react.list_keys=off"
  ]);
  strictEqual(silent.status, 0, silent.output);
  ok(!silent.output.includes("GTS-REACT-KEY-001"),
    "the off severity turns the standalone pass off");

  const invalid = haxeResult([
    ...buildWithoutAudit("list-keys-pass-invalid", ...listKeyPass),
    "-D", "genes.react.list_keys=loud"
  ]);
  strictEqual(invalid.status, 1,
    "the standalone pass rejects an unknown severity");
  ok(invalid.output.includes("GTS-REACT-KEY-002")
    && invalid.output.includes("warning, error, or off"),
  `the standalone pass names the accepted values:\n${invalid.output}`);

  const keyed = haxeResult([
    "tests/react-hooks/build-without-react-audit.hxml",
    "--main", "react_hooks.Main",
    "-js", "tests/react-hooks/out/list-keys-pass-keyed/index.js",
    ...listKeyPass,
    "-D", "genes.react.list_keys=error"
  ]);
  strictEqual(keyed.status, 0,
    `the standalone pass accepts every keyed list:\n${keyed.output}`);

  for (const [label, passes] of [
    ["the audit, then the standalone pass", [...fullReactAudit, ...listKeyPass]],
    ["the standalone pass, then the audit", [...listKeyPass, ...fullReactAudit]]
  ] as const) {
    const both = haxeResult(buildWithoutAudit("list-keys-both", ...passes));
    strictEqual(both.status, 0, `${label}:\n${both.output}`);
    assertWarnsEachMarkedItem(label, both.output, lines, expected);
    const bothFailed = haxeResult([
      ...buildWithoutAudit("list-keys-both-error", ...passes),
      "-D", "genes.react.list_keys=error"
    ]);
    strictEqual(bothFailed.status, 1, `${label}:\n${bothFailed.output}`);
    deepStrictEqual(listKeyLocations(bothFailed.output).map((item) => item.line),
      [expected[0].line], `${label}: the error names the first item once`);
  }
}

/**
 * Proves that a Haxe compilation server reports the same list-key errors as
 * a cold build, for the full audit and for the standalone pass.
 *
 * Why: for a module that Haxe did not type again, the server hands the
 * after-typing passes the body that Haxe's analyzer already rewrote, with
 * list items moved into temporary locals. Checking that body found 16 of the
 * 17 unkeyed items. The check therefore reads only classes whose HXX markup
 * Haxe expanded in the current request.
 *
 * What: the first request types the module and warns for every marked item.
 * A second request without an edit types nothing, so it reports nothing
 * rather than a partial answer. A request with `-D genes.react.list_keys=error`
 * (a new define value, so Haxe types the module again) fails at the first
 * item, and so does the next request, because a failed module is typed again.
 */
async function assertListKeyWarmServer(
  build: ReadonlyArray<string>
): Promise<void> {
  const expected = listKeyExpectations(
    source("src/react_hooks/ListKeysNegative.hx").split("\n"));
  const server = await OwnedHaxeCompilerServer.start(repositoryRoot);
  server.installSignalCleanup();
  try {
    const request = async (label: string, defines: ReadonlyArray<string>) => {
      const result = await server.compile(
        [...build, ...defines.flatMap((define) => ["-D", define])],
        label, 180_000);
      return {code: result.code, output: `${result.stdout}${result.stderr}`};
    };
    const typed = await request("list keys: request that types the module",
      ["genes.react.list_keys=warning"]);
    strictEqual(typed.code, 0, typed.output);
    deepStrictEqual(listKeyLocations(typed.output).map((item) => item.line)
      .sort((left, right) => left - right),
    expected.map((item) => item.line),
    "the request that types the module warns for every marked item");
    const unchanged = await request("list keys: warm request without an edit",
      ["genes.react.list_keys=warning"]);
    strictEqual(unchanged.code, 0, unchanged.output);
    deepStrictEqual(listKeyLocations(unchanged.output), [],
      "a warm request does not check the rewritten body of an unchanged module");
    for (const label of ["first", "second"]) {
      const failed = await request(`list keys: ${label} warm error request`,
        ["genes.react.list_keys=error"]);
      strictEqual(failed.code, 1, failed.output);
      deepStrictEqual(listKeyLocations(failed.output).map((item) => item.line),
        [expected[0].line],
        `the ${label} warm error request fails at the first item, as cold`);
    }
  } finally {
    await server.stop();
  }
}

rmSync(path.join(fixtureRoot, "out"), {recursive: true, force: true});

const implementationProfiles = [
  "build-ts.hxml",
  "build-tsx.hxml",
  "build-classic.hxml",
  "build-classic-no-dts.hxml",
  "build-jsx.hxml"
] as const;
for (const profile of implementationProfiles) {
  run("haxe", [`tests/react-hooks/${profile}`]);
}
const firstTree = digestTree(path.join(fixtureRoot, "out"));
for (const profile of implementationProfiles) {
  run("haxe", [`tests/react-hooks/${profile}`]);
}
deepStrictEqual(
  digestTree(path.join(fixtureRoot, "out")),
  firstTree,
  "React Hook output is byte-deterministic across clean-equivalent rebuilds"
);
for (const outputRoot of [
  "out/ts/src-gen/react_hooks",
  "out/tsx/src-gen/react_hooks",
  "out/classic/react_hooks",
  "out/classic-no-dts/react_hooks",
  "out/jsx/react_hooks"
]) {
  for (const fixture of [
    "state-setter.js",
    "state-setter.d.ts",
    "state-constructor.js",
    "state-constructor.d.ts",
    "state-native.d.ts"
  ])
    copyFileSync(path.join(fixtureRoot, "resources", fixture),
      path.join(fixtureRoot, outputRoot, fixture));
}
runGeneratedTypeScriptMatrix("tests/react-hooks/tsconfig.json", {emit: false});
runGeneratedTypeScriptMatrix("tests/react-hooks/tsconfig.tsx.json", {
  emit: false
});
const projection = source("out/ts/src-gen/react_hooks/Main.ts");
ok(projection.includes(
  "const [state, setState] = useState<number>(initial)"
), "a closed semantic State local emits as one native React destructure");
run(path.join(repositoryRoot, "node_modules/.bin/eslint"), [
  "--config",
  "tests/react-hooks/eslint.config.mjs",
  "tests/react-hooks/out/classic",
  "tests/react-hooks/out/jsx"
]);

const typed = source("out/ts/src-gen/react_hooks/Main.ts");
ok(typed.includes(
  'import {createContext, useState, useContext, useRef, useMemo, useCallback, useOptimistic, useEffect} from "react"'
),
  "TypeScript imports the canonical React Hook identities directly");
ok(typed.includes("function useCounter(initial: number): CounterView"),
  "custom Hook body is one analyzer-visible module function");
ok(typed.includes("function Counter(props: CounterProps): JSX.Element"),
  "component body is one analyzer-visible module function");
ok(typed.includes(
  "const state: UseStateResult<number> = useState<number>(initial)"
), "semantic state keeps its exact local value type on React's native tuple");
ok(typed.includes("return useState<string[]>([])"),
  "empty-array state retains its Haxe-selected element type");
ok(typed.includes("state[1](function (previous: number)"),
  "whole-State fallback still lowers through React's tuple dispatcher");
ok(typed.includes("const [state] = useState<number>(initial)")
  && typed.includes("const current: number = state"),
  "computed state dependency receives one typed render-local snapshot");
ok(typed.includes("const currentLabel: string = label.toUpperCase()"),
  "effectful computed dependency is evaluated once before useMemo");
strictEqual(
  typed.match(/label\.toUpperCase\(\)/g)?.length,
  1,
  "computed dependency expression occurs exactly once"
);
ok(typed.includes(
  "}, [current, currentLabel, currentEnabled])"
), "memo callback and dependency array share the same snapshot identities");
ok(!typed.includes("new State") && !typed.includes("new Optimistic"),
  "semantic views allocate no wrapper objects");
ok(typed.includes(
  "declare static CounterLabel: import('react').Context<string>"
) && typed.includes(
  'Main_Fields_.CounterLabel = createContext("Counter")'
), "context creation retains its exact React value type");
ok(typed.includes(
  "const button = useRef<HTMLButtonElement | null>(null)"
),
  "nullable ref initialization retains its selected element type");
ok(typed.includes("return function ()"),
  "cleanup-returning effects preserve React's native cleanup callback");
const manyDepsStart = typed.indexOf("export function useManyEffectDeps(");
const manyDepsEnd = typed.indexOf("export function Counter(", manyDepsStart);
const manyDepsBody = manyDepsStart >= 0 && manyDepsEnd > manyDepsStart
  ? typed.slice(manyDepsStart, manyDepsEnd)
  : "";
ok(manyDepsBody.includes(
  "}, [d0, d1, d2, d3, d4, d5, d6, d7, d8, d9, d10, d11, d12, d13, d14, d15, d16, d17, d18, d19])"
) && !manyDepsBody.includes("Register.unsafeCast<"),
  "20-argument React.deps(...) chain lowers in linear time to a plain TS dependency array without unsafeCast");

const typeOnly = source(
  "out/ts/src-gen/react_hooks/TypeOnlyComponent.ts"
);
ok(typeOnly.startsWith('import type {JSX} from "react"'),
  "moved type-only component signature retains the JSX namespace import");
ok(typeOnly.includes(
  "function Identity(props: TypeOnlyComponentProps): JSX.Element"
), "component without HXX still keeps its exact source signature");
ok(typeOnly.includes(
  "function OptionalIdentity(props: TypeOnlyComponentProps): JSX.Element | null"
), "nullable component result keeps the exact render-nothing contract");

const gutenberg = source(
  "out/ts/src-gen/react_hooks/GutenbergBlock.ts"
);
ok(gutenberg.includes(
  "function BlockEdit(props: BlockEditProps): JSX.Element"
), "Gutenberg-shaped consumer uses the same analyzer-visible component contract");
ok(gutenberg.includes(
  "const [selected, setSelected] = useState<boolean>(false)"
),
  "Gutenberg-shaped consumer emits native React state bindings");
ok(!gutenberg.includes("UseStateResult"),
  "a projected-only module retains no phantom State type import");

const projectionCases = source(
  "out/ts/src-gen/react_hooks/StateProjectionCases.ts"
);
for (const binding of [
  "const [nullable, setNullable] = useState<string | null>(initial)",
  "const [record, setRecord] = useState<ProjectionRecord>(initialRecord)",
  "const [mode, setMode] = useState<ProjectionMode>(ProjectionMode.Idle)",
  "const [state, setState] = useState<string>(function ()",
  "const [, setState] = useState<number>(initial)",
  "const [state, setState] = useState<number>(initial)",
  "const [later, setLater] = useState<number>(initial + 2)"
]) {
  ok(projectionCases.includes(binding),
    `projected state emits ${binding}`);
}
ok(projectionCases.includes(
  "const [state, setState] = useState<Animal>(function ()"
) && projectionCases.includes("setState(dog)"),
"projection reuses the wider destination-selected state type");
ok(projectionCases.includes(
  "useState<Choice<number, string>>(Choice.Left<number, string>(1))"
), "projection reuses the fully closed generic-enum witness");
ok(projectionCases.includes(
  "return function (setState1: ((arg0: number) => void))"
) && projectionCases.includes("setState(initial + 1)")
  && projectionCases.includes("setState1(initial + 2)"),
"a nested parameter cannot shadow the captured synthetic dispatcher");
ok(projectionCases.includes(
  "return function (setState1: ((arg0: number) => void))"
) && projectionCases.includes("setState(initial + 3)")
  && projectionCases.includes("setState1(initial + 4)"),
"every intervening closure reserves a descendant-captured dispatcher");
ok(projectionCases.includes(
  "const setState1: number = initial + 1"
) && projectionCases.includes("setState(setState1)"),
"a case-local binding cannot shadow the dispatcher captured in that case");
ok(projectionCases.includes(
  "const setState1: number = initial + 1;\n\tconst [state, setState] = useState<number>(initial);\n\tsetState(setState1)"
), "a nearby authored local and synthetic dispatcher stay distinct");
const projectionImportCollision = source(
  "out/ts/src-gen/react_hooks/StateProjectionImportCollision.ts"
);
ok(projectionImportCollision.includes(
  "const [, setState_1] = useState<number>(initial)"
) && projectionImportCollision.includes("setState_1(initial + 1)")
  && projectionImportCollision.includes("setState(function ()"),
"a projected dispatcher cannot shadow a referenced ESM import binding");
const projectionModuleCollision = source(
  "out/ts/src-gen/react_hooks/StateProjectionModuleBindingCollision.ts"
);
ok(projectionModuleCollision.includes(
  "const [, setState_1] = useState<number>(initial)"
) && projectionModuleCollision.includes("setState_1(initial + 1)")
  && projectionModuleCollision.includes("setState(function ()"),
"a projected dispatcher cannot shadow a descendant same-module binding");
const projectionConstructorCollision = source(
  "out/ts/src-gen/react_hooks/StateProjectionConstructorCollision.ts"
);
ok(projectionConstructorCollision.includes(
  "const [, setState_1] = useState<number>(initial)"
) && projectionConstructorCollision.includes("setState_1(initial + 1)")
  && projectionConstructorCollision.includes("new setState()"),
"a projected dispatcher cannot shadow an imported constructor binding");
const projectionNativeCollision = source(
  "out/ts/src-gen/react_hooks/StateProjectionNativeCollision.ts"
);
ok(projectionNativeCollision.includes(
  "const [, setState_1] = useState<number>(initial)"
) && projectionNativeCollision.includes("setState_1(initial + 1)")
  && projectionNativeCollision.includes("new setState()"),
"a projected dispatcher cannot shadow a direct host-global constructor");
ok(projectionCases.includes(
  "StateRuntime_Fields_.replaceCallable<Value>(setState, replacement)"
) && projectionCases.includes(
  "StateRuntime_Fields_.replaceCallable<(() => void)>(setState, next)"
), "generic and callable state preserve constant-updater replacement semantics");
// React's own `SetStateAction<T>` lets TypeScript infer `T` from the updater
// member when `T` is a function, so a projected dispatcher must name `T`.
// Strict tsc on this output above is the failing check without the argument.
const callableReplacement = source(
  "out/ts/src-gen/react_hooks/CallableStateReplacement.ts"
);
ok(callableReplacement.includes(
  "const [formatter, setFormatter] = useState<LabelFormatter>(function ()"
) && callableReplacement.includes(
  "StateRuntime_Fields_.replaceCallable<LabelFormatter>(setFormatter, next)"
), "function-valued state replacement names the stored function type");
ok(callableReplacement.includes(
  "StateRuntime_Fields_.replaceCallable<LabelFormatter | null>(setFormatter, next)"
), "nullable function-valued state replacement names the nullable type");
ok(callableReplacement.includes(
  "StateRuntime_Fields_.replaceCallable<LabelFormatter>(formatter[1], replacement)"
) && callableReplacement.includes(
  "StateRuntime_Fields_.replaceCallable<LabelFormatter>(state[1], next)"
), "function-valued whole-State fallback replacement names the stored function type");
ok(callableReplacement.includes(
  "StateRuntime_Fields_.replaceCallable<LabelFormatter | null>(formatter[1], replacement)"
) && callableReplacement.includes(
  "StateRuntime_Fields_.replaceCallable<LabelFormatter | null>(formatter[1], null)"
) && callableReplacement.includes(
  "StateRuntime_Fields_.replaceCallable<LabelFormatter | null>(state[1], next)"
) && callableReplacement.includes(
  "StateRuntime_Fields_.replaceCallable<LabelFormatter | null>(state[1], null)"
), "nullable function-valued whole-State fallback replacement names the nullable type");
const callableFallbackHelper = source(
  "out/ts/src-gen/react_hooks/CallableStateFallbackHelper.ts"
);
ok(callableFallbackHelper.includes(
  'import type {OptionalFormatterHolder, LabelFormatter} from "./CallableStateReplacement.js"'
), "standalone whole-State fallback helper imports LabelFormatter for replaceCallable");
ok(callableFallbackHelper.includes(
  "StateRuntime_Fields_.replaceCallable<LabelFormatter | null>(this1[1], next)"
) && callableFallbackHelper.includes(
  "StateRuntime_Fields_.replaceCallable<Value | null>(state[1], next)"
), "standalone whole-State fallback helper names explicit State types on state[1]");
const classicCallableReplacement = source(
  "out/classic/react_hooks/CallableStateReplacement.js"
);
ok(classicCallableReplacement.includes(
  "StateRuntime_Fields_.replaceCallable(setFormatter, next)"
) && classicCallableReplacement.includes(
  "StateRuntime_Fields_.replaceCallable(formatter[1], replacement)"
) && classicCallableReplacement.includes(
  "StateRuntime_Fields_.replaceCallable(state[1], next)"
) && !classicCallableReplacement.includes("replaceCallable<"),
"classic JavaScript keeps the same call without type syntax");
strictEqual(
  projectionCases.match(
    /StateProjectionCases_Fields_\.makeCallback\(seed\)/g
  )?.length,
  1,
  "effectful callable replacement is evaluated exactly once"
);
ok(!projectionCases.includes("UseStateResult"),
  "fully projected positive cases retain no wrapper annotation or import");

const projectionFallbacks = source(
  "out/ts/src-gen/react_hooks/StateProjectionFallbacks.ts"
);
for (const local of [
  "aliasedState",
  "passedState",
  "storedState",
  "castState",
  "identityState",
  "reflectedState",
  "dynamicState",
  "tupleState",
  "opaqueState",
  "opaqueDispatcherState",
  "opaqueValueState",
  "opaqueDescendantState",
  "opaqueInitializerState"
]) {
  ok(projectionFallbacks.includes(
    `const ${local}: UseStateResult<number> = useState<number>(`
  ), `${local} keeps the honest State fallback`);
}
ok(projectionFallbacks.includes(
  "const [siblingState] = useState<number>(initial)"
), "raw syntax in a sibling function does not disable safe projection");
ok(projectionFallbacks.includes(
  "const state: UseStateResult<number> = useCustomState(initial)"
), "a custom State-returning Hook cannot forge compiler-owned provenance");
strictEqual(projectionFallbacks.match(/const \[/g)?.length, 1,
  "only the independent non-opaque sibling State projects");

const stateInitialization = source(
  "out/ts/src-gen/react_hooks/StateInitialization.ts"
);
ok(stateInitialization.includes(
  'import type {Animal, Cat, Dog} from "./StateInitializationTypes.js"'
), "state witness types are allocated before TypeScript emission");
ok(stateInitialization.includes(
  "useState<Animal>(makeCat())"
), "eager state uses the exact wider local type");
ok(stateInitialization.includes(
  "useState<Animal>(function ()"
), "lazy state uses the same exact wider local type");
ok(
  /function useAliasedAnimal[\s\S]*?useState<Animal>\(function \(\)/
    .test(stateInitialization),
  "a transparent State typedef keeps the exact underlying value type"
);
ok(stateInitialization.includes(
  "useState<Cat>(cat)"
), "an unannotated state remains narrow");
ok(stateInitialization.includes(
  "useState<Choice<number, string>>(Choice.Left<number, string>(1))"
), "generic enum state closes every parameter after local typing");
strictEqual(
  stateInitialization.match(/makeCat\(\)/g)?.length,
  3,
  "each eager, lazy, and aliased initializer remains single-evaluation"
);

const stateInitializationTsx = source(
  "out/tsx/src-gen/react_hooks/StateInitialization.tsx"
);
for (const expected of [
  "useState<Animal>(makeCat())",
  "useState<Animal>(function ()",
  "useState<Cat>(cat)",
  "useState<Choice<number, string>>(Choice.Left<number, string>(1))"
]) {
  ok(stateInitializationTsx.includes(expected),
    `TSX state initialization retains ${expected}`);
}
ok(
  /function useAliasedAnimal[\s\S]*?useState<Animal>\(function \(\)/
    .test(stateInitializationTsx),
  "TSX resolves the transparent State typedef before writing its witness"
);

const classic = source("out/classic/react_hooks/Main.js");
ok(classic.includes(
  'import {createContext, useState, useContext, useRef, useMemo, useCallback, useOptimistic, useEffect} from "react"'
), "classic output imports the same canonical React identities");
ok(classic.includes("function useCounter(initial)"),
  "classic output retains the analyzer-visible custom Hook");
ok(classic.includes("function Counter(props)"),
  "classic output retains the analyzer-visible component");
ok(classic.includes("const [state] = useState(initial)")
  && classic.includes("const current = state"),
  "classic output preserves the computed state snapshot");
ok(classic.includes("const currentLabel = label.toUpperCase()"),
  "classic output evaluates the computed dependency exactly once");
strictEqual(
  classic.match(/label\.toUpperCase\(\)/g)?.length,
  1,
  "classic computed dependency expression occurs exactly once"
);
ok(classic.includes(
  "}, [current, currentLabel, currentEnabled])"
), "classic callback and dependency array share snapshot identities");
const classicProjectionCases = source(
  "out/classic/react_hooks/StateProjectionCases.js"
);
ok(classicProjectionCases.includes(
  "const [, setState] = useState(initial)"
) && classicProjectionCases.includes(
  "const [state, setState] = useState(initial)"
) && classicProjectionCases.includes(
  "const setState1 = initial + 1"
), "classic JavaScript consumes the same projection and name plan");
const classicProjectionNativeCollision = source(
  "out/classic/react_hooks/StateProjectionNativeCollision.js"
);
ok(classicProjectionNativeCollision.includes(
  "const [, setState_1] = useState(initial)"
) && classicProjectionNativeCollision.includes("new setState()"),
"classic JavaScript protects a direct host-global constructor");
const classicProjectionFallbacks = source(
  "out/classic/react_hooks/StateProjectionFallbacks.js"
);
ok(classicProjectionFallbacks.includes("opaqueDispatcherState[1]")
  && classicProjectionFallbacks.includes("opaqueValueState[0]")
  && classicProjectionFallbacks.includes("opaqueDescendantState[0]")
  && classicProjectionFallbacks.includes("opaqueInitializerState[0]")
  && classicProjectionFallbacks.includes(
    "const [siblingState] = useState(initial)"
  ), "classic JavaScript preserves the same lexical opaque boundary");
const classicNoDtsProjectionCases = source(
  "out/classic-no-dts/react_hooks/StateProjectionCases.js"
);
ok(classicNoDtsProjectionCases.includes(
  "const [, setState] = useState(initial)"
) && classicNoDtsProjectionCases.includes(
  "const [state, setState] = useState(initial)"
), "classic projection does not depend on declaration generation");
const tsxProjectionCases = source(
  "out/tsx/src-gen/react_hooks/StateProjectionCases.tsx"
);
const jsxProjectionCases = source(
  "out/jsx/react_hooks/StateProjectionCases.jsx"
);
for (const [profile, generated] of [
  ["TSX", tsxProjectionCases],
  ["JSX", jsxProjectionCases]
] as const) {
  const generic = profile === "TSX" ? "<string>" : "";
  const setterGeneric = profile === "TSX" ? "<number>" : "";
  ok(generated.includes(
    `const [state, setState] = useState${generic}(function ()`
  ),
    `${profile} source profile consumes the same state projection`);
  ok(generated.includes(
    `const [, setState] = useState${setterGeneric}(initial)`
  ),
    `${profile} source profile preserves setter-only destructuring`);
  const outputRoot = profile === "TSX" ? "tsx/src-gen" : "jsx";
  const extension = profile === "TSX" ? "tsx" : "jsx";
  const fallback = source(
    `out/${outputRoot}/react_hooks/StateProjectionFallbacks.${extension}`
  );
  ok(fallback.includes("opaqueDispatcherState[1]")
    && fallback.includes("opaqueValueState[0]")
    && fallback.includes("opaqueDescendantState[0]")
    && fallback.includes("opaqueInitializerState[0]")
    && fallback.includes(
      `const [siblingState] = useState${setterGeneric}(initial)`
    ), `${profile} source profile preserves the same lexical opaque boundary`);
}
for (const [directory, extension] of [["ts/src-gen", "ts"], ["tsx/src-gen", "tsx"]]) {
  const enumState = source(`out/${directory}/react_hooks/EnumState.${extension}`);
  ok(enumState.includes('useState<"canvas" | "document">'), "enum state retains the pre-DCE domain");
  ok(enumState.includes('const mode: "canvas" | "document" = state'), "projected state reads retain the same domain");
  ok(enumState.includes("let label: string = state"), "mutable string locals stay broad");
}
// useId, useSyncExternalStore, useActionState, and Suspense (Signup.hx).
// React's own declarations are the type oracle: the strict TypeScript matrix
// above checks every call and the named ActionState positions against them.
for (const [profile, extension, typed] of [
  ["ts/src-gen", "ts", true],
  ["tsx/src-gen", "tsx", true],
  ["classic", "js", false],
  ["jsx", "jsx", false]
] as const) {
  const signup = source(`out/${profile}/react_hooks/Signup.${extension}`);
  // DependencyPlan keeps typed declaration/expression first-encounter order
  // within one coalesced module request: namedBoundary (Suspense) precedes
  // useVisitorCount (useSyncExternalStore), useInstantSignup (useActionState),
  // and SignupForm (useId).
  ok(signup.includes(
    'import {Suspense, useSyncExternalStore, useActionState, useId} from "react"'
  ), `${profile} imports the four React items directly in first-encounter order`);
  strictEqual(
    signup.match(/^import \{[^}]+\} from "react"$/gm)?.length,
    1,
    `${profile} coalesces the four React named bindings into one import`
  );
  ok(!signup.includes("ReactHookBindings"),
    `${profile} emits no internal ReactHookBindings import`);
  ok(signup.includes(
    "useSyncExternalStore(Signup_Fields_.subscribeVisitors, " +
      "Signup_Fields_.readVisitors, Signup_Fields_.readServerVisitors)"
  ), `${profile} passes the server snapshot when the author gives one`);
  ok(signup.includes(
    "useSyncExternalStore(Signup_Fields_.subscribeVisitors, " +
      "Signup_Fields_.readVisitors);"
  ), `${profile} leaves out an omitted server snapshot instead of passing null`);
  ok(signup.includes("useActionState(Signup_Fields_.acceptSignup, initial);"),
    `${profile} leaves out an omitted permalink`);
  ok(signup.includes(
    'useActionState(Signup_Fields_.acceptSignupLater, ' +
      '{"accepted": 0, "message": props.greeting}, "/signup")'
  ), `${profile} passes a given permalink`);
  ok(signup.includes(typed
    ? "const emailId: string = useId()"
    : "const emailId = useId()"), `${profile} calls useId directly`);
  ok(!signup.includes("new ActionState")
    && !signup.includes("readVisitors, null")
    && !signup.includes("initial, null"),
  `${profile} creates no ActionState wrapper and passes no null argument`);
  if (typed) {
    ok(signup.includes(
      "const signup: UseActionStateResult<SignupResult, FormData> = useActionState("
    ), `${profile} keeps React's positional result type`);
    ok(!/\b(?:any|unknown)\b/.test(signup),
      `${profile} Signup output introduces no broad type`);
  }
}
const signupTsx = source("out/tsx/src-gen/react_hooks/Signup.tsx");
ok(signupTsx.includes("namedBoundary(label: string | undefined)")
  && signupTsx.includes("<Suspense name={label} />"),
"Suspense accepts an explicitly undefined name without widening to null");
ok(signupTsx.includes(
  '<form action={signup[1]}><label htmlFor={emailId}>Email</label>' +
    '<input id={emailId} name="email" /><button disabled={signup[2]}>Join</button>' +
    "<p>{signup[0].message}, {visitors} visitors</p></form>"
), "ActionState dispatch, pending, and state read positions 1, 2, and 0");
ok(signupTsx.includes(
  '<Suspense fallback={<p>Loading the signup form</p>} name="signup">' +
    "<SignupForm greeting={props.greeting} />{props.children}</Suspense>"
), "Suspense emits as React's own component with its checked props");
ok(source("out/ts/src-gen/genes/react/UseActionStateResult.ts").includes(
  "export type UseActionStateResult<State, Payload> = " +
    "[State, Dispatch<Payload>, boolean]"
), "the useActionState result type is React's three-element tuple");
ok(source("out/classic/genes/react/Suspense.d.ts").includes(
  "export type SuspenseProps = import('react').SuspenseProps"
), "classic declarations name React's own SuspenseProps");
run("node", ["tests/react-hooks/runtime.mjs"]);
// Every profile above compiled ListKeys with -D genes.react.list_keys=error
// (see the profile hxml files), so its keyed lists and single children
// raised no diagnostic.
// React now confirms that it sees no missing key in them either.
run("node", ["tests/react-hooks/list-keys-runtime.mjs", "positive"]);
ok(!/\b(?:Dynamic|untyped|any|unknown)\b/.test(typed),
  "typed implementation introduces no broad boundary type");

for (const profile of ["classic", "jsx"]) {
  const extension = profile === "classic" ? "js" : "jsx";
  const stateSource = source(
    `out/${profile}/react_hooks/StateInitialization.${extension}`
  );
  ok(stateSource.includes("useState(makeCat())")
    && stateSource.includes("useState(function ()")
    && stateSource.includes("useState(cat)")
    && stateSource.includes("useState(Choice.Left(1))"),
  `${profile} erases state type witnesses`);
  ok(!stateSource.includes("useState<"),
    `${profile} contains no TypeScript call syntax`);
  strictEqual(
    stateSource.match(/makeCat\(\)/g)?.length,
    3,
    `${profile} preserves single initializer evaluation`
  );
}

for (const profile of [
  "ts/src-gen",
  "tsx/src-gen",
  "classic",
  "jsx"
] as const) {
  const mainMap = path.join(fixtureRoot, "out", profile,
    "react_hooks/Main." + ({
      "ts/src-gen": "ts.map",
      "tsx/src-gen": "tsx.map",
      "classic": "js.map",
      "jsx": "jsx.map"
    }[profile]));
  ok(existsSync(mainMap), `${profile} emits a source map`);
}
for (const profile of ["ts/src-gen", "classic"] as const) {
  assertMappedFunction(
    profile,
    "react_hooks/Main",
    "function useCounter",
    "function useCounter"
  );
  assertMappedFunction(
    profile,
    "react_hooks/Main",
    "function Counter",
    "function Counter"
  );
  assertMappedFunction(
    profile,
    "react_hooks/Main",
    "function useComputedSummary",
    "function useComputedSummary"
  );
  assertMappedFunction(
    profile,
    "react_hooks/GutenbergBlock",
    "function BlockEdit",
    "function BlockEdit"
  );
  assertMappedFunction(
    profile,
    "react_hooks/TypeOnlyComponent",
    "function Identity",
    "function Identity"
  );
  assertMappedFunction(
    profile,
    "react_hooks/TypeOnlyComponent",
    "function OptionalIdentity",
    "function OptionalIdentity"
  );
  assertMappedFunction(
    profile,
    "react_hooks/Signup",
    "function SignupForm",
    "function SignupForm"
  );
}
for (const profile of [
  "ts/src-gen",
  "tsx/src-gen",
  "classic",
  "jsx"
] as const) {
  const generic = profile === "ts/src-gen" || profile === "tsx/src-gen"
    ? "<string>"
    : "";
  assertMappedFunction(
    profile,
    "react_hooks/StateProjectionCases",
    `const [state, setState] = useState${generic}(function ()`,
    "final state = useStateLazy(() -> seed.toUpperCase())"
  );
}

expectHaxeFailure(
  ["tests/react-hooks/build-negative.hxml"],
  "GTS-REACT-STATE-001",
  "CallableState.hx"
);
expectHaxeFailure(
  ["tests/react-hooks/build-effect-negative.hxml"],
  "GTS-REACT-EFFECT-001",
  "EffectNegative.hx"
);
expectHaxeFailure(
  ["tests/react-hooks/build-placement-negative.hxml"],
  "GTS-REACT-HOOK-002",
  "HookPlacementNegative.hx"
);
for (const define of [
  undefined,
  "react_memo_snapshot_arity",
  "react_memo_snapshot_named",
  "react_memo_snapshot_rest",
  "react_memo_snapshot_type"
]) {
  expectHaxeFailure(
    [
      "tests/react-hooks/build-memo-snapshot-negative.hxml",
      ...(define === undefined ? [] : ["-D", define])
    ],
    "GTS-REACT-DEPS-002",
    "MemoSnapshotNegative.hx"
  );
}
for (const define of [
  "react_hook_loop",
  "react_hook_nested",
  "react_hook_protected",
  "react_hook_after_return"
]) {
  expectHaxeFailure(
    [
      "tests/react-hooks/build-placement-negative.hxml",
      "-D",
      define
    ],
    "GTS-REACT-HOOK-002",
    "HookPlacementNegative.hx"
  );
}
expectHaxeFailure(
  [
    "tests/react-hooks/build-placement-negative.hxml",
    "-D",
    "react_hook_outside"
  ],
  "GTS-REACT-HOOK-001",
  "HookPlacementNegative.hx"
);

for (const [define, diagnostic] of [
  ["react_component_second_argument", "GTS-REACT-COMPONENT-SIGNATURE-007"],
  ["react_component_wrong_return", "GTS-REACT-COMPONENT-SIGNATURE-008"],
  ["react_component_rest_argument", "GTS-REACT-COMPONENT-SIGNATURE-009"],
  ["react_component_value_field", "GTS-REACT-COMPONENT-SIGNATURE-010"],
  ["react_component_lowercase", "GTS-REACT-METADATA-005"],
  ["react_component_duplicate_module_marker", "GTS-REACT-ANALYZER-006"],
  ["react_component_overload", "GENES-MODULE-FUNCTION-OVERLOAD-009"]
] as const) {
  expectHaxeFailure(
    [
      "tests/react-hooks/build-component-signature-negative.hxml",
      "-D",
      define
    ],
    diagnostic,
    "ComponentSignatureNegative.hx"
  );
}

/**
 * Verifies genes-qfj0: derived `@:genes.moduleFunction` metadata added by
 * `ReactAnalyzerFunctionMacro` uses Haxe's empty position so warm-server
 * editor hover requests inside `@:genes.reactHook` and `@:genes.reactComponent`
 * bodies never match the synthetic binding-name literal, while real locals
 * still answer and `GENES-MODULE-FUNCTION-COLLISION-005` still points at the
 * Hook's authored source line.
 */
async function assertDerivedModuleFunctionHoverAndCollision(): Promise<void> {
  const tempRoot = mkdtempSync(path.join(os.tmpdir(), "genes-react-hover-"));
  try {
    const srcDir = path.join(tempRoot, "src/gaps");
    mkdirSync(srcDir, {recursive: true});
    const hoverSource = [
      "package gaps;",
      "",
      "import genes.react.React.useState;",
      "import genes.react.Element;",
      "",
      "@:genes.reactHook",
      "function useCounter(initial: Int): Int {",
      "  final count = useState(initial);",
      "  return count.value;",
      "}",
      "",
      "@:genes.reactComponent",
      "function CounterView(props: {final label: String;}): Element {",
      "  final text = props.label;",
      "  return cast text;",
      "}",
      "",
      "class HookHover {",
      "  static function main() {",
      "    trace(useCounter);",
      "    trace(CounterView);",
      "  }",
      "}",
      ""
    ].join("\n");
    const hoverFile = path.join(srcDir, "HookHover.hx");
    writeFileSync(hoverFile, hoverSource, "utf8");

    const collisionSource = [
      "package gaps;",
      "",
      "import genes.react.React.useState;",
      "",
      "final useCounter = 1;",
      "",
      "class HookHolder {",
      "  @:genes.reactHook",
      "  public static function useCounter(initial: Int): Int {",
      "    final count = useState(initial);",
      "    return count.value;",
      "  }",
      "}",
      "",
      "class HookCollision {",
      "  static function main() {",
      "    trace(useCounter);",
      "    trace(HookHolder.useCounter);",
      "  }",
      "}",
      ""
    ].join("\n");
    const collisionFile = path.join(srcDir, "HookCollision.hx");
    writeFileSync(collisionFile, collisionSource, "utf8");

    const baseArgs = [
      "-lib", "genes-ts",
      "-cp", path.join(tempRoot, "src"),
      "-main", "gaps.HookHover",
      "-js", path.join(tempRoot, "out/index.tsx"),
      "-D", "genes.ts",
      "-D", "genes.ts.no_extension",
      "--macro", "genes.react.ReactDiagnosticsMacro.install()",
      "--no-output"
    ];

    const server = await OwnedHaxeCompilerServer.start(repositoryRoot);
    server.installSignalCleanup();
    try {
      const warmup = await server.compile(baseArgs,
        "genes-qfj0 warmup", 180_000, repositoryRoot);
      strictEqual(warmup.code, 0, `${warmup.stdout}\n${warmup.stderr}`);

      const hoverAt = async (offset: number, label: string) => {
        const payload = JSON.stringify({
          jsonrpc: "2.0",
          id: 1,
          method: "display/hover",
          params: {file: hoverFile, offset}
        });
        const response = await server.compile(
          [...baseArgs, "--display", payload],
          `genes-qfj0 ${label}`, 180_000, repositoryRoot);
        const combined = `${response.stdout}${response.stderr}`.trim();
        const parsed = JSON.parse(combined) as {
          result?: {
            result?: {
              item?: {kind?: string; args?: {name?: string}};
            } | null;
          };
        };
        return parsed.result?.result ?? null;
      };

      // Semicolon after `useState(initial)` inside `@:genes.reactHook`.
      const hookSemicolon = hoverSource.indexOf("useState(initial);")
        + "useState(initial)".length;
      strictEqual(
        await hoverAt(hookSemicolon, "hook empty hover"),
        null,
        "warm hover at semicolon inside @:genes.reactHook must not answer synthetic Literal"
      );

      // Local `count` inside `return count.value;`.
      const hookCount = hoverSource.indexOf("return count.value;")
        + "return ".length;
      const countHover = await hoverAt(hookCount, "hook local hover");
      ok(countHover !== null, "warm hover on local `count` must answer");
      strictEqual(countHover.item?.kind, "Local");
      strictEqual(countHover.item?.args?.name, "count");

      // Semicolon after `props.label` inside `@:genes.reactComponent`.
      const compSemicolon = hoverSource.indexOf("props.label;")
        + "props.label".length;
      strictEqual(
        await hoverAt(compSemicolon, "component empty hover"),
        null,
        "warm hover at semicolon inside @:genes.reactComponent must not answer synthetic Literal"
      );

      // Local `text` inside `return cast text;`.
      const compText = hoverSource.indexOf("return cast text;")
        + "return cast ".length;
      const textHover = await hoverAt(compText, "component local hover");
      ok(textHover !== null, "warm hover on local `text` must answer");
      strictEqual(textHover.item?.kind, "Local");
      strictEqual(textHover.item?.args?.name, "text");
    } finally {
      await server.stop();
    }

    // Collision diagnostic must still report the Hook's source line, not `?:1:`.
    const collisionResult = spawnSync("haxe", [
      "-lib", "genes-ts",
      "-cp", path.join(tempRoot, "src"),
      "-main", "gaps.HookCollision",
      "-js", path.join(tempRoot, "out-collision/index.tsx"),
      "-D", "genes.ts",
      "-D", "genes.ts.no_extension",
      "--macro", "genes.react.ReactDiagnosticsMacro.install()"
    ], {cwd: repositoryRoot, encoding: "utf8"});
    const collisionOutput = `${collisionResult.stdout}${collisionResult.stderr}`;
    strictEqual(collisionResult.status, 1,
      `Hook collision fixture must fail\n${collisionOutput}`);
    ok(collisionOutput.includes("GENES-MODULE-FUNCTION-COLLISION-005"),
      `Hook collision must report GENES-MODULE-FUNCTION-COLLISION-005\n${collisionOutput}`);
    const expectedLine = collisionSource.split("\n").findIndex(
      (line) => line.includes("public static function useCounter(")) + 1;
    ok(collisionOutput.includes(`HookCollision.hx:${expectedLine}:`),
      `Hook collision must point at HookCollision.hx:${expectedLine}\n${collisionOutput}`);
  } finally {
    rmSync(tempRoot, {recursive: true, force: true});
  }
}

assertListKeyDiagnostics();
assertStandaloneListKeyPass();
await assertListKeyWarmServer([listKeyBuild]);
await assertListKeyWarmServer(
  buildWithoutAudit("list-keys-pass-warm", ...listKeyPass));
await assertDerivedModuleFunctionHoverAndCollision();

for (const [define, diagnostic, label] of [
  [undefined, "GTS-REACT-HOOK-002", "genes.react.React.useId"],
  ["react_signup_store_outside", "GTS-REACT-HOOK-001",
    "genes.react.React.useSyncExternalStore"],
  ["react_signup_action_conditional", "GTS-REACT-HOOK-002",
    "genes.react.React.useActionState"],
  ["react_signup_action_state_type", "String should be react_hooks.SignupResult",
    "useActionState"],
  ["react_signup_suspense_unknown", "GTS-HXX-PROP-001", "`timeoutMs`"],
  ["react_signup_suspense_name", "GTS-HXX-PROP-002", "`name`"],
  ["react_signup_suspense_null", "GTS-HXX-PROP-002", "`name`"]
] as const) {
  const result = spawnSync("haxe", [
    "tests/react-hooks/build-signup-negative.hxml",
    ...(define === undefined ? [] : ["-D", define])
  ], {cwd: repositoryRoot, encoding: "utf8"});
  const output = `${result.stdout}${result.stderr}`;
  const name = define ?? "default signup negative";
  strictEqual(result.status, 1, `${name} fixture must fail`);
  ok(output.includes(diagnostic), `${name} reports ${diagnostic}`);
  ok(output.includes("SignupNegative.hx"), `${name} reports authored source`);
  ok(output.includes(label), `${name} names ${label}`);
}

const lintControl = spawnSync(
  path.join(repositoryRoot, "node_modules/.bin/eslint"),
  [
    "--config",
    "tests/react-hooks/eslint.config.mjs",
    "tests/react-hooks/lint/invalid.js"
  ],
  {cwd: repositoryRoot, encoding: "utf8"}
);
strictEqual(lintControl.status, 1,
  "official React Hooks lint rejects the deliberate native control");
ok(`${lintControl.stdout}${lintControl.stderr}`.includes(
  "React Hook \"useState\" is called conditionally"
), "official React Hooks lint reports the conditional Hook");

console.log("genes.react Hook authoring evidence passed");
