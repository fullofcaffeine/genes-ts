/**
 * Protects the source range that editors highlight for representative HXX
 * errors. Haxe 4 and Haxe 5 format diagnostics differently, so this harness
 * groups each reported location with its own message before checking the
 * diagnostic ID. That prevents a range from one error being mistaken for the
 * expected range merely because the expected ID appeared elsewhere.
 */
import { ok, strictEqual } from "node:assert";
import { existsSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { compileHxxNegative, runHxxNegativeBatch } from "./hxx-negative-batch.js";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, "../..");
const negativeOutputDir = path.join(
  repoRoot,
  "tests/genes-ts/snapshot/react/out/negative"
);

type DiagnosticRangeCase = {
  readonly name: string;
  readonly define: string;
  /**
   * What the error must contain: a Genes diagnostic ID, written `[ID]` in
   * the output, or `{haxe: message}` for an error that Haxe reports itself
   * and that must reach the author unchanged.
   */
  readonly diagnostic: string | { readonly haxe: string };
  readonly sourceFile: string;
  readonly lineMarker: string;
  readonly rangeMarker: string;
  readonly extraArgs?: ReadonlyArray<string>;
  readonly expectedFragments?: ReadonlyArray<string>;
};

type ReportedRange = {
  readonly sourceFile: string;
  readonly line: number;
  readonly start: number;
  readonly end: number;
};

const cases: ReadonlyArray<DiagnosticRangeCase> = [
  {
    name: "intrinsic tag",
    define: "hxx_negative_unknown_intrinsic",
    diagnostic: "GTS-HXX-TAG-001",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <dvi />;",
    rangeMarker: "dvi"
  },
  {
    name: "ambiguous module tag",
    define: "hxx_negative_module_tag_ambiguous",
    diagnostic: "GTS-HXX-TAG-006",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <Dial reading={1} />;",
    rangeMarker: "Dial"
  },
  // A tag whose name exists but fails to type keeps Haxe's own error at the
  // tag, although a module function of that name exists in the package
  // (`HxxComponentTag.isUnknownIdentifier`).
  {
    name: "module tag in the top-level package",
    define: "hxx_negative_module_tag_top_level",
    diagnostic: { haxe: "Module Dial does not define type Dial" },
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <Dial reading={2} />;",
    rangeMarker: "Dial"
  },
  {
    name: "module tag name of an instance field in a static function",
    define: "hxx_negative_module_tag_static_access",
    diagnostic: { haxe: "Cannot access Knob in static function" },
    sourceFile: "tests/genes-ts/snapshot/react/negative/moduletag/KnobErrors.hx",
    lineMarker: "return <Knob turns={1} />;",
    rangeMarker: "Knob",
    extraArgs: ["moduletag.KnobErrors"]
  },
  {
    name: "module tag name of an imported private field",
    define: "hxx_negative_module_tag_private_field",
    diagnostic: { haxe: "Cannot access private field Knob" },
    sourceFile: "tests/genes-ts/snapshot/react/negative/moduletag/KnobErrors.hx",
    lineMarker: "return <Knob turns={1} />;",
    rangeMarker: "Knob",
    extraArgs: ["moduletag.KnobErrors"]
  },
  {
    name: "module tag name of an imported macro function",
    define: "hxx_negative_module_tag_macro_function",
    diagnostic: { haxe: "Macro functions must be called immediately" },
    sourceFile: "tests/genes-ts/snapshot/react/negative/moduletag/KnobErrors.hx",
    lineMarker: "return <Knob turns={1} />;",
    rangeMarker: "Knob",
    extraArgs: ["moduletag.KnobErrors"]
  },
  {
    name: "module tag name of a type parameter",
    define: "hxx_negative_module_tag_type_parameter",
    diagnostic: {
      haxe: "Only @:const type parameters on @:generic classes can be used as value"
    },
    sourceFile: "tests/genes-ts/snapshot/react/negative/moduletag/KnobErrors.hx",
    lineMarker: "return <Knob turns={2} />;",
    rangeMarker: "Knob",
    extraArgs: ["moduletag.KnobErrors"]
  },
  // genes-562s.13: capitalized tags that resolve to an enum abstract string
  // value, a constant String, or an imported static String field must fail
  // with GTS-HXX-TAG-007 at the tag instead of silently emitting an HTML tag.
  {
    name: "imported enum abstract value shadows component tag",
    define: "hxx_negative_enum_tag_imported",
    diagnostic: "GTS-HXX-TAG-007",
    sourceFile: "tests/genes-ts/snapshot/react/negative/enumtag/EnumTagErrors.hx",
    lineMarker: 'return <Link href="/enum">Go</Link>;',
    rangeMarker: "Link",
    extraArgs: ["enumtag.EnumTagErrors"],
    expectedFragments: [
      '"link"',
      "enumtag.ButtonVariant",
      "enumtag.Button",
      "import.hx"
    ]
  },
  {
    name: "import.hx enum abstract value shadows module component import",
    define: "hxx_negative_enum_tag_import_hx",
    diagnostic: "GTS-HXX-TAG-007",
    sourceFile: "tests/genes-ts/snapshot/react/negative/enumtag/shared/SharedImportView.hx",
    lineMarker: 'return <Link href="/x">Go</Link>;',
    rangeMarker: "Link",
    extraArgs: ["enumtag.shared.SharedImportView"],
    expectedFragments: [
      '"link"',
      "enumtag.ButtonVariant",
      "enumtag.Button",
      "import.hx"
    ]
  },
  {
    name: "enum abstract without implicit to-String shadows capitalized tag",
    define: "hxx_negative_enum_tag_no_to_string",
    diagnostic: "GTS-HXX-TAG-007",
    sourceFile: "tests/genes-ts/snapshot/react/negative/enumtag/EnumTagErrors.hx",
    lineMarker: "return <Search />;",
    rangeMarker: "Search",
    extraArgs: ["enumtag.EnumTagErrors"],
    expectedFragments: [
      '"search"',
      "enumtag.IconName",
      "enumtag.Button"
    ]
  },
  {
    name: "dotted enum abstract value used as capitalized tag",
    define: "hxx_negative_enum_tag_dotted",
    diagnostic: "GTS-HXX-TAG-007",
    sourceFile: "tests/genes-ts/snapshot/react/negative/enumtag/EnumTagErrors.hx",
    lineMarker: 'return <ButtonVariant.Link href="/dotted">Go</ButtonVariant.Link>;',
    rangeMarker: "ButtonVariant.Link",
    extraArgs: ["enumtag.EnumTagErrors"],
    expectedFragments: [
      '"link"',
      "enumtag.ButtonVariant"
    ]
  },
  {
    name: "imported inline String constant shadows component tag",
    define: "hxx_negative_string_const_tag",
    diagnostic: "GTS-HXX-TAG-007",
    sourceFile: "tests/genes-ts/snapshot/react/negative/enumtag/EnumTagErrors.hx",
    lineMarker: 'return <Link href="/const">Go</Link>;',
    rangeMarker: "Link",
    extraArgs: ["enumtag.EnumTagErrors"],
    expectedFragments: [
      '"link"',
      "import.hx"
    ]
  },
  {
    name: "imported static String field shadows component tag",
    define: "hxx_negative_imported_string_field_tag",
    diagnostic: "GTS-HXX-TAG-007",
    sourceFile: "tests/genes-ts/snapshot/react/negative/enumtag/EnumTagErrors.hx",
    lineMarker: 'return <DynamicLink href="/field">Go</DynamicLink>;',
    rangeMarker: "DynamicLink",
    extraArgs: ["enumtag.EnumTagErrors"],
    expectedFragments: [
      "enumtag.Constants.DynamicLink",
      "enumtag.Constants"
    ]
  },
  {
    name: "imported static getter String property shadows component tag",
    define: "hxx_negative_imported_getter_string_tag",
    diagnostic: "GTS-HXX-TAG-007",
    sourceFile: "tests/genes-ts/snapshot/react/negative/enumtag/EnumTagErrors.hx",
    lineMarker: 'return <GetterLink href="/getter">Go</GetterLink>;',
    rangeMarker: "GetterLink",
    extraArgs: ["enumtag.EnumTagErrors"],
    expectedFragments: [
      "enumtag.Constants.GetterLink",
      "enumtag.Constants"
    ]
  },
  {
    name: "imported module-level getter String property shadows component tag",
    define: "hxx_negative_imported_module_getter_string_tag",
    diagnostic: "GTS-HXX-TAG-007",
    sourceFile: "tests/genes-ts/snapshot/react/negative/enumtag/EnumTagErrors.hx",
    lineMarker: 'return <ModGetterLink href="/mod-getter">Go</ModGetterLink>;',
    rangeMarker: "ModGetterLink",
    extraArgs: ["enumtag.EnumTagErrors"],
    expectedFragments: [
      "ModGetterLink",
      "enumtag.ModuleGetter"
    ]
  },
  {
    name: "imported two-hop typedef alias to enum abstract shadows component tag",
    define: "hxx_negative_enum_tag_two_hop_alias",
    diagnostic: "GTS-HXX-TAG-007",
    sourceFile: "tests/genes-ts/snapshot/react/negative/enumtag/EnumTagErrors.hx",
    lineMarker: 'return <AliasedLink href="/alias">Go</AliasedLink>;',
    rangeMarker: "AliasedLink",
    extraArgs: ["enumtag.EnumTagErrors"],
    expectedFragments: [
      "enumtag.AliasTheme.AliasedLink",
      "enumtag.ButtonVariant",
      "import enumtag.AliasTheme;"
    ]
  },
  {
    name: "non-extern jsxComponentProps enum abstract string constant is rejected",
    define: "hxx_negative_non_extern_tagged_enum",
    diagnostic: "GTS-HXX-TAG-007",
    sourceFile: "tests/genes-ts/snapshot/react/negative/enumtag/EnumTagErrors.hx",
    lineMarker: 'return <TaggedLink href="/tagged">Go</TaggedLink>;',
    rangeMarker: "TaggedLink",
    extraArgs: ["enumtag.EnumTagErrors"],
    expectedFragments: [
      '"link"',
      "enumtag.NonExternTaggedEnum",
      "enumtag.Button"
    ]
  },
  {
    name: "property value",
    define: "hxx_negative_component_wrong",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <Button label={123} />;",
    rangeMarker: "123"
  },
  {
    name: "details open value",
    define: "hxx_negative_details_open_type",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: 'final value = <details open="yes">Invalid details</details>;',
    rangeMarker: 'open="yes"'
  },
  {
    name: "dialog open value",
    define: "hxx_negative_dialog_open_type",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: 'final value = <dialog open="yes">Invalid dialog</dialog>;',
    // Literal properties are reported as one authored attribute because the
    // attribute name selects the expected schema type and the value violates
    // it. Expression properties below point at the expression itself.
    rangeMarker: 'open="yes"'
  },
  {
    name: "dialog event handler",
    define: "hxx_negative_dialog_event_target",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker:
      "final value = <dialog onCancel={wrongDialogEventTarget}>Invalid target</dialog>;",
    rangeMarker: "wrongDialogEventTarget"
  },
  {
    name: "ref value",
    define: "hxx_negative_ref_value",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: 'final value = <input ref="not-a-ref" />;',
    rangeMarker: 'ref="not-a-ref"'
  },
  {
    name: "ref target",
    define: "hxx_negative_ref_target",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <input ref={wrongInputRefTarget} />;",
    rangeMarker: "wrongInputRefTarget"
  },
  {
    name: "ref cleanup result",
    define: "hxx_negative_ref_result",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <input ref={wrongInputRefResult} />;",
    rangeMarker: "wrongInputRefResult"
  },
  {
    name: "ref object target",
    define: "hxx_negative_ref_object_target",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <input ref={anchorRef} />;",
    rangeMarker: "anchorRef"
  },
  {
    name: "SVG ref target",
    define: "hxx_negative_svg_ref_target",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <svg ref={wrongSvgRefTarget} />;",
    rangeMarker: "wrongSvgRefTarget"
  },
  {
    name: "button ref target",
    define: "hxx_negative_button_ref_target",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <button ref={wrongButtonRefTarget}>Wrong ref</button>;",
    rangeMarker: "wrongButtonRefTarget"
  },
  {
    name: "button ref object target",
    define: "hxx_negative_button_ref_object_target",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <button ref={inputRef}>Wrong object ref</button>;",
    rangeMarker: "inputRef"
  },
  {
    name: "button autoFocus value",
    define: "hxx_negative_button_autofocus_type",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: 'final value = <button autoFocus="yes">Invalid autofocus</button>;',
    rangeMarker: 'autoFocus="yes"'
  },
  {
    name: "component attribute with an undeclared aria name",
    define: "hxx_negative_hyphenated_value",
    diagnostic: "GTS-HXX-PROP-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: 'final value = <Button label="Save" aria-label={wrong} />;',
    rangeMarker: "wrong"
  },
  {
    name: "component attribute of another hyphenated family",
    define: "hxx_negative_hyphenated_other_family",
    diagnostic: "GTS-HXX-PROP-001",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: 'final value = <Button label="Save" x-label="wrong" />;',
    rangeMarker: 'x-label="wrong"'
  },
  {
    name: "spread expression",
    define: "hxx_negative_spread_wrong",
    diagnostic: "GTS-HXX-SPREAD-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <Button {...invalid} />;",
    rangeMarker: "invalid"
  },
  {
    name: "nested child",
    define: "hxx_negative_wrong_child",
    diagnostic: "GTS-HXX-CHILD-003",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <TextChild><span>wrong</span></TextChild>;",
    rangeMarker: "<span>wrong</span>"
  },
  {
    name: "second child for exact element",
    define: "hxx_negative_element_multiple_children",
    diagnostic: "GTS-HXX-CHILD-003",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker:
      "final value = <ExactElementComponent><span>one</span><strong>two</strong></ExactElementComponent>;",
    rangeMarker: "<strong>two</strong>"
  },
  {
    name: "missing exact element child",
    define: "hxx_negative_element_missing_child",
    diagnostic: "GTS-HXX-CHILD-002",
    sourceFile: "tests/genes-ts/snapshot/react/negative/Negative.hx",
    lineMarker: "final value = <ExactElementComponent />;",
    rangeMarker: "ExactElementComponent"
  },
  {
    name: "provider metadata",
    define: "hxx_negative_unknown_custom_intrinsic",
    diagnostic: "GTS-HXX-SCHEMA-010",
    sourceFile:
      "tests/genes-ts/snapshot/react/negative/DuplicateMetadataElements.hx",
    lineMarker: '@:genes.jsxAttributePrefix("qa-count-")',
    rangeMarker: "@:genes.jsxAttributePrefix",
    extraArgs: [
      "-D",
      "genes.react.jsx_intrinsic_providers=DuplicateMetadataElements"
    ]
  }
];

function normalized(value: string): string {
  return value.replaceAll("\\", "/");
}

/** The text that the error block of `diagnostic` contains. */
function diagnosticText(diagnostic: DiagnosticRangeCase["diagnostic"]): string {
  return typeof diagnostic === "string" ? `[${diagnostic}]` : diagnostic.haxe;
}

/**
 * Returns only locations whose own diagnostic block contains `text`.
 *
 * Haxe 4 puts the ID on the location line. Haxe 5 may put it on a following
 * line after a source excerpt. Treating the text up to the next location as
 * one block supports both layouts without accidentally combining two errors.
 */
function rangesForDiagnostic(
  output: string,
  text: string
): ReadonlyArray<ReportedRange> {
  const normalizedOutput = normalized(output);
  const locationPattern =
    /^(?:\[ERROR\] )?(.*):(\d+): characters (\d+)-(\d+)(?: :.*)?$/gm;
  const matches = [...normalizedOutput.matchAll(locationPattern)];
  const ranges: Array<ReportedRange> = [];
  for (const [index, match] of matches.entries()) {
    const blockStart = match.index ?? 0;
    const blockEnd = matches[index + 1]?.index ?? normalizedOutput.length;
    const block = normalizedOutput.slice(blockStart, blockEnd);
    if (!block.includes(text)) {
      continue;
    }
    ranges.push({
      sourceFile: match[1],
      line: Number(match[2]),
      start: Number(match[3]),
      end: Number(match[4])
    });
  }
  return ranges;
}

/**
 * Exercises the parser boundary with two diagnostics before invoking Haxe.
 * The expected ID uses Haxe 5's multiline layout and must not inherit the
 * earlier Haxe 4-style location.
 */
function assertDiagnosticBlockGrouping(): void {
  const ranges = rangesForDiagnostic(
    [
      "Other.hx:1: characters 2-3 : [OTHER] Earlier diagnostic.",
      "[ERROR] Target.hx:4: characters 5-8",
      "",
      "[EXPECTED] Target diagnostic."
    ].join("\n"),
    "[EXPECTED]"
  );
  strictEqual(ranges.length, 1, "diagnostic blocks were combined");
  strictEqual(ranges[0].sourceFile, "Target.hx");
  strictEqual(ranges[0].line, 4);
  strictEqual(ranges[0].start, 5);
  strictEqual(ranges[0].end, 8);
}

function publishedFiles(directory: string): ReadonlyArray<string> {
  if (!existsSync(directory)) {
    return [];
  }
  const files: Array<string> = [];
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    const entryPath = path.join(directory, entry.name);
    if (entry.isDirectory()) {
      files.push(...publishedFiles(entryPath));
    } else if (entry.isFile()) {
      files.push(entryPath);
    }
  }
  return files;
}

/**
 * Returns diagnostics already proved to fail without publishing files. The
 * caller may apply additional assertions to these same observations before
 * changing the source or compiler configuration. Only the default build
 * arguments qualify; provider overrides must be compiled separately.
 */
export async function assertHxxDiagnosticRanges(): Promise<ReadonlyMap<string, string>> {
  const verifiedDefaultDiagnostics = new Map<string, string>();
  assertDiagnosticBlockGrouping();
  strictEqual(new Set(cases.map((value) => value.define)).size, cases.length,
    "HXX range fixtures must own distinct output directories");
  await runHxxNegativeBatch(cases, async (rangeCase) => {
    const caseOutputDir = path.join(negativeOutputDir, rangeCase.define);
    console.log(`genes-tsx:range:start ${rangeCase.define}`);
    const startedAt = performance.now();
    const sourcePath = path.join(repoRoot, rangeCase.sourceFile);
    const sourceLines = readFileSync(sourcePath, "utf8").split(/\r?\n/);
    const lineIndex = sourceLines.findIndex((line) =>
      line.includes(rangeCase.lineMarker)
    );
    ok(lineIndex >= 0, `${rangeCase.name} fixture has no authored source line`);
    const markerIndex = sourceLines[lineIndex].indexOf(rangeCase.rangeMarker);
    ok(
      markerIndex >= 0,
      `${rangeCase.name} fixture has no authored range marker`
    );

    // Haxe's classic diagnostic format reports one-based start columns and an
    // exclusive end column. Derive both from authored source so line movement
    // or indentation changes do not turn the expected range into a magic
    // number.
    const expectedLine = lineIndex + 1;
    const expectedStart = markerIndex + 1;
    const expectedEnd = expectedStart + rangeCase.rangeMarker.length;

    rmSync(caseOutputDir, { recursive: true, force: true });
    const result = await compileHxxNegative(
      repoRoot,
      [
        "tests/genes-ts/snapshot/react/build-negative.hxml",
        "-D",
        rangeCase.define,
        "-D",
        `genes.output=${path.join(caseOutputDir, "index.tsx")}`,
        ...(rangeCase.extraArgs ?? [])
      ]
    );
    strictEqual(
      result.status === 0,
      false,
      `${rangeCase.name} unexpectedly compiled`
    );
    const output = `${result.stdout}${result.stderr}`;
    // Haxe 4 prints location and message on one line. Haxe 5's pretty formatter
    // prefixes the location with `[ERROR]` and renders the message below it.
    // Both expose the same source coordinates, which are the contract here.
    const expectedText = diagnosticText(rangeCase.diagnostic);
    const ranges = rangesForDiagnostic(output, expectedText);
    strictEqual(
      ranges.length,
      1,
      `${rangeCase.name} did not report exactly one precise "${expectedText}" range:\n${output}`
    );
    const reported = ranges[0];
    ok(
      reported.sourceFile.endsWith(normalized(rangeCase.sourceFile)),
      `${rangeCase.name} pointed at ${reported.sourceFile} instead of ${rangeCase.sourceFile}`
    );
    strictEqual(reported.line, expectedLine, `${rangeCase.name} line drifted`);
    strictEqual(reported.start, expectedStart, `${rangeCase.name} start drifted`);
    strictEqual(reported.end, expectedEnd, `${rangeCase.name} end drifted`);
    for (const fragment of rangeCase.expectedFragments ?? []) {
      ok(
        output.includes(fragment),
        `${rangeCase.name} diagnostic missed expected detail "${fragment}":\n${output}`
      );
    }

    const files = publishedFiles(caseOutputDir);
    strictEqual(
      files.length,
      0,
      `${rangeCase.name} published output after a failed HXX check:\n${files.join("\n")}`
    );
    if (rangeCase.extraArgs === undefined) {
      verifiedDefaultDiagnostics.set(rangeCase.define, output);
    }
    console.log(`genes-tsx:range:passed ${rangeCase.define} durationMs=${Math.round(performance.now() - startedAt)}`);
  });

  rmSync(negativeOutputDir, { recursive: true, force: true });
  return verifiedDefaultDiagnostics;
}

if (process.argv[1] !== undefined && path.resolve(process.argv[1]) === __filename) {
  await assertHxxDiagnosticRanges();
}
