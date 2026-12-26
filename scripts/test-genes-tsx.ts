import { deepStrictEqual, ok, strictEqual } from "node:assert";
import {
  execFileSync,
  spawnSync,
  type ExecFileSyncOptions
} from "node:child_process";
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
import { fileURLToPath } from "node:url";
import path from "node:path";
import { SourceMapConsumer, type RawSourceMap } from "source-map";
import { assertNoUnsafeTypes } from "./typing-policy.js";
import { runGeneratedTypeScriptMatrix, runTypeScript } from "./toolchains.js";
import { assertHxxDiagnosticRanges } from "./test-hxx-diagnostic-ranges.js";
import { compileHxxNegative, runHxxNegativeBatch } from "./hxx-negative-batch.js";
import { assertHxxNegativeBatchSelfTest } from "./test-hxx-negative-batch.js";
import {
  OwnedHaxeCompilerServer,
  selectedHaxeCompiler
} from "./compiler-server-lifecycle.js";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, "../..");

function rmrf(relPath: string): void {
  // macOS can briefly report ENOTEMPTY while a recursive deletion is
  // finishing. Node's bounded retry keeps generated-fixture cleanup reliable
  // without hiding a persistent filesystem error.
  rmSync(path.join(repoRoot, relPath), {
    recursive: true,
    force: true,
    maxRetries: 3,
    retryDelay: 50
  });
}

function run(cmd: string, args: ReadonlyArray<string>, opts: ExecFileSyncOptions = {}): void {
  execFileSync(cmd, [...args], {
    cwd: repoRoot,
    stdio: "inherit",
    ...opts
  });
}

function capture(cmd: string, args: ReadonlyArray<string>): string {
  return execFileSync(cmd, [...args], {
    cwd: repoRoot,
    encoding: "utf8"
  });
}

/** Proves a direct component name still points to its Haxe declaration. */
function assertMappedComponent(
  generatedPath: string,
  sourcePath: string
): void {
  const generated = readFileSync(generatedPath, "utf8");
  const source = readFileSync(sourcePath, "utf8");
  const generatedNeedle = "function WorldArchive";
  const generatedOffset = generated.indexOf(generatedNeedle);
  const sourceOffset = source.indexOf(generatedNeedle);
  ok(generatedOffset !== -1, `${generatedPath} contains the component function`);
  ok(sourceOffset !== -1, `${sourcePath} contains the component function`);
  const generatedBefore = generated.slice(0, generatedOffset).split("\n");
  const sourceLine = source.slice(0, sourceOffset).split("\n").length;
  const map = new SourceMapConsumer(JSON.parse(
    readFileSync(`${generatedPath}.map`, "utf8")
  ) as RawSourceMap);
  const original = map.originalPositionFor({
    line: generatedBefore.length,
    column: generatedBefore.at(-1)?.length ?? 0
  });
  ok(original.source?.endsWith("WorldArchive.hx"),
    `${generatedPath} maps the component name to WorldArchive.hx`);
  strictEqual(original.line, sourceLine,
    `${generatedPath} maps the component name to its declaration line`);
}

/** Captures one generated tree so a failed compiler run can prove no publication. */
function captureGeneratedTree(relPath: string): ReadonlyArray<readonly [string, string]> {
  const root = path.join(repoRoot, relPath);
  const files: Array<readonly [string, string]> = [];

  function visit(directory: string): void {
    for (const entry of readdirSync(directory, { withFileTypes: true })) {
      const absolute = path.join(directory, entry.name);
      if (entry.isDirectory()) {
        visit(absolute);
      } else if (entry.isFile()) {
        files.push([
          path.relative(root, absolute),
          readFileSync(absolute, "utf8")
        ]);
      }
    }
  }

  visit(root);
  return files.sort(([left], [right]) => left.localeCompare(right));
}

/**
 * Proves JSX plans and compiler helper types stay inside one warm request.
 *
 * Why: a warm Haxe compiler server reuses one macro process across builds. The
 * JSX plan keys are valid only for their current typed tree. Field-level
 * `@:jsRequire` also makes dependency planning consult the compiler-owned
 * `genes.Register` and `js.Boot` declarations; retaining either `ModuleType`
 * in a macro static can make the next request fail while retyping that module.
 *
 * What/How: one server preserves the original intrinsic/authored-local edit
 * and additionally enters and leaves a direct imported-component tree. A
 * second server begins with the imported tree and performs the inverse edit.
 * Every generated shape must match its current source, and restoring either
 * starting source must restore the complete output tree byte-for-byte.
 */
async function assertSourceInlineCompilerServerIsolation(): Promise<void> {
  const fixtureRootRel =
    "tests/genes-ts/snapshot/react/out/source-inline-server";
  const fixtureRoot = path.join(repoRoot, fixtureRootRel);
  const sourceRoot = path.join(fixtureRoot, "src");
  const outputRootRel = `${fixtureRootRel}/src-gen`;
  const sourceFile = path.join(sourceRoot, "ServerSourceInline.hx");

  const inlineable = `package;
import genes.react.Element;

private typedef ServerEmptyProps = {}
private typedef ServerParentProps = {
  final children: Element;
  final ?label: String;
}

private extern class ServerComponents {
  @:jsRequire("./Parent.js", "default")
  static function Parent(props: ServerParentProps): Element;
  @:jsRequire("./Child.js", "default")
  static function Child(props: ServerEmptyProps): Element;
}

/** Generated warm-server fixture; the test owns and rewrites this file. */
class ServerSourceInline {
  public static function render(label: String): Element {
    return <div><span>{label}</span></div>;
  }

  static function main(): Void {
    trace(render("warm"));
  }
}
`;
  const authoredLocal = inlineable.replace(
    "return <div><span>{label}</span></div>;",
    "final child = <span>{label}</span>;\n    return <div>{child}</div>;"
  );
  const importedComponents = inlineable.replace(
    "return <div><span>{label}</span></div>;",
    "return <ServerComponents.Parent><ServerComponents.Child /></ServerComponents.Parent>;"
  );
  const retainedNestedCarrier = inlineable.replace(
    "return <div><span>{label}</span></div>;",
    "return <div><ServerComponents.Parent label={label.toUpperCase()}><button><ServerComponents.Child /><span>{label.toLowerCase()}</span></button></ServerComponents.Parent></div>;"
  );

  const compiler = selectedHaxeCompiler(repoRoot);
  const buildArguments = [
    "-lib",
    "genes-ts",
    "-cp",
    `${fixtureRootRel}/src`,
    "--main",
    "ServerSourceInline",
    "-js",
    `${outputRootRel}/index.tsx`,
    "-D",
    "genes.ts",
    "-D",
    "genes.ts.jsx_import_source=react",
    "-dce",
    "full"
  ];
  const build = async (
    server: OwnedHaxeCompilerServer,
    label: string
  ): Promise<string> => {
    const result = await server.compile(
      buildArguments,
      label,
      compiler.version.startsWith("5.") ? 120_000 : 60_000
    );
    strictEqual(
      result.code,
      0,
      `warm Haxe compiler build failed:`
      + `\n${result.stdout}${result.stderr}${server.logs}`
    );
    return readFileSync(
      path.join(repoRoot, outputRootRel, "ServerSourceInline.tsx"),
      "utf8"
    );
  };

  const assertIntrinsic = (source: string): void => {
    ok(source.includes("return <div><span>{label}</span></div>"),
      "warm-server intrinsic build did not inline the parser-owned child");
  };
  const assertAuthoredLocal = (source: string): void => {
    ok(source.includes("const child: JSX.Element = <span>{label}</span>")
      && source.includes("return <div>{child}</div>"),
    "warm-server authored local reused a stale parser-owned child fact");
  };
  const assertImportedComponents = (source: string): void => {
    ok(source.includes("const tmp: JSX.Element = <Child />")
      && source.includes("return <Parent>{tmp}</Parent>"),
    "warm-server imported component build did not use current typed bindings");
  };
  const assertRetainedNestedCarrier = (source: string): void => {
    ok(source.includes('{"label": label.toUpperCase()}')
      && source.includes("const tmp1: JSX.Element = <Child />")
      && source.includes("<Parent label={tmp.label}>")
      && !source.includes("__genesJsxProp"),
    "warm-server nested element did not consume its current source-props fact");
  };

  const runSequence = async (
    label: string,
    steps: readonly [
      readonly [string, (source: string) => void],
      ...ReadonlyArray<readonly [string, (source: string) => void]>
    ]
  ): Promise<void> => {
    rmrf(fixtureRootRel);
    mkdirSync(sourceRoot, { recursive: true });
    writeFileSync(sourceFile, steps[0][0], "utf8");
    const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    server.installSignalCleanup();
    try {
      steps[0][1](await build(server, `${label} first build`));
      const firstTree = captureGeneratedTree(outputRootRel);
      let buildNumber = 2;
      for (const [source, assertSource] of steps.slice(1)) {
        const previousModifiedMs = statSync(sourceFile).mtimeMs;
        writeFileSync(sourceFile, source, "utf8");
        // Haxe invalidates cached source by timestamps with whole-second
        // precision. Make each edit visible even when a build takes <1s.
        // Keep the server warm and every generated-output assertion intact.
        const modified = new Date(Math.max(
          Date.now(), Math.floor(previousModifiedMs) + 2_000
        ));
        utimesSync(sourceFile, modified, modified);
        assertSource(await build(server, `${label} build ${buildNumber}`));
        buildNumber++;
      }
      deepStrictEqual(captureGeneratedTree(outputRootRel), firstTree,
        `${label} did not restore its original generated tree`);
    } finally {
      await server.stop();
    }
  };

  await runSequence("intrinsic-first warm sequence", [
    [inlineable, assertIntrinsic],
    [authoredLocal, assertAuthoredLocal],
    [inlineable, assertIntrinsic],
    [retainedNestedCarrier, assertRetainedNestedCarrier],
    [inlineable, assertIntrinsic],
    [importedComponents, assertImportedComponents],
    [inlineable, assertIntrinsic]
  ]);
  await runSequence("direct-import-first warm sequence", [
    [importedComponents, assertImportedComponents],
    [inlineable, assertIntrinsic],
    [retainedNestedCarrier, assertRetainedNestedCarrier],
    [inlineable, assertIntrinsic],
    [importedComponents, assertImportedComponents]
  ]);
}

function parseTranscript(output: string): unknown {
  const line = output
    .split(/\r?\n/)
    .map((candidate) => candidate.trim())
    .filter((candidate) => candidate.length > 0)
    .at(-1);
  if (line === undefined) {
    throw new Error("JSX differential fixture produced no transcript");
  }
  return JSON.parse(line) as unknown;
}

function sourceSection(source: string, start: string, end: string): string {
  const startIndex = source.indexOf(start);
  ok(startIndex >= 0, `missing source section start: ${start}`);
  const endIndex = source.indexOf(end, startIndex + start.length);
  ok(endIndex >= 0, `missing source section end: ${end}`);
  return source.slice(startIndex, endIndex);
}

function copyTsxFixtures(intoRelDir: string): void {
  const fixturesDir = path.join(repoRoot, "tests/genes-ts/snapshot/react/fixtures");
  const destDir = path.join(repoRoot, intoRelDir);

  // Copy required local TSX files into the generated source dir so `tsc`
  // can resolve local TS/TSX imports from genes output.
  function copyDir(src: string): void {
    for (const entry of readdirSync(src, { withFileTypes: true })) {
      const srcPath = path.join(src, entry.name);
      const destPath = path.join(destDir, path.relative(fixturesDir, srcPath));
      if (entry.isDirectory()) {
        copyDir(srcPath);
      } else if (entry.isFile()) {
        mkdirSync(path.dirname(destPath), { recursive: true });
        cpSync(srcPath, destPath);
      }
    }
  }

  copyDir(fixturesDir);
}

/**
 * Copies the observable component modules beside one generated profile.
 *
 * The Haxe extern imports `./observable-components.js`. TypeScript profiles use
 * the typed source and compile it with the generated module; JavaScript
 * profiles use the equivalent ESM files directly. Keeping these small fixture
 * modules beside their consumer makes the getter/Proxy ordering probes
 * independent of a package-manager install or machine-local module path.
 */
function copyDualComponentFixtures(
  intoRelDir: string,
  sourceExtension: "ts" | "js"
): void {
  const fileName = `observable-components.${sourceExtension}`;
  cpSync(
    path.join(repoRoot, "tests/genes-ts/snapshot/react/fixtures", fileName),
    path.join(repoRoot, intoRelDir, fileName)
  );
  const carrierFileName = `retained-carrier-components.${sourceExtension}`;
  cpSync(
    path.join(repoRoot, "tests/genes-ts/snapshot/react/fixtures", carrierFileName),
    path.join(repoRoot, intoRelDir, carrierFileName)
  );
}

function assertNoGeneratedDomSupportGraph(generatedRelDir: string): void {
  ok(!existsSync(path.join(repoRoot, generatedRelDir, "js/html")),
    `${generatedRelDir} published browser typedef modules loaded only through ambient externs`);
}

async function assertHaxeHxxNegatives(rangeDiagnostics: ReadonlyMap<string, string>): Promise<void> {
  const negativeSource = readFileSync(
    path.join(repoRoot, "tests/genes-ts/snapshot/react/negative/Negative.hx"),
    "utf8"
  ).split(/\r?\n/);
  const cases: ReadonlyArray<readonly [string, string, string?, string?]> = [
    ["hxx_negative_unknown_intrinsic", "GTS-HXX-TAG-001"],
    ["hxx_negative_unknown_custom_intrinsic", "GTS-HXX-TAG-001"],
    ["hxx_negative_intrinsic_prop", "GTS-HXX-PROP-001"],
    ["hxx_negative_intrinsic_prop_type", "GTS-HXX-PROP-002"],
    ["hxx_negative_style_misspelled", "GTS-HXX-PROP-002", undefined,
      "has the field `boxShadw`"],
    ["hxx_negative_style_number_for_text", "GTS-HXX-PROP-002"],
    ["hxx_negative_style_custom_property", "GTS-HXX-PROP-002", undefined,
      "has the field `--accent`"],
    ["hxx_negative_style_component_custom_property", "GTS-HXX-PROP-002"],
    ["hxx_negative_nested_undeclared_name", "GTS-HXX-PROP-002", undefined,
      "property `details` field `inner` has the field `x-y`"],
    ["hxx_negative_undeclared_name_in_list", "GTS-HXX-PROP-002", undefined,
      "property `rows` item 2 has the field `x-y`"],
    ["hxx_negative_undeclared_name_in_branch", "GTS-HXX-PROP-002", undefined,
      "has the field `--accent`"],
    ["hxx_negative_native_field_name", "GTS-HXX-PROP-002", undefined,
      "the name `data-id`"],
    ["hxx_negative_details_open_type", "GTS-HXX-PROP-002"],
    ["hxx_negative_div_open", "GTS-HXX-PROP-001"],
    ["hxx_negative_dialog_open_type", "GTS-HXX-PROP-002"],
    ["hxx_negative_dialog_event_target", "GTS-HXX-PROP-002"],
    ["hxx_negative_ref_value", "GTS-HXX-PROP-002"],
    ["hxx_negative_ref_target", "GTS-HXX-PROP-002"],
    ["hxx_negative_ref_result", "GTS-HXX-PROP-002"],
    ["hxx_negative_ref_object_target", "GTS-HXX-PROP-002", "final value ="],
    ["hxx_negative_svg_ref_target", "GTS-HXX-PROP-002"],
    ["hxx_negative_button_ref_target", "GTS-HXX-PROP-002"],
    ["hxx_negative_button_ref_object_target", "GTS-HXX-PROP-002", "final value ="],
    ["hxx_negative_button_autofocus_type", "GTS-HXX-PROP-002"],
    ["hxx_negative_svg_autofocus", "GTS-HXX-PROP-001"],
    ["hxx_negative_svg_dash_type", "GTS-HXX-PROP-002"],
    ["hxx_negative_intrinsic_null", "GTS-HXX-PROP-002"],
    ["hxx_negative_handler", "GTS-HXX-PROP-002"],
    ["hxx_negative_form_action_parameter", "GTS-HXX-PROP-002"],
    ["hxx_negative_form_action_arity", "GTS-HXX-PROP-002"],
    ["hxx_negative_form_action_result", "GTS-HXX-PROP-002"],
    ["hxx_negative_form_action_structural_facade", "GTS-HXX-PROP-002"],
    ["hxx_negative_form_action_wrong_host", "GTS-HXX-PROP-002"],
    ["hxx_negative_component_missing", "GTS-HXX-PROP-004"],
    ["hxx_negative_component_extra", "GTS-HXX-PROP-001", undefined,
      "component `Button` does not declare the property `extra`"],
    ["hxx_negative_component_wrong", "GTS-HXX-PROP-002"],
    ["hxx_negative_component_duplicate", "GTS-HXX-PROP-003"],
    // `42` is a valid value for an undeclared `aria-*` name, so this error
    // proves that the declared field wins.
    ["hxx_negative_native_component_wrong", "GTS-HXX-PROP-002"],
    ["hxx_negative_hyphenated_value", "GTS-HXX-PROP-002", undefined,
      "component `Button` prefixed property `aria-label`"],
    ["hxx_negative_hyphenated_null", "GTS-HXX-PROP-002"],
    ["hxx_negative_hyphenated_nullable", "GTS-HXX-PROP-002"],
    ["hxx_negative_hyphenated_optional_spread", "GTS-HXX-SPREAD-002", undefined,
      "`data-id`"],
    ["hxx_negative_hyphenated_callback", "GTS-HXX-PROP-002"],
    ["hxx_negative_hyphenated_other_family", "GTS-HXX-PROP-001", undefined,
      "component `Button` does not declare the property `x-label`"],
    ["hxx_negative_hyphenated_camel_case", "GTS-HXX-PROP-001"],
    ["hxx_negative_hyphenated_twice", "GTS-HXX-PROP-003"],
    ["hxx_negative_hyphenated_declared_twice", "GTS-HXX-PROP-003"],
    ["hxx_negative_hyphenated_declared_missing", "GTS-HXX-PROP-004", undefined,
      "`aria-controls`"],
    ["hxx_negative_hyphenated_spread", "GTS-HXX-SPREAD-002", undefined,
      "`data-rows`"],
    ["hxx_negative_unexpected_child", "GTS-HXX-CHILD-001"],
    ["hxx_negative_wrong_child", "GTS-HXX-CHILD-003"],
    ["hxx_negative_missing_child", "GTS-HXX-CHILD-002"],
    [
      "hxx_negative_element_text_child",
      "GTS-HXX-CHILD-003",
      "final value =",
      "component `ExactElementComponent`"
    ],
    [
      "hxx_negative_element_multiple_children",
      "GTS-HXX-CHILD-003",
      "final value =",
      "component `ExactElementComponent`"
    ],
    [
      "hxx_negative_element_missing_child",
      "GTS-HXX-CHILD-002",
      "final value =",
      "component `ExactElementComponent`"
    ],
    [
      "hxx_negative_element_named_text_child",
      "GTS-HXX-PROP-002",
      "final value =",
      "component `ExactElementComponent`"
    ],
    [
      "hxx_negative_element_spread_text_child",
      "GTS-HXX-SPREAD-002",
      "final value =",
      "component `ExactElementComponent`"
    ],
    ["hxx_negative_scalar_for_array_child", "GTS-HXX-CHILD-003"],
    ["hxx_negative_unsafe_array_child", "GTS-HXX-TYPE-001"],
    ["hxx_negative_named_and_nested_child", "GTS-HXX-CHILD-004"],
    ["hxx_negative_required_spread_and_nested_child", "GTS-HXX-CHILD-004"],
    ["hxx_negative_optional_spread_missing_child", "GTS-HXX-CHILD-002"],
    ["hxx_negative_intrinsic_child", "GTS-HXX-CHILD-003"],
    [
      "hxx_negative_dynamic_marker_unsafe_prop",
      "GTS-HXX-TYPE-001",
      "__genesJsxPropValue: unsafeValue"
    ],
    [
      "hxx_negative_fake_hxx_candidate_value",
      "GTS-JSX-INTENT-011",
      "Jsx.__hxxJsx"
    ],
    ["hxx_negative_spread_non_object", "GTS-HXX-SPREAD-001"],
    ["hxx_negative_spread_extra", "GTS-HXX-SPREAD-003"],
    ["hxx_negative_spread_wrong", "GTS-HXX-SPREAD-002"],
    ["hxx_negative_abstract_spread_wrong", "GTS-HXX-SPREAD-002"],
    ["hxx_negative_abstract_spread_non_object", "GTS-HXX-SPREAD-001"],
    ["hxx_negative_enum_abstract_prop", "GTS-HXX-PROP-002"],
    ["hxx_negative_spread_optional_required", "GTS-HXX-PROP-004"],
    ["hxx_negative_non_component", "GTS-HXX-TAG-002"],
    ["hxx_negative_module_tag_ambiguous", "GTS-HXX-TAG-006"],
    ["hxx_negative_component_return", "GTS-HXX-TAG-003"],
    ["hxx_negative_async_component_return", "GTS-HXX-TAG-003"],
    ["hxx_negative_unsafe_key", "GTS-HXX-PROP-002"],
    ["hxx_negative_event_target", "GTS-HXX-PROP-002"],
    ["hxx_negative_inherited_event_target", "GTS-HXX-PROP-002"],
    ["hxx_negative_anchor_event_target", "GTS-HXX-PROP-002"],
    ["hxx_negative_optional_callback", "GTS-HXX-PROP-002"],
    ["hxx_negative_inherited_missing", "GTS-HXX-PROP-004"],
    ["hxx_negative_nested_unsafe", "GTS-HXX-TYPE-001"],
    ["hxx_negative_any_value", "GTS-HXX-TYPE-001"],
    ["hxx_negative_nested_any", "GTS-HXX-TYPE-001"],
    ["hxx_negative_nullable_prop", "GTS-HXX-PROP-002"],
    ["hxx_negative_nullable_payload", "GTS-HXX-PROP-002"],
    ["hxx_negative_required_undefinable_missing", "GTS-HXX-PROP-004"],
    ["hxx_negative_null_to_undefinable", "GTS-HXX-PROP-002"]
  ];
  strictEqual(new Set(cases.map(([define]) => define)).size, cases.length,
    "HXX negative fixtures must own distinct output directories");
  await runHxxNegativeBatch(cases, async ([define, diagnostic, sourceMarker = "final value =", outputMarker]) => {
    // Report each cold compilation so a bounded run retains the last active
    // case and wall-clock cost, even if the outer gate stops this process.
    const rangeOutput = rangeDiagnostics.get(define);
    console.log(`genes-tsx:negative:start ${define} observation=${rangeOutput === undefined ? "cold" : "range-check"}`);
    const startedAt = performance.now();
    const branchLine = negativeSource.findIndex((line) =>
      line.includes(`#if ${define}`) || line.includes(`#elseif ${define}`)
    );
    ok(branchLine >= 0, `${define} has no source branch`);
    const sourceOffset = negativeSource
      .slice(branchLine + 1)
      .findIndex((line) => line.includes(sourceMarker));
    ok(sourceOffset >= 0, `${define} has no '${sourceMarker}' expression`);
    const sourceLine = branchLine + sourceOffset + 2;
    let output = rangeOutput;
    if (output === undefined) {
      const caseOutput = `tests/genes-ts/snapshot/react/out/negative/${define}`;
      rmrf(caseOutput);
      const result = await compileHxxNegative(
        repoRoot,
        ["tests/genes-ts/snapshot/react/build-negative.hxml", "-D", define,
          "-D", `genes.output=${caseOutput}/index.tsx`]
      );
      strictEqual(result.status === 0, false, `${define} unexpectedly compiled`);
      if (existsSync(path.join(repoRoot, caseOutput))) {
        deepStrictEqual(captureGeneratedTree(caseOutput), [],
          `${define} published output after a failed HXX check`);
      }
      output = `${result.stdout}${result.stderr}`;
    }
    ok(output.includes(`[${diagnostic}]`), `${define} did not report ${diagnostic}:\n${output}`);
    if (outputMarker !== undefined) {
      ok(output.includes(outputMarker), `${define} did not report ${outputMarker}:\n${output}`);
    }
    ok(
      output.includes(`Negative.hx:${sourceLine}:`),
      `${define} did not retain the authored HXX line ${sourceLine}:\n${output}`
    );
    console.log(`genes-tsx:negative:passed ${define} durationMs=${Math.round(performance.now() - startedAt)}`);
  });
  for (const [define, expectedMessage, description] of [
    [
      "hxx_negative_button_ref_member",
      "has no field select",
      "non-button member select()"
    ],
    [
      "hxx_negative_keyboard_unknown_modifier",
      "has no field shiftPressed",
      "unknown keyboard modifier shiftPressed"
    ],
    [
      "hxx_negative_keyboard_modifier_type",
      "Bool should be String",
      "keyboard modifier Boolean type mismatch"
    ],
    [
      "hxx_negative_keyboard_modifier_write",
      "This expression cannot be accessed for writing",
      "assignment to read-only keyboard modifier shiftKey"
    ]
  ] as const) {
    const caseOutput = `tests/genes-ts/snapshot/react/out/negative/${define}`;
    rmrf(caseOutput);
    const result = await compileHxxNegative(
      repoRoot,
      ["tests/genes-ts/snapshot/react/build-negative.hxml", "-D", define,
        "-D", `genes.output=${caseOutput}/index.tsx`]
    );
    strictEqual(result.status === 0, false, `${define} unexpectedly compiled`);
    if (existsSync(path.join(repoRoot, caseOutput))) {
      deepStrictEqual(captureGeneratedTree(caseOutput), [],
        `${define} published output after a failed HXX check`);
    }
    const output = `${result.stdout}${result.stderr}`;
    ok(
      output.includes(expectedMessage),
      `${define} did not reject ${description} during Haxe typing:\n${output}`
    );
  }

  const duplicateProvider = readFileSync(
    path.join(
      repoRoot,
      "tests/genes-ts/snapshot/react/negative/DuplicatePrefixElements.hx"
    ),
    "utf8"
  ).split(/\r?\n/);
  const duplicateLine = duplicateProvider.findIndex((line, index) =>
    index > 0
    && line.includes('@:genes.jsxAttributePrefix("qa-")')
    && duplicateProvider.slice(0, index).some((previous) =>
      previous.includes('@:genes.jsxAttributePrefix("qa-")'))
  ) + 1;
  ok(duplicateLine > 0, "duplicate-prefix fixture has no second declaration");
  const duplicateResult = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_negative_duplicate_prefix",
      "-D",
      "genes.react.jsx_intrinsic_providers=DuplicatePrefixElements"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(duplicateResult.status === 0, false);
  const duplicateOutput = `${duplicateResult.stdout}${duplicateResult.stderr}`;
  ok(duplicateOutput.includes("[GTS-HXX-SCHEMA-007]"));
  ok(duplicateOutput.includes(`DuplicatePrefixElements.hx:${duplicateLine}:`));

  const weakProvider = readFileSync(
    path.join(
      repoRoot,
      "tests/genes-ts/snapshot/react/negative/WeakPrefixElements.hx"
    ),
    "utf8"
  ).split(/\r?\n/);
  const weakPrefixLine = weakProvider.findIndex((line) =>
    line.includes('@:genes.jsxAttributePrefix("weak-")')
  ) + 1;
  ok(weakPrefixLine > 0, "weak-prefix fixture has no prefix declaration");
  const weakPrefixResult = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_negative_unknown_custom_intrinsic",
      "-D",
      "genes.react.jsx_intrinsic_providers=WeakPrefixElements"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(weakPrefixResult.status === 0, false);
  const weakPrefixOutput = `${weakPrefixResult.stdout}${weakPrefixResult.stderr}`;
  ok(weakPrefixOutput.includes("[GTS-HXX-SCHEMA-008]"));
  ok(weakPrefixOutput.includes(`WeakPrefixElements.hx:${weakPrefixLine}:`));

  for (const [define, fieldSource] of [
    ["hxx_negative_schema_unsafe", "final value: Dynamic;"],
    ["hxx_negative_recursive_unsafe", "final items: Array<RecursiveUnsafeItem>;"]
  ] as const) {
    const fieldLine = negativeSource.findIndex((line) =>
      line.includes(fieldSource)
    ) + 1;
    ok(fieldLine > 0, `${define} has no weak schema field`);
    const result = spawnSync(
      "haxe",
      ["tests/genes-ts/snapshot/react/build-negative.hxml", "-D", define],
      { cwd: repoRoot, encoding: "utf8" }
    );
    strictEqual(result.status === 0, false);
    const output = `${result.stdout}${result.stderr}`;
    ok(output.includes("[GTS-HXX-SCHEMA-008]"));
    ok(output.includes(`Negative.hx:${fieldLine}:`));
  }

  const overlapProvider = readFileSync(
    path.join(
      repoRoot,
      "tests/genes-ts/snapshot/react/negative/OverlappingPrefixElements.hx"
    ),
    "utf8"
  ).split(/\r?\n/);
  const overlapLine = overlapProvider.findIndex((line) =>
    line.includes('@:genes.jsxAttributePrefix("qa-count-")')
  ) + 1;
  ok(overlapLine > 0, "overlap fixture has no specific prefix declaration");
  const overlapResult = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_negative_unknown_custom_intrinsic",
      "-D",
      "genes.react.jsx_intrinsic_providers=OverlappingPrefixElements"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(overlapResult.status === 0, false);
  const overlapOutput = `${overlapResult.stdout}${overlapResult.stderr}`;
  ok(overlapOutput.includes("[GTS-HXX-SCHEMA-009]"));
  ok(overlapOutput.includes(`OverlappingPrefixElements.hx:${overlapLine}:`));

  const duplicateMetadataProvider = readFileSync(
    path.join(
      repoRoot,
      "tests/genes-ts/snapshot/react/negative/DuplicateMetadataElements.hx"
    ),
    "utf8"
  ).split(/\r?\n/);
  const duplicateMetadataLine = duplicateMetadataProvider.findIndex((line) =>
    line.includes('@:genes.jsxAttributePrefix("qa-count-")')
  ) + 1;
  ok(duplicateMetadataLine > 0,
    "duplicate-metadata fixture has no second annotation");
  const duplicateMetadataResult = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_negative_unknown_custom_intrinsic",
      "-D",
      "genes.react.jsx_intrinsic_providers=DuplicateMetadataElements"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(duplicateMetadataResult.status === 0, false);
  const duplicateMetadataOutput =
    `${duplicateMetadataResult.stdout}${duplicateMetadataResult.stderr}`;
  ok(duplicateMetadataOutput.includes("[GTS-HXX-SCHEMA-010]"));
  ok(duplicateMetadataOutput.includes(
    `DuplicateMetadataElements.hx:${duplicateMetadataLine}:`
  ));

  const tsOptionalBranch = negativeSource.findIndex((line) =>
    line.includes("#elseif hxx_negative_ts_optional_null")
  );
  const tsOptionalValueOffset = negativeSource
    .slice(tsOptionalBranch + 1)
    .findIndex((line) => line.includes("final value ="));
  const tsOptionalValueLine = tsOptionalBranch + tsOptionalValueOffset + 2;
  ok(tsOptionalBranch >= 0 && tsOptionalValueOffset >= 0,
    "per-field ts.optional fixture has no HXX value");
  const tsOptionalNull = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_negative_ts_optional_null",
      "-D",
      "genes.react.jsx_intrinsic_providers=TsOptionalElements"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(tsOptionalNull.status === 0, false,
    "@:ts.optional custom intrinsic unexpectedly accepted Haxe null");
  const tsOptionalNullOutput =
    `${tsOptionalNull.stdout}${tsOptionalNull.stderr}`;
  ok(tsOptionalNullOutput.includes("[GTS-HXX-PROP-002]"));
  ok(tsOptionalNullOutput.includes(`Negative.hx:${tsOptionalValueLine}:`));

  const tsOptionalUndefined = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_positive_ts_optional_undefined",
      "-D",
      "genes.react.jsx_intrinsic_providers=TsOptionalElements"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(
    tsOptionalUndefined.status,
    0,
    `@:ts.optional should accept an explicit Undefinable value:\n${tsOptionalUndefined.stdout}${tsOptionalUndefined.stderr}`
  );

  const tsOptionalSpread = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_positive_ts_optional_spread",
      "-D",
      "genes.react.jsx_intrinsic_providers=TsOptionalElements"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(
    tsOptionalSpread.status,
    0,
    `@:ts.optional spread fields should keep their present-value type:\n${tsOptionalSpread.stdout}${tsOptionalSpread.stderr}`
  );

  // One provider typedef gives one schema to every tag that names it. These
  // cases prove that the second tag keeps the full contract, and that a
  // same-named typedef from another module, a different typedef from the same
  // module, or another type argument does not receive it.
  const sharedSchemaPositive = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_positive_shared_schema",
      "-D",
      "genes.react.jsx_intrinsic_providers=SharedSchemaElements"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(
    sharedSchemaPositive.status,
    0,
    `tags that share or nearly share a typedef should accept their own properties:\n${sharedSchemaPositive.stdout}${sharedSchemaPositive.stderr}`
  );
  for (const [define, diagnostic, valueSource] of [
    [
      "hxx_negative_shared_schema_second_tag",
      "GTS-HXX-PROP-002",
      "final value = <x-second tone={1} />;"
    ],
    [
      "hxx_negative_shared_schema_same_name",
      "GTS-HXX-PROP-001",
      'final value = <x-other tone="warm" />;'
    ],
    [
      "hxx_negative_shared_schema_same_module",
      "GTS-HXX-PROP-001",
      'final value = <x-sibling tone="warm" />;'
    ],
    [
      "hxx_negative_shared_schema_type_argument",
      "GTS-HXX-PROP-002",
      'final value = <x-count value="label" />;'
    ]
  ] as const) {
    const valueLine = negativeSource.findIndex((line) =>
      line.includes(valueSource)
    ) + 1;
    ok(valueLine > 0, `${define} has no HXX value`);
    const result = spawnSync(
      "haxe",
      [
        "tests/genes-ts/snapshot/react/build-negative.hxml",
        "-D",
        define,
        "-D",
        "genes.react.jsx_intrinsic_providers=SharedSchemaElements"
      ],
      { cwd: repoRoot, encoding: "utf8" }
    );
    strictEqual(result.status === 0, false,
      `${define} unexpectedly compiled`);
    const output = `${result.stdout}${result.stderr}`;
    ok(output.includes(`[${diagnostic}]`), `${define}:\n${output}`);
    ok(output.includes(`Negative.hx:${valueLine}:`), `${define}:\n${output}`);
  }

  // A component takes the types of undeclared `aria-*` and `data-*` names from
  // the configured providers. `DataNumberElements` types only `data-`, as Int.
  const bothProviders = "genes.react.IntrinsicElements,DataNumberElements";
  for (const [define, providers, diagnostic, valueSource] of [
    ["hxx_positive_hyphenated_all_providers", bothProviders, null, ""],
    [
      "hxx_negative_hyphenated_all_providers",
      bothProviders,
      "GTS-HXX-PROP-002",
      'final value = <Button label="Save" data-count="1" />;'
    ],
    [
      "hxx_negative_hyphenated_no_contract",
      "DataNumberElements",
      "GTS-HXX-PROP-001",
      'final value = <ExactElementComponent aria-label="untyped" />;'
    ],
    [
      "hxx_negative_hyphenated_provider_prefix",
      bothProviders,
      "GTS-HXX-PROP-001",
      'final value = <Button label="Save" qa-id="1" />;'
    ]
  ] as const) {
    const result = spawnSync(
      "haxe",
      [
        "tests/genes-ts/snapshot/react/build-negative.hxml",
        "-D",
        define,
        "-D",
        `genes.react.jsx_intrinsic_providers=${providers}`
      ],
      { cwd: repoRoot, encoding: "utf8" }
    );
    const output = `${result.stdout}${result.stderr}`;
    if (diagnostic === null) {
      strictEqual(result.status, 0, `${define}:\n${output}`);
      continue;
    }
    const valueLine = negativeSource.findIndex((line) =>
      line.includes(valueSource)
    ) + 1;
    ok(valueLine > 0, `${define} has no HXX value`);
    strictEqual(result.status === 0, false, `${define} unexpectedly compiled`);
    ok(output.includes(`[${diagnostic}]`), `${define}:\n${output}`);
    ok(output.includes(`Negative.hx:${valueLine}:`), `${define}:\n${output}`);
  }

  // Full dead-code elimination removes the unread fields of an interface. The
  // declared type must still decide, as it does without that removal.
  const unreadRoot = "tests/genes-ts/snapshot/react/unread-props";
  const unreadSource = readFileSync(
    path.join(repoRoot, unreadRoot, "UnreadPropsMain.hx"), "utf8"
  ).split(/\r?\n/);
  for (const [profile, profileArguments] of [
    ["classic/index.js", ["-D", "genes.react.inline_markup", "-D", "js-es=6"]],
    ["tsx/index.tsx",
      ["-D", "genes.ts", "-D", "genes.ts.jsx_import_source=react"]]
  ] as const)
    for (const dce of ["full", "no"])
      for (const [define, diagnostic, message, valueSource] of [
        ["unread_own_wrong", "GTS-HXX-PROP-002",
          "property `data-count` expects `Int`", 'data-count="wrong"'],
        ["unread_inherited_wrong", "GTS-HXX-PROP-002",
          "property `aria-level` expects `Int`", 'aria-level="wrong"'],
        ["unread_required_missing", "GTS-HXX-PROP-004",
          "missing required property `data-count`", "aria-level={1} />"],
        ["unread_spread_wrong", "GTS-HXX-SPREAD-002",
          "spread property `data-count` expects `Int`", 'aria-level={1} {...spread}'],
        ["unread_spread_undeclared", "GTS-HXX-SPREAD-002",
          "spread property `data-rows`", '<PlainMeter label="a" {...spread}'],
        [null, "", "", ""]
      ] as const) {
        const name = `${define ?? "unread_valid"} ${profile} -dce ${dce}`;
        // Without elimination, TypeScript output of the Haxe standard library
        // fails for a reason of its own, so only JavaScript has this case.
        if (define === null && dce === "no" && profile.startsWith("tsx"))
          continue;
        const result = spawnSync("haxe", [
          "-lib", "genes-ts", "-cp", unreadRoot, "--main", "UnreadPropsMain",
          "-js", `tests/genes-ts/snapshot/react/out/unread-props/${profile}`,
          ...profileArguments, "-dce", dce,
          ...(define === null ? [] : ["-D", define])
        ], { cwd: repoRoot, encoding: "utf8" });
        const output = `${result.stdout}${result.stderr}`;
        if (define === null) {
          strictEqual(result.status, 0, `${name}:\n${output}`);
          continue;
        }
        const valueLine =
          unreadSource.findIndex((line) => line.includes(valueSource)) + 1;
        ok(valueLine > 0, `${name} has no HXX value`);
        strictEqual(result.status === 0, false, `${name} unexpectedly compiled`);
        ok(output.includes(`[${diagnostic}]`) && output.includes(message)
          && output.includes(`UnreadPropsMain.hx:${valueLine}:`),
        `${name}:\n${output}`);
      }

  const sharedWeakProvider = readFileSync(
    path.join(
      repoRoot,
      "tests/genes-ts/snapshot/react/negative/SharedWeakElements.hx"
    ),
    "utf8"
  ).split(/\r?\n/);
  const sharedWeakLine = sharedWeakProvider.findIndex((line) =>
    line.includes("final value: Dynamic;")
  ) + 1;
  ok(sharedWeakLine > 0, "shared-weak fixture has no weak field");
  const sharedWeakResult = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_negative_unknown_custom_intrinsic",
      "-D",
      "genes.react.jsx_intrinsic_providers=SharedWeakElements"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(sharedWeakResult.status === 0, false);
  const sharedWeakOutput =
    `${sharedWeakResult.stdout}${sharedWeakResult.stderr}`;
  ok(sharedWeakOutput.includes("[GTS-HXX-SCHEMA-008]"));
  ok(sharedWeakOutput.includes("intrinsic `x-weak-first` properties"));
  ok(sharedWeakOutput.includes(`SharedWeakElements.hx:${sharedWeakLine}:`));

  // One output generation validates a closed provider typedef once and gives
  // the schema to the HXX checker of every later module. The probe builds two
  // real module plans and changes the provider between them. A renamed tag
  // and a typedef that turns weak must both still be seen by the second plan.
  const providerSchemaProbe = (defines: readonly string[]) =>
    spawnSync(
      "haxe",
      [
        "-cp",
        "src",
        "-cp",
        "tests/genes-ts/snapshot/react/provider-schemas",
        "-lib",
        "helder.set",
        "--macro",
        "ProviderSchemaProbe.install()",
        "-D",
        "genes.react.jsx_intrinsic_providers=ProviderSchemaElements,"
          + "ProviderSchemaElements.ProviderSchemaPolicyElements",
        ...defines.flatMap((define) => ["-D", define]),
        "-js",
        "tests/genes-ts/snapshot/react/out/provider-schemas/index.js",
        "--no-output",
        "ProviderSchemaFirst",
        "ProviderSchemaSecond"
      ],
      { cwd: repoRoot, encoding: "utf8" }
    );
  const providerSchemaShared = providerSchemaProbe([]);
  const providerSchemaSharedOutput =
    `${providerSchemaShared.stdout}${providerSchemaShared.stderr}`;
  strictEqual(providerSchemaShared.status, 0, providerSchemaSharedOutput);
  for (const line of [
    "closed typedef shared",
    "open typedef rebuilt",
    "no catalog, nothing shared",
    "policy schema kept separate",
    "first module plan passed",
    "second module plan passed"
  ])
    ok(
      providerSchemaSharedOutput.includes(`Provider schema probe: ${line}`),
      providerSchemaSharedOutput
    );
  for (const [define, mutation, diagnostic, subject] of [
    ["probe_rename", "closed tag renamed", "GTS-HXX-TAG-001", "<x-closed>"],
    ["probe_poison", "unused tag made weak", "GTS-HXX-SCHEMA-008", "`x-unused`"]
  ] as const) {
    const result = providerSchemaProbe([define]);
    const output = `${result.stdout}${result.stderr}`;
    strictEqual(result.status === 0, false,
      `${define} unexpectedly compiled:\n${output}`);
    ok(output.includes("Provider schema probe: first module plan passed"),
      output);
    ok(output.includes(`Provider schema probe: ${mutation}`), output);
    ok(output.includes(`[${diagnostic}]`), output);
    ok(output.includes(subject), output);
    ok(!output.includes("second module plan passed"), output);
  }

  const ignoredCallbackResult = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_positive_ignored_callback_result"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(
    ignoredCallbackResult.status,
    0,
    `A Void event contract should ignore the callback result:\n${ignoredCallbackResult.stdout}${ignoredCallbackResult.stderr}`
  );

  const asyncComponentResult = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_positive_async_component_return"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(
    asyncComponentResult.status,
    0,
    `A Promise of a React node should be a valid component result:\n${asyncComponentResult.stdout}${asyncComponentResult.stderr}`
  );

  const recursiveProps = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_positive_recursive_props"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(
    recursiveProps.status,
    0,
    `A closed recursive property contract should compile:\n${recursiveProps.stdout}${recursiveProps.stderr}`
  );

  const nullableProp = spawnSync(
    "haxe",
    [
      "tests/genes-ts/snapshot/react/build-negative.hxml",
      "-D",
      "hxx_positive_nullable_prop"
    ],
    { cwd: repoRoot, encoding: "utf8" }
  );
  strictEqual(
    nullableProp.status,
    0,
    `A nullable value should fill a nullable property contract:\n${nullableProp.stdout}${nullableProp.stderr}`
  );

  for (const [define, description] of [
    ["hxx_positive_plain_to_nullable", "a concrete value should fill a nullable contract"],
    ["hxx_positive_literal_null", "a literal null should fill a nullable contract"],
    ["hxx_positive_undefinable_prop", "a supplied Undefinable value should fill an explicit Undefinable contract"],
    ["hxx_positive_optional_nullable_spread", "an optional nullable spread should preserve its nullable payload"],
    ["hxx_positive_optional_trailing_callback", "a safe trailing optional callback parameter should be accepted"],
    ["hxx_positive_abstract_spread", "a closed object abstract should preserve its typed spread fields"]
  ] as const) {
    const result = spawnSync(
      "haxe",
      ["tests/genes-ts/snapshot/react/build-negative.hxml", "-D", define],
      { cwd: repoRoot, encoding: "utf8" }
    );
    strictEqual(
      result.status,
      0,
      `${description}:\n${result.stdout}${result.stderr}`
    );
  }
}

if (process.argv.includes("--source-inline-server-only")) {
  await assertSourceInlineCompilerServerIsolation();
  process.exit(0);
}

const authoredHxxSource = readFileSync(
  path.join(repoRoot, "tests/genes-ts/snapshot/react/src/Main.hx"),
  "utf8"
);
ok(authoredHxxSource.includes('<GenericInt value={7} render={value -> \'n:$value\'} />'));
ok(authoredHxxSource.includes("<GenericValue"));
strictEqual(/<\s+GenericInt/.test(authoredHxxSource), false);

rmrf("tests/genes-ts/snapshot/react/out/tsx");
rmrf("tests/genes-ts/snapshot/react/out/tsx-jsx-source");
rmrf("tests/genes-ts/snapshot/react/out/tsx-type-only-jsx");
rmrf("tests/genes-ts/snapshot/react/out/ts-type-only-jsx");
rmrf("tests/genes-ts/snapshot/react/out/tsx-classic");
rmrf("tests/genes-ts/snapshot/react/out/ts");
rmrf("tests/genes-ts/snapshot/react/out/dual-tsx");
rmrf("tests/genes-ts/snapshot/react/out/dual-tsx-retain-meta");
rmrf("tests/genes-ts/snapshot/react/out/dual-ts");
rmrf("tests/genes-ts/snapshot/react/out/dual-classic");
rmrf("tests/genes-ts/snapshot/react/out/dual-jsx");
rmrf("tests/genes-ts/snapshot/react/out/dual-jsx-dist");
rmrf("tests/genes-ts/snapshot/react/out/dual-jsx-ts-disabled");
rmrf("tests/genes-ts/snapshot/react/out/dual-disabled");
rmrf("tests/genes-ts/snapshot/react/out/negative");
rmrf("tests/genes-ts/snapshot/react/out/custom-provider");
rmrf("tests/genes-ts/snapshot/react/out/packed-consumer");
rmrf("tests/genes-ts/snapshot/react/out/context-first-dom");
rmrf("tests/genes-ts/snapshot/react/out/module-tags");
rmrf("tests/genes-ts/snapshot/react/out/module-tags-classic");
rmrf("tests/genes-ts/snapshot/react/out/hyphenated-props");
rmrf("tests/genes-ts/snapshot/react/out/unread-props");

// Both assertion sets inspect the same cold failure where their complete
// compiler arguments agree. No source/configuration mutation occurs between
// them, and the observations never survive this invocation of the gate.
await assertHxxNegativeBatchSelfTest();
await assertHaxeHxxNegatives(await assertHxxDiagnosticRanges());
ok(!existsSync(path.join(
  repoRoot,
  "tests/genes-ts/snapshot/react/out/negative/js/html"
)), "semantic-only React schemas do not publish unrelated DOM support modules");

// Exercise the release artifact, not the checkout classpath. This proves every
// checker/schema source required by HXX is present in the Haxelib ZIP and can
// produce strict typed TSX for a clean consumer.
try {
  run("yarn", ["submit:zip"]);
  mkdirSync(path.join(
    repoRoot,
    "tests/genes-ts/snapshot/react/out/packed-consumer"
  ), { recursive: true });
  run("unzip", [
    "-q",
    "-o",
    "submit.zip",
    "-d",
    "tests/genes-ts/snapshot/react/out/packed-consumer/package"
  ]);
  for (const packagedSource of [
    "src/genes/JsxTypeChecker.hx",
    "src/genes/react/ButtonElement.hx",
    "src/genes/react/DialogElement.hx",
    "src/genes/react/IntrinsicElements.hx",
    "src/genes/react/ReactProps.hx",
    "src/genes/react/ReactRef.hx",
    "src/genes/react/SvgElement.hx",
    "src/genes/react/internal/JsxContext.hx"
  ]) {
    ok(existsSync(path.join(
      repoRoot,
      "tests/genes-ts/snapshot/react/out/packed-consumer/package",
      packagedSource
    )), `Haxelib ZIP omitted ${packagedSource}`);
  }
  run("haxe", ["tests/genes-ts/snapshot/react/build-packed-consumer.hxml"]);
  assertNoUnsafeTypes({
    repoRoot,
    generatedDir: "tests/genes-ts/snapshot/react/out/packed-consumer/src-gen",
    fileExts: [".ts", ".tsx"],
    ignoreTopLevelDirs: ["genes", "haxe", "js"]
  });
  runGeneratedTypeScriptMatrix(
    "tests/genes-ts/snapshot/react/tsconfig.packed-consumer.json"
  );
} finally {
  rmSync(path.join(repoRoot, "submit.zip"), { force: true });
}

run("haxe", ["tests/genes-ts/snapshot/react/build-custom-provider.hxml"]);
const customProviderSource = readFileSync(
  path.join(repoRoot, "tests/genes-ts/snapshot/react/out/custom-provider/CustomProviderMain.js"),
  "utf8"
);
ok(customProviderSource.includes('createElement("x-card"'));

// Unlike the main fixture, this source never names a standard DOM type before
// HXX contextualizes the callback. It proves both Haxe module-load orders and
// ensures the richer ambient type remains a checker input, not generated code.
run("haxe", ["tests/genes-ts/snapshot/react/build-context-first-dom.hxml"]);
assertNoGeneratedDomSupportGraph(
  "tests/genes-ts/snapshot/react/out/context-first-dom/src-gen"
);
const contextFirstDomSource = readFileSync(
  path.join(
    repoRoot,
    "tests/genes-ts/snapshot/react/out/context-first-dom/src-gen/ContextFirstDomMain.tsx"
  ),
  "utf8"
);
ok(contextFirstDomSource.includes('event.currentTarget.protocol = "https:"'),
  "context-first HXX exposes the complete standard anchor API");
ok(contextFirstDomSource.includes("MouseEvent<HTMLAnchorElement>"),
  "context-first HXX emits the ambient browser identity");
runGeneratedTypeScriptMatrix(
  "tests/genes-ts/snapshot/react/tsconfig.context-first-dom.json"
);

// Two modules each declare a private `HiddenProps` and name it as the props of
// an extern component. `pk.Widgets` is typed last, so it is the current module
// during generation. Haxe refuses `pk.Other.HiddenProps` from that module, so
// the build must get the declaration from the module inventory.
run("haxe", ["tests/genes-ts/snapshot/react/build-private-props.hxml"]);
for (const [moduleName, expected] of [
  ["Other", "<OtherStatus other={props.count} />"],
  ["Widgets", "<WidgetStatus label={props.value} />"]
] as const) {
  const privatePropsSource = readFileSync(
    path.join(
      repoRoot,
      `tests/genes-ts/snapshot/react/out/private-props/src-gen/pk/${moduleName}.tsx`
    ),
    "utf8"
  );
  ok(privatePropsSource.includes(expected),
    `pk.${moduleName} checks its own private props typedef`);
}

// A tag can name the module-level function of a module of the same name in
// the current package without an import (`HxxComponentTag`). Before, Haxe
// reported `Unknown identifier : Tally` for `<Tally>` in `shelf.Shelf`. The
// same fixture proves that whatever Haxe already finds keeps its meaning: a
// local variable, an import, and a parent-package class that is a component,
// although `shelf` declares a module field of each name. Both profiles must
// render the same markup.
{
  const expectedModuleTags = {
    packageField: "<span><b>No. 1</b></span>",
    packageFieldInChild: "<section><b>2</b></section>",
    local: "<u>3</u>",
    imported: "<i>6</i>",
    componentType: '<meter data-source="class" value="4"></meter>',
    localDynamicTag: '<h2 class="heading">Title</h2>',
    aliasedOverEnum: "<b>7</b>",
    narrowImportOverEnum: "<b>button:8</b>"
  };
  const moduleTagsTranscript = (output: string): unknown => {
    const line = output.trim().split(/\r?\n/).at(-1) ?? "";
    return JSON.parse(line.slice(line.indexOf("{"))) as unknown;
  };
  run("haxe", ["tests/genes-ts/snapshot/react/build-module-tags.hxml"]);
  const moduleTagsDir = "tests/genes-ts/snapshot/react/out/module-tags/src-gen";
  const shelfSource = readFileSync(
    path.join(repoRoot, moduleTagsDir, "shelf/Shelf.tsx"), "utf8");
  ok(shelfSource.includes('import {Tally_Fields_} from "./Tally.js"')
    && shelfSource.includes(
      "<Tally_Fields_.Tally count={1} format={function (count: number) {"),
    "a same-package tag imports the module field, and its callback prop "
    + "keeps the contextual type");
  ok(shelfSource.includes("return <Tally count={3} />;")
    && shelfSource.includes("return <Gauge level={4} />;")
    && !shelfSource.includes("Gauge_Fields_"),
    "a local variable and a component class keep their meaning");
  cpSync(
    path.join(repoRoot,
      "tests/genes-ts/snapshot/react/module-tags/fixtures/gauge-component.ts"),
    path.join(repoRoot, moduleTagsDir, "shelf/gauge-component.ts"));
  assertNoUnsafeTypes({
    repoRoot,
    generatedDir: moduleTagsDir,
    fileExts: [".ts", ".tsx"],
    ignoreTopLevelDirs: ["genes", "haxe"]
  });
  runGeneratedTypeScriptMatrix(
    "tests/genes-ts/snapshot/react/tsconfig.module-tags.json");
  deepStrictEqual(moduleTagsTranscript(capture("node",
    ["tests/genes-ts/snapshot/react/out/module-tags/dist/index.js"])),
  expectedModuleTags, "TSX module tags");

  run("haxe", ["tests/genes-ts/snapshot/react/build-module-tags-classic.hxml"]);
  cpSync(
    path.join(repoRoot,
      "tests/genes-ts/snapshot/react/module-tags/fixtures/gauge-component.js"),
    path.join(repoRoot,
      "tests/genes-ts/snapshot/react/out/module-tags-classic/shelf/gauge-component.js"));
  deepStrictEqual(moduleTagsTranscript(capture("node",
    ["tests/genes-ts/snapshot/react/out/module-tags-classic/index.js"])),
  expectedModuleTags, "classic module tags");
}

// A component tag accepts `aria-*` and `data-*` names that the component does
// not declare, as TypeScript does. Each component reports the names, values,
// and value types that it received, so equal text from the four profiles
// proves that no profile drops, renames, or converts an attribute.
{
  const expectedAttributes = {
    text: "<p>label=L:string|aria-label=Close:string|data-test-id=t:string</p>",
    values: "<p>label=L:string|data-int=1:number|data-float=1.5:number"
      + "|data-bool=false:boolean|aria-busy=true:boolean</p>",
    noProps: "<hr/>",
    optional: "<p>aria-label=A:string</p>",
    declared: '<p title="D">aria-label=D:string|data-count=3:number'
      + "|aria-describedby=other:string</p>",
    generic: '<p title="n:4">value=4:number|data-kind=open:string</p>',
    concrete: '<p title="n:5">value=5:number|aria-label=C:string</p>',
    genericDeclared:
      '<p title="n:6">data-value=6:number|data-kind=declared:string</p>',
    elementChild: '<div title="data-slot=one:string"><b>x</b></div>',
    nodeChild:
      '<div title="label=N:string|aria-live=polite:string">text<i>y</i></div>',
    inherited: '<p title="I2">label=I:string|level=2:number|unread=true:boolean'
      + "|data-unread=3:number|data-level=2:string</p>",
    wrapped: "<p>label=W:string|aria-label=wrapped:string</p>",
    memoized: "<p>label=M:string|aria-label=memo:string</p>",
    forwarded: '<p title="ref">label=F:string|data-forward=f:string</p>',
    classComponent: "<p>label=K:string|data-card=c:string</p>",
    suspense: "<b>ready</b>",
    spread: "<p>label=S:string|data-id=7:number|aria-hidden=true:boolean"
      + "|aria-label=after:string</p>",
    weakSpread: "<p>data-only=d:string|aria-label=O:string</p>",
    declaredBySpread:
      '<p title="R">aria-label=R:string|data-extra=e:string|data-count=8:number</p>',
    absent: "<p>label=L:string|aria-label=undefined:undefined</p>",
    ordered: "<p>data-first=first:string|label=label:string|aria-label=last:string</p>",
    order: "first>label>last"
  };
  const fixtureRoot = "tests/genes-ts/snapshot/react/hyphenated-props/fixtures";
  const outputRoot = "tests/genes-ts/snapshot/react/out/hyphenated-props";
  const buildProfile = (
    profile: string, sourceDir: string, runtimeDir: string,
    runtimeExtension: "ts" | "js"
  ): void => {
    run("haxe",
      [`tests/genes-ts/snapshot/react/build-hyphenated-props-${profile}.hxml`]);
    mkdirSync(path.join(repoRoot, runtimeDir), { recursive: true });
    const runtime = `observed-components.${runtimeExtension}`;
    cpSync(path.join(repoRoot, fixtureRoot, runtime),
      path.join(repoRoot, runtimeDir, runtime));
    if (runtimeExtension === "ts")
      assertNoUnsafeTypes({
        repoRoot,
        generatedDir: sourceDir,
        fileExts: [".ts", ".tsx"],
        ignoreTopLevelDirs: ["genes", "haxe"]
      });
  };
  const assertAttributes = (profile: string, entry: string): void => {
    const line = capture("node", [entry]).trim().split(/\r?\n/).at(-1) ?? "";
    deepStrictEqual(JSON.parse(line.slice(line.indexOf("{"))),
      expectedAttributes, `${profile} aria-* and data-* attributes`);
  };

  const tsxDir = `${outputRoot}/tsx/src-gen`;
  buildProfile("tsx", tsxDir, tsxDir, "ts");
  const tsxSource = readFileSync(
    path.join(repoRoot, tsxDir, "HyphenatedPropsMain.tsx"), "utf8");
  ok(tsxSource.includes(
    '<HyphenatedPropsMain.Plain label="L" aria-label="Close" data-test-id="t" />'
  ), "TSX keeps the authored attributes");
  runGeneratedTypeScriptMatrix(
    "tests/genes-ts/snapshot/react/tsconfig.hyphenated-props-tsx.json");
  assertAttributes("TSX", `${outputRoot}/tsx/dist/index.js`);

  // `createElement` checks its property object, so the props type argument
  // lists the undeclared names. Declared names stay out of that list.
  const tsDir = `${outputRoot}/ts/src-gen`;
  buildProfile("ts", tsDir, tsDir, "ts");
  const tsSource = readFileSync(
    path.join(repoRoot, tsDir, "HyphenatedPropsMain.ts"), "utf8");
  const optionalNames = (names: string): string =>
    `Partial<Record<${names}, string | number | boolean | null | undefined>>`;
  ok(tsSource.includes(
    ".createElement<React__genes_jsx.ComponentPropsWithRef<"
    + "typeof HyphenatedPropsMain.Declared> & "
    + optionalNames('"aria-describedby"') + ">(HyphenatedPropsMain.Declared, "
  ), "typed createElement names only the attributes that are not declared");
  ok(tsSource.includes(
    ".createElement<GenericProps<number> & " + optionalNames('"data-kind"')
    + ">(HyphenatedPropsMain.Generic, "
  ), "typed createElement keeps the inferred props of a generic component");
  // TypeScript rejects a spread that shares no name with all-optional props.
  ok(tsSource.includes(
    "typeof HyphenatedPropsMain.Optional> & "
    + optionalNames('"aria-label" | "data-only"')
    + ">(HyphenatedPropsMain.Optional, ({...onlyData"
  ), "typed createElement names the undeclared attributes of a spread");
  runGeneratedTypeScriptMatrix(
    "tests/genes-ts/snapshot/react/tsconfig.hyphenated-props-ts.json");
  assertAttributes("typed createElement", `${outputRoot}/ts/dist/index.js`);

  buildProfile("jsx", `${outputRoot}/jsx/src-gen`, `${outputRoot}/jsx/dist`, "js");
  runTypeScript("apiBridge", [
    "-p", "tests/genes-ts/snapshot/react/tsconfig.hyphenated-props-jsx.json"
  ]);
  assertAttributes("JSX", `${outputRoot}/jsx/dist/index.js`);

  buildProfile("classic", `${outputRoot}/classic`, `${outputRoot}/classic`, "js");
  assertAttributes("classic JavaScript", `${outputRoot}/classic/index.js`);
}

run("haxe", ["tests/genes-ts/snapshot/react/build-tsx.hxml"]);
assertNoGeneratedDomSupportGraph(
  "tests/genes-ts/snapshot/react/out/tsx/src-gen"
);
copyTsxFixtures("tests/genes-ts/snapshot/react/out/tsx/src-gen");
const automaticTsxSource = readFileSync(
  path.join(repoRoot, "tests/genes-ts/snapshot/react/out/tsx/src-gen/Main.tsx"),
  "utf8"
);
ok(automaticTsxSource.startsWith('import type {JSX} from "react"'),
  "typed TSX imports the configured module-scoped JSX namespace");
ok(automaticTsxSource.includes(
  "MouseEvent<HTMLAnchorElement>"
), "TSX preserves the complete anchor event target as an ambient DOM type");
ok(automaticTsxSource.includes(
  "ChangeEvent<HTMLInputElement>"
), "TSX preserves the complete input event target as an ambient DOM type");
ok(automaticTsxSource.includes('event.currentTarget.protocol = "https:"'),
  "HXX exposes anchor APIs beyond the focused compatibility facade");
ok(automaticTsxSource.includes("event.target.setSelectionRange(0, 0)"),
  "HXX exposes the complete standard input API");
ok(!automaticTsxSource.includes("./js/html"));
ok(automaticTsxSource.includes(
  "const optionalChildSpreadHtml: JSX.Element = <strong>nested child</strong>"
) && automaticTsxSource.includes(
  "<Main.RequiredChild {...optionalChildren}>{optionalChildSpreadHtml}</Main.RequiredChild>"
), "a generated static component keeps its child-before-parent evaluation seam");
ok(automaticTsxSource.includes(
  "<Main.RequiredChild {...presentOptionalChildren}>{optionalChildOverrideHtml}</Main.RequiredChild>"
), "required children remain typed after the conservative static-tag boundary");
ok(automaticTsxSource.includes(
  "<Main.RequiredChildList>{childArray}</Main.RequiredChildList>"
), "TSX preserves one array-valued child for an array children contract");
ok(automaticTsxSource.includes(
  "strokeDasharray={dashPattern} strokeDashoffset={dashOffset}"
), "TSX preserves canonical checked React SVG dash properties");
ok(automaticTsxSource.includes(
  "<form action={Main.syncFormAction} />"
), "TSX preserves a named synchronous React 19 form action");
ok(automaticTsxSource.includes(
  "<form action={Main.asyncFormAction} />"
), "TSX preserves a named asynchronous React 19 form action");
ok(automaticTsxSource.includes(
  "<form action={function (formData: FormData) {"
), "a form-action union contextually types the inline FormData parameter");
ok(automaticTsxSource.includes(
  "<button formAction={Main.syncFormAction}>Save</button>"
) && automaticTsxSource.includes(
  '<input type="submit" formAction={Main.asyncFormAction} />'
), "button and input preserve the same checked React 19 formAction contract");
const importedStatusTree = sourceSection(
  automaticTsxSource,
  "const createSignal:",
  "const GenericInt:"
);
ok(importedStatusTree.includes(
  'const statusEl = {"label": "Count" as const, "value": summary()}'
) && importedStatusTree.includes(
  '<Status label={statusEl.label} value={statusEl.value}>'
), "an imported HXX component keeps prop evaluation in a readable ordinary object");
strictEqual(importedStatusTree.includes("__genesJsxProp"), false,
  "a fully accounted HXX prop carrier does not leak protocol fields into TSX");
const canonicalChildTree = sourceSection(
  automaticTsxSource,
  "static renderChildList(",
  "static renderOrderedChildList("
);
ok(canonicalChildTree.includes(
  "return <div><span>{first}</span><strong>{second}</strong><Button label=\"Save\" />"
), "pure one-use HXX children remain one canonical nested TSX tree");
strictEqual(canonicalChildTree.includes("span: JSX.Element"), false);
strictEqual(canonicalChildTree.includes("strong: JSX.Element"), false);

const orderedChildTree = sourceSection(
  automaticTsxSource,
  "static renderOrderedChildList(",
  "static renderAuthoredChild("
);
ok(orderedChildTree.includes(
  'Main.recordJsxEvaluation("parent")'
) && orderedChildTree.includes(
  'Main.recordJsxEvaluation("first")'
) && orderedChildTree.includes(
  'Main.recordJsxEvaluation("second")'
), "effectful JSX values retain explicit evaluation steps");
ok(orderedChildTree.includes("const span: JSX.Element = <span>{tmp1}</span>"),
  "a child that cannot cross a later effectful sibling retains its local");
ok(orderedChildTree.includes("{span}<strong>{tmp3}</strong>"),
  "only the final reorder-safe child is inlined around sequenced values");

const authoredChildTree = sourceSection(
  automaticTsxSource,
  "static renderAuthoredChild(",
  "static renderSharedChild("
);
ok(authoredChildTree.includes("const child: JSX.Element = <span>{label}</span>"),
  "a one-use authored JSX local remains an authored local");
const sharedChildTree = sourceSection(
  automaticTsxSource,
  "static renderSharedChild(",
  "static recordJsxEvaluation("
);
ok(sharedChildTree.includes("const child: JSX.Element = <span>{label}</span>"));
ok(sharedChildTree.includes("return <div>{child}{child}</div>"),
  "a shared JSX value retains one declaration and both reads");
assertNoUnsafeTypes({
  repoRoot,
  generatedDir: "tests/genes-ts/snapshot/react/out/tsx/src-gen",
  fileExts: [".ts", ".tsx"],
  ignoreTopLevelDirs: ["genes", "haxe", "js", "tink", "components"]
});
runGeneratedTypeScriptMatrix(
  "tests/genes-ts/snapshot/react/tsconfig.tsx.json"
);
run("node", ["tests/genes-ts/snapshot/react/out/tsx/dist/index.js"]);

run("haxe", ["tests/genes-ts/snapshot/react/build-tsx-jsx-source.hxml"]);
assertNoGeneratedDomSupportGraph(
  "tests/genes-ts/snapshot/react/out/tsx-jsx-source/src-gen"
);
copyTsxFixtures("tests/genes-ts/snapshot/react/out/tsx-jsx-source/src-gen");
assertNoUnsafeTypes({
  repoRoot,
  generatedDir: "tests/genes-ts/snapshot/react/out/tsx-jsx-source/src-gen",
  fileExts: [".ts", ".tsx"],
  ignoreTopLevelDirs: ["genes", "haxe", "js", "tink", "components"]
});
runGeneratedTypeScriptMatrix(
  "tests/genes-ts/snapshot/react/tsconfig.tsx-jsx-source.json"
);
run("node", ["tests/genes-ts/snapshot/react/out/tsx-jsx-source/dist/index.js"]);

// A module can use Genes' React element type without containing HXX markup.
// The emitted annotation still names the module-scoped JSX namespace, so the
// import must follow type use rather than `JsxPlan` marker presence alone.
run("haxe", ["tests/genes-ts/snapshot/react/build-tsx-type-only-jsx.hxml"]);
const typeOnlyJsxSource = readFileSync(
  path.join(
    repoRoot,
    "tests/genes-ts/snapshot/react/out/tsx-type-only-jsx/src-gen/TypeOnlyJsxMain.tsx"
  ),
  "utf8"
);
ok(typeOnlyJsxSource.startsWith('import type {JSX} from "react"\n'));
ok(typeOnlyJsxSource.includes("JSX.Element"));
ok(typeOnlyJsxSource.includes("export function renderWithoutMarkup"));
ok(!typeOnlyJsxSource.includes('import * as React'));
runGeneratedTypeScriptMatrix(
  "tests/genes-ts/snapshot/react/tsconfig.tsx-type-only-jsx.json"
);

// `genes.react.Element` has the same `JSX.Element` type spelling in ordinary
// `.ts` output. A module-scoped JSX namespace therefore needs the same
// type-only import even though this profile cannot contain TSX syntax.
run("haxe", ["tests/genes-ts/snapshot/react/build-ts-type-only-jsx.hxml"]);
const typeOnlyJsxTsSource = readFileSync(
  path.join(
    repoRoot,
    "tests/genes-ts/snapshot/react/out/ts-type-only-jsx/src-gen/TypeOnlyJsxMain.ts"
  ),
  "utf8"
);
ok(typeOnlyJsxTsSource.startsWith('import type {JSX} from "react"\n'));
ok(typeOnlyJsxTsSource.includes("JSX.Element"));
ok(typeOnlyJsxTsSource.includes("export function renderWithoutMarkup"));
ok(!typeOnlyJsxTsSource.includes('import * as React'));
runGeneratedTypeScriptMatrix(
  "tests/genes-ts/snapshot/react/tsconfig.ts-type-only-jsx.json"
);

rmrf("tests/genes-ts/snapshot/react/out/tsx-classic");
run("haxe", ["tests/genes-ts/snapshot/react/build-tsx-classic.hxml"]);
assertNoGeneratedDomSupportGraph(
  "tests/genes-ts/snapshot/react/out/tsx-classic/src-gen"
);
copyTsxFixtures("tests/genes-ts/snapshot/react/out/tsx-classic/src-gen");
assertNoUnsafeTypes({
  repoRoot,
  generatedDir: "tests/genes-ts/snapshot/react/out/tsx-classic/src-gen",
  fileExts: [".ts", ".tsx"],
  ignoreTopLevelDirs: ["genes", "haxe", "js", "tink", "components"]
});
runGeneratedTypeScriptMatrix(
  "tests/genes-ts/snapshot/react/tsconfig.tsx.classic.json"
);
run("node", ["tests/genes-ts/snapshot/react/out/tsx-classic/dist/index.js"]);

run("haxe", ["tests/genes-ts/snapshot/react/build-ts.hxml"]);
assertNoGeneratedDomSupportGraph(
  "tests/genes-ts/snapshot/react/out/ts/src-gen"
);
copyTsxFixtures("tests/genes-ts/snapshot/react/out/ts/src-gen");
const typedCreateElementSource = readFileSync(
  path.join(repoRoot, "tests/genes-ts/snapshot/react/out/ts/src-gen/Main.ts"),
  "utf8"
);
ok(typedCreateElementSource.startsWith('import type {JSX} from "react"'),
  "typed createElement output imports the configured JSX namespace too");
ok(typedCreateElementSource.includes(
  "createElement<GenericValueProps<number>>(Main.GenericValue"
), "typed createElement preserves the Haxe-inferred generic component props");
ok(!typedCreateElementSource.includes(
  "ComponentPropsWithRef<typeof Main.GenericValue>"
), "typed createElement does not widen a generic component contract to unknown");
ok(typedCreateElementSource.includes(
  "ComponentPropsWithRef<typeof Button>"
), "concrete function components keep React's concise utility-type path");
ok(typedCreateElementSource.includes(
  "ComponentPropsWithRef<typeof TypedButton>"
), "metadata-backed component wrappers keep their emitted React prop contract");
ok(typedCreateElementSource.includes(
  'const statusEl = {"__genesJsxPropName": "label"'
) && typedCreateElementSource.includes(
  "label: statusEl.__genesJsxPropValue"
), "plain TypeScript keeps the established createElement carrier schedule");
ok(typedCreateElementSource.includes(
  "createElement(Main.RequiredChild, ({...optionalChildren, children: optionalChildSpreadHtml}"
), "typed createElement puts a required nested child in the checked property object");
ok(typedCreateElementSource.includes(
  "createElement(Main.RequiredChild, ({...presentOptionalChildren, children: optionalChildOverrideHtml}"
), "typed createElement emits nested children after an optional spread value");
ok(typedCreateElementSource.includes(
  "createElement(Main.RequiredChildList, ({children: childArray}"
), "typed createElement preserves one array-valued child without wrapping it again");
ok(typedCreateElementSource.includes(
  "children: [multipleRequiredChildrenHtml, multipleRequiredChildrenHtml1]"
), "typed createElement aggregates several children for a required array contract");
ok(typedCreateElementSource.includes(
  "strokeDasharray: dashPattern, strokeDashoffset: dashOffset"
), "typed createElement preserves checked React SVG dash properties");
ok(typedCreateElementSource.includes(
  'createElement("form", ({action: Main.syncFormAction} satisfies'
), "typed createElement preserves a named synchronous form action");
ok(typedCreateElementSource.includes(
  'createElement("form", ({action: Main.asyncFormAction} satisfies'
), "typed createElement preserves a named asynchronous form action");
const typedCreateElementChildren = sourceSection(
  typedCreateElementSource,
  "static renderChildList(",
  "static renderOrderedChildList("
);
ok(typedCreateElementChildren.includes(
  'const tmp: JSX.Element = React__genes_jsx.createElement("span", null, first)'
) && typedCreateElementChildren.includes(
  'return React__genes_jsx.createElement("div", null, tmp, tmp1'
), "plain TypeScript createElement output retains its established lowering");
assertNoUnsafeTypes({
  repoRoot,
  generatedDir: "tests/genes-ts/snapshot/react/out/ts/src-gen",
  fileExts: [".ts", ".tsx"],
  ignoreTopLevelDirs: ["genes", "haxe", "js", "tink", "components"]
});
runGeneratedTypeScriptMatrix(
  "tests/genes-ts/snapshot/react/tsconfig.ts.json"
);
run("node", ["tests/genes-ts/snapshot/react/out/ts/dist/index.js"]);

// One Haxe source file now owns a runtime differential between real TSX and
// classic ESM. Static intent remains readable TSX, while a runtime string tag
// deliberately exercises the shared createElement capability in both modes.
run("haxe", ["tests/genes-ts/snapshot/react/build-dual-tsx.hxml"]);
copyDualComponentFixtures(
  "tests/genes-ts/snapshot/react/out/dual-tsx/src-gen",
  "ts"
);
const dualTsxTreeBeforeInjectedFailure = captureGeneratedTree(
  "tests/genes-ts/snapshot/react/out/dual-tsx/src-gen"
);
const sourcePropsPlanningFailure = spawnSync(
  "haxe",
  [
    "tests/genes-ts/snapshot/react/build-dual-tsx.hxml",
    "-D",
    "genes.jsx_source_props_test_fail_before_emission"
  ],
  { cwd: repoRoot, encoding: "utf8" }
);
strictEqual(sourcePropsPlanningFailure.status === 0, false,
  "the private source-props planning failure unexpectedly compiled");
ok(`${sourcePropsPlanningFailure.stdout}${sourcePropsPlanningFailure.stderr}`.includes(
  "[GTS-JSX-SOURCE-PROPS-002]"
), "the injected source-props planning failure lost its stable diagnostic");
deepStrictEqual(
  captureGeneratedTree("tests/genes-ts/snapshot/react/out/dual-tsx/src-gen"),
  dualTsxTreeBeforeInjectedFailure,
  "an early source-props planning failure changed the published TSX tree"
);
const sourceInlineFailure = spawnSync(
  "haxe",
  [
    "tests/genes-ts/snapshot/react/build-dual-tsx.hxml",
    "-D",
    "genes.jsx_source_inline_test_fail_after_emission"
  ],
  { cwd: repoRoot, encoding: "utf8" }
);
strictEqual(sourceInlineFailure.status === 0, false,
  "the private source-inline consistency failure unexpectedly compiled");
ok(`${sourceInlineFailure.stdout}${sourceInlineFailure.stderr}`.includes(
  "[GTS-JSX-SOURCE-INLINE-004]"
), "the injected source-inline failure lost its stable diagnostic");
deepStrictEqual(
  captureGeneratedTree("tests/genes-ts/snapshot/react/out/dual-tsx/src-gen"),
  dualTsxTreeBeforeInjectedFailure,
  "a late source-inline consistency failure changed the published TSX tree"
);
const sourcePropsFailure = spawnSync(
  "haxe",
  [
    "tests/genes-ts/snapshot/react/build-dual-tsx.hxml",
    "-D",
    "genes.jsx_source_props_test_fail_after_emission"
  ],
  { cwd: repoRoot, encoding: "utf8" }
);
strictEqual(sourcePropsFailure.status === 0, false,
  "the private source-props consistency failure unexpectedly compiled");
ok(`${sourcePropsFailure.stdout}${sourcePropsFailure.stderr}`.includes(
  "[GTS-JSX-SOURCE-PROPS-003]"
), "the injected source-props failure lost its stable diagnostic");
deepStrictEqual(
  captureGeneratedTree("tests/genes-ts/snapshot/react/out/dual-tsx/src-gen"),
  dualTsxTreeBeforeInjectedFailure,
  "a late source-props consistency failure changed the published TSX tree"
);
const dualTsxSource = readFileSync(
  path.join(repoRoot, "tests/genes-ts/snapshot/react/out/dual-tsx/src-gen/DualJsxMain.tsx"),
  "utf8"
);
const worldArchiveHaxe = readFileSync(
  path.join(repoRoot, "tests/genes-ts/snapshot/react/src/WorldArchive.hx"),
  "utf8"
);
ok(worldArchiveHaxe.includes("@:genes.reactComponent")
  && !worldArchiveHaxe.includes("@:genes.moduleFunction")
  && !worldArchiveHaxe.includes("@:jsx_inline_markup"),
"the canonical component source needs only the React role marker");
const dualTsxWorldArchive = readFileSync(
  path.join(repoRoot,
    "tests/genes-ts/snapshot/react/out/dual-tsx/src-gen/WorldArchive.tsx"),
  "utf8"
);
const retainedImportedStatusTsx = readFileSync(
  path.join(repoRoot,
    "tests/genes-ts/snapshot/react/out/dual-tsx/src-gen/RetainedImportedStatusView.tsx"),
  "utf8"
);
const retainedTsxProps = retainedImportedStatusTsx.indexOf(
  'const tmp = {"label": "Nested" as const, "value": recordCarrierProp(props.value)}'
);
const retainedTsxChild = retainedImportedStatusTsx.indexOf(
  "const tmp1: JSX.Element = <RetainedObservableComponents.Child />"
);
const retainedTsxParent = retainedImportedStatusTsx.indexOf(
  "<DirectParent label={tmp.label} value={tmp.value}>"
);
ok(retainedTsxProps >= 0
  && retainedTsxProps < retainedTsxChild
  && retainedTsxChild < retainedTsxParent,
"source TSX projects nested carrier props without moving their child-first schedule");
strictEqual(retainedImportedStatusTsx.includes("__genesJsxProp"), false,
  "a fully accounted nested HXX carrier does not leak protocol fields into TSX");
ok(dualTsxWorldArchive.includes(
  "export function WorldArchive(props: WorldArchiveProps): JSX.Element"
), "same-name Haxe module/function emits one direct TSX component");
ok(!dualTsxWorldArchive.includes("WorldArchive_Fields_")
  && !dualTsxWorldArchive.includes("setHxClass")
  && !dualTsxWorldArchive.includes("WorldArchive.WorldArchive ="),
"direct TSX component has no synthetic owner, registration, or static bridge");
strictEqual(
  dualTsxSource.match(/import \{WorldArchive\} from "\.\/WorldArchive\.js"/g)?.length,
  1,
  "direct and aliased Haxe imports share one exact ESM component binding"
);
ok(dualTsxSource.includes(
  'const sameNameDirect: JSX.Element = <WorldArchive bundleName="Direct" />'
) && dualTsxSource.includes(
  'const sameNameAliased: JSX.Element = <WorldArchive bundleName="Aliased" />'
), "direct and aliased Haxe imports both render through the direct binding");
strictEqual(existsSync(path.join(repoRoot,
  "tests/genes-ts/snapshot/react/out/dual-tsx/src-gen/UnusedComponent.tsx")),
false, "the React marker does not retain an otherwise dead component");
strictEqual(dualTsxSource.includes("data-planning-only"), false,
  "a compiler-internal HXX field reached source output");
ok(dualTsxSource.includes("<main {...rootProps}>"));
ok(dualTsxSource.includes(
  "const tree1: JSX.Element = <main {...rootProps}><h1>{heading}</h1>{fragment}</main>"
), "TSX removes the exact compiler child but does not guess why Haxe suffixed the parent name");
strictEqual(dualTsxSource.includes(
  "const tree: JSX.Element = <h1>{heading}</h1>"
), false, "the parser-owned nested heading declaration is omitted");
ok(dualTsxSource.includes("React__genes_jsx.createElement(runtimeTag"));
ok(dualTsxSource.includes(
  'const privateDynamicProps = {"__genesJsxPropName": "data-private"'
) && dualTsxSource.includes(
  'createElement(runtimeTag, {"data-private": privateDynamicProps.__genesJsxPropValue}'
), "a dynamic HXX tag keeps the carrier representation used by createElement");
ok(dualTsxSource.includes(
  'const liftedPropsTail = {"__genesJsxPropName": "data-tail"'
) && dualTsxSource.includes(
  'data-tail={liftedPropsHead.__genesJsxPropNext.__genesJsxPropValue}'
), "a separately evaluated prop-list tail is not flattened or evaluated twice");
strictEqual(dualTsxSource.includes(
  'const liftedPropsHead = {"data-head"'
), false, "a lifted prop-list tail cannot authorize an ordinary-object rewrite");
ok(dualTsxSource.includes(
  'const forgedSafeProps = {"data-safe": DualJsxMain.nextPropValue()}'
) && dualTsxSource.includes(
  '<div data-safe={forgedSafeProps["data-safe"]}>S</div>'
), "a forgeable candidate is safe when complete accounting admits its sole root");
ok(dualTsxSource.includes(
  'const forgedSharedProps = {"__genesJsxPropName": "data-shared"'
) && dualTsxSource.includes(
  'data-shared={forgedSharedProps.__genesJsxPropValue}'
) && dualTsxSource.includes(
  'createElement(runtimeTag, {"data-shared": forgedSharedProps.__genesJsxPropValue}'
), "static and dynamic roots sharing one forged carrier retain the linked representation");
ok(dualTsxSource.includes(
  'const nestedSharedProps = {"__genesJsxPropName": "data-nested-shared"'
) && dualTsxSource.match(
  /data-nested-shared=\{nestedSharedProps\.__genesJsxPropValue\}/g
)?.length === 2,
"two nested HXX elements sharing one carrier retain its linked representation");
ok(dualTsxSource.includes(
  'const malformedTerminalProps = {"__genesJsxPropName": "data-terminal"'
) && dualTsxSource.includes('"hiddenEffect": DualJsxMain.nextPropValue()'),
"an effectful extra terminal field cannot be erased by source projection");
ok(dualTsxSource.includes(
  'const reorderedCarrierProps = {"__genesJsxPropValue": DualJsxMain.nextPropValue()'
) && dualTsxSource.includes(
  'data-reordered={reorderedCarrierProps.__genesJsxPropValue}'
), "reordered protocol fields retain the linked representation");
const dualTsxCallArgument = sourceSection(
  dualTsxSource,
  "static renderSameExpressionOrder(",
  "static renderNestedNameScope("
);
ok(dualTsxCallArgument.includes("const OrderedComponent_1: JSX.Element")
  && dualTsxCallArgument.includes(
    "return DualJsxMain.keepElement(tmp, <div>{OrderedComponent_1}</div>)"
  ), "a parent nested in a call argument remains outside the closed rewrite grammar");
const dualTsxStaticOrder = sourceSection(
  dualTsxSource,
  "static renderStaticTagReadOrder(",
  "static renderDirectImportOrder("
);
ok(dualTsxStaticOrder.includes(
  "const tmp: JSX.Element = <ObservableComponents.Child />"
) && dualTsxStaticOrder.includes(
  "return <ObservableComponents.Parent>{tmp}</ObservableComponents.Parent>"
), "TSX retains the child local when an extern static tag read is observable");
const dualTsxDirectImportOrder = sourceSection(
  dualTsxSource,
  "static renderDirectImportOrder(",
  "static renderDirectAssignment("
);
ok(dualTsxDirectImportOrder.includes(
  "const tmp: JSX.Element = <DirectChild />"
) && dualTsxDirectImportOrder.includes(
  "return <DirectParent>{tmp}</DirectParent>"
), "TSX retains the child-first schedule for live direct ESM imports");
const dualTsxDirectAssignment = sourceSection(
  dualTsxSource,
  "static renderDirectAssignment(",
  "static renderLocalComponentTags("
);
ok(dualTsxDirectAssignment.includes(
  "result = <section><span>assigned</span></section>"
) && !dualTsxDirectAssignment.includes("span: JSX.Element"),
"a direct local assignment consumes its exact generated child fact");
const dualTsxLocalComponents = sourceSection(
  dualTsxSource,
  "static renderLocalComponentTags(",
  "static renderCapturedChild("
);
ok(dualTsxLocalComponents.includes("return <Parent><Child /></Parent>")
  && !dualTsxLocalComponents.includes("Child_1: JSX.Element"),
"component tags held in locals are safe lexical reads");
const dualTsxCapturedChild = sourceSection(
  dualTsxSource,
  "static renderCapturedChild(",
  "static LocalParent("
);
ok(dualTsxCapturedChild.includes(
  "const child: JSX.Element = <span>captured</span>"
) && dualTsxCapturedChild.includes("return <div>{child}</div>"),
"a child captured by a callback retains its declaration");
strictEqual(dualTsxSource.includes("__hxx"), false,
  "parser-only HXX provenance markers never reach TSX source");
ok(dualTsxSource.includes(
  "<dialog open closedby=\"any\" onCancel={function (event: import('react').SyntheticEvent<HTMLDialogElement>)"
), "TSX preserves canonical dialog props and the exact event target");
ok(dualTsxSource.includes(
  "onClose={DualJsxMain.handleDialogClose}"
), "TSX accepts a safely broader named dialog event handler");
ok(dualTsxSource.includes(
  '<input aria-label="Ref target" ref={function (element: HTMLInputElement | null)'
), "TSX preserves the checked callback ref and exact input target");
ok(dualTsxSource.includes(
  'ref={DualJsxMain.handleInputRef}'
), "TSX preserves a reusable named input ref without an adapter");
ok(dualTsxSource.includes(
  '<input aria-label="Null ref" ref={null}'
), "TSX distinguishes an explicit null ref from property omission");
ok(dualTsxSource.includes(
  '<svg aria-label="SVG ref" ref={function (element: SVGElement | null)'
), "TSX gives SVG refs their own browser element family");
ok(dualTsxSource.includes(
  '<button type="button" autoFocus ref={function (element: HTMLButtonElement | null)'
), "TSX preserves button autoFocus and the exact HTMLButtonElement callback ref");
ok(dualTsxSource.includes(
  "onClick={function (event: import('react').MouseEvent<HTMLButtonElement>)"
), "TSX preserves the exact HTMLButtonElement click event target");
ok(dualTsxSource.includes(
  '{"type": "button" as const, "ref": buttonRefObject, "className": DualJsxMain.buttonClass()}'
), "TSX keeps string literal union attributes narrow on lifted prop carriers");
ok(dualTsxSource.includes(
  'ref={DualJsxMain.handleButtonRef}'
), "TSX preserves a reusable named button ref without an adapter");
ok(dualTsxSource.includes(
  '<textarea aria-label="Keyboard modifiers" onKeyDown={function (event: import(\'react\').KeyboardEvent<HTMLElement>)'
) && dualTsxSource.includes("event.shiftKey")
  && dualTsxSource.includes("event.altKey")
  && dualTsxSource.includes("event.ctrlKey")
  && dualTsxSource.includes("event.metaKey"),
"TSX preserves typed React KeyboardEvent and direct Boolean modifier reads");
runGeneratedTypeScriptMatrix(
  "tests/genes-ts/snapshot/react/tsconfig.dual-tsx.json"
);

// Production builds deliberately do not retain arbitrary expression metadata.
// This test-only lane does, so a future refactor cannot accidentally broaden
// the closed wrapper grammar by calling the general JSX marker recognizer.
run("haxe", [
  "tests/genes-ts/snapshot/react/build-dual-tsx-retain-meta.hxml"
]);
const retainedMetadataTsxSource = readFileSync(
  path.join(
    repoRoot,
    "tests/genes-ts/snapshot/react/out/dual-tsx-retain-meta/src-gen/DualJsxMain.tsx"
  ),
  "utf8"
);
const retainedMetadataAssignment = sourceSection(
  retainedMetadataTsxSource,
  "static renderDirectAssignment(",
  "static renderLocalComponentTags("
);
ok(/const ([A-Za-z_$][\w$]*): JSX\.Element = <span>assigned<\/span>;[\s\S]*result = <section>{\1}<\/section>;/.test(
  retainedMetadataAssignment
), "an unreviewed typed metadata wrapper retains the generated child seam");
strictEqual(retainedMetadataTsxSource.includes("__hxx"), false,
  "parser-only HXX provenance markers never leak from the metadata control");

// The same marker must remain typed when a runtime String selects the
// intrinsic tag in plain `.ts` createElement output. Static intrinsic and
// component tags keep their stricter tag-specific property contracts.
run("haxe", ["tests/genes-ts/snapshot/react/build-dual-ts.hxml"]);
copyDualComponentFixtures(
  "tests/genes-ts/snapshot/react/out/dual-ts/src-gen",
  "ts"
);
const dualTsSource = readFileSync(
  path.join(repoRoot, "tests/genes-ts/snapshot/react/out/dual-ts/src-gen/DualJsxMain.ts"),
  "utf8"
);
const dualTsDirectImportOrder = sourceSection(
  dualTsSource,
  "static renderDirectImportOrder(",
  "static renderDirectAssignment("
);
ok(dualTsDirectImportOrder.includes(
  "const tmp: JSX.Element = React__genes_jsx.createElement(DirectChild, null)"
) && dualTsDirectImportOrder.includes(
  "return React__genes_jsx.createElement(DirectParent,"
), "typed createElement retains the direct-import child-first schedule");
const dualTsWorldArchive = readFileSync(
  path.join(repoRoot,
    "tests/genes-ts/snapshot/react/out/dual-ts/src-gen/WorldArchive.ts"),
  "utf8"
);
const retainedImportedStatusTs = readFileSync(
  path.join(repoRoot,
    "tests/genes-ts/snapshot/react/out/dual-ts/src-gen/RetainedImportedStatusView.ts"),
  "utf8"
);
ok(retainedImportedStatusTs.includes(
  'const tmp = {"__genesJsxPropName": "label"'
) && retainedImportedStatusTs.includes(
  "label: tmp.__genesJsxPropValue, value: tmp.__genesJsxPropNext.__genesJsxPropValue"
), "typed createElement keeps the established nested carrier representation");
ok(dualTsWorldArchive.includes(
  "export function WorldArchive(props: WorldArchiveProps): JSX.Element"
) && dualTsWorldArchive.includes("React__genes_jsx.createElement(\"article\"")
  && !dualTsWorldArchive.includes("WorldArchive_Fields_")
  && !dualTsWorldArchive.includes("setHxClass"),
"typed createElement keeps the same direct component contract");
assertNoUnsafeTypes({
  repoRoot,
  generatedDir: "tests/genes-ts/snapshot/react/out/dual-ts/src-gen",
  fileExts: [".ts"],
  ignoreTopLevelDirs: ["genes", "haxe", "js"]
});
ok(dualTsSource.includes(
  'React__genes_jsx.createElement(runtimeTag, {"data-mode": "dynamic"}, "D")'
), "typed createElement preserves the exact checked properties and child");
ok(!dualTsSource.includes(
  "ComponentPropsWithRef<typeof runtimeTag>"
), "runtime string props do not claim one statically known intrinsic contract");
strictEqual(dualTsSource.includes("__hxx"), false,
  "parser-only HXX provenance markers normalize in typed createElement output");
ok(dualTsSource.includes(
  'createElement("dialog", ({open: true, closedby: "any", onCancel: function (event: import(\'react\').SyntheticEvent<HTMLDialogElement>)'
), "typed createElement preserves checked dialog props and event typing");
ok(dualTsSource.includes(
  "onClose: DualJsxMain.handleDialogClose"
), "typed createElement retains the broader named dialog event handler");
ok(dualTsSource.includes(
  'createElement("input", ({"aria-label": "Ref target", ref: function (element: HTMLInputElement | null)'
), "typed createElement preserves the checked callback ref and exact input target");
ok(dualTsSource.includes(
  'ref: DualJsxMain.handleInputRef'
), "typed createElement preserves a reusable named input ref");
ok(dualTsSource.includes(
  'createElement("input", ({"aria-label": "Null ref", ref: null}'
), "typed createElement preserves an explicit null ref");
ok(dualTsSource.includes(
  'createElement("svg", ({"aria-label": "SVG ref", ref: function (element: SVGElement | null)'
), "typed createElement keeps SVG refs out of the HTMLElement family");
ok(dualTsSource.includes(
  'createElement("button", ({type: "button", autoFocus: true, ref: function (element: HTMLButtonElement | null)'
), "typed createElement preserves button autoFocus and HTMLButtonElement callback ref");
ok(dualTsSource.includes(
  'onClick: function (event: import(\'react\').MouseEvent<HTMLButtonElement>)'
), "typed createElement preserves HTMLButtonElement click target");
ok(dualTsSource.includes(
  '"__genesJsxPropValue": "button" as const'
), "typed createElement keeps lifted carrier string literals narrow");
ok(dualTsSource.includes(
  'ref: DualJsxMain.handleButtonRef'
), "typed createElement preserves a reusable named button ref");
ok(dualTsSource.includes(
  'createElement("textarea", ({"aria-label": "Keyboard modifiers", onKeyDown: function (event: import(\'react\').KeyboardEvent<HTMLElement>)'
) && dualTsSource.includes("event.shiftKey")
  && dualTsSource.includes("event.altKey")
  && dualTsSource.includes("event.ctrlKey")
  && dualTsSource.includes("event.metaKey"),
"typed createElement preserves typed React KeyboardEvent and direct Boolean modifier reads");
runGeneratedTypeScriptMatrix(
  "tests/genes-ts/snapshot/react/tsconfig.dual-ts.json"
);

run("haxe", ["tests/genes-ts/snapshot/react/build-dual-classic.hxml"]);
copyDualComponentFixtures(
  "tests/genes-ts/snapshot/react/out/dual-classic",
  "js"
);
const dualClassicSource = readFileSync(
  path.join(repoRoot, "tests/genes-ts/snapshot/react/out/dual-classic/DualJsxMain.js"),
  "utf8"
);
const dualClassicDirectImportOrder = sourceSection(
  dualClassicSource,
  "static renderDirectImportOrder(",
  "static renderDirectAssignment("
);
ok(dualClassicDirectImportOrder.includes(
  "const tmp = React__genes_jsx.createElement(DirectChild, null)"
) && dualClassicDirectImportOrder.includes(
  "return React__genes_jsx.createElement(DirectParent, null, tmp)"
), "classic createElement retains the direct-import child-first schedule");
const dualClassicWorldArchive = readFileSync(
  path.join(repoRoot,
    "tests/genes-ts/snapshot/react/out/dual-classic/WorldArchive.js"),
  "utf8"
);
const retainedImportedStatusClassic = readFileSync(
  path.join(repoRoot,
    "tests/genes-ts/snapshot/react/out/dual-classic/RetainedImportedStatusView.js"),
  "utf8"
);
ok(retainedImportedStatusClassic.includes(
  'const tmp = {"__genesJsxPropName": "label"'
) && retainedImportedStatusClassic.includes(
  '"label": tmp.__genesJsxPropValue, "value": tmp.__genesJsxPropNext.__genesJsxPropValue'
), "classic createElement keeps the established nested carrier representation");
ok(dualClassicWorldArchive.includes("export function WorldArchive(props)")
  && dualClassicWorldArchive.includes(
    'React__genes_jsx.createElement("article"'
  )
  && !dualClassicWorldArchive.includes("WorldArchive_Fields_")
  && !dualClassicWorldArchive.includes("hxClasses"),
"classic createElement keeps the same direct component and runtime behavior");
ok(dualClassicSource.includes('import * as React__genes_jsx from "react"'));
ok(dualClassicSource.includes("React__genes_jsx.createElement(\"main\""));
ok(dualClassicSource.includes(
  'const tree = React__genes_jsx.createElement("h1", null, heading)'
) && dualClassicSource.includes(
  'const tree1 = React__genes_jsx.createElement("main", {...rootProps}, tree, fragment)'
), "classic JavaScript retains the pre-existing explicit element sequence");
ok(dualClassicSource.includes(
  "createElement(DualJsxMain.RequiredChildHost, {...presentOptionalChildren}, optionalSpreadOverrideElement)"
), "classic createElement passes nested children after a present spread child");
ok(dualClassicSource.includes(
  "createElement(DualJsxMain.RequiredChildListHost, null, childArray)"
), "classic createElement preserves one array-valued child");
ok(dualClassicSource.includes(
  '"strokeDasharray": dashPattern, "strokeDashoffset": dashOffset'
), "classic createElement preserves checked React SVG dash properties");
ok(dualClassicSource.includes(
  'createElement("form", {"action": DualJsxMain.syncFormAction})'
), "classic createElement preserves a function-valued form action");
ok(dualClassicSource.includes(
  'createElement("button", {"formAction": DualJsxMain.syncFormAction}, "Save")'
), "classic createElement preserves a button formAction without a helper");
ok(dualClassicSource.includes(
  'createElement("dialog", {"open": true, "closedby": "any", "onCancel": function (event)'
), "classic createElement preserves the same checked dialog runtime props");
ok(dualClassicSource.includes(
  '"onClose": DualJsxMain.handleDialogClose'
), "classic createElement retains the same named dialog event handler");
ok(dualClassicSource.includes(
  'createElement("input", {"aria-label": "Ref target", "ref": function (element)'
), "classic createElement preserves the same callback-ref runtime prop");
ok(dualClassicSource.includes(
  '"ref": DualJsxMain.handleInputRef'
), "classic createElement preserves the same named ref callback");
ok(dualClassicSource.includes(
  'createElement("input", {"aria-label": "Null ref", "ref": null})'
), "classic createElement preserves an explicit null ref");
ok(dualClassicSource.includes(
  'createElement("svg", {"aria-label": "SVG ref", "ref": function (element)'
), "classic createElement preserves the same SVG callback");
ok(dualClassicSource.includes(
  'createElement("button", {"type": "button", "autoFocus": true, "ref": function (element)'
), "classic createElement preserves button autoFocus and callback ref");
ok(dualClassicSource.includes(
  '"ref": DualJsxMain.handleButtonRef'
), "classic createElement preserves the named button ref callback");
ok(dualClassicSource.includes(
  'createElement("textarea", {"aria-label": "Keyboard modifiers", "onKeyDown": function (event)'
) && dualClassicSource.includes("event.shiftKey")
  && dualClassicSource.includes("event.altKey")
  && dualClassicSource.includes("event.ctrlKey")
  && dualClassicSource.includes("event.metaKey"),
"classic createElement preserves direct keyboard modifier property reads");
strictEqual(dualClassicSource.includes("Jsx.__jsx"), false);
strictEqual(dualClassicSource.includes("__hxx"), false);

run("haxe", ["tests/genes-ts/snapshot/react/build-dual-jsx.hxml"]);
copyDualComponentFixtures(
  "tests/genes-ts/snapshot/react/out/dual-jsx",
  "js"
);
const dualJsxSource = readFileSync(
  path.join(repoRoot, "tests/genes-ts/snapshot/react/out/dual-jsx/DualJsxMain.jsx"),
  "utf8"
);
const dualJsxDirectImportOrder = sourceSection(
  dualJsxSource,
  "static renderDirectImportOrder(",
  "static renderDirectAssignment("
);
ok(dualJsxDirectImportOrder.includes(
  "const tmp = <DirectChild />"
) && dualJsxDirectImportOrder.includes(
  "return <DirectParent>{tmp}</DirectParent>"
), "source JSX retains the child-first schedule for live direct ESM imports");
const dualJsxWorldArchive = readFileSync(
  path.join(repoRoot,
    "tests/genes-ts/snapshot/react/out/dual-jsx/WorldArchive.jsx"),
  "utf8"
);
const retainedImportedStatusJsx = readFileSync(
  path.join(repoRoot,
    "tests/genes-ts/snapshot/react/out/dual-jsx/RetainedImportedStatusView.jsx"),
  "utf8"
);
const retainedJsxProps = retainedImportedStatusJsx.indexOf(
  'const tmp = {"label": "Nested", "value": recordCarrierProp(props.value)}'
);
const retainedJsxChild = retainedImportedStatusJsx.indexOf(
  "const tmp1 = <RetainedObservableComponents.Child />"
);
const retainedJsxParent = retainedImportedStatusJsx.indexOf(
  "<DirectParent label={tmp.label} value={tmp.value}>"
);
ok(retainedJsxProps >= 0
  && retainedJsxProps < retainedJsxChild
  && retainedJsxChild < retainedJsxParent,
"source JSX consumes the same nested-carrier fact and keeps child-first order");
strictEqual(retainedImportedStatusJsx.includes("__genesJsxProp"), false,
  "a fully accounted nested HXX carrier does not leak protocol fields into JSX");
ok(dualJsxWorldArchive.includes("export function WorldArchive(props)")
  && dualJsxWorldArchive.includes(
    '<article data-component="world-archive">{props.bundleName}</article>'
  )
  && !dualJsxWorldArchive.includes("WorldArchive_Fields_")
  && !dualJsxWorldArchive.includes("hxClasses"),
"source JSX erases types without changing the direct component contract");
strictEqual(dualJsxSource.includes("data-planning-only"), false,
  "a compiler-internal HXX field reached type-erased source JSX");
ok(dualJsxSource.includes("<main {...rootProps}>"));
ok(dualJsxSource.includes(
  "const tree1 = <main {...rootProps}><h1>{heading}</h1>{fragment}</main>"
), "type-erased JSX consumes the same exact facts without reclaiming owner names");
ok(dualJsxSource.includes("React__genes_jsx.createElement(runtimeTag"));
ok(dualJsxSource.includes("__genesJsxPropName"),
  "an explicitly authored low-level marker is not mistaken for HXX provenance");
ok(dualJsxSource.includes("const tree1 = function () {")
  && !dualJsxSource.includes(
    'const tree = "outer";\n\t\tconst tree = function () {'
  ), "type-erased JSX keeps nested-function name cleanup inside its own scope");
ok(dualJsxSource.includes(
  '<dialog open closedby="any" onCancel={function (event)'
), "type-erased JSX preserves canonical dialog markup without type syntax");
ok(dualJsxSource.includes(
  "onClose={DualJsxMain.handleDialogClose}"
), "type-erased JSX retains the same named dialog event handler");
ok(dualJsxSource.includes(
  '<input aria-label="Ref target" ref={function (element)'
), "type-erased JSX preserves canonical callback-ref markup");
ok(dualJsxSource.includes(
  'ref={DualJsxMain.handleInputRef}'
), "type-erased JSX preserves the named ref callback");
ok(dualJsxSource.includes(
  '<input aria-label="Null ref" ref={null}'
), "type-erased JSX preserves an explicit null ref");
ok(dualJsxSource.includes(
  '<svg aria-label="SVG ref" ref={function (element)'
), "type-erased JSX preserves the SVG callback without type syntax");
ok(dualJsxSource.includes(
  '<button type="button" autoFocus ref={function (element)'
), "type-erased JSX preserves button autoFocus and callback ref without type syntax");
ok(dualJsxSource.includes(
  'ref={DualJsxMain.handleButtonRef}'
), "type-erased JSX preserves the named button ref callback");
ok(dualJsxSource.includes(
  '<textarea aria-label="Keyboard modifiers" onKeyDown={function (event)'
) && dualJsxSource.includes("event.shiftKey")
  && dualJsxSource.includes("event.altKey")
  && dualJsxSource.includes("event.ctrlKey")
  && dualJsxSource.includes("event.metaKey"),
"type-erased JSX preserves direct keyboard modifier property reads without type syntax");
strictEqual(dualJsxSource.includes("Jsx.__jsx"), false);
strictEqual(dualJsxSource.includes("__hxx"), false);
strictEqual(dualJsxSource.includes(": JSX.Element"), false);
runTypeScript("apiBridge", [
  "-p",
  "tests/genes-ts/snapshot/react/tsconfig.dual-jsx.json"
]);
copyDualComponentFixtures(
  "tests/genes-ts/snapshot/react/out/dual-jsx-dist",
  "js"
);

const expectedTranscript = {
  staticHtml: '<main class="shared" id="root"><h1>dual</h1><span>A</span><span>B</span></main>',
  sameNameDirectHtml: '<article data-component="world-archive">Direct</article>',
  sameNameAliasedHtml: '<article data-component="world-archive">Aliased</article>',
  zeroPropsHtml: '<p data-component="welcome">Ready</p>',
  retainedImportedStatusHtml: '<article data-component="retained-imported-status"><section data-carrier="retained"><button type="button"><span>child</span><span>mixed</span></button></section></article>',
  retainedImportedStatusOrder: 'prop,child-tag,child,parent-render,child-render',
  sameExpressionOrderHtml: '<div><span>after</span></div>',
  nestedNameScopeHtml: '<section data-owner="outer"><div><span>inner</span></div></section>',
  staticTagReadOrderHtml: '<section data-order="Child,Parent"><span>child</span></section>',
  directImportOrderHtml: '<section data-import="direct"><span>direct child</span></section>',
  directAssignmentHtml: '<section><span>assigned</span></section>',
  localComponentHtml: '<section><span>local</span></section>',
  capturedChildHtml: '<div><span>captured</span></div>',
  optionalSpreadHtml: '<section><strong>nested child</strong></section>',
  optionalSpreadOverrideHtml: '<section><strong>nested child</strong></section>',
  arrayValueChildHtml: '<section><em>array A</em><strong>array B</strong></section>',
  multipleRequiredChildrenHtml: '<section><em>nested A</em><strong>nested B</strong></section>',
  dashedSvgHtml: '<svg viewBox="0 0 10 10"><circle cx="5" cy="5" r="4" stroke-dasharray="8 4" stroke-dashoffset="2.5"></circle></svg>',
  dialogHtml: '<dialog open="" closedby="any">Dialog content</dialog>',
  detailsOpenHtml: '<details open=""><summary>Items</summary>Content</details>',
  detailsClosedHtml: '<details><summary>Items</summary>Content</details>',
  detailsDefaultHtml: '<details><summary>Items</summary>Content</details>',
  inputRefHtml: '<input aria-label="Ref target"/>',
  namedRefHtml: '<input aria-label="Named ref"/>',
  cleanupRefHtml: '<input aria-label="Cleanup ref"/>',
  objectRefHtml: '<input aria-label="Object ref"/>',
  nullRefHtml: '<input aria-label="Null ref"/>',
  svgRefHtml: '<svg aria-label="SVG ref"></svg>',
  buttonRefHtml: '<button type="button" autofocus="">Focus button</button>',
  buttonObjectRefHtml: '<button type="button">Object button</button>',
  buttonLiftedTypeRefHtml: '<button type="button" class="palette-action"><span>Run action</span></button>',
  buttonAutoFocusHtml: '<button type="button" autofocus="">Auto focus</button>',
  buttonFocusObserved: true,
  focusedChangeHtml: '<input aria-label="Focused change"/>',
  keyboardModifiersHtml: '<textarea aria-label="Keyboard modifiers"></textarea>',
  keyboardModifiersObserved:
    'Enter:Enter:S---|Enter:Enter:-A--|k:KeyK:--C-|k:KeyK:---M|Enter:Enter:----=>prevented,allowed,allowed,allowed,allowed',
  dynamicHtml: '<aside data-mode="dynamic">D</aside>',
  privateDynamicHtml: '<aside data-private="evaluated-once">Q</aside>',
  forgedSafeHtml: '<div data-safe="evaluated-once">S</div>',
  forgedSharedStaticHtml: '<div data-shared="evaluated-once">U</div>',
  forgedSharedDynamicHtml: '<aside data-shared="evaluated-once">V</aside>',
  nestedSharedHtml: '<section><div data-nested-shared="evaluated-once">W</div><div data-nested-shared="evaluated-once">X</div></section>',
  malformedTerminalHtml: '<div data-terminal="kept">M</div>',
  reorderedCarrierHtml: '<div data-reordered="evaluated-once">R</div>',
  liftedTailHtml: '<div data-head="head" data-tail="evaluated-once">T</div>',
  evaluatedHtml: '<div title="evaluated-once">E</div>',
  arrayPropHtml: '<div data-array="evaluated-once">P</div>',
  arrayChildHtml: '<div>evaluated-once</div>',
  propEvaluations: 10
};
const worldArchiveSourcePath = path.join(
  repoRoot,
  "tests/genes-ts/snapshot/react/src/WorldArchive.hx"
);
for (const generatedPath of [
  "tests/genes-ts/snapshot/react/out/dual-tsx/src-gen/WorldArchive.tsx",
  "tests/genes-ts/snapshot/react/out/dual-ts/src-gen/WorldArchive.ts",
  "tests/genes-ts/snapshot/react/out/dual-jsx/WorldArchive.jsx",
  "tests/genes-ts/snapshot/react/out/dual-classic/WorldArchive.js"
]) {
  assertMappedComponent(path.join(repoRoot, generatedPath),
    worldArchiveSourcePath);
}
const tsxTranscript = parseTranscript(
  capture("node", ["tests/genes-ts/snapshot/react/out/dual-tsx/dist/index.js"])
);
const tsTranscript = parseTranscript(
  capture("node", ["tests/genes-ts/snapshot/react/out/dual-ts/dist/index.js"])
);
const classicTranscript = parseTranscript(
  capture("node", ["tests/genes-ts/snapshot/react/out/dual-classic/index.js"])
);
const jsxTranscript = parseTranscript(
  capture("node", ["tests/genes-ts/snapshot/react/out/dual-jsx-dist/index.js"])
);
deepStrictEqual(tsxTranscript, expectedTranscript);
deepStrictEqual(tsTranscript, expectedTranscript);
deepStrictEqual(classicTranscript, expectedTranscript);
deepStrictEqual(jsxTranscript, expectedTranscript);

// Native ESM semantics are the independent oracle for the retained temporary.
// In the nested expression, JavaScript reads the live `Parent` binding before
// the child factory call replaces its export. The explicit child temporary
// performs that call first and therefore reads the replacement parent.
deepStrictEqual(parseTranscript(capture("node", [
  "tests/genes-ts/snapshot/react/fixtures/esm-live-binding-runner.mjs"
])), {
  nestedParent: "old parent",
  scheduledParent: "new parent"
});

// `.tsx` and `.jsx` are deliberately distinct contracts. Rejecting the
// contradictory `.jsx` + `genes.ts` combination prevents silently erasing the
// Haxe-derived TypeScript annotations a caller explicitly requested.
const jsxWithTypes = spawnSync(
  "haxe",
  ["tests/genes-ts/snapshot/react/build-dual-jsx-ts-disabled.hxml"],
  { cwd: repoRoot, encoding: "utf8" }
);
strictEqual(jsxWithTypes.status === 0, false);
const jsxWithTypesOutput = `${jsxWithTypes.stdout}${jsxWithTypes.stderr}`;
ok(jsxWithTypesOutput.includes("[GTS-JSX-CAPABILITY-007]"));
const jsxWithTypesDirectory = path.join(
  repoRoot,
  "tests/genes-ts/snapshot/react/out/dual-jsx-ts-disabled"
);
if (existsSync(jsxWithTypesDirectory)) {
  deepStrictEqual(readdirSync(jsxWithTypesDirectory), []);
}

// Disabling the required classic runtime is an explicit capability choice. It
// must diagnose the original Haxe source and commit no partial output tree.
const unsupported = spawnSync(
  "haxe",
  ["tests/genes-ts/snapshot/react/build-dual-classic-disabled.hxml"],
  { cwd: repoRoot, encoding: "utf8" }
);
strictEqual(unsupported.status === 0, false);
const unsupportedOutput = `${unsupported.stdout}${unsupported.stderr}`;
ok(unsupportedOutput.includes("[GTS-JSX-CAPABILITY-001]"));
ok(unsupportedOutput.includes("DualJsxMain.hx:"));
const disabledOutput = path.join(
  repoRoot,
  "tests/genes-ts/snapshot/react/out/dual-disabled"
);
if (existsSync(disabledOutput)) {
  deepStrictEqual(readdirSync(disabledOutput), []);
}

await assertSourceInlineCompilerServerIsolation();
