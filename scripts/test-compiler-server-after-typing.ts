/**
 * Gates for the keep rule of the passes after typing (task genes-d5uv, step
 * 3, slice 1) on a warm Haxe compilation server.
 *
 * Why: with `-D genes.dev_incremental`, Genes stamps each typed declaration
 * and the React audit keeps one plain record for each class that it found
 * clean. In a later request the audit can skip a class when the keep rule
 * holds for its record (`genes.incremental.GenerationChangeSet`). A skipped
 * audit must never change output or hide a diagnostic.
 *
 * What: two source trees get a scripted list of edits, the same lists that
 * `yarn test:compiler-server` and `yarn test:compiler-server:kept-types`
 * use, plus an audit error. After each step the same request runs in a new
 * Haxe process without the define (the cold oracle) and on four warm
 * servers:
 *
 * - `plain`: no define. Warm must equal cold; a failure here is a defect of
 *   today, not of the keep rule.
 * - `measure`: the define is on and no pass skips work (reuse off). Warm
 *   must equal cold.
 * - `reuse`: the audit skips each class whose record the keep rule keeps.
 *   The warm tree and the diagnostics must equal cold.
 * - `compare`: the audit runs for every class; a class with a kept record
 *   that fails is reported. The gate requires zero such failures.
 *
 * The gate cannot pass empty: in each request with no edit, the kept
 * records must be above 0, and in `reuse` the skipped audits too.
 *
 * A third lane checks diagnostics without and with the define. Haxe ends a
 * callback at its first `Context.error` but still runs the next callback, so
 * one build can report an error of a pass and an error of the
 * module-directive capture. The lane requires both, in Haxe's callback
 * order, for three orders of the init macros.
 *
 * Three more checks run once each: `KeepRuleProbe` proves each condition of
 * the keep rule on its own; a program with an `@:rtti` class leaves the
 * incremental path and still equals cold; and a report file that cannot be
 * written gives a warning, never a failed build.
 *
 * Each edit moves the file time to a later whole second, because Haxe 4.3.7
 * compares file times at one-second precision. The timings are printed, not
 * judged: the fixtures are small, and a timing claim needs a quiet machine.
 */
import { deepStrictEqual, ok, strictEqual } from "node:assert";
import { createHash } from "node:crypto";
import {
  cpSync,
  existsSync,
  mkdirSync,
  readFileSync,
  rmSync,
  statSync,
  utimesSync,
  writeFileSync
} from "node:fs";
import { loadavg } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  hashTree,
  OwnedHaxeCompilerServer,
  runBoundedProcess,
  selectedHaxeCompiler,
  type ProcessResult,
  type TreeEntry
} from "./compiler-server-lifecycle.js";

const scriptDir = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(scriptDir, "../..");
const fixtureRoot = path.join(repoRoot, "tests/compiler-server");
const tempRoot = path.join(fixtureRoot, ".tmp/after-typing");
const timeoutMs = 180_000;
const genesVersion = (
  JSON.parse(readFileSync(path.join(repoRoot, "haxelib.json"), "utf8")) as {
    readonly version: string;
  }
).version;

const allWarmModes = ["plain", "measure", "reuse", "compare"] as const;
type WarmMode = (typeof allWarmModes)[number];

/**
 * The warm modes of this run: all four, or the ones that `--modes=a,b`
 * names. A developer uses the option to repeat one mode, for example after a
 * deliberate break of the keep rule.
 */
const warmModes: ReadonlyArray<WarmMode> = (() => {
  const option = process.argv.find((value) => value.startsWith("--modes="));
  if (option === undefined) return allWarmModes;
  const names = option.slice("--modes=".length).split(",");
  const selected = allWarmModes.filter((mode) => names.includes(mode));
  ok(selected.length === names.length && selected.length > 0,
    `--modes accepts ${allWarmModes.join(", ")}`);
  return selected;
})();
type Mode = "cold" | WarmMode;

/** The parts of one pass report that this gate reads. */
type PassReport = {
  readonly pass: string;
  readonly records: number;
  readonly kept: number;
  readonly rejected: number;
  readonly rejectedByReason: {
    readonly noRecord: number;
    readonly typedAgain: number;
    readonly stampNamesOtherDeclaration: number;
    readonly stampDiffers: number;
    readonly otherObject: number;
    readonly membersChanged: number;
  };
  readonly rejectExamples: ReadonlyArray<{
    readonly key: string;
    readonly reason: string;
  }>;
  readonly skipped: number;
  readonly worked: number;
  readonly written: number;
  readonly compareFailures: ReadonlyArray<string>;
  readonly compareFailureCount: number;
  readonly compareQueries: number;
  readonly compareExplained: number;
  readonly compareExplainedExamples: ReadonlyArray<string>;
  readonly sameObjectTested: number;
  readonly sameObjectMs: number;
  readonly agedOut: number;
  readonly uncommitted: number;
  readonly replayMs: number;
  readonly fullWork: string | null;
  readonly decisionMs: number;
  readonly workMs: number;
};

/** The report that `GenerationChangeSet` writes beside the descriptor. */
type AfterTypingReport = {
  readonly format: number;
  readonly request: number;
  readonly mode: string;
  readonly reason: string | null;
  readonly session: string;
  readonly droppedRecords: number;
  readonly declarations: number;
  readonly classes: number;
  readonly typedAgain: number;
  readonly arrivedStamped: number;
  readonly foreignStamps: number;
  readonly typedAgainModules: ReadonlyArray<string>;
  readonly stampMs: number;
  readonly sessionKeyMs: number;
  readonly memberListMs: number;
  readonly walkMs: number;
  /** Typed bodies that the walk copied from classes that Haxe kept (format 3). */
  readonly keptBodyReads: number;
  readonly passesComplete: boolean;
  readonly passes: ReadonlyArray<PassReport>;
};

/** One scripted step and what the gate expects from it. */
type Step = {
  readonly id: string;
  readonly apply?: (lane: Lane) => void;
  /**
   * Texts that the diagnostics of a failing request must contain, in this
   * order.
   */
  readonly fails?: ReadonlyArray<string>;
  /** Text that the diagnostics of a failing request must not contain. */
  readonly failsWithout?: string;
  /**
   * Text of the reason for which the request must leave the incremental
   * path. Such a request adds no stamp and reads no record.
   */
  readonly off?: string;
  /**
   * True for a request with no edit after a successful one: Haxe must type
   * nothing again, every class record must be kept, and in `reuse` every
   * audit must be skipped. The request is repeated up to four times until
   * Haxe types nothing again, as the other compiler-server tests do.
   */
  readonly settled?: boolean;
  /**
   * True when the `-D` values of the request changed. Haxe 4.3.7 then starts
   * the macro state again, so no record exists.
   */
  readonly restarts?: boolean;
  /** True when only the session's program digest changed: every record is dropped. */
  readonly dropsSession?: boolean;
  /**
   * Rejects that the report of each pass must list, as `key` and `reason`:
   * the plain records of the React audit and the buckets of
   * `SignatureCache`.
   */
  readonly rejects?: ReadonlyArray<readonly [string, string]>;
  /**
   * Rejects that only the report of `SignatureCache` must list. A bucket
   * holds typed values and gets the same-object test; a plain record of the
   * React audit does not.
   */
  readonly bucketRejects?: ReadonlyArray<readonly [string, string]>;
  /**
   * True when a type of the program is nested deeper than the walk limit of
   * `SignatureCache`. Its declaration then gets no bucket, and a request
   * with reuse on that puts buckets back must capture every declaration
   * again.
   */
  readonly deepType?: boolean;
  /**
   * A text that names a declaration with an explained difference. In
   * `compare`, a request of this step must count explained differences, and
   * one example must contain this text. Such a difference is a fact about a
   * local that only the new capture has, of a declaration whose kept bucket
   * is the first read (see `SignatureComparison`). The row proves that the
   * gate reaches that branch.
   */
  readonly explains?: string;
  /**
   * A step where the warm build of today (`plain`, without the define)
   * differs from a cold build. `files` are the output files that differ.
   * `measure` and `compare` capture every declaration in the request, as
   * `plain` does, so their trees must equal the plain warm tree. `reuse`
   * must equal the tree that `reuse` names: `plain` when the kept bucket
   * gives the same answers as a new capture, `cold` when the kept bucket is
   * the first read and so gives the answers of a cold build. A step with
   * this field needs the plain mode.
   */
  readonly warmDiffersFromCold?: {
    readonly files: ReadonlyArray<string>;
    readonly reuse: "cold" | "plain";
  };
  /**
   * True when the request after a failed one must drop records of the
   * failed request (the commit step of `KeptRecords`): the signature cache
   * must report them as uncommitted.
   */
  readonly dropsUncommitted?: boolean;
  /** The exact fixture modules that Haxe must type again, without the package. */
  readonly typesAgain?: ReadonlyArray<string>;
  /** Substrings that must appear in named cold output files (proving warm===cold is not widened). */
  readonly coldContains?: ReadonlyArray<readonly [string, string]>;
};

/** One fixture: its source template, its program, and its edit list. */
type LaneConfig = {
  readonly name: string;
  readonly template: string;
  readonly main: string;
  readonly pack: string;
  readonly modules: ReadonlyArray<string>;
  readonly steps: ReadonlyArray<Step>;
};

/** One number row of the summary. */
type Measurement = {
  readonly lane: string;
  readonly mode: WarmMode;
  readonly step: string;
  /** True for an edit that made Haxe type exactly one fixture module again. */
  readonly oneModuleEdit: boolean;
  readonly report: AfterTypingReport;
};

const measurements: Array<Measurement> = [];
let requestCount = 0;
let coldCount = 0;
let offRequests = 0;
/** `reuse` requests with no edit whose `keptBodyReads` had to be 0 (genes-gz0l). */
let keptBodyChecks = 0;
let clock = Math.floor(Date.now() / 1000);

/** The mutable state of one fixture while its steps run. */
class Lane {
  public defines: Array<string> = [];
  /**
   * The order of the init macros. `double` calls `Generator.use()` twice;
   * `reactFirst` installs the React audit before `Generator.use()`. Haxe
   * runs after-typing callbacks in reverse order of registration, so each
   * order gives another order of the Genes callbacks.
   */
  public macroOrder: "default" | "double" | "reactFirst" = "default";
  public modules: Array<string>;
  public programSalt = 0;
  public readonly root: string;
  public readonly workspace: string;

  public constructor(public readonly config: LaneConfig) {
    this.modules = [...config.modules];
    this.root = path.join(tempRoot, config.name);
    this.workspace = path.join(this.root, "workspace");
    rmSync(this.root, { recursive: true, force: true });
    mkdirSync(this.root, { recursive: true });
    cpSync(config.template, this.workspace, { recursive: true });
  }

  public sourceFile(relative: string): string {
    return path.join(this.workspace, "src", relative);
  }

  /** Moves a file time to a later whole second than any earlier edit. */
  public touch(file: string): void {
    clock = Math.max(
      clock,
      Math.floor(Date.now() / 1000),
      Math.floor(statSync(file).mtimeMs / 1000)
    ) + 2;
    utimesSync(file, clock, clock);
  }

  /** Replaces one exact text in a fixture file and moves its time. */
  public edit(relative: string, from: string, to: string): void {
    const file = this.sourceFile(relative);
    const text = readFileSync(file, "utf8");
    ok(
      text.split(from).length === 2,
      `${relative} must contain ${JSON.stringify(from)} exactly once`
    );
    writeFileSync(file, text.replace(from, to));
    this.touch(file);
  }

  /** Copies one file of the template back and moves its time. */
  public restore(relative: string): void {
    const file = this.sourceFile(relative);
    cpSync(path.join(this.config.template, "src", relative), file);
    this.touch(file);
  }

  public remove(relative: string): void {
    rmSync(this.sourceFile(relative), { force: true });
  }

  public outputRoot(mode: Mode): string {
    return path.join(this.root, "out", mode, "tree");
  }

  public descriptor(mode: WarmMode): string {
    return path.join(this.root, "session", mode, "request.json");
  }

  public reportFile(mode: WarmMode): string {
    return `${this.descriptor(mode)}.after-typing.json`;
  }

  /** The program arguments that are the same for every mode. */
  private program(): string[] {
    return [
      "-cp",
      path.join(repoRoot, "src"),
      "-lib",
      "helder.set",
      "-D",
      `genes-ts=${genesVersion}`,
      "--macro",
      'haxe.macro.Compiler.nullSafety("genes", Loose, true)',
      ...(this.macroOrder === "reactFirst"
        ? ["--macro", "genes.react.ReactDiagnosticsMacro.install()"]
        : []),
      "--macro",
      "genes.Generator.use()",
      ...(this.macroOrder === "double"
        ? ["--macro", "genes.Generator.use()"]
        : []),
      "--macro",
      "genes.js.Async.enable()",
      "--macro",
      "genes.react.InlineMarkup.enable()",
      ...(this.macroOrder === "reactFirst"
        ? []
        : ["--macro", "genes.react.ReactDiagnosticsMacro.install()"]),
      "--macro",
      "addMetadata('@:genes.disableNativeAccessors', 'haxe.Exception')",
      "-cp",
      path.join(this.workspace, "src"),
      "--main",
      this.config.main,
      ...this.modules,
      "-D",
      "js-es=6",
      "-D",
      "no-deprecation-warnings",
      "-D",
      "genes.ts",
      "-dce",
      "full",
      "-debug",
      ...this.defines.flatMap((define) => ["-D", define])
    ];
  }

  /**
   * Writes the request descriptor of one warm mode, as a development session
   * does before each request. The digest names the program arguments.
   */
  private writeDescriptor(mode: WarmMode): void {
    const file = this.descriptor(mode);
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(file, `${JSON.stringify({
      format: 1,
      programDigest: createHash("sha256")
        .update(JSON.stringify([this.program(), this.programSalt]))
        .digest("hex"),
      kind: "full",
      afterTyping: mode
    })}\n`);
  }

  public arguments(mode: Mode): string[] {
    const output = ["-js", path.join(this.outputRoot(mode), "index.ts")];
    if (mode === "cold" || mode === "plain") {
      return [...this.program(), ...output];
    }
    this.writeDescriptor(mode);
    return [
      ...this.program(),
      ...output,
      "-D",
      `genes.dev_incremental=${this.descriptor(mode)}`
    ];
  }

  public fixtureModules(modules: ReadonlyArray<string>): ReadonlyArray<string> {
    return modules
      .filter((module) => module.startsWith(`${this.config.pack}.`))
      .map((module) => module.slice(this.config.pack.length + 1))
      .sort();
  }
}

/** Returns the paths whose content differs between two trees, or that one lacks. */
function differingPaths(
  left: ReadonlyArray<TreeEntry>,
  right: ReadonlyArray<TreeEntry>
): ReadonlyArray<string> {
  const rightByPath = new Map(right.map((entry) => [entry.path, entry.sha256]));
  const leftPaths = new Set(left.map((entry) => entry.path));
  return [
    ...left.filter((entry) => rightByPath.get(entry.path) !== entry.sha256)
      .map((entry) => entry.path),
    ...right.filter((entry) => !leftPaths.has(entry.path))
      .map((entry) => entry.path)
  ].sort();
}

function resultText(result: ProcessResult): string {
  return `${result.stdout}${result.stderr}`;
}

/**
 * Requires that a failing request reports the texts of the step in order,
 * and does not report the text that the step excludes.
 */
function assertDiagnostics(where: string, step: Step, result: ProcessResult): void {
  const text = resultText(result);
  let from = 0;
  for (const expected of step.fails ?? []) {
    const at = text.indexOf(expected, from);
    ok(at !== -1,
      `${where}: the diagnostics do not contain ${JSON.stringify(expected)} `
      + `after the earlier expected texts\n${text}`);
    from = at + expected.length;
  }
  if (step.failsWithout !== undefined) {
    ok(!text.includes(step.failsWithout),
      `${where}: the diagnostics contain ${JSON.stringify(step.failsWithout)}`
      + `\n${text}`);
  }
}

const passNames = ["publicSurface", "reactAudit", "signatureCache"] as const;
type PassName = (typeof passNames)[number];

/** Returns the report of one pass, or fails. */
function passOf(
  report: AfterTypingReport,
  name: PassName,
  where: string
): PassReport {
  const pass = report.passes.find((entry) => entry.pass === name);
  ok(pass !== undefined, `${where}: the report has no ${name} pass`);
  return pass;
}

/** Returns the report of the React audit pass, or fails. */
function auditOf(report: AfterTypingReport, where: string): PassReport {
  return passOf(report, "reactAudit", where);
}

/**
 * Checks the report of `PublicSurface`, which keeps class, interface, and
 * typedef surfaces in `KeptBuckets`: one keep decision per class/typedef, a
 * same-object test for each bucket whose stamp agrees, and zero compare
 * failures in compare mode.
 */
function assertPublicSurfaceBuckets(
  where: string,
  mode: Exclude<WarmMode, "plain">,
  step: Step,
  report: AfterTypingReport,
  settledNow: boolean
): void {
  const pass = passOf(report, "publicSurface", where);
  const total = pass.kept + pass.rejected;
  ok(total >= report.classes && total <= report.declarations,
    `${where}: PublicSurface decided ${total} declarations, expected between `
    + `${report.classes} classes and ${report.declarations} declarations`);
  strictEqual(
    pass.sameObjectTested,
    pass.kept + pass.rejectedByReason.otherObject
      + pass.rejectedByReason.membersChanged,
    `${where}: a PublicSurface bucket with an equal stamp had no same-object test`
  );
  strictEqual(
    pass.rejectedByReason.otherObject,
    (step.bucketRejects ?? []).filter(([, reason]) =>
      reason === "otherObject").length,
    `${where}: PublicSurface same-object test rejected other buckets than expected: `
    + JSON.stringify(pass.rejectExamples)
  );
  deepStrictEqual(pass.compareFailures, [],
    `${where}: a kept PublicSurface bucket differs from a new capture`);
  strictEqual(pass.compareFailureCount, 0,
    `${where}: PublicSurface compare failures`);
  strictEqual(pass.fullWork, null, `${where}: ${pass.fullWork ?? ""}`);
  if (mode === "reuse") {
    strictEqual(pass.skipped, pass.kept,
      `${where}: PublicSurface reuse did not skip exactly the kept buckets`);
    strictEqual(pass.worked, pass.rejected,
      `${where}: PublicSurface reuse did not capture exactly the rejected declarations`);
    strictEqual(pass.compareQueries, 0,
      `${where}: PublicSurface reuse compared answers`);
  } else {
    strictEqual(pass.skipped, 0, `${where}: PublicSurface ${mode} skipped a capture`);
    strictEqual(pass.worked, total,
      `${where}: PublicSurface ${mode} did not capture every class and typedef`);
  }
  strictEqual(pass.written, pass.rejected,
    `${where}: PublicSurface wrote a bucket for a kept declaration, or `
    + "none for a rejected one");
  if (step.restarts === true) {
    strictEqual(pass.kept, 0,
      `${where}: a PublicSurface bucket survived other -D values`);
  }
  if (step.dropsSession === true) {
    strictEqual(pass.kept, 0,
      `${where}: a PublicSurface bucket was kept across another session key`);
  }
  if (settledNow) {
    ok(pass.kept > 0,
      `${where}: the gate would pass empty: no PublicSurface bucket was kept`);
    strictEqual(pass.kept, total,
      `${where}: not every PublicSurface bucket was kept`);
    ok(pass.sameObjectTested > 0,
      `${where}: the gate would pass empty: no PublicSurface same-object test ran`);
    if (mode === "reuse") {
      ok(pass.skipped > 0,
        `${where}: the gate would pass empty: no PublicSurface capture was skipped`);
    }
    if (mode === "compare") {
      ok(pass.compareQueries > 0,
        `${where}: the gate would pass empty: PublicSurface compare mode compared no surface`);
    }
  }
  if (step.typesAgain !== undefined) {
    ok(pass.kept > 0,
      `${where}: an edit of some modules kept no PublicSurface bucket`);
  }
  for (const [key, reason] of [
    ...(step.rejects ?? []),
    ...(step.bucketRejects ?? [])
  ]) {
    ok(
      pass.rejectExamples.some((entry) =>
        entry.key === key && entry.reason === reason),
      `${where}: PublicSurface did not reject the bucket of ${key} for `
      + `${reason}: ${JSON.stringify(pass.rejectExamples)}`
    );
  }
}

/**
 * Checks the report of `SignatureCache`, the pass that keeps typed values
 * in buckets: one keep decision for each declaration, a same-object test
 * for each bucket whose stamp agrees, and no wrong answer in compare mode.
 */
function assertSignatureBuckets(
  where: string,
  mode: Exclude<WarmMode, "plain">,
  step: Step,
  report: AfterTypingReport,
  settledNow: boolean
): void {
  const pass = passOf(report, "signatureCache", where);
  strictEqual(pass.kept + pass.rejected, report.declarations,
    `${where}: not every declaration got a keep decision of SignatureCache`);
  strictEqual(
    pass.sameObjectTested,
    pass.kept + pass.rejectedByReason.otherObject
      + pass.rejectedByReason.membersChanged,
    `${where}: a bucket with an equal stamp had no same-object test`
  );
  strictEqual(
    pass.rejectedByReason.otherObject,
    (step.bucketRejects ?? []).filter(([, reason]) =>
      reason === "otherObject").length,
    `${where}: the same-object test rejected other buckets than expected: `
    + JSON.stringify(pass.rejectExamples)
  );
  deepStrictEqual(pass.compareFailures, [],
    `${where}: a kept SignatureCache bucket answers differently from a new capture`);
  strictEqual(pass.compareFailureCount, 0, `${where}: compare failures`);
  const withoutBucket = step.deepType === true ? 1 : 0;
  if (mode === "reuse" && step.deepType === true && pass.kept > 0) {
    ok(pass.fullWork !== null && pass.fullWork.includes("nested deeper"),
      `${where}: reuse put buckets back beside a capture that reached the `
      + "walk limit, and did not capture every declaration again");
  } else {
    strictEqual(pass.fullWork, null, `${where}: ${pass.fullWork ?? ""}`);
  }
  if (mode === "reuse") {
    strictEqual(pass.skipped, pass.kept,
      `${where}: reuse did not put back exactly the kept buckets`);
    strictEqual(pass.worked, pass.rejected,
      `${where}: reuse did not capture exactly the rejected declarations`);
    strictEqual(pass.compareQueries, 0, `${where}: reuse compared answers`);
  } else {
    strictEqual(pass.skipped, 0, `${where}: ${mode} skipped a capture`);
    strictEqual(pass.worked, report.declarations,
      `${where}: ${mode} did not capture every declaration`);
  }
  strictEqual(pass.written, pass.rejected - withoutBucket,
    `${where}: SignatureCache wrote a bucket for a kept declaration, or `
    + "none for a rejected one");
  if (step.restarts === true) {
    strictEqual(pass.kept, 0, `${where}: a bucket survived other -D values`);
  }
  if (step.dropsSession === true) {
    strictEqual(pass.kept, 0,
      `${where}: a bucket was kept across another session key`);
  }
  if (settledNow) {
    ok(pass.kept > 0, `${where}: the gate would pass empty: no bucket was kept`);
    strictEqual(pass.kept, report.declarations - withoutBucket,
      `${where}: not every bucket was kept`);
    ok(pass.sameObjectTested > 0,
      `${where}: the gate would pass empty: no same-object test ran`);
    if (mode === "reuse") {
      ok(pass.skipped > 0,
        `${where}: the gate would pass empty: no capture was skipped`);
    }
    if (mode === "compare") {
      ok(pass.compareQueries > 0,
        `${where}: the gate would pass empty: compare mode compared no answer`);
    }
  }
  if (mode === "compare" && step.explains !== undefined) {
    const explains = step.explains;
    ok(pass.compareExplained > 0,
      `${where}: the gate does not reach the explained differences`);
    ok(pass.compareExplainedExamples.some((example) =>
      example.includes(explains) && example.includes(": kept none; ")),
    `${where}: no explained difference of ${explains} with no kept answer: `
      + JSON.stringify(pass.compareExplainedExamples));
  }
  if (step.typesAgain !== undefined) {
    ok(pass.kept > 0, `${where}: an edit of some modules kept no bucket`);
  }
  for (const [key, reason] of [
    ...(step.rejects ?? []),
    ...(step.bucketRejects ?? [])
  ]) {
    ok(
      pass.rejectExamples.some((entry) =>
        entry.key === key && entry.reason === reason),
      `${where}: SignatureCache did not reject the bucket of ${key} for `
      + `${reason}: ${JSON.stringify(pass.rejectExamples)}`
    );
  }
}

/** Checks one warm report against the mode and the step. */
function assertReport(
  lane: Lane,
  mode: Exclude<WarmMode, "plain">,
  step: Step,
  report: AfterTypingReport,
  settledNow: boolean,
  afterFailure: boolean
): void {
  const where = `${lane.config.name} ${mode} "${step.id}"`;
  // Only a request that follows a failed one can find records without the
  // commit of their request.
  for (const pass of report.passes) {
    if (!afterFailure) {
      strictEqual(pass.uncommitted, 0,
        `${where}: ${pass.pass} dropped records although the request before `
        + "did not fail");
    }
  }
  if (step.dropsUncommitted === true) {
    ok(passOf(report, "signatureCache", where).uncommitted > 0,
      `${where}: the SignatureCache records of the failed request were not dropped`);
    ok(passOf(report, "publicSurface", where).uncommitted > 0,
      `${where}: the PublicSurface records of the failed request were not dropped`);
  }
  strictEqual(report.mode, mode, `${where}: ${report.reason ?? "wrong mode"}`);
  strictEqual(report.passesComplete, true, `${where}: the passes did not end`);
  const audit = auditOf(report, where);
  strictEqual(audit.kept + audit.rejected, report.classes,
    `${where}: not every class got a keep decision`);
  deepStrictEqual(audit.compareFailures, [],
    `${where}: a class with a kept record failed a new audit`);
  strictEqual(audit.sameObjectTested, 0,
    `${where}: a plain record claims a same-object test`);
  if (mode === "reuse") {
    strictEqual(audit.skipped, audit.kept,
      `${where}: reuse did not skip exactly the kept classes`);
    strictEqual(audit.worked, audit.rejected,
      `${where}: reuse did not audit exactly the rejected classes`);
  } else {
    strictEqual(audit.skipped, 0, `${where}: ${mode} skipped an audit`);
    strictEqual(audit.worked, report.classes,
      `${where}: ${mode} did not audit every class`);
  }
  strictEqual(audit.written, audit.worked,
    `${where}: a clean audit wrote no record, or a record had no audit`);
  if (step.restarts === true) {
    strictEqual(report.session, "first",
      `${where}: the macro state survived other -D values. Then the session `
      + "key is the only guard for the kept records; check that it dropped them");
    strictEqual(audit.kept, 0, `${where}: a record survived other -D values`);
  }
  if (step.dropsSession === true) {
    strictEqual(report.session, "changed",
      `${where}: another program digest did not change the session key`);
    ok(report.droppedRecords > 0, `${where}: no record was dropped`);
    strictEqual(audit.kept, 0,
      `${where}: a record was kept across another session key`);
  }
  if (settledNow) {
    strictEqual(report.typedAgain, 0, `${where}: Haxe typed a module again`);
    strictEqual(report.foreignStamps, 0, `${where}: a stamp names another declaration`);
    ok(audit.kept > 0, `${where}: the gate would pass empty: no record was kept`);
    strictEqual(audit.kept, report.classes, `${where}: not every class record was kept`);
    if (mode === "reuse") {
      ok(audit.skipped > 0, `${where}: the gate would pass empty: no audit was skipped`);
      // genes-gz0l: when every record and bucket is kept, no pass reads a
      // typed body of a kept class, and `PublicSurface` reads a body only
      // when a printer asks for it. A declaration without a bucket (the
      // depth limit of row "no edit with the deep type") makes
      // `SignatureCache` work on it, and that work reads its bodies.
      if (passOf(report, "signatureCache", where).worked === 0) {
        keptBodyChecks += 1;
        strictEqual(report.keptBodyReads, 0,
          `${where}: the walk copied ${report.keptBodyReads} typed bodies of `
          + "classes that Haxe kept");
      }
    } else {
      // `measure` and `compare` read every class, so the count is not 0:
      // the assertion above cannot pass because nothing is counted.
      ok(report.keptBodyReads > 0,
        `${where}: the gate would pass empty: no body read of a kept class was counted`);
    }
  }
  if (step.typesAgain !== undefined) {
    deepStrictEqual(
      lane.fixtureModules(report.typedAgainModules),
      [...step.typesAgain].sort(),
      `${where}: Haxe typed other fixture modules again than expected`
    );
    ok(audit.kept > 0, `${where}: an edit of some modules kept no record`);
  }
  for (const [key, reason] of step.rejects ?? []) {
    ok(
      audit.rejectExamples.some((entry) =>
        entry.key === key && entry.reason === reason),
      `${where}: the keep rule did not reject ${key} for ${reason}: `
      + JSON.stringify(audit.rejectExamples)
    );
  }
  assertPublicSurfaceBuckets(where, mode, step, report, settledNow);
  assertSignatureBuckets(where, mode, step, report, settledNow);
}

/** Runs every step of one fixture in the cold oracle and on the warm servers. */
async function runLane(
  config: LaneConfig,
  compiler: ReturnType<typeof selectedHaxeCompiler>
): Promise<void> {
  const lane = new Lane(config);
  const servers = new Map<WarmMode, OwnedHaxeCompilerServer>();
  for (const mode of warmModes) {
    const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    server.installSignalCleanup();
    servers.set(mode, server);
  }
  try {
    let coldTree: ReadonlyArray<TreeEntry> = [];
    let coldDiagnostics = "";
    // The plain warm tree of the current step, for a step whose warm result
    // differs from cold in Haxe itself (`warmDiffersFromCold`).
    let plainTree: ReadonlyArray<TreeEntry> | null = null;
    for (const [index, step] of config.steps.entries()) {
      step.apply?.(lane);
      // A step with no edit has the cold result of the step before it.
      if (index === 0 || step.apply !== undefined) {
        coldCount += 1;
        const cold = await runBoundedProcess(
          compiler.binary,
          lane.arguments("cold"),
          {
            cwd: lane.workspace,
            timeoutMs,
            label: `after-typing ${config.name} cold "${step.id}"`,
            reportProgress: true
          }
        );
        if (step.fails === undefined) {
          ok(cold.code === 0, `Cold "${step.id}" failed\n${resultText(cold)}`);
          coldDiagnostics = "";
        } else {
          ok(cold.code !== 0, `Cold "${step.id}" did not fail`);
          assertDiagnostics(`${config.name} cold "${step.id}"`, step, cold);
          coldDiagnostics = cold.stderr;
        }
        coldTree = hashTree(lane.outputRoot("cold"));
        ok(coldTree.length > 0, `Cold "${step.id}" published no file`);
        for (const [relativePath, expectedText] of step.coldContains ?? []) {
          const fullPath = path.join(lane.outputRoot("cold"), relativePath);
          ok(existsSync(fullPath),
            `Cold "${step.id}" did not publish ${relativePath}`);
          const content = readFileSync(fullPath, "utf8");
          ok(content.includes(expectedText),
            `Cold "${step.id}" ${relativePath} must contain `
            + `${JSON.stringify(expectedText)}\n${content}`);
        }
      }
      plainTree = null;
      for (const mode of warmModes) {
        const server = servers.get(mode);
        ok(server !== undefined);
        const where = `${config.name} ${mode} "${step.id}"`;
        const attempts = step.settled === true ? 4 : 1;
        let settledNow = false;
        for (let attempt = 1; attempt <= attempts && !settledNow; attempt += 1) {
          if (mode !== "plain") rmSync(lane.reportFile(mode), { force: true });
          requestCount += 1;
          const warm: ProcessResult = await server.compile(
            lane.arguments(mode),
            `after-typing ${where}${attempts > 1 ? `, ${attempt}` : ""}`,
            timeoutMs,
            lane.workspace
          );
          ok(!resultText(warm).includes("GENES-INCREMENTAL-AUDIT-001"),
            `${where}: compare mode found a wrong record\n${resultText(warm)}`);
          ok(!resultText(warm).includes("GENES-INCREMENTAL-COMPARE-001"),
            `${where}: compare mode found a wrong bucket\n${resultText(warm)}`);
          if (step.fails === undefined) {
            ok(warm.code === 0,
              `${where} failed\n${resultText(warm)}\nserver:\n${server.logs}`);
          } else {
            ok(warm.code !== 0, `${where} did not fail`);
            strictEqual(warm.stderr, coldDiagnostics,
              `${where}: the diagnostics differ from the cold build`);
          }
          const warmTree = hashTree(lane.outputRoot(mode));
          const differs = step.warmDiffersFromCold;
          if (differs === undefined) {
            deepStrictEqual(warmTree, coldTree,
              `${where}: the warm tree differs from the cold tree`);
          } else if (mode === "plain") {
            // The row checks that the difference of today is still there, so
            // that it is noticed when Haxe or Genes repairs it.
            deepStrictEqual(differingPaths(warmTree, coldTree), differs.files,
              `${where}: the plain warm tree differs from cold in other files `
              + "than the step expects");
            plainTree = warmTree;
          } else {
            ok(plainTree !== null,
              `${where}: this step needs the plain mode as its oracle`);
            const oracle = mode === "reuse" ? differs.reuse : "plain";
            deepStrictEqual(warmTree, oracle === "cold" ? coldTree : plainTree,
              `${where}: the warm tree differs from the ${oracle} tree`);
          }
          if (mode === "plain") {
            settledNow = true;
            continue;
          }
          ok(existsSync(lane.reportFile(mode)), `${where} wrote no report`);
          const report = JSON.parse(
            readFileSync(lane.reportFile(mode), "utf8")
          ) as AfterTypingReport;
          if (step.off !== undefined) {
            strictEqual(report.mode, "off",
              `${where}: the request stayed on the incremental path`);
            ok(report.reason !== null && report.reason.includes(step.off),
              `${where}: off for another reason: ${report.reason ?? ""}`);
            strictEqual(report.typedAgain + report.arrivedStamped
              + report.foreignStamps, 0,
              `${where}: a request that left the incremental path read stamps`);
            deepStrictEqual(report.passes, [],
              `${where}: a request that left the incremental path used records`);
            offRequests += 1;
            settledNow = true;
            continue;
          }
          if (step.fails !== undefined) {
            // A request that stops with a diagnostic leaves the report of
            // the last step that it reached. It must not be a wrong record.
            strictEqual(report.mode, mode, `${where}: ${report.reason ?? ""}`);
            for (const pass of report.passes) {
              deepStrictEqual(pass.compareFailures, [], `${where}: wrong record`);
            }
            // A failing step can name the buckets that its request replaced,
            // to show that the failed request wrote them.
            for (const bucketPassName of ["publicSurface", "signatureCache"] as const) {
              const bucketPass = report.passes.find((pass) =>
                pass.pass === bucketPassName);
              for (const [key, reason] of step.bucketRejects ?? []) {
                ok(bucketPass !== undefined && bucketPass.rejectExamples.some((entry) =>
                  entry.key === key && entry.reason === reason),
                `${where}: the failed request did not reject the ${bucketPassName} `
                  + `bucket of ${key} for ${reason}: `
                  + JSON.stringify(bucketPass?.rejectExamples));
              }
            }
            settledNow = true;
            continue;
          }
          settledNow = step.settled !== true
            || (report.typedAgain === 0 && report.foreignStamps === 0);
          if (settledNow || attempt === attempts) {
            assertReport(lane, mode, step, report, step.settled === true,
              attempt === 1 && index > 0
              && config.steps[index - 1]?.fails !== undefined);
            measurements.push({
              lane: config.name,
              mode,
              step: step.id,
              oneModuleEdit: step.typesAgain?.length === 1,
              report
            });
          }
        }
      }
    }
  } finally {
    for (const server of servers.values()) await server.stop();
  }
}

const hookCall = "    state.set(dog);";
const conditionalHook = "    if (dog.bark)\n      useStateLazy(() -> makeCat());\n"
  + hookCall;

/**
 * Project A of `yarn test:compiler-server`, with its edit list (edit of two
 * modules, restore, a module that joins and leaves the program) and one
 * React audit error.
 */
const projectA: LaneConfig = {
  name: "project-a",
  template: path.join(fixtureRoot, "templates/project-a"),
  main: "servercase.Main",
  pack: "servercase",
  modules: ["servercase.UnimportedLeaf"],
  steps: [
    { id: "first request" },
    { id: "no edit", settled: true },
    { id: "no edit again", settled: true },
    {
      id: "edit of a module that nothing imports",
      apply: (lane) => lane.edit("servercase/UnimportedLeaf.hx", "leaf-v1", "leaf-v2"),
      typesAgain: ["UnimportedLeaf"]
    },
    { id: "no edit after the leaf edit", settled: true },
    {
      id: "edit of Main and Extra",
      apply: (lane) => {
        lane.edit("servercase/Main.hx", "server-project-a-v1", "server-project-a-v2");
        lane.edit("servercase/Main.hx", "serverTransformA", "serverTransformZ");
        lane.edit("servercase/Main.hx", 'REVISION = "a1"', 'REVISION = "a2"');
        lane.edit("servercase/Extra.hx", "extra-a-v1", "extra-a-v2");
      },
      typesAgain: ["Extra", "Main"]
    },
    { id: "no edit after the edit of Main and Extra", settled: true },
    {
      id: "a Hook call inside a condition (audit error)",
      apply: (lane) => lane.edit("servercase/Main.hx", hookCall, conditionalHook),
      fails: ["GTS-REACT-HOOK-002"]
    },
    { id: "no edit after the audit error", fails: ["GTS-REACT-HOOK-002"] },
    {
      id: "audit error repaired",
      apply: (lane) => lane.edit("servercase/Main.hx", conditionalHook, hookCall),
      typesAgain: ["Main"]
    },
    { id: "no edit after the repair", settled: true },
    {
      id: "another program digest",
      apply: (lane) => {
        lane.programSalt += 1;
      },
      dropsSession: true
    },
    { id: "no edit after the session key change", settled: true },
    {
      id: "project restored",
      apply: (lane) => {
        lane.restore("servercase/Main.hx");
        lane.restore("servercase/Extra.hx");
        lane.restore("servercase/UnimportedLeaf.hx");
      }
    },
    { id: "no edit after the restore", settled: true },
    // Haxe prints the metadata of an `@:rtti` class into `__rtti`, so a
    // stamp would reach output. The request must leave the incremental path.
    {
      id: "an @:rtti class joins the program (-D server_rtti)",
      apply: (lane) => {
        lane.defines = ["server_rtti"];
      },
      off: "@:rtti"
    },
    { id: "no edit with the @:rtti class", off: "@:rtti" },
    {
      id: "a module joins the program (-D server_removed)",
      apply: (lane) => {
        lane.defines = ["server_removed"];
      },
      restarts: true
    },
    { id: "no edit with the joined module", settled: true },
    {
      id: "the joined module is deleted",
      apply: (lane) => {
        lane.remove("servercase/Removed.hx");
        lane.defines = [];
      },
      restarts: true
    },
    { id: "no edit after the delete", settled: true }
  ]
};

const genericOwner = "class:kepttypes.GenericOwner.GenericOwner";
const clone = "class:kepttypes.Clone.Clone";
const twin = "class:kepttypes.Twin.Twin";

/** A type with 66 levels: two more than the walk of `SignatureCache` reads. */
const deepType = `${"Array<".repeat(66)}Int${">".repeat(66)}`;
const loneLabel = '  public static var label: String = "lone-v3";\n';
const loneDeep = `${loneLabel}  public static var deep: ${deepType} = [];\n`;

/**
 * The fixture of `yarn test:compiler-server:kept-types`, with its edit list:
 * a leaf, a dependency, a file and a class that a build macro reads, a type
 * error, and the two cases that an equal stamp value alone keeps wrongly.
 */
const keptTypes: LaneConfig = {
  name: "kept-types",
  template: path.join(fixtureRoot, "templates/kept-types"),
  main: "kepttypes.Main",
  pack: "kepttypes",
  modules: [
    "kepttypes.Lone",
    "kepttypes.MacroBuilt",
    "kepttypes.GenericUser",
    "kepttypes.Cloner",
    "kepttypes.RetypeUser",
    "kepttypes.Twinner"
  ],
  steps: [
    {
      id: "first request",
      coldContains: [
        ["kepttypes/Untouched.ts", "tag(): string"]
      ]
    },
    { id: "no edit", settled: true },
    {
      id: "E1: first use of a @:generic method",
      apply: (lane) => lane.edit(
        "kepttypes/GenericUser.hx",
        "return GenericOwner.plain(); // generic-user-body",
        "return GenericOwner.plain() + GenericOwner.make(2)[0]; // generic-user-body"
      ),
      typesAgain: ["GenericUser"],
      rejects: [[genericOwner, "membersChanged"]]
    },
    { id: "no edit after E1", settled: true },
    {
      id: "E2: a macro-defined type with a copied stamp",
      apply: (lane) => lane.edit(
        "kepttypes/Cloner.hx",
        "return 7; // cloner-body",
        "return 8; // cloner-body"
      ),
      typesAgain: ["Clone", "Cloner"],
      rejects: [[clone, "stampNamesOtherDeclaration"]]
    },
    { id: "no edit after E2", settled: true },
    // The new `Twin` carries the stamp of the earlier `Twin`: it names the
    // declaration, it equals the stamp of the bucket, and the member list is
    // equal. Only the same-object test rejects the bucket. Its field type
    // changed, so a kept bucket would give stale TypeScript.
    {
      id: "a macro-defined type with its own earlier stamp (Twin)",
      apply: (lane) => lane.edit(
        "kepttypes/Twinner.hx",
        '@:twin("phase") // twin-kind',
        '@:twin("text") // twin-kind'
      ),
      typesAgain: ["Twinner"],
      bucketRejects: [[twin, "otherObject"]]
    },
    { id: "no edit after the Twin edit", settled: true },
    {
      id: "edit of a module that nothing imports (Lone)",
      apply: (lane) => lane.edit("kepttypes/Lone.hx", '"lone-v1"', '"lone-v2"'),
      typesAgain: ["Lone"]
    },
    { id: "no edit after the edit of Lone", settled: true },
    {
      id: "a dependency edited (Dep, read by Dependent)",
      apply: (lane) => lane.edit(
        "kepttypes/Dep.hx",
        "return 1; // dep-value",
        'return "one"; // dep-value'
      ),
      typesAgain: ["Dep", "Dependent", "Main"]
    },
    {
      id: "a file that a build macro reads (shape.txt)",
      apply: (lane) => lane.edit("kepttypes/shape.txt", "number", "text"),
      typesAgain: ["MacroBuilt"]
    },
    {
      id: "a class that a build macro looks up (MacroDep)",
      apply: (lane) => lane.edit(
        "kepttypes/MacroDep.hx",
        "seed: Int = 3;",
        'seed: String = "three";'
      ),
      typesAgain: ["MacroBuilt", "MacroDep"]
    },
    { id: "no edit after the macro edits", settled: true },
    // The module list is a part of the argument list, so the session writes
    // another program digest and every record is dropped, in both directions.
    {
      id: "modules leave the program",
      apply: (lane) => {
        lane.modules = lane.modules.filter((module) =>
          module !== "kepttypes.Lone" && module !== "kepttypes.MacroBuilt");
      },
      dropsSession: true
    },
    {
      id: "modules return",
      apply: (lane) => {
        lane.modules = [...keptTypes.modules];
      },
      dropsSession: true
    },
    { id: "no edit after the modules return", settled: true },
    {
      id: "type error in Lone",
      apply: (lane) => lane.edit("kepttypes/Lone.hx", '"lone-v2"', "(1 : Int)"),
      fails: ["Int should be String"]
    },
    {
      id: "Lone repaired",
      apply: (lane) => lane.edit("kepttypes/Lone.hx", "(1 : Int)", '"lone-v3"'),
      typesAgain: ["Lone"]
    },
    { id: "no edit after the repair of Lone", settled: true },
    // A capture that reaches the depth limit of the enum-abstract walk can
    // depend on the declarations that were captured before it. Its
    // declaration gets no bucket, and a request with reuse on captures every
    // declaration again.
    {
      id: "a type nested deeper than the walk limit (Lone.deep)",
      apply: (lane) => lane.edit("kepttypes/Lone.hx", loneLabel, loneDeep),
      typesAgain: ["Lone"],
      deepType: true
    },
    { id: "no edit with the deep type", settled: true, deepType: true },
    {
      id: "the deep type removed",
      apply: (lane) => lane.edit("kepttypes/Lone.hx", loneDeep, loneLabel),
      typesAgain: ["Lone"]
    },
    { id: "last request, no edit", settled: true }
  ]
};

const holderUserBody = "return 0; // holder-user-body";
const holderUserBinds = 'if (~/https?:\\/\\//.match("http://")) {\n'
  + "      Holder.items.push(Phase.Done);\n"
  + '      Holder.cache.push("cached");\n'
  + "    }\n"
  + "    return Holder.keep(Phase.Draft) == Phase.Done ? 1 : 0; // holder-user-body";
const holderUserAliasBinds = "AliasHolder.items.push(Phase.Done);\n"
  + "    return 1; // holder-user-body";
const holderUserQualifiedBinds = "return kepttypes.extra.NewConsumer.bind(); // holder-user-body";
const holderUserSubAliasBinds = "return kepttypes.subalias.SubConsumer.bind(); // holder-user-body";
const phaseMakerBody = "return GenericOwner.plain(); // phase-maker-body";
const phaseMakerUses = "return GenericOwner.plain()"
  + " + GenericOwner.make(Phase.Draft).length; // phase-maker-body";

const looperClassHead = "class Looper {\n";
const looperDeepHead = `${looperClassHead}  public static var deep: ${deepType} = [];\n`;

/**
 * Post-typing scalarized locals (`Looper`) on the kept-types fixture
 * (genes-f8vc.15).
 *
 * Haxe replaces `new Phases(...)`, `{ items: [Draft, Done] }`, `TBlock`
 * object initializers, bare inline object/array accesses, and `[Draft, Done]`
 * in `Looper.done` during `Filters.inline_constructors`, after `onAfterTyping`
 * and before `onGenerate(..., true)`. `SignatureCache.onGenerateTypes` captures
 * those post-filter locals in both cold and warm builds (and stores them into
 * the class's `KeptBuckets` bucket, while mirroring fresh-capture post-filter
 * facts into `SignatureComparison.kept` even when the class hits the depth
 * limit), so cold, `plain`, `measure`, `reuse`, and `compare` all print closed
 * `("done" | "draft")[]` / `"done" | "draft"` annotations byte for byte with
 * zero compare failures and zero explained differences.
 */
const explained: LaneConfig = {
  name: "explained",
  template: path.join(fixtureRoot, "templates/kept-types"),
  main: "kepttypes.Main",
  pack: "kepttypes",
  modules: ["kepttypes.Looper"],
  steps: [
    {
      id: "first request",
      coldContains: [
        ["kepttypes/Looper.ts", 'phases_all: ("done" | "draft")[]'],
        ["kepttypes/Looper.ts", 'obj_items: ("done" | "draft")[]'],
        ["kepttypes/Looper.ts", 'blockObj_items: ("done" | "draft")[]'],
        ["kepttypes/Looper.ts", 'inlobj_items: ("done" | "draft")[]'],
        ["kepttypes/Looper.ts", 'lit_0: "done" | "draft"']
      ]
    },
    { id: "no edit", settled: true },
    { id: "no edit again", settled: true },
    {
      id: "deep type plus post-filter locals on the same class",
      apply: (lane) => lane.edit("kepttypes/Looper.hx", looperClassHead,
        looperDeepHead),
      typesAgain: ["Looper"],
      deepType: true
    },
    { id: "no edit with deep type plus post-filter locals", settled: true, deepType: true },
    {
      id: "deep type removed from Looper",
      apply: (lane) => lane.edit("kepttypes/Looper.hx", looperDeepHead,
        looperClassHead),
      typesAgain: ["Looper"]
    },
    { id: "no edit after deep type removed from Looper", settled: true }
  ]
};

/**
 * Two cases in which a declaration that Haxe would not otherwise type again
 * changes after its bucket was made, on the kept-types fixture.
 *
 * - F2: the first use of `GenericOwner.make` with `Phase` comes in a request
 *   that fails with a type error in `Lone`. Haxe adds `make_kepttypes_Phase`
 *   to `GenericOwner` without typing the class again, and the after-typing
 *   callbacks still run: the failed request writes a new bucket for
 *   `GenericOwner`. Haxe keeps no module of the failed request, so the
 *   repaired request makes the member again with other local ids, while
 *   `GenericOwner` keeps its stamp and member list. Without the commit step
 *   of `KeptRecords`, `reuse` kept that bucket and printed `string[]` where
 *   a cold build prints `("done" | "draft")[]` for the local `list`.
 * - F1 (genes-f8vc.15): `Holder` has open types (monomorphs: `items`, `cache`,
 *   `keep`). An edit of `HolderUser` fixes them to `Phase` and `String` from
 *   another module, and a later edit removes those calls again.
 *   `WarmMonomorphGuard` invalidates `Holder.hx` whenever a consumer changes
 *   so Haxe retypes `Holder` alongside `HolderUser` and every warm mode
 *   (`plain`, `measure`, `reuse`, `compare`) matches cold byte for byte while
 *   unrelated edits (F2) and no-edit requests (`settled: true`) do not retype
 *   `Holder`.
 */
const lateFacts: LaneConfig = {
  name: "late-facts",
  template: path.join(fixtureRoot, "templates/kept-types"),
  main: "kepttypes.Main",
  pack: "kepttypes",
  modules: [
    "kepttypes.Lone",
    "kepttypes.PhaseMaker",
    "kepttypes.Holder",
    "kepttypes.HolderUser"
  ],
  steps: [
    {
      id: "first request",
      coldContains: [
        ["kepttypes/Holder.ts", "declare static items: any[];"],
        ["kepttypes/Holder.ts", "declare static cache: any[];"]
      ]
    },
    { id: "no edit", settled: true },
    {
      id: "F2: first use of make<Phase> in a request with a type error",
      apply: (lane) => {
        lane.edit("kepttypes/PhaseMaker.hx", phaseMakerBody, phaseMakerUses);
        lane.edit("kepttypes/Lone.hx", '"lone-v1"', "(1 : Int)");
      },
      fails: ["Int should be String"],
      // The failed request still runs the after-typing callbacks: the new
      // member makes it replace the bucket of GenericOwner.
      bucketRejects: [[genericOwner, "membersChanged"]]
    },
    {
      id: "F2: the type error repaired",
      apply: (lane) => lane.edit("kepttypes/Lone.hx", "(1 : Int)", '"lone-v2"'),
      typesAgain: ["Lone", "PhaseMaker"],
      // The commit step drops the bucket that the failed request wrote for
      // GenericOwner, so the repaired request captures GenericOwner again.
      dropsUncommitted: true
    },
    { id: "no edit after F2", settled: true },
    {
      id: "F1: another module fixes the open types of Holder",
      apply: (lane) => lane.edit("kepttypes/HolderUser.hx", holderUserBody,
        holderUserBinds),
      typesAgain: ["Holder", "HolderUser"],
      coldContains: [
        ["kepttypes/Holder.ts", 'declare static items: ("done" | "draft")[];'],
        ["kepttypes/Holder.ts", "declare static cache: string[];"],
        ["kepttypes/Holder.ts", 'static keep(value: "done" | "draft"): "done" | "draft"']
      ]
    },
    {
      id: "no edit after F1",
      settled: true
    },
    {
      id: "F1 reverse: HolderUser stops binding Holder",
      apply: (lane) => lane.edit("kepttypes/HolderUser.hx", holderUserBinds,
        holderUserBody),
      typesAgain: ["Holder", "HolderUser"],
      coldContains: [
        ["kepttypes/Holder.ts", "declare static items: any[];"],
        ["kepttypes/Holder.ts", "declare static cache: any[];"]
      ]
    },
    {
      id: "no edit after F1 reverse",
      settled: true
    },
    {
      id: "F1 ancestor import.hx defines alias for Holder",
      apply: (lane) => {
        const importFile = lane.sourceFile("import.hx");
        writeFileSync(importFile, "import kepttypes.Holder as AliasHolder;\n");
        lane.touch(importFile);
      }
    },
    { id: "no edit after ancestor import.hx", settled: true },
    {
      id: "F1 unedited ancestor import.hx alias binds Holder",
      apply: (lane) => lane.edit("kepttypes/HolderUser.hx", holderUserBody,
        holderUserAliasBinds),
      typesAgain: ["Holder", "HolderUser"],
      coldContains: [
        ["kepttypes/Holder.ts", 'declare static items: ("done" | "draft")[];']
      ]
    },
    { id: "no edit after alias bind", settled: true },
    {
      id: "F1 alias unbind and ancestor import.hx removed",
      apply: (lane) => {
        lane.edit("kepttypes/HolderUser.hx", holderUserAliasBinds,
          holderUserBody);
        lane.remove("import.hx");
      },
      coldContains: [
        ["kepttypes/Holder.ts", "declare static items: any[];"]
      ]
    },
    { id: "no edit after alias unbind", settled: true },
    {
      id: "F1 package-qualified newly added consumer binds Holder",
      apply: (lane) => {
        const consumerFile = lane.sourceFile("kepttypes/extra/NewConsumer.hx");
        mkdirSync(path.dirname(consumerFile), { recursive: true });
        writeFileSync(consumerFile,
          "package kepttypes.extra;\n"
          + "class NewConsumer {\n"
          + "  public static function bind(): Int {\n"
          + "    kepttypes.Holder.items.push(kepttypes.Phase.Done);\n"
          + "    return 1;\n"
          + "  }\n"
          + "}\n");
        lane.touch(consumerFile);
        lane.edit("kepttypes/HolderUser.hx", holderUserBody,
          holderUserQualifiedBinds);
      },
      typesAgain: ["Holder", "HolderUser", "extra.NewConsumer"],
      coldContains: [
        ["kepttypes/Holder.ts", 'declare static items: ("done" | "draft")[];']
      ]
    },
    { id: "no edit after package-qualified consumer", settled: true },
    {
      id: "F1 remove package-qualified consumer",
      apply: (lane) => lane.edit("kepttypes/HolderUser.hx",
        holderUserQualifiedBinds, holderUserBody),
      typesAgain: ["Holder", "HolderUser"],
      coldContains: [
        ["kepttypes/Holder.ts", "declare static items: any[];"]
      ]
    },
    { id: "no edit after package-qualified consumer removed", settled: true },
    {
      id: "F1 newly created subpackage import.hx + consumer binds Holder via alias",
      apply: (lane) => {
        const subImport = lane.sourceFile("kepttypes/subalias/import.hx");
        const subConsumer = lane.sourceFile("kepttypes/subalias/SubConsumer.hx");
        mkdirSync(path.dirname(subConsumer), { recursive: true });
        writeFileSync(subImport, "import kepttypes.Holder as SubAlias;\n");
        lane.touch(subImport);
        writeFileSync(subConsumer,
          "package kepttypes.subalias;\n"
          + "class SubConsumer {\n"
          + "  public static function bind(): Int {\n"
          + "    SubAlias.items.push(kepttypes.Phase.Done);\n"
          + "    return 1;\n"
          + "  }\n"
          + "}\n");
        lane.touch(subConsumer);
        lane.edit("kepttypes/HolderUser.hx", holderUserBody,
          holderUserSubAliasBinds);
      },
      typesAgain: ["Holder", "HolderUser", "subalias.SubConsumer"],
      coldContains: [
        ["kepttypes/Holder.ts", 'declare static items: ("done" | "draft")[];']
      ]
    },
    { id: "no edit after subpackage import.hx alias consumer", settled: true }
  ]
};

const goodDirective = '@:genes.moduleDirective("server-project-a-v1")\nclass Main {';
const bareDirective = "@:genes.moduleDirective\nclass Main {";
const bareDirectiveWithLibrary =
  '@:genes.moduleDirective\n@:genes.library("x")\nclass Main {';
const directiveError = "GENES-MODULE-DIRECTIVE-ARITY-001";
const auditError = "GTS-REACT-HOOK-002";

/**
 * Diagnostics of more than one Genes callback in one build, in project A.
 *
 * `Context.error` ends the callback that calls it; Haxe still runs the next
 * callback. The passes, the module-directive capture and the module
 * inventory are separate callbacks, so a recoverable error of one does not
 * hide an error of the next. A fatal error (the React audit) stops the
 * build. Every row compares the warm diagnostics with the cold build, also
 * without the define.
 */
const diagnosticOrder: LaneConfig = {
  name: "diagnostic-order",
  template: path.join(fixtureRoot, "templates/project-a"),
  main: "servercase.Main",
  pack: "servercase",
  modules: ["servercase.UnimportedLeaf"],
  steps: [
    { id: "first request" },
    {
      id: "two recoverable errors: a pass, then the directive capture",
      apply: (lane) => {
        lane.edit("servercase/Main.hx", goodDirective, bareDirectiveWithLibrary);
        lane.defines = ["genes.library"];
      },
      fails: ["@:genes.library does not accept arguments", directiveError]
    },
    {
      id: "Generator.use() twice: the directive error, then the audit error",
      apply: (lane) => {
        lane.edit("servercase/Main.hx", bareDirectiveWithLibrary, bareDirective);
        lane.edit("servercase/Main.hx", hookCall, conditionalHook);
        lane.defines = [];
        lane.macroOrder = "double";
      },
      fails: [directiveError, auditError]
    },
    {
      id: "React audit installed first: the directive error, then the audit error",
      apply: (lane) => {
        lane.macroOrder = "reactFirst";
      },
      fails: [directiveError, auditError]
    },
    {
      id: "usual order: the fatal audit error stops the build first",
      apply: (lane) => {
        lane.macroOrder = "default";
      },
      fails: [auditError],
      failsWithout: directiveError
    },
    {
      id: "repaired",
      apply: (lane) => lane.restore("servercase/Main.hx")
    },
    { id: "no edit after the repair", settled: true }
  ]
};

/**
 * Runs `KeepRuleProbe` in one cold compile: each condition of the keep rule
 * on its own, with made-up inputs.
 */
async function assertKeepRuleProbe(
  compiler: ReturnType<typeof selectedHaxeCompiler>
): Promise<string> {
  const lane = new Lane({ ...keptTypes, name: "keep-rule-probe", steps: [] });
  coldCount += 1;
  const result = await runBoundedProcess(
    compiler.binary,
    [
      ...lane.arguments("cold"),
      "-cp",
      path.join(fixtureRoot, "probes"),
      "--macro",
      "KeepRuleProbe.check()",
      "--no-output"
    ],
    {
      cwd: lane.workspace,
      timeoutMs,
      label: "after-typing keep-rule probe",
      reportProgress: true
    }
  );
  ok(result.code === 0, `KeepRuleProbe failed\n${resultText(result)}`);
  const line = /keep-rule-probe:ok \(\d+ cases\)/.exec(result.stdout);
  ok(line !== null, `KeepRuleProbe printed no result\n${resultText(result)}`);
  return line[0];
}

/**
 * Requires that a report file that cannot be written gives one warning and
 * the same tree as a build without the define, in the off mode (the folder
 * of the descriptor does not exist) and in the on mode (a folder has the
 * name of the report file).
 */
async function assertReportNeverFailsBuild(
  compiler: ReturnType<typeof selectedHaxeCompiler>
): Promise<void> {
  const lane = new Lane({ ...keptTypes, name: "report-path", steps: [] });
  const compile = async (
    label: string,
    extra: ReadonlyArray<string>
  ): Promise<ProcessResult> => {
    coldCount += 1;
    return await runBoundedProcess(
      compiler.binary,
      [...lane.arguments("cold"), ...extra],
      {
        cwd: lane.workspace,
        timeoutMs,
        label: `after-typing report path, ${label}`,
        reportProgress: true
      }
    );
  };
  const plain = await compile("no define", []);
  ok(plain.code === 0, `report path: the plain build failed\n${resultText(plain)}`);
  const tree = hashTree(lane.outputRoot("cold"));
  const missing = path.join(lane.root, "no-such-folder", "request.json");
  const descriptor = lane.descriptor("measure");
  mkdirSync(path.dirname(descriptor), { recursive: true });
  writeFileSync(descriptor, `${JSON.stringify({
    format: 1,
    programDigest: "report-path",
    kind: "full"
  })}\n`);
  mkdirSync(lane.reportFile("measure"));
  for (const [label, file] of [["off", missing], ["on", descriptor]] as const) {
    const result = await compile(label, ["-D", `genes.dev_incremental=${file}`]);
    ok(result.code === 0,
      `report path, ${label}: a report that cannot be written failed the `
      + `build\n${resultText(result)}`);
    ok(resultText(result).includes("GENES-INCREMENTAL-REPORT-001"),
      `report path, ${label}: no warning for the report\n${resultText(result)}`);
    deepStrictEqual(hashTree(lane.outputRoot("cold")), tree,
      `report path, ${label}: the tree differs from the build without the define`);
  }
}

/**
 * genes-f8vc.14.39: verifies that `WarmMacroDefinerGuard` keeps warm full
 * builds equal to cold builds (both on a plain compilation server without
 * `-D genes.dev_incremental` and with `reuse` enabled) when a cached module's
 * macro defines an orphan synthetic type via `Context.defineType`, while
 * leaving `genes.ts.Imports` holders uninvalidated and returning to
 * `typedAgain === 0` once the orphan stops being defined.
 */
async function assertWarmMacroDefinerParity(
  compiler: ReturnType<typeof selectedHaxeCompiler>
): Promise<string> {
  const baseDir = path.join(tempRoot, "macro-definer");
  // Start initial fixtures in the past and step each edit forward by whole
  // seconds while staying in the past, so Haxe 4.3.7 caches every unmodified
  // file on the first request and still observes every edit immediately.
  let fixtureSec = Math.floor(Date.now() / 1000) - 60;
  const writeSource = (workspace: string, rel: string, content: string): string => {
    const file = path.join(workspace, "src", rel);
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(file, content);
    utimesSync(file, fixtureSec, fixtureSec);
    return file;
  };
  const editSource = (workspace: string, rel: string, from: string, to: string): void => {
    const file = path.join(workspace, "src", rel);
    const text = readFileSync(file, "utf8");
    ok(text.split(from).length === 2,
      `macro-definer: ${rel} must contain ${JSON.stringify(from)} once`);
    writeFileSync(file, text.replace(from, to));
    fixtureSec += 2;
    utimesSync(file, fixtureSec, fixtureSec);
  };
  const commonArgs = (workspace: string, mainClass: string): string[] => [
    "-cp",
    path.join(repoRoot, "src"),
    "-lib",
    "helder.set",
    "-D",
    `genes-ts=${genesVersion}`,
    "--macro",
    'haxe.macro.Compiler.nullSafety("genes", Loose, true)',
    "--macro",
    "genes.Generator.use()",
    "--macro",
    "genes.js.Async.enable()",
    "--macro",
    "genes.react.InlineMarkup.enable()",
    "--macro",
    "genes.react.ReactDiagnosticsMacro.install()",
    "--macro",
    "addMetadata('@:genes.disableNativeAccessors', 'haxe.Exception')",
    "-cp",
    path.join(workspace, "src"),
    "--main",
    mainClass,
    "-D",
    "js-es=6",
    "-D",
    "no-deprecation-warnings",
    "-D",
    "genes.ts",
    "-dce",
    "std",
    "-debug"
  ];
  const makeDescriptor = (root: string, mode: "reuse", programDigest: string): string => {
    const file = path.join(root, "session", mode, "request.json");
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(file, `${JSON.stringify({
      format: 1,
      programDigest,
      kind: "full",
      afterTyping: mode
    })}\n`);
    return file;
  };
  const reportFor = (descriptor: string): AfterTypingReport => {
    const file = `${descriptor}.after-typing.json`;
    ok(existsSync(file), `macro-definer: missing after-typing report ${file}`);
    return JSON.parse(readFileSync(file, "utf8")) as AfterTypingReport;
  };
  const genHx = "package mr.reach;\n\n#if macro\nimport haxe.macro.Context;\n"
    + "import haxe.macro.Expr;\n#end\n\nclass Gen {\n"
    + "  public static macro function companion(flag: haxe.macro.Expr): haxe.macro.Expr {\n"
    + "    switch flag.expr {\n"
    + "      case EConst(CString('on', _)):\n        define();\n"
    + "      default:\n    }\n"
    + "    return macro 'gen';\n  }\n\n"
    + "  #if macro\n  static function define(): Void {\n"
    + "    final pos = Context.makePosition({file: Context.resolvePath('mr/reach/Owner.hx'), min: 0, max: 1});\n"
    + "    Context.defineType({pack: ['mr', 'reach'], name: 'OwnerCompanion', pos: pos, isExtern: true,\n"
    + "      kind: TDClass(), fields: [{name: 'hidden', pos: pos, access: [APublic, AStatic],\n"
    + "      kind: FVar(macro : mr.reach.Hidden)}]}, 'mr.reach.Owner');\n"
    + "  }\n  #end\n}\n";

  // 1. Orphan companion (`probe7` shape): plain warm server + reuse mode.
  {
    const root = path.join(baseDir, "probe7");
    const workspace = path.join(root, "workspace");
    writeSource(workspace, "mr/Main.hx",
      "package mr;\nclass Main {\n  static function main() {\n"
      + "    trace(mr.Button.label());\n    trace(mr.reach.Owner.text());\n"
      + "    trace(mr.reach.Definer.text());\n  }\n}\n");
    writeSource(workspace, "mr/Button.hx",
      "package mr;\nclass Button {\n  public static function label(): String {\n"
      + "    return 'Save';\n  }\n}\n");
    writeSource(workspace, "mr/reach/Owner.hx",
      "package mr.reach;\nclass Owner {\n  public static function text(): String {\n"
      + "    return 'owner ' + '.';\n  }\n}\n");
    writeSource(workspace, "mr/reach/Hidden.hx",
      "package mr.reach;\nclass Hidden {\n  public function new() {}\n}\n");
    writeSource(workspace, "mr/reach/Definer.hx",
      "package mr.reach;\nclass Definer {\n  public static function text(): String {\n"
      + "    return 'definer ' + Gen.companion('on');\n  }\n}\n");
    writeSource(workspace, "mr/reach/Gen.hx", genHx);

    const outCold = path.join(root, "out/cold/tree");
    const outPlain = path.join(root, "out/plain/tree");
    const outReuse = path.join(root, "out/reuse/tree");
    const descriptor = makeDescriptor(root, "reuse", "macro-definer-probe7");
    const plainServer = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    const reuseServer = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    try {
      const checkParity = async (label: string, expectHidden: boolean): Promise<AfterTypingReport> => {
        coldCount += 1;
        const cold = await runBoundedProcess(
          compiler.binary,
          [...commonArgs(workspace, "mr.Main"), "-js", path.join(outCold, "index.ts")],
          { cwd: workspace, timeoutMs, label: `macro-definer probe7 cold ${label}` }
        );
        ok(cold.code === 0, `macro-definer probe7 cold ${label} failed\n${resultText(cold)}`);
        const coldTree = hashTree(outCold);
        strictEqual(
          coldTree.some((entry) => entry.path === "mr/reach/Hidden.ts"),
          expectHidden,
          `macro-definer probe7 cold ${label}: expected Hidden.ts=${String(expectHidden)}`
        );

        requestCount += 1;
        const plain = await plainServer.compile(
          [...commonArgs(workspace, "mr.Main"), "-js", path.join(outPlain, "index.ts")],
          `macro-definer probe7 plain ${label}`,
          timeoutMs,
          workspace
        );
        ok(plain.code === 0, `macro-definer probe7 plain ${label} failed\n${resultText(plain)}`);
        deepStrictEqual(hashTree(outPlain), coldTree,
          `macro-definer probe7 plain ${label}: warm tree differs from cold`);

        rmSync(`${descriptor}.after-typing.json`, { force: true });
        requestCount += 1;
        const reuse = await reuseServer.compile(
          [...commonArgs(workspace, "mr.Main"), "-js", path.join(outReuse, "index.ts"),
            "-D", `genes.dev_incremental=${descriptor}`],
          `macro-definer probe7 reuse ${label}`,
          timeoutMs,
          workspace
        );
        ok(reuse.code === 0, `macro-definer probe7 reuse ${label} failed\n${resultText(reuse)}`);
        deepStrictEqual(hashTree(outReuse), coldTree,
          `macro-definer probe7 reuse ${label}: warm tree differs from cold`);
        return reportFor(descriptor);
      };

      await checkParity("first", true);
      await checkParity("no-edit warm", true);

      editSource(workspace, "mr/Button.hx", "return 'Save';", "return 'Store';");
      await checkParity("unrelated mr.Button edit", true);

      editSource(workspace, "mr/reach/Owner.hx", "'owner '", "'owner! '");
      await checkParity("moduleDependency target Owner edit", true);

      // Failed warm build must keep the recorded definer scope intact.
      editSource(workspace, "mr/Button.hx", "return 'Store';", "return (1 : Int);");
      for (const [label, server, out, extra] of [
        ["plain", plainServer, outPlain, [] as string[]],
        ["reuse", reuseServer, outReuse, ["-D", `genes.dev_incremental=${descriptor}`]]
      ] as const) {
        requestCount += 1;
        const failed = await server.compile(
          [...commonArgs(workspace, "mr.Main"), "-js", path.join(out, "index.ts"), ...extra],
          `macro-definer probe7 ${label} compile error`,
          timeoutMs,
          workspace
        );
        ok(failed.code !== 0, `macro-definer probe7 ${label}: expected compile error`);
      }
      editSource(workspace, "mr/Button.hx", "return (1 : Int);", "return 'Store';");
      await checkParity("repaired after compile error", true);

      // Stopping the companion removes Hidden.ts and clears the definer scope.
      editSource(workspace, "mr/reach/Definer.hx", "Gen.companion('on')", "Gen.companion('of')");
      await checkParity("Definer stops companion", false);
      const settled = await checkParity("no-edit after companion stopped", false);
      strictEqual(settled.typedAgain, 0,
        `macro-definer probe7: expected typedAgain=0 after companion stopped, got ${JSON.stringify(settled.typedAgainModules)}`);

      // Re-enabling the companion re-arms the guard.
      editSource(workspace, "mr/reach/Definer.hx", "Gen.companion('of')", "Gen.companion('on')");
      await checkParity("Definer re-enables companion", true);
      editSource(workspace, "mr/Button.hx", "return 'Store';", "return 'Ready';");
      await checkParity("unrelated edit after re-enable", true);
    } finally {
      await plainServer.stop();
      await reuseServer.stop();
    }

    // `--no-output` followed by an output build on a fresh warm server.
    const noOutServer = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    try {
      const outAfterNoOut = path.join(root, "out/after-no-output/tree");
      requestCount += 1;
      const checkOnly = await noOutServer.compile(
        [...commonArgs(workspace, "mr.Main"), "--no-output"],
        "macro-definer probe7 --no-output first",
        timeoutMs,
        workspace
      );
      ok(checkOnly.code === 0,
        `macro-definer probe7 --no-output failed\n${resultText(checkOnly)}`);
      requestCount += 1;
      const warmAfterNoOut = await noOutServer.compile(
        [...commonArgs(workspace, "mr.Main"), "-js", path.join(outAfterNoOut, "index.ts")],
        "macro-definer probe7 warm build after --no-output",
        timeoutMs,
        workspace
      );
      ok(warmAfterNoOut.code === 0,
        `macro-definer probe7 warm after --no-output failed\n${resultText(warmAfterNoOut)}`);
      deepStrictEqual(hashTree(outAfterNoOut), hashTree(outCold),
        "macro-definer probe7: warm build after --no-output differs from cold");
    } finally {
      await noOutServer.stop();
    }
  }

  // 2. Cross-package wildcard import (`import mr.reach.*;`) calling `Gen.companion('on')`.
  {
    const root = path.join(baseDir, "wildcard");
    const workspace = path.join(root, "workspace");
    writeSource(workspace, "mr/Main.hx",
      "package mr;\nclass Main {\n  static function main() {\n"
      + "    trace(mr.Button.label());\n    trace(mr.Untouched.label());\n"
      + "    trace(mr.reach.Owner.text());\n"
      + "    trace(mr.other.WildcardDefiner.text());\n  }\n}\n");
    writeSource(workspace, "mr/Button.hx",
      "package mr;\nclass Button {\n  public static function label(): String {\n"
      + "    return 'Save';\n  }\n}\n");
    writeSource(workspace, "mr/Untouched.hx",
      "package mr;\nclass Untouched {\n  public static function label(): String {\n"
      + "    return 'untouched';\n  }\n}\n");
    writeSource(workspace, "mr/reach/Owner.hx",
      "package mr.reach;\nclass Owner {\n  public static function text(): String {\n"
      + "    return 'owner';\n  }\n}\n");
    writeSource(workspace, "mr/reach/Hidden.hx",
      "package mr.reach;\nclass Hidden {\n  public function new() {}\n}\n");
    writeSource(workspace, "mr/reach/Gen.hx", genHx);
    writeSource(workspace, "mr/other/WildcardDefiner.hx",
      "package mr.other;\nimport mr.reach.*;\nclass WildcardDefiner {\n"
      + "  public static function text(): String {\n"
      + "    return 'wild ' + Gen.companion('on');\n  }\n}\n");

    const outCold = path.join(root, "out/cold/tree");
    const outReuse = path.join(root, "out/reuse/tree");
    const descriptor = makeDescriptor(root, "reuse", "macro-definer-wildcard");
    const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    try {
      requestCount += 1;
      const first = await server.compile(
        [...commonArgs(workspace, "mr.Main"), "-js", path.join(outReuse, "index.ts"),
          "-D", `genes.dev_incremental=${descriptor}`],
        "macro-definer wildcard first",
        timeoutMs,
        workspace
      );
      ok(first.code === 0, `macro-definer wildcard first failed\n${resultText(first)}`);

      editSource(workspace, "mr/Button.hx", "return 'Save';", "return 'Store';");
      coldCount += 1;
      const cold = await runBoundedProcess(
        compiler.binary,
        [...commonArgs(workspace, "mr.Main"), "-js", path.join(outCold, "index.ts")],
        { cwd: workspace, timeoutMs, label: "macro-definer wildcard cold after Button edit" }
      );
      ok(cold.code === 0, `macro-definer wildcard cold failed\n${resultText(cold)}`);
      const coldTree = hashTree(outCold);
      ok(coldTree.some((entry) => entry.path === "mr/reach/Hidden.ts"),
        "macro-definer wildcard cold did not emit mr/reach/Hidden.ts");

      rmSync(`${descriptor}.after-typing.json`, { force: true });
      requestCount += 1;
      const warm = await server.compile(
        [...commonArgs(workspace, "mr.Main"), "-js", path.join(outReuse, "index.ts"),
          "-D", `genes.dev_incremental=${descriptor}`],
        "macro-definer wildcard warm after Button edit",
        timeoutMs,
        workspace
      );
      ok(warm.code === 0, `macro-definer wildcard warm failed\n${resultText(warm)}`);
      deepStrictEqual(hashTree(outReuse), coldTree,
        "macro-definer wildcard: warm tree differs from cold");
      const report = reportFor(descriptor);
      ok(report.typedAgainModules.includes("mr.other.WildcardDefiner"),
        `macro-definer wildcard: expected WildcardDefiner retyped, got ${JSON.stringify(report.typedAgainModules)}`);
      ok(!report.typedAgainModules.includes("mr.Untouched"),
        `macro-definer wildcard: Untouched should stay cached, got ${JSON.stringify(report.typedAgainModules)}`);
      ok(!report.typedAgainModules.includes("mr.reach.Owner"),
        `macro-definer wildcard: Owner should stay cached, got ${JSON.stringify(report.typedAgainModules)}`);
    } finally {
      await server.stop();
    }
  }

  // 3. `genes.ts.Imports` holder warm safety: zero invalidations and warm === cold.
  {
    const root = path.join(baseDir, "imports-holder");
    const workspace = path.join(root, "workspace");
    writeSource(workspace, "mr/Main.hx",
      "package mr;\nclass Main {\n  static function main() {\n"
      + "    trace(mr.Button.label());\n    trace(mr.Importer.text());\n  }\n}\n");
    writeSource(workspace, "mr/Button.hx",
      "package mr;\nclass Button {\n  public static function label(): String {\n"
      + "    return 'Save';\n  }\n}\n");
    writeSource(workspace, "mr/Importer.hx",
      "package mr;\nclass Importer {\n  public static function text(): String {\n"
      + "    final join: (String, String) -> String = genes.ts.Imports.namedImport('node:path', 'join');\n"
      + "    return join('a', 'b');\n  }\n}\n");

    const outCold = path.join(root, "out/cold/tree");
    const outPlain = path.join(root, "out/plain/tree");
    const outReuse = path.join(root, "out/reuse/tree");
    const descriptor = makeDescriptor(root, "reuse", "macro-definer-imports");
    const plainServer = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    const reuseServer = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    try {
      const checkImports = async (label: string): Promise<AfterTypingReport> => {
        coldCount += 1;
        const cold = await runBoundedProcess(
          compiler.binary,
          [...commonArgs(workspace, "mr.Main"), "-js", path.join(outCold, "index.ts")],
          { cwd: workspace, timeoutMs, label: `macro-definer imports cold ${label}` }
        );
        ok(cold.code === 0, `macro-definer imports cold ${label} failed\n${resultText(cold)}`);
        const coldTree = hashTree(outCold);
        const importerTs = readFileSync(path.join(outCold, "mr/Importer.ts"), "utf8");
        ok(importerTs.includes('from "node:path"'),
          `macro-definer imports cold ${label}: missing node:path import\n${importerTs}`);

        requestCount += 1;
        const plain = await plainServer.compile(
          [...commonArgs(workspace, "mr.Main"), "-js", path.join(outPlain, "index.ts")],
          `macro-definer imports plain ${label}`,
          timeoutMs,
          workspace
        );
        ok(plain.code === 0, `macro-definer imports plain ${label} failed\n${resultText(plain)}`);
        deepStrictEqual(hashTree(outPlain), coldTree,
          `macro-definer imports plain ${label}: warm tree differs from cold`);

        rmSync(`${descriptor}.after-typing.json`, { force: true });
        requestCount += 1;
        const reuse = await reuseServer.compile(
          [...commonArgs(workspace, "mr.Main"), "-js", path.join(outReuse, "index.ts"),
            "-D", `genes.dev_incremental=${descriptor}`],
          `macro-definer imports reuse ${label}`,
          timeoutMs,
          workspace
        );
        ok(reuse.code === 0, `macro-definer imports reuse ${label} failed\n${resultText(reuse)}`);
        deepStrictEqual(hashTree(outReuse), coldTree,
          `macro-definer imports reuse ${label}: warm tree differs from cold`);
        return reportFor(descriptor);
      };

      await checkImports("first");
      const noEdit = await checkImports("no-edit warm");
      strictEqual(noEdit.typedAgain, 0,
        `macro-definer imports: expected typedAgain=0 on no-edit, got ${JSON.stringify(noEdit.typedAgainModules)}`);

      editSource(workspace, "mr/Button.hx", "return 'Save';", "return 'Store';");
      const afterEdit = await checkImports("unrelated mr.Button edit");
      deepStrictEqual(afterEdit.typedAgainModules, ["mr.Button", "mr.Main"],
        `macro-definer imports: Importer should stay cached, got ${JSON.stringify(afterEdit.typedAgainModules)}`);
    } finally {
      await plainServer.stop();
      await reuseServer.stop();
    }
  }

  // 4. Regex literal containing quotes above a macro call (`~/"/`), alongside an unrelated macro caller.
  {
    const root = path.join(baseDir, "regex-literal");
    const workspace = path.join(root, "workspace");
    writeSource(workspace, "mr/Main.hx",
      "package mr;\nclass Main {\n  static function main() {\n"
      + "    trace(mr.Button.label());\n    trace(mr.Unrel.text());\n"
      + "    trace(mr.reach.RegexDef.text());\n  }\n}\n");
    writeSource(workspace, "mr/Button.hx",
      "package mr;\nclass Button {\n  public static function label(): String {\n"
      + "    return 'Save';\n  }\n}\n");
    writeSource(workspace, "mr/NopMacro.hx",
      "package mr;\nclass NopMacro {\n  public static macro function nop() {\n"
      + "    return macro 'nop';\n  }\n}\n");
    writeSource(workspace, "mr/Unrel.hx",
      "package mr;\nclass Unrel {\n  public static function text(): String {\n"
      + "    return NopMacro.nop();\n  }\n}\n");
    writeSource(workspace, "mr/reach/Owner.hx",
      "package mr.reach;\nclass Owner {\n  public static function text(): String {\n"
      + "    return 'owner';\n  }\n}\n");
    writeSource(workspace, "mr/reach/Hidden.hx",
      "package mr.reach;\nclass Hidden {\n  public function new() {}\n}\n");
    writeSource(workspace, "mr/reach/Gen.hx", genHx);
    writeSource(workspace, "mr/reach/RegexDef.hx",
      "package mr.reach;\nclass RegexDef {\n"
      + "  static final QUOTE_RE = ~/\"/;\n"
      + "  static final ESC_RE = ~/foo\\/\"bar/ig;\n"
      + "  public static function text(): String {\n"
      + "    final ok = QUOTE_RE.match('\"') && ESC_RE.match('foo/\"bar');\n"
      + "    return (ok ? 're ' : 'no ') + Gen.companion('on');\n"
      + "  }\n}\n");

    const outCold = path.join(root, "out/cold/tree");
    const outWarm = path.join(root, "out/warm/tree");
    const descriptor = makeDescriptor(root, "reuse", "macro-definer-regex");
    const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    try {
      requestCount += 1;
      const first = await server.compile(
        [...commonArgs(workspace, "mr.Main"), "-js", path.join(outWarm, "index.ts"),
          "-D", `genes.dev_incremental=${descriptor}`],
        "macro-definer regex first",
        timeoutMs,
        workspace
      );
      ok(first.code === 0, `macro-definer regex first failed\n${resultText(first)}`);

      editSource(workspace, "mr/Button.hx", "return 'Save';", "return 'Store';");
      coldCount += 1;
      const cold = await runBoundedProcess(
        compiler.binary,
        [...commonArgs(workspace, "mr.Main"), "-js", path.join(outCold, "index.ts")],
        { cwd: workspace, timeoutMs, label: "macro-definer regex cold" }
      );
      ok(cold.code === 0, `macro-definer regex cold failed\n${resultText(cold)}`);
      const coldTree = hashTree(outCold);
      ok(coldTree.some((entry) => entry.path === "mr/reach/Hidden.ts"),
        "macro-definer regex cold missing mr/reach/Hidden.ts");

      rmSync(`${descriptor}.after-typing.json`, { force: true });
      requestCount += 1;
      const warm = await server.compile(
        [...commonArgs(workspace, "mr.Main"), "-js", path.join(outWarm, "index.ts"),
          "-D", `genes.dev_incremental=${descriptor}`],
        "macro-definer regex warm",
        timeoutMs,
        workspace
      );
      ok(warm.code === 0, `macro-definer regex warm failed\n${resultText(warm)}`);
      deepStrictEqual(hashTree(outWarm), coldTree,
        "macro-definer regex: warm tree differs from cold after Button edit");
    } finally {
      await server.stop();
    }
  }

  // 5. Cross-define / cross-entrypoint server sharing must not erase another target's scope.
  {
    const root = path.join(baseDir, "cross-define");
    const workspace = path.join(root, "workspace");
    writeSource(workspace, "mr/Main.hx",
      "package mr;\nclass Main {\n  static function main() {\n"
      + "    trace(mr.Button.label());\n    trace(mr.reach.CondDefiner.text());\n  }\n}\n");
    writeSource(workspace, "mr/MainB.hx",
      "package mr;\nclass MainB {\n  static function main() {\n"
      + "    trace(mr.Button.label());\n  }\n}\n");
    writeSource(workspace, "mr/Button.hx",
      "package mr;\nclass Button {\n  public static function label(): String {\n"
      + "    return 'Save';\n  }\n}\n");
    writeSource(workspace, "mr/reach/Owner.hx",
      "package mr.reach;\nclass Owner {\n  public static function text(): String {\n"
      + "    return 'owner';\n  }\n}\n");
    writeSource(workspace, "mr/reach/Hidden.hx",
      "package mr.reach;\nclass Hidden {\n  public function new() {}\n}\n");
    writeSource(workspace, "mr/reach/Gen.hx", genHx);
    writeSource(workspace, "mr/reach/CondDefiner.hx",
      "package mr.reach;\nclass CondDefiner {\n  public static function text(): String {\n"
      + "    #if variant_a\n    return 'a ' + Gen.companion('on');\n"
      + "    #else\n    return 'b';\n    #end\n  }\n}\n");

    const outCold = path.join(root, "out/cold/tree");
    const outWarmA = path.join(root, "out/warm-a/tree");
    const outWarmB = path.join(root, "out/warm-b/tree");
    const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    try {
      requestCount += 1;
      const firstA = await server.compile(
        [...commonArgs(workspace, "mr.Main"), "-D", "variant_a", "-js", path.join(outWarmA, "index.ts")],
        "macro-definer cross-define first variant_a",
        timeoutMs,
        workspace
      );
      ok(firstA.code === 0, `macro-definer cross-define firstA failed\n${resultText(firstA)}`);

      // Interleave both another define on the same main and another main altogether.
      requestCount += 1;
      const runB = await server.compile(
        [...commonArgs(workspace, "mr.Main"), "-D", "variant_b", "-js", path.join(outWarmB, "index.ts")],
        "macro-definer cross-define variant_b",
        timeoutMs,
        workspace
      );
      ok(runB.code === 0, `macro-definer cross-define runB failed\n${resultText(runB)}`);

      requestCount += 1;
      const runMainB = await server.compile(
        [...commonArgs(workspace, "mr.MainB"), "-D", "app_b", "-js", path.join(outWarmB, "index.ts")],
        "macro-definer cross-define MainB",
        timeoutMs,
        workspace
      );
      ok(runMainB.code === 0, `macro-definer cross-define runMainB failed\n${resultText(runMainB)}`);

      editSource(workspace, "mr/Button.hx", "return 'Save';", "return 'Store';");
      coldCount += 1;
      const coldA = await runBoundedProcess(
        compiler.binary,
        [...commonArgs(workspace, "mr.Main"), "-D", "variant_a", "-js", path.join(outCold, "index.ts")],
        { cwd: workspace, timeoutMs, label: "macro-definer cross-define cold variant_a" }
      );
      ok(coldA.code === 0, `macro-definer cross-define coldA failed\n${resultText(coldA)}`);
      const coldTree = hashTree(outCold);
      ok(coldTree.some((entry) => entry.path === "mr/reach/Hidden.ts"),
        "macro-definer cross-define coldA missing mr/reach/Hidden.ts");

      requestCount += 1;
      const warmA = await server.compile(
        [...commonArgs(workspace, "mr.Main"), "-D", "variant_a", "-js", path.join(outWarmA, "index.ts")],
        "macro-definer cross-define warm variant_a",
        timeoutMs,
        workspace
      );
      ok(warmA.code === 0, `macro-definer cross-define warmA failed\n${resultText(warmA)}`);
      deepStrictEqual(hashTree(outWarmA), coldTree,
        "macro-definer cross-define: warm variant_a differs from cold after interleaved variant_b/MainB");
    } finally {
      await server.stop();
    }
  }

  // 6. CLI `--macro` initialization macros:
  //    (a) Standard `Context.currentPos()` (`--macro` raw pos) synthetics cause zero invalidation
  //        (even when unreferenced alongside an unrelated typing-time macro caller `mr.Unrel`).
  //    (b) Synthetics that forge a project `.hx` file position stay warm==cold without crashes
  //        and keep non-macro-calling modules (`Untouched`, `Button`, `Main`) cached.
  {
    const root = path.join(baseDir, "init-macro");
    const workspace = path.join(root, "workspace");
    writeSource(workspace, "mr/InitGen.hx",
      "package mr;\n#if macro\nimport haxe.macro.Context;\nclass InitGen {\n"
      + "  public static function init(): Void {\n"
      + "    Context.defineType({\n"
      + "      pack: ['mr'], name: 'VirtualSide', pos: Context.currentPos(), kind: TDClass(),\n"
      + "      fields: [{ name: 'value', access: [APublic, AStatic], kind: FFun({ args: [], ret: macro :Int, expr: macro return 42 }), pos: Context.currentPos() }]\n"
      + "    });\n"
      + "  }\n"
      + "  public static function initForged(): Void {\n"
      + "    final mainPos = Context.makePosition({ file: Context.resolvePath('mr/Main.hx'), min: 0, max: 1 });\n"
      + "    Context.defineType({\n"
      + "      pack: ['mr'], name: 'VirtualMainAnchor', pos: mainPos, kind: TDClass(),\n"
      + "      fields: [{ name: 'id', access: [APublic, AStatic], kind: FFun({ args: [], ret: macro :Int, expr: macro return 7 }), pos: mainPos }]\n"
      + "    });\n"
      + "  }\n}\n#end\n");
    writeSource(workspace, "mr/NopMacro.hx",
      "package mr;\nclass NopMacro {\n  public static macro function nop() {\n"
      + "    return macro 'nop';\n  }\n}\n");
    writeSource(workspace, "mr/Unrel.hx",
      "package mr;\nclass Unrel {\n  public static function text(): String {\n"
      + "    return NopMacro.nop();\n  }\n}\n");
    writeSource(workspace, "mr/Button.hx",
      "package mr;\nclass Button {\n  public static function label(): String {\n"
      + "    return 'Save';\n  }\n}\n");
    writeSource(workspace, "mr/Untouched.hx",
      "package mr;\nclass Untouched {\n  public static function label(): String {\n"
      + "    return 'untouched';\n  }\n}\n");
    writeSource(workspace, "mr/Main.hx",
      "package mr;\nclass Main {\n  static function main() {\n"
      + "    trace(mr.Button.label());\n    trace(mr.Untouched.label());\n"
      + "    trace(mr.Unrel.text());\n"
      + "    trace(mr.VirtualSide.value());\n  }\n}\n");

    const outCold = path.join(root, "out/cold/tree");
    const outReuse = path.join(root, "out/reuse/tree");
    const descriptor = makeDescriptor(root, "reuse", "macro-definer-init");
    const initArgs = [...commonArgs(workspace, "mr.Main"), "--macro", "mr.InitGen.init()"];
    const server = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    try {
      requestCount += 1;
      const first = await server.compile(
        [...initArgs, "-js", path.join(outReuse, "index.ts"), "-D", `genes.dev_incremental=${descriptor}`],
        "macro-definer init-macro first",
        timeoutMs,
        workspace
      );
      ok(first.code === 0, `macro-definer init-macro first failed\n${resultText(first)}`);

      rmSync(`${descriptor}.after-typing.json`, { force: true });
      requestCount += 1;
      const noEdit = await server.compile(
        [...initArgs, "-js", path.join(outReuse, "index.ts"), "-D", `genes.dev_incremental=${descriptor}`],
        "macro-definer init-macro no-edit warm",
        timeoutMs,
        workspace
      );
      ok(noEdit.code === 0, `macro-definer init-macro noEdit failed\n${resultText(noEdit)}`);
      const noEditReport = reportFor(descriptor);
      ok(!noEditReport.typedAgainModules.includes("mr.Untouched")
        && !noEditReport.typedAgainModules.includes("mr.Button")
        && !noEditReport.typedAgainModules.includes("mr.Unrel"),
        `macro-definer init-macro: expected non-dependent modules cached on no-edit, got ${JSON.stringify(noEditReport.typedAgainModules)}`);

      editSource(workspace, "mr/Button.hx", "return 'Save';", "return 'Store';");
      coldCount += 1;
      const cold = await runBoundedProcess(
        compiler.binary,
        [...initArgs, "-js", path.join(outCold, "index.ts")],
        { cwd: workspace, timeoutMs, label: "macro-definer init-macro cold" }
      );
      ok(cold.code === 0, `macro-definer init-macro cold failed\n${resultText(cold)}`);

      rmSync(`${descriptor}.after-typing.json`, { force: true });
      requestCount += 1;
      const afterEdit = await server.compile(
        [...initArgs, "-js", path.join(outReuse, "index.ts"), "-D", `genes.dev_incremental=${descriptor}`],
        "macro-definer init-macro warm after Button edit",
        timeoutMs,
        workspace
      );
      ok(afterEdit.code === 0, `macro-definer init-macro afterEdit failed\n${resultText(afterEdit)}`);
      deepStrictEqual(hashTree(outReuse), hashTree(outCold),
        "macro-definer init-macro: warm tree differs from cold after Button edit");
      const editReport = reportFor(descriptor);
      ok(!editReport.typedAgainModules.includes("mr.Untouched"),
        `macro-definer init-macro: Untouched should stay cached after Button edit, got ${JSON.stringify(editReport.typedAgainModules)}`);

      // Unreferenced `--macro` init synthetic (`Context.currentPos()`): all project modules stay cached.
      writeSource(workspace, "mr/Main.hx",
        "package mr;\nclass Main {\n  static function main() {\n"
        + "    trace(mr.Button.label());\n    trace(mr.Untouched.label());\n"
        + "    trace(mr.Unrel.text());\n  }\n}\n");
      requestCount += 1;
      const unrefFirst = await server.compile(
        [...initArgs, "-js", path.join(outReuse, "index.ts"), "-D", `genes.dev_incremental=${descriptor}`],
        "macro-definer init-macro unreferenced first",
        timeoutMs,
        workspace
      );
      ok(unrefFirst.code === 0, `macro-definer init-macro unrefFirst failed\n${resultText(unrefFirst)}`);
      rmSync(`${descriptor}.after-typing.json`, { force: true });
      requestCount += 1;
      const unrefNoEdit = await server.compile(
        [...initArgs, "-js", path.join(outReuse, "index.ts"), "-D", `genes.dev_incremental=${descriptor}`],
        "macro-definer init-macro unreferenced no-edit",
        timeoutMs,
        workspace
      );
      ok(unrefNoEdit.code === 0, `macro-definer init-macro unrefNoEdit failed\n${resultText(unrefNoEdit)}`);
      const unrefReport = reportFor(descriptor);
      ok(!unrefReport.typedAgainModules.includes("mr.Untouched")
        && !unrefReport.typedAgainModules.includes("mr.Button")
        && !unrefReport.typedAgainModules.includes("mr.Unrel")
        && !unrefReport.typedAgainModules.includes("mr.Main"),
        `macro-definer init-macro unreferenced: expected all project modules cached, got ${JSON.stringify(unrefReport.typedAgainModules)}`);

      // Forged project-file position on an unreferenced init synthetic keeps warm==cold
      // and leaves non-macro-calling modules cached.
      const forgedArgs = [...commonArgs(workspace, "mr.Main"), "--macro", "mr.InitGen.initForged()"];
      coldCount += 1;
      const forgedCold = await runBoundedProcess(
        compiler.binary,
        [...forgedArgs, "-js", path.join(outCold, "index.ts")],
        { cwd: workspace, timeoutMs, label: "macro-definer init-macro forged cold" }
      );
      ok(forgedCold.code === 0, `macro-definer init-macro forged cold failed\n${resultText(forgedCold)}`);
      requestCount += 1;
      const forgedFirst = await server.compile(
        [...forgedArgs, "-js", path.join(outReuse, "index.ts"), "-D", `genes.dev_incremental=${descriptor}`],
        "macro-definer init-macro forged first",
        timeoutMs,
        workspace
      );
      ok(forgedFirst.code === 0, `macro-definer init-macro forged first failed\n${resultText(forgedFirst)}`);
      rmSync(`${descriptor}.after-typing.json`, { force: true });
      requestCount += 1;
      const forgedWarm = await server.compile(
        [...forgedArgs, "-js", path.join(outReuse, "index.ts"), "-D", `genes.dev_incremental=${descriptor}`],
        "macro-definer init-macro forged warm",
        timeoutMs,
        workspace
      );
      ok(forgedWarm.code === 0, `macro-definer init-macro forged warm failed\n${resultText(forgedWarm)}`);
      deepStrictEqual(hashTree(outReuse), hashTree(outCold),
        "macro-definer init-macro forged: warm tree differs from cold");
      const forgedReport = reportFor(descriptor);
      ok(!forgedReport.typedAgainModules.includes("mr.Untouched")
        && !forgedReport.typedAgainModules.includes("mr.Button"),
        `macro-definer init-macro forged: non-macro-calling modules should stay cached, got ${JSON.stringify(forgedReport.typedAgainModules)}`);
    } finally {
      await server.stop();
    }
  }

  // 7. Coexisting non-built-in CLI `--macro` init flag + typing-time `probe7` orphan across:
  //    Button edits, `-D` interleaving, `Owner.hx` edits, `Main` removing `Definer` (zero phantom files),
  //    `Context.registerModuleDependency` asset edits, and `import.hx` wildcard dependency edits
  //    must never diverge from cold or crash with "Type name ... is redefined".
  {
    const root = path.join(baseDir, "init-plus-typing-orphan");
    const workspace = path.join(root, "workspace");
    const assetPath = path.join(workspace, "asset.txt");
    mkdirSync(workspace, { recursive: true });
    writeFileSync(assetPath, "v1\n");
    writeSource(workspace, "mr/DummyInit.hx",
      "package mr;\n#if macro\nclass DummyInit {\n  public static function noop(): Void {}\n}\n#end\n");
    writeSource(workspace, "mr/ext/Util.hx",
      "package mr.ext;\nclass Util {\n  public static function tag(): String {\n"
      + "    return 'u1';\n  }\n}\n");
    writeSource(workspace, "mr/reach/import.hx", "import mr.ext.*;\n");
    writeSource(workspace, "mr/Main.hx",
      "package mr;\nclass Main {\n  static function main() {\n"
      + "    trace(mr.Button.label());\n    trace(mr.reach.Owner.text());\n"
      + "    trace(mr.reach.Definer.text());\n  }\n}\n");
    writeSource(workspace, "mr/Button.hx",
      "package mr;\nclass Button {\n  public static function label(): String {\n"
      + "    return 'Save';\n  }\n}\n");
    writeSource(workspace, "mr/reach/Owner.hx",
      "package mr.reach;\nclass Owner {\n  public static function text(): String {\n"
      + "    return 'owner';\n  }\n}\n");
    writeSource(workspace, "mr/reach/Hidden.hx",
      "package mr.reach;\nclass Hidden {\n  public function new() {}\n}\n");
    writeSource(workspace, "mr/reach/Gen.hx",
      "package mr.reach;\n#if macro\nimport haxe.macro.Context;\nimport haxe.macro.Expr;\n#end\nclass Gen {\n"
      + "  public static macro function companion(flag: haxe.macro.Expr): haxe.macro.Expr {\n"
      + "    #if macro\n"
      + "    Context.registerModuleDependency('mr.reach.Definer', " + JSON.stringify(assetPath) + ");\n"
      + "    switch flag.expr {\n"
      + "      case EConst(CString('on', _)):\n"
      + "        final pos = Context.makePosition({ file: Context.resolvePath('mr/reach/Owner.hx'), min: 0, max: 1 });\n"
      + "        Context.defineType({\n"
      + "          pack: ['mr', 'reach'], name: 'OwnerCompanion', pos: pos, isExtern: true,\n"
      + "          kind: TDClass(), fields: [{ name: 'hidden', pos: pos, access: [APublic, AStatic],\n"
      + "            kind: FVar(macro : mr.reach.Hidden) }]\n"
      + "        }, 'mr.reach.Owner');\n"
      + "      default:\n"
      + "    }\n"
      + "    #end\n"
      + "    return macro 'ok';\n"
      + "  }\n}\n");
    writeSource(workspace, "mr/reach/Definer.hx",
      "package mr.reach;\nclass Definer {\n"
      + "  public static function text(): String {\n"
      + "    return '' + Util.tag() + ':' + Gen.companion('on');\n  }\n}\n");

    const outCold = path.join(root, "out/cold/tree");
    const outWarm = path.join(root, "out/warm/tree");
    const outOther = path.join(root, "out/other/tree");
    const descriptor = makeDescriptor(root, "reuse", "macro-definer-coexist");
    const baseArgs = [...commonArgs(workspace, "mr.Main"), "--macro", "mr.DummyInit.noop()"];

    const checkStep = async (
      server: OwnedHaxeCompilerServer,
      label: string,
      extraArgs: ReadonlyArray<string>,
      expectHidden: boolean
    ): Promise<AfterTypingReport> => {
      coldCount += 1;
      const cold = await runBoundedProcess(
        compiler.binary,
        [...baseArgs, ...extraArgs, "-js", path.join(outCold, "index.ts")],
        { cwd: workspace, timeoutMs, label: `macro-definer coexist cold ${label}` }
      );
      ok(cold.code === 0, `macro-definer coexist cold ${label} failed\n${resultText(cold)}`);
      const coldTree = hashTree(outCold);
      strictEqual(
        coldTree.some((entry) => entry.path === "mr/reach/Hidden.ts"),
        expectHidden,
        `macro-definer coexist cold ${label}: Hidden.ts expectation mismatch`
      );
      rmSync(`${descriptor}.after-typing.json`, { force: true });
      requestCount += 1;
      const warm = await server.compile(
        [...baseArgs, ...extraArgs, "-js", path.join(outWarm, "index.ts"),
          "-D", `genes.dev_incremental=${descriptor}`],
        `macro-definer coexist warm ${label}`,
        timeoutMs,
        workspace
      );
      ok(warm.code === 0, `macro-definer coexist warm ${label} failed\n${resultText(warm)}`);
      deepStrictEqual(hashTree(outWarm), coldTree,
        `macro-definer coexist warm ${label}: warm tree differs from cold`);
      return reportFor(descriptor);
    };

    const serverA = await OwnedHaxeCompilerServer.start(repoRoot, compiler);
    try {
      await checkStep(serverA, "first", [], true);
      editSource(workspace, "mr/Button.hx", "return 'Save';", "return 'Store';");
      await checkStep(serverA, "Button edit", [], true);

      requestCount += 1;
      const otherDef = await serverA.compile(
        [...baseArgs, "-D", "variant_b", "-js", path.join(outOther, "index.ts")],
        "macro-definer coexist variant_b",
        timeoutMs,
        workspace
      );
      ok(otherDef.code === 0, `macro-definer coexist variant_b failed\n${resultText(otherDef)}`);
      editSource(workspace, "mr/Button.hx", "return 'Store';", "return 'PostVariant';");
      await checkStep(serverA, "after variant_b interleave", [], true);

      // R4-3: external asset dependency via Context.registerModuleDependency.
      writeFileSync(assetPath, "v2\n");
      await checkStep(serverA, "registerModuleDependency asset edit", [], true);

      // R4-6: wildcard import via ancestor import.hx signature edit.
      editSource(workspace, "mr/ext/Util.hx",
        "public static function tag(): String {\n    return 'u1';",
        "public static function tag(): Int {\n    return 2;");
      await checkStep(serverA, "import.hx wildcard dependency signature edit", [], true);

      editSource(workspace, "mr/reach/Owner.hx", "return 'owner';", "return 'owner2';");
      await checkStep(serverA, "Owner edit", [], true);

      // R4-1: Main drops Definer completely -> no phantom Hidden.ts emitted.
      editSource(workspace, "mr/Main.hx", "    trace(mr.reach.Definer.text());\n", "");
      await checkStep(serverA, "Main drops Definer", [], false);
      const settled = await checkStep(serverA, "settled after Main drops Definer", [], false);
      strictEqual(settled.typedAgain, 0,
        `macro-definer coexist: expected typedAgain=0 after Main drops Definer, got ${JSON.stringify(settled.typedAgainModules)}`);
    } finally {
      await serverA.stop();
    }
  }

  return "warm macro definer guard: probe7 (plain+reuse+--no-output), wildcard, regex, cross-define, init-macro, coexist, and genes.ts.Imports checks passed";
}

function sum(values: ReadonlyArray<number>): number {
  return values.reduce((total, value) => total + value, 0);
}

function round(value: number): number {
  return Math.round(value * 100) / 100;
}

/** Prints the numbers of the gate: counts are exact, times are diagnostic. */
function printSummary(): void {
  for (const lane of [projectA.name, keptTypes.name, explained.name,
    lateFacts.name]) {
    for (const name of passNames) {
      const work = name === "reactAudit" ? "audits" : "captures";
      const unit = name === "reactAudit" ? "class records" : "buckets";
      for (const mode of warmModes) {
        if (mode === "plain") continue;
        const rows = measurements.filter((row) =>
          row.lane === lane && row.mode === mode);
        const passes = rows.map((row) =>
          passOf(row.report, name, `${lane} ${mode}`));
        const reasons = {
          noRecord: sum(passes.map((pass) => pass.rejectedByReason.noRecord)),
          typedAgain: sum(passes.map((pass) => pass.rejectedByReason.typedAgain)),
          stampNamesOtherDeclaration: sum(passes.map((pass) =>
            pass.rejectedByReason.stampNamesOtherDeclaration)),
          stampDiffers: sum(passes.map((pass) => pass.rejectedByReason.stampDiffers)),
          otherObject: sum(passes.map((pass) => pass.rejectedByReason.otherObject)),
          membersChanged: sum(passes.map((pass) =>
            pass.rejectedByReason.membersChanged))
        };
        process.stdout.write(
          `after-typing | ${lane} | ${name} | ${mode} | ${rows.length} `
          + `successful requests | kept ${sum(passes.map((pass) => pass.kept))} | `
          + `rejected ${sum(passes.map((pass) => pass.rejected))} `
          + `${JSON.stringify(reasons)} | `
          + `skipped ${work} ${sum(passes.map((pass) => pass.skipped))} | `
          + `full ${work} ${sum(passes.map((pass) => pass.worked))} | `
          + `same-object tests ${sum(passes.map((pass) => pass.sameObjectTested))} | `
          + `compared answers ${sum(passes.map((pass) => pass.compareQueries))} | `
          + `compare failures ${sum(passes.map((pass) =>
            pass.compareFailureCount))} | explained differences `
          + `${sum(passes.map((pass) => pass.compareExplained))} | requests `
          + "that captured everything again "
          + `${passes.filter((pass) => pass.fullWork !== null).length}\n`
        );
        const explained = passes.flatMap((pass) => pass.compareExplainedExamples);
        for (const example of explained.slice(0, 5)) {
          process.stdout.write(
            `after-typing | ${lane} | ${name} | ${mode} | explained `
            + `difference: ${example}\n`
          );
        }
      }
      // The share that stays kept after an edit of one module.
      for (const row of measurements) {
        if (row.lane !== lane || row.mode !== "reuse" || !row.oneModuleEdit) continue;
        const pass = passOf(row.report, name, `${lane} reuse`);
        const total = pass.kept + pass.rejected;
        process.stdout.write(
          `after-typing | ${lane} | ${name} | reuse | one-module edit `
          + `"${row.step}" | ${row.report.arrivedStamped} of `
          + `${row.report.declarations} declarations arrived with their stamp `
          + `| kept ${pass.kept} of ${total} ${unit} `
          + `(${round(100 * pass.kept / total)}%) | full ${work} `
          + `${pass.worked}\n`
        );
      }
      // The cost of the keep decision beside the cost of the pass, for the
      // last request with no edit of each mode.
      for (const mode of warmModes) {
        if (mode === "plain") continue;
        const rows = measurements.filter((row) =>
          row.lane === lane && row.mode === mode
          && row.report.typedAgain === 0);
        const row = rows[rows.length - 1];
        if (row === undefined) continue;
        const pass = passOf(row.report, name, `${lane} ${mode}`);
        const shared = row.report.stampMs + row.report.sessionKeyMs
          + row.report.memberListMs;
        process.stdout.write(
          `after-typing | ${lane} | ${name} | ${mode} | no-edit request `
          + `"${row.step}" | ${row.report.declarations} declarations, `
          + `${row.report.classes} classes | kept ${pass.kept} | skipped `
          + `${pass.skipped} | shared by all passes: stamps `
          + `${row.report.stampMs} ms + session key `
          + `${row.report.sessionKeyMs} ms + member lists `
          + `${row.report.memberListMs} ms = ${round(shared)} ms | decisions `
          + `of this pass ${pass.decisionMs} ms (same-object tests `
          + `${pass.sameObjectMs} ms) | kept values put back `
          + `${pass.replayMs} ms | full ${work} ${pass.workMs} ms | walk of `
          + `all passes ${row.report.walkMs} ms\n`
        );
      }
    }
  }
}

async function main(): Promise<void> {
  rmSync(tempRoot, { recursive: true, force: true });
  const compiler = selectedHaxeCompiler(repoRoot);
  const allLanes = [projectA, keptTypes, explained, lateFacts, diagnosticOrder];
  // `--lanes=kept-types` repeats one edit list, for example for a mutation
  // check. The result line then says that the run was not the whole gate.
  const laneOption = process.argv.find((value) => value.startsWith("--lanes="));
  const laneNames = laneOption?.slice("--lanes=".length).split(",");
  const lanes = allLanes.filter((config) =>
    laneNames === undefined || laneNames.includes(config.name));
  ok(laneNames === undefined || lanes.length === laneNames.length,
    `--lanes accepts ${allLanes.map((config) => config.name).join(", ")}`);
  for (const config of lanes) {
    await runLane(config, compiler);
  }
  const keepRule = await assertKeepRuleProbe(compiler);
  await assertReportNeverFailsBuild(compiler);
  const macroDefiner = await assertWarmMacroDefinerParity(compiler);
  printSummary();
  if (lanes.length < allLanes.length) {
    process.stdout.write(
      `after-typing | checks | ${macroDefiner}\n`
      + "compiler-server-after-typing:partial (only the lanes "
      + `${lanes.map((config) => config.name).join(", ")}; this is not the `
      + "gate)\n"
    );
    return;
  }
  process.stdout.write(
    `after-typing | ${diagnosticOrder.name} | `
    + `${diagnosticOrder.steps.filter((step) => step.fails !== undefined).length} `
    + `failing steps, each in cold and in ${warmModes.join(", ")}: the `
    + "diagnostics of every Genes callback, in Haxe's callback order, equal "
    + "cold\n"
  );
  process.stdout.write(
    `after-typing | checks | ${keepRule} | ${macroDefiner} | @:rtti requests that left the `
    + `incremental path: ${offRequests} | a report that cannot be written `
    + "gives a warning in the off and the on mode, never a failed build\n"
  );
  if (warmModes.includes("reuse")) {
    ok(keptBodyChecks > 0,
      "the keptBodyReads rule would pass empty: no reuse request with no "
      + "edit had every SignatureCache bucket kept");
  }
  process.stdout.write(
    `after-typing | checks | keptBodyReads was 0 in ${keptBodyChecks} reuse `
    + "requests with no edit and every bucket kept\n"
  );
  const load = loadavg()[0] ?? 0;
  process.stdout.write(
    `compiler-server-after-typing:ok (Haxe ${compiler.version}; `
    + `${coldCount} cold builds, ${requestCount} warm requests; `
    + `${warmModes.join(", ")}; load ${round(load)}, times are `
    + `${load <= 2 ? "from a quiet host" : "diagnostic only"})\n`
  );
}

await main();
