import {deepStrictEqual, ok, strictEqual} from "node:assert";
import {execFileSync, spawnSync, type ExecFileSyncOptions} from "node:child_process";
import {existsSync, readFileSync, rmSync} from "node:fs";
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

console.log(`leading-comments:ok (reviewed TS + classic source, typed TS lanes, runtime, ${negatives.length} negatives)`);
