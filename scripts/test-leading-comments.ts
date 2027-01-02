import {deepStrictEqual, ok, strictEqual} from "node:assert";
import {execFileSync, spawnSync, type ExecFileSyncOptions} from "node:child_process";
import {existsSync, mkdirSync, readFileSync, rmSync, writeFileSync} from "node:fs";
import {fileURLToPath} from "node:url";
import path from "node:path";
import {runGeneratedTypeScriptMatrix} from "./toolchains.js";

/**
 * Why: tools that read generated JavaScript, such as gettext extractors and
 * bundlers, attach a leading block comment to the expression right after it.
 * `genes.LeadingComment.value` must therefore print exactly the comment and
 * the value in place of a call, change nothing else, and refuse comment text
 * that would break the comment.
 *
 * What: this harness builds one Haxe program in both profiles, compares the
 * generated modules with reviewed files under `tests/leading-comments/intended`,
 * type-checks the TypeScript on every supported TypeScript lane, runs both
 * profiles against a hand-written report, and requires each invalid program
 * to fail with its focused, source-positioned diagnostic and no output.
 *
 * How: the reviewed files are the oracle for source shape (comment, value,
 * grouping, no marker or import); the report is the oracle for evaluation
 * (same values, each marked call evaluated once, where it was written).
 */

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, "../..");
const fixtureRoot = path.join(repoRoot, "tests/leading-comments");

function run(command: string, args: ReadonlyArray<string>,
    options: ExecFileSyncOptions = {}): void {
  execFileSync(command, [...args], {cwd: repoRoot, stdio: "inherit", ...options});
}

function capture(command: string, args: ReadonlyArray<string>): string {
  return execFileSync(command, [...args], {cwd: repoRoot, encoding: "utf8"});
}

function lastLine(output: string): string {
  const line = output.split(/\r?\n/).map((value) => value.trim())
    .filter((value) => value.length > 0).at(-1);
  if (line === undefined) throw new Error("leading-comment fixture printed no report");
  return line;
}

rmSync(path.join(fixtureRoot, "out"), {recursive: true, force: true});
run("haxe", ["tests/leading-comments/build-ts.hxml"]);
run("haxe", ["tests/leading-comments/build-classic.hxml"]);

for (const [generated, intended] of [
  ["out/ts/src-gen/leading_comments/Main.ts", "intended/ts/leading_comments/Main.ts"],
  ["out/classic/leading_comments/Main.js", "intended/classic/leading_comments/Main.js"]
] as const) {
  strictEqual(
    readFileSync(path.join(fixtureRoot, generated), "utf8"),
    readFileSync(path.join(fixtureRoot, intended), "utf8"),
    `${generated} differs from the reviewed ${intended}`
  );
}

runGeneratedTypeScriptMatrix("tests/leading-comments/tsconfig.json");

// Hand-written: each marked call runs once, where it was written, the
// grouped sum stays one operand (2 * (3 + 4)), and the awaited string's
// length is read after the await ("abcd".length).
const expected = {
  translated: "Hello Ada",
  plain: "Hello plain",
  grouped: 14,
  kindLength: 6, // (typeof "x").length counts the characters in "string".
  rawSum: 14, // The literal template must also stay one operand of multiplication.
  chosen: "Hello first|Hello second",
  awaited: 4,
  events: ["Ada", "plain", "first", "second", "statement"]
};
deepStrictEqual(JSON.parse(lastLine(capture("node",
  ["tests/leading-comments/out/ts/dist/out/ts/src-gen/index.js"]))), expected);
deepStrictEqual(JSON.parse(lastLine(capture("node",
  ["tests/leading-comments/out/classic/index.js"]))), expected);

// Each invalid program: its class, extra defines, the diagnostic, and the
// source line it must name.
const negatives = [
  ["ComputedComment", [], "GENES-LEADING-COMMENT-AUTHORING-001", "ComputedComment.hx:7:"],
  ["InterpolatedComment", [], "GENES-LEADING-COMMENT-AUTHORING-001", "InterpolatedComment.hx:7:"],
  ["EndsComment", [], "GENES-LEADING-COMMENT-AUTHORING-002] LeadingComment.value comment must not contain */", "EndsComment.hx:7:"],
  ["LineBreak", [], "GENES-LEADING-COMMENT-AUTHORING-002] LeadingComment.value comment must be one line, without control characters or line separators", "LineBreak.hx:7:"],
  // JavaScript line terminators that are not control characters: inside the comment they would end `return`.
  ["LineSeparator", [], "GENES-LEADING-COMMENT-AUTHORING-002] LeadingComment.value comment must be one line, without control characters or line separators", "LineSeparator.hx:8:"],
  ["ParagraphSeparator", [], "GENES-LEADING-COMMENT-AUTHORING-002] LeadingComment.value comment must be one line, without control characters or line separators", "ParagraphSeparator.hx:8:"],
  ["EmptyComment", [], "GENES-LEADING-COMMENT-AUTHORING-002] LeadingComment.value comment must hold text", "EmptyComment.hx:7:"],
  ["BlankComment", [], "GENES-LEADING-COMMENT-AUTHORING-002] LeadingComment.value comment must hold text", "BlankComment.hx:8:"],
  ["DirectMarker", [], "GENES-LEADING-COMMENT-MARKER-001", "DirectMarker.hx:9:"],
  ["Inactive", ["-D", "genes.disable"], "GENES-LEADING-COMMENT-TARGET-001", "Inactive.hx:8:"]
] as const;
for (const [name, defines, diagnostic, location] of negatives) {
  for (const profile of [["-D", "genes.ts"], []] as const) {
    const output = path.join(fixtureRoot, "out/invalid", name, profile.length > 0 ? "ts" : "classic");
    const result = spawnSync("haxe", [
      "-lib", "genes-ts", "-cp", "tests/leading-comments/invalid", "--main", name,
      "-js", path.join(output, profile.length > 0 ? "index.ts" : "index.js"),
      ...profile, ...defines, "-D", "no-deprecation-warnings", "-D", "js-es=6", "-dce", "full"
    ], {cwd: repoRoot, encoding: "utf8"});
    const transcript = `${result.stdout}${result.stderr}`;
    strictEqual(result.status, 1, `${name}: the invalid program compiled:\n${transcript}`);
    ok(transcript.includes(diagnostic), `${name}: expected ${diagnostic}:\n${transcript}`);
    ok(transcript.includes(location), `${name}: the diagnostic does not name ${location}:\n${transcript}`);
    ok(!existsSync(output), `${name}: a failed build published output under ${output}`);
  }
}

// genes-7zgc: a `LeadingComment.value` call converted to an abstract from
// `String` inside default HXX inline markup (`<div><p>{...}</p></div>`) must
// keep its comment directly before the hoisted call in both TSX and classic
// JavaScript (emitting each comment exactly once and passing strict TypeScript
// 5/6/7). Nested `LeadingComment.value` calls split across two hoisted temps
// must preserve outer-to-inner order on the innermost hoisted call, while
// user-authored `tmp` locals (both separate declarations and `{ final tmp =
// impureSetup(); sideEffect(); tmp; }` blocks) must NOT relocate onto the
// user declaration.
function assertJsxAbstractChildLeadingComment(): void {
  const reproRoot = path.join(fixtureRoot, "out/jsx-abstract-repro");
  rmSync(reproRoot, {recursive: true, force: true});
  const srcDir = path.join(reproRoot, "src/repro");
  mkdirSync(srcDir, {recursive: true});
  writeFileSync(path.join(srcDir, "I18n.hx"), [
    "package repro;",
    '@:jsRequire("@wordpress/i18n", "__") extern function __(message: String, domain: String): String;',
    '@:jsRequire("@wordpress/i18n", "sprintf") extern function sprintf(format: String, value: String): String;',
    ""
  ].join("\n"), "utf8");
  writeFileSync(path.join(srcDir, "Child.hx"), [
    "package repro;",
    "abstract Child(String) from String to String {}",
    "abstract WrapperChild(String) from Child to String {}",
    ""
  ].join("\n"), "utf8");
  writeFileSync(path.join(srcDir, "Main.hx"), [
    "package repro;",
    "import genes.LeadingComment;",
    "import genes.react.Element;",
    "import repro.Child.WrapperChild;",
    "import repro.I18n.__;",
    "import repro.I18n.sprintf;",
    "class Main {",
    "  static var setupCalls = 0;",
    "  static function impureSetup(): String { setupCalls++; return \"setup\"; }",
    "  static function sideEffect(): Void { setupCalls++; }",
    "  public static function view(name: String): Element {",
    "    final tmp = __(\"separate local\", \"d\");",
    "    final blockResult = LeadingComment.value(\"translators: block-result\", {",
    "      final tmp = impureSetup();",
    "      sideEffect();",
    "      tmp;",
    "    });",
    "    return <div>",
    "      <p>{(LeadingComment.value(\"translators: c1\", __(\"a JSX child\", \"d\")) : Child)}</p>",
    "      <p>{((LeadingComment.value(\"translators: c2\", __(\"double checked\", \"d\")) : String) : Child)}</p>",
    "      <p>{sprintf(LeadingComment.value(\"translators: c3\", __(\"Hi %1$s\", \"d\")), name)}</p>",
    "      <p>{(LeadingComment.value(\"translators: c4\", tmp) : Child)}</p>",
    "      <p>{(LeadingComment.value(\"translators: outer\", (LeadingComment.value(\"@__PURE__\", __(\"nested child\", \"d\")) : Child)) : WrapperChild)}</p>",
    "      <p>{blockResult}</p>",
    "    </div>;",
    "  }",
    "  static function main() { trace(view(\"x\")); }",
    "}",
    ""
  ].join("\n"), "utf8");
  writeFileSync(path.join(reproRoot, "ambient.d.ts"), [
    'declare module "@wordpress/i18n" {',
    "  export function __(message: string, domain: string): string;",
    "  export function sprintf(format: string, value: string): string;",
    "}",
    ""
  ].join("\n"), "utf8");
  writeFileSync(path.join(reproRoot, "tsconfig.json"), JSON.stringify({
    compilerOptions: {
      target: "ES2022",
      module: "NodeNext",
      moduleResolution: "NodeNext",
      jsx: "react-jsx",
      strict: true,
      noEmit: true,
      skipLibCheck: true
    },
    include: ["ambient.d.ts", "out-ts/src-gen/**/*.ts", "out-ts/src-gen/**/*.tsx"]
  }, null, 2), "utf8");

  const countOccurrences = (haystack: string, needle: string): number =>
    haystack.split(needle).length - 1;

  for (const profile of [
    {
      name: "ts",
      args: ["-D", "genes.ts", "-D", "genes.ts.jsx_import_source=react"],
      out: "out-ts/src-gen/index.tsx",
      file: "out-ts/src-gen/repro/Main.tsx"
    },
    {
      name: "classic",
      args: ["-D", "genes.react.inline_markup"],
      out: "out-classic/index.js",
      file: "out-classic/repro/Main.js"
    }
  ] as const) {
    run("haxe", [
      "-lib", "genes-ts",
      "-cp", path.join(reproRoot, "src"),
      "-main", "repro.Main",
      ...profile.args,
      "-D", "js-es=6",
      "-js", path.join(reproRoot, profile.out)
    ]);
    const emitted = readFileSync(path.join(reproRoot, profile.file), "utf8");
    for (const marker of [
      "/* translators: c1 */",
      "/* translators: c2 */",
      "/* translators: c3 */",
      "/* translators: c4 */",
      "/* translators: outer */",
      "/* @__PURE__ */",
      "/* translators: block-result */"
    ]) {
      strictEqual(countOccurrences(emitted, marker), 1,
        `${profile.name}: ${marker} must appear exactly once:\n${emitted}`);
    }
    ok(emitted.includes('/* translators: c1 */ __("a JSX child", "d")'),
      `${profile.name}: c1 comment must stay directly before __("a JSX child", "d"):\n${emitted}`);
    ok(emitted.includes('/* translators: c2 */ __("double checked", "d")'),
      `${profile.name}: c2 comment must stay directly before __("double checked", "d"):\n${emitted}`);
    ok(emitted.includes('sprintf(/* translators: c3 */ __("Hi %1$s", "d"), name)'),
      `${profile.name}: c3 comment must stay directly before __("Hi %1$s", "d"):\n${emitted}`);
    ok(!emitted.includes('/* translators: c4 */ __("separate local", "d")'),
      `${profile.name}: c4 comment on separate user local must not move onto its declaration:\n${emitted}`);
    ok(emitted.includes('/* translators: c4 */ tmp'),
      `${profile.name}: c4 comment must stay on separate user local tmp:\n${emitted}`);
    ok(emitted.includes('/* translators: outer */ /* @__PURE__ */ __("nested child", "d")'),
      `${profile.name}: nested comments across hoisted temps must stay outer-to-inner on __("nested child", "d"):\n${emitted}`);
    ok(!emitted.includes('/* translators: block-result */ Main.impureSetup()'),
      `${profile.name}: block-result comment must not relocate onto user-authored local tmp = impureSetup():\n${emitted}`);
  }

  runGeneratedTypeScriptMatrix("tests/leading-comments/out/jsx-abstract-repro/tsconfig.json");
}

assertJsxAbstractChildLeadingComment();

console.log(`leading-comments:ok (reviewed TS + classic source, typed TS lanes, runtime, JSX abstract children, ${negatives.length} negatives)`);
