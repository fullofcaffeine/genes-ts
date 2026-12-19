import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import {
  chmodSync,
  existsSync,
  linkSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  realpathSync,
  renameSync,
  rmSync,
  statSync,
  symlinkSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { createServer, type Socket } from "node:net";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  ARTIFACT_PLAN_PROTOCOL,
  ARTIFACT_PLAN_VERSION,
  ArtifactTransactionError,
  canonicalDigest,
  canonicalJson,
  publishArtifacts,
  recoverArtifacts,
  sha256Bytes,
  type ArtifactCheckpoint,
  type CanonicalJson,
  type PublicationPlan,
} from "./artifacts/index.js";
import { inventoryHxml } from "./hxml/index.js";
import { establishSessionAuthority } from "./session/authority-migration.js";
import type {
  HaxeWaitServerEvent,
} from "./haxe-server/index.js";
import {
  watchReconciledInputs,
  type ReconciledWatchChange,
  type ReconciledWatchOptions,
  type ReconciledWatchSession,
  type ReconciliationResult,
  type WatchInput,
} from "./watch/index.js";
import {
  HaxeSessionCompiler,
  sendHaxeServerRequest,
  snapshotHaxeInvocation,
  type PreparedCompilerRequest,
  type SessionCompiler,
} from "./session/haxe-driver.js";
import { readGenesOutput } from "./session/genes-output.js";
import {
  COMPILER_DATA_DEFINE,
  snapshotCompilerDataDeclarations,
} from "./session/compiler-data.js";
import {
  logicalOutputPath,
  resolveSessionLayout,
  samePhysicalSessionPath,
  type SessionLayout,
} from "./session/layout.js";
import { snapshotExistingGenerationPolicy } from "./session/existing-generation.js";
import { readExistingGenerationMarkerDigest } from "./session/index.js";
import {
  readLiveSupplementalFile,
  recoveredArtifactsMatchPublishedFiles,
} from "./session/prepared-files.js";
import {
  acceptedGenerationBytes,
  admissionDigest,
  readPublishedMarker,
  recoveredAdmissionMode,
  sessionProjectDigest,
} from "./session/publication.js";
import {
  createGenesDevelopmentSessionWithDependencies,
  type SessionDependencies,
} from "./session/runtime.js";
import {
  acquireSessionLock,
  claimSessionRootOwner,
} from "./session/session-lock.js";
import type {
  AcceptedGeneration,
  DevelopmentEvent,
  DevelopmentSession,
  ExistingGenerationImport,
  ExistingGenerationReplacement,
  GenesDevelopmentOptions,
  JsonValue,
  OutputCheck,
} from "./session/types.js";

interface TestDiagnostic {
  readonly [key: string]: JsonValue;
  readonly code: string;
  readonly message: string;
}

interface CompileStep {
  readonly content?: string;
  readonly extraFiles?: Readonly<Record<string, string>>;
  readonly fail?:
    | string
    | ((candidateOutputFile: string) => string);
  readonly hold?: Deferred<void>;
  readonly mode?: "connected" | "direct";
  readonly afterGenerate?: (outputRoot: string, owner: string) => void;
  readonly beforeInvocationGuard?: () => void;
  readonly compilerData?: Readonly<Record<string, string>>;
  readonly afterCompilerData?: (slots: readonly FakeCompilerDataSlot[]) => void;
  /**
   * Modules that the fake Genes rolling replay audit reports as different,
   * written to the generation report beside the incremental descriptor.
   */
  readonly replayAudit?: readonly string[];
  /** Modules that the fake audit printed again (default: `replayAudit`). */
  readonly audited?: readonly string[];
}

/** One cold build of the output check (`SessionCompiler.compileCold`). */
interface ColdStep {
  readonly content?: string;
  readonly fail?: string;
  /** Resolved when the cold build has started. */
  readonly started?: Deferred<void>;
  /** The cold build waits for this, or for its abort signal. */
  readonly hold?: Deferred<void>;
}

interface FakeCompilerDataSlot {
  readonly id: string;
  readonly maxBytes: number;
  readonly path: string;
}

interface Deferred<Value> {
  readonly promise: Promise<Value>;
  resolve(value: Value): void;
}

function deferred<Value>(): Deferred<Value> {
  let resolvePromise: ((value: Value) => void) | null = null;
  const promise = new Promise<Value>((resolve) => {
    resolvePromise = resolve;
  });
  return {
    promise,
    resolve(value): void {
      resolvePromise!(value);
    },
  };
}

function manifestName(owner: string): string {
  let sanitized = "";
  for (let index = 0; index < owner.length; index += 1) {
    const code = owner.charCodeAt(index);
    const allowed =
      (code >= 97 && code <= 122) ||
      (code >= 65 && code <= 90) ||
      (code >= 48 && code <= 57) ||
      code === 45 ||
      code === 95 ||
      code === 46;
    sanitized += allowed ? owner[index] : "_";
  }
  const readable = sanitized.slice(0, 48);
  const digest = createHash("sha256").update(owner).digest("hex");
  return `.genes-output-${readable}-${digest}.manifest`;
}

function legacyControlPaths(layout: SessionLayout): {
  readonly marker: string;
  readonly lock: string;
  readonly transactions: string;
} {
  const scope = createHash("sha256")
    .update(layout.publicEntryAuthority)
    .digest("hex");
  const control = `.genes/tooling/session-publications/${scope}`;
  return Object.freeze({
    marker: `${control}/accepted-generation.json`,
    lock: `.genes/tooling/session-locks/${scope}.json`,
    transactions: `${control}/transactions`,
  });
}

function seedOwnedOutput(
  layout: SessionLayout,
  content: string,
): NonNullable<ReturnType<typeof readGenesOutput>> {
  mkdirSync(layout.publicOutputRoot, { recursive: true });
  writeFileSync(layout.publicOutputFile, content, "utf8");
  writeFileSync(
    path.join(layout.publicOutputRoot, manifestName(layout.outputIdentity)),
    `genes-output-manifest-v2\nowner-base64:${Buffer.from(layout.outputIdentity).toString("base64")}\n${layout.outputIdentity}\n`,
    "utf8",
  );
  return readGenesOutput(
    layout.publicOutputRoot,
    layout.outputIdentity,
    true,
  )!;
}

function seedExistingHostGeneration(
  root: string,
  projectIdentity: string,
): {
  readonly adapterPath: string;
  readonly adapterBytes: Buffer;
  readonly import: ExistingGenerationImport;
} {
  const layout = resolveSessionLayout(
    root,
    projectIdentity,
    "src-gen/index.ts",
    ".genes/dev",
  );
  const live = seedOwnedOutput(layout, "export const legacy = true;\n");
  const adapterPath = path.join(root, "app/page.ts");
  mkdirSync(path.dirname(adapterPath), { recursive: true });
  const adapterBytes = Buffer.from(
    "export { value } from \"../src-gen/index.js\";\n",
    "utf8",
  );
  writeFileSync(adapterPath, adapterBytes);
  const policy = snapshotExistingGenerationPolicy({
    import: {
      genesFiles: [...live.files, live.manifestFile].map((file) => ({
        path: logicalOutputPath(layout, file.relativePath),
        sha256: file.digest,
        sizeBytes: file.sizeBytes,
        mode: file.mode,
      })),
      supplementalFiles: [
        {
          path: "app/page.ts",
          sha256: sha256Bytes(adapterBytes),
          sizeBytes: adapterBytes.byteLength,
          mode: statSync(adapterPath).mode & 0o777,
        },
      ],
    },
  });
  if (policy?.import === undefined) {
    throw new Error("fixture existing-generation claim was not preserved");
  }
  return Object.freeze({
    adapterPath,
    adapterBytes,
    import: policy.import,
  });
}

function writeLegacyMarker(
  layout: SessionLayout,
  manifestDigest: string,
): void {
  const relative = legacyControlPaths(layout).marker;
  const absolute = path.join(layout.projectRoot, ...relative.split("/"));
  mkdirSync(path.dirname(absolute), { recursive: true });
  const record = {
    protocol: "genes.tooling.accepted-generation.v1",
    sessionNonce: "legacy-session",
    generation: 1,
    revision: 1,
    acceptedAt: 1,
    manifestDigest,
    publicOutput: layout.publicEntryAuthority,
    publicOutputPath: layout.publicOutputRelative,
  } as const;
  writeFileSync(
    absolute,
    `${canonicalJson(record as unknown as CanonicalJson)}\n`,
    "utf8",
  );
}

assert.match(
  manifestName("entry-🚀.ts"),
  /^\.genes-output-entry-__\.ts-/u,
  "tooling must use the compiler's UTF-16 manifest scope spelling",
);

/** Writes one fake Genes candidate: the entry file and its ownership manifest. */
function writeFakeCandidate(
  candidateOutputFile: string,
  content: string,
  extraFiles: Readonly<Record<string, string>> = {},
): void {
  mkdirSync(path.dirname(candidateOutputFile), { recursive: true });
  writeFileSync(candidateOutputFile, content, "utf8");
  const entries = [path.basename(candidateOutputFile)];
  for (const [relative, bytes] of Object.entries(extraFiles)) {
    const absolute = path.join(path.dirname(candidateOutputFile), ...relative.split("/"));
    mkdirSync(path.dirname(absolute), { recursive: true });
    writeFileSync(absolute, bytes, "utf8");
    entries.push(relative);
  }
  entries.sort();
  const owner = path.basename(candidateOutputFile);
  writeFileSync(
    path.join(path.dirname(candidateOutputFile), manifestName(owner)),
    `genes-output-manifest-v2\nowner-base64:${Buffer.from(owner).toString("base64")}\n${entries.join("\n")}\n`,
    "utf8",
  );
}

class FakeCompiler implements SessionCompiler {
  readonly steps: CompileStep[] = [];
  readonly coldSteps: ColdStep[] = [];
  readonly coldInvocations: Parameters<SessionCompiler["compile"]>[0][] = [];
  /** The text of the incremental descriptor that each warm request read. */
  readonly incrementalDescriptors: (string | null)[] = [];
  readonly modes: Array<"connected" | "direct"> = [];
  readonly compatibilityDigests: string[] = [];
  readonly invocations: Parameters<SessionCompiler["compile"]>[0][] = [];
  readonly preparedRequests: PreparedCompilerRequest[] = [];
  readonly invalidations: (readonly string[])[] = [];
  calls = 0;
  closed = 0;

  async compile(
    _invocation: Parameters<SessionCompiler["compile"]>[0],
    compatibilityDigest: string,
    signal: AbortSignal,
    assertInvocationCurrent?: () => void | Promise<void>,
    prepared?: PreparedCompilerRequest,
    invalidatedFiles: readonly string[] = [],
  ): Promise<{ readonly mode: "connected" | "direct" }> {
    const { candidateOutputFile } = _invocation;
    this.calls += 1;
    this.invalidations.push([...invalidatedFiles]);
    this.invocations.push(_invocation);
    if (prepared !== undefined) {
      this.preparedRequests.push(prepared);
      for (const classPath of prepared.classPaths) {
        assert.equal(
          existsSync(classPath),
          true,
          "prepared class path exists while Haxe compiles",
        );
      }
    }
    const step = this.steps.shift() ?? { content: "export const value = 1;\n" };
    const incrementalArgument = _invocation.arguments.find((argument) =>
      argument.startsWith("genes.dev_incremental="),
    );
    const descriptorPath = incrementalArgument?.slice("genes.dev_incremental=".length);
    this.incrementalDescriptors.push(
      descriptorPath === undefined ? null : readFileSync(descriptorPath, "utf8"),
    );
    if (
      descriptorPath !== undefined &&
      (step.replayAudit !== undefined || step.audited !== undefined)
    ) {
      writeFileSync(
        `${descriptorPath}.report.json`,
        JSON.stringify({
          audit: {
            audited: step.audited ?? step.replayAudit ?? [],
            mismatches: (step.replayAudit ?? []).map((module) => ({
              module,
              path: "",
              kind: "text differs",
              line: 1,
              stored: "",
              staged: "",
            })),
          },
        }),
        "utf8",
      );
    }
    step.beforeInvocationGuard?.();
    await assertInvocationCurrent?.();
    if (step.hold !== undefined) {
      await Promise.race([
        step.hold.promise,
        new Promise<never>((_resolve, reject) =>
          signal.addEventListener(
            "abort",
            () => reject(new Error("fake compilation cancelled")),
            { once: true },
          ),
        ),
      ]);
    }
    if (step.fail !== undefined) {
      throw new Error(
        typeof step.fail === "function"
          ? step.fail(candidateOutputFile)
          : step.fail,
      );
    }
    const compilerDataArgument = _invocation.arguments.find((argument) =>
      argument.startsWith(`${COMPILER_DATA_DEFINE}=`),
    );
    if (compilerDataArgument !== undefined) {
      const descriptorPath = compilerDataArgument.slice(
        `${COMPILER_DATA_DEFINE}=`.length,
      );
      const lines = readFileSync(descriptorPath, "utf8").split("\n");
      assert.equal(lines.shift(), "genes.tooling.compiler-data-request-v1");
      const slots = lines.filter((line) => line.length > 0).map((line) => {
        const fields = line.split("\t");
        assert.equal(fields.length, 3);
        const maxBytes = Number(fields[1]);
        assert.equal(Number.isSafeInteger(maxBytes), true);
        return Object.freeze({
          id: Buffer.from(fields[0]!, "base64").toString("utf8"),
          maxBytes,
          path: Buffer.from(fields[2]!, "base64").toString("utf8"),
        });
      });
      for (const [id, bytes] of Object.entries(step.compilerData ?? {})) {
        const slot = slots.find((candidate) => candidate.id === id);
        assert.notEqual(slot, undefined, `unknown fake compiler-data id ${id}`);
        writeFileSync(slot!.path, bytes, "utf8");
      }
      step.afterCompilerData?.(slots);
    } else {
      assert.equal(
        step.compilerData,
        undefined,
        "fake compiler data requires a session descriptor",
      );
    }
    this.compatibilityDigests.push(compatibilityDigest);
    const content = step.content ?? "export const value = 1;\n";
    mkdirSync(path.dirname(candidateOutputFile), { recursive: true });
    writeFileSync(candidateOutputFile, content, "utf8");
    const entries = [path.basename(candidateOutputFile)];
    for (const [relative, bytes] of Object.entries(step.extraFiles ?? {})) {
      const absolute = path.join(path.dirname(candidateOutputFile), ...relative.split("/"));
      mkdirSync(path.dirname(absolute), { recursive: true });
      writeFileSync(absolute, bytes, "utf8");
      entries.push(relative);
    }
    entries.sort();
    const owner = path.basename(candidateOutputFile);
    writeFileSync(
      path.join(path.dirname(candidateOutputFile), manifestName(owner)),
      `genes-output-manifest-v2\nowner-base64:${Buffer.from(owner).toString("base64")}\n${entries.join("\n")}\n`,
      "utf8",
    );
    step.afterGenerate?.(path.dirname(candidateOutputFile), owner);
    const mode = step.mode ?? "connected";
    this.modes.push(mode);
    return { mode };
  }

  async compileCold(
    invocation: Parameters<SessionCompiler["compile"]>[0],
    signal: AbortSignal,
  ): Promise<void> {
    this.coldInvocations.push(invocation);
    const step = this.coldSteps.shift() ?? {};
    step.started?.resolve();
    if (step.hold !== undefined) {
      await Promise.race([
        step.hold.promise,
        new Promise<never>((_resolve, reject) => {
          if (signal.aborted) reject(new Error("fake cold build cancelled"));
          signal.addEventListener(
            "abort",
            () => reject(new Error("fake cold build cancelled")),
            { once: true },
          );
        }),
      ]);
    }
    if (step.fail !== undefined) throw new Error(step.fail);
    writeFakeCandidate(
      invocation.candidateOutputFile,
      step.content ?? "export const value = 1;\n",
    );
  }

  async close(): Promise<void> {
    this.closed += 1;
  }
}

class FakeWatch<Cause> implements ReconciledWatchSession {
  readonly options: ReconciledWatchOptions<Cause>;
  closed = false;
  readonly reconciliationResults: ReconciliationResult[] = [];
  readonly reconciliationChanges: string[] = [];

  constructor(options: ReconciledWatchOptions<Cause>) {
    this.options = options;
    options.onRegistered?.();
  }

  change(
    absolutePath: string,
    existence: ReconciledWatchChange<Cause>["existence"] = "modified",
  ): void {
    const input = this.options.inputs.find((candidate) =>
      matches(candidate, absolutePath),
    );
    assert.notEqual(input, undefined, `no fake watch input owns ${absolutePath}`);
    const change: ReconciledWatchChange<Cause> = {
      path: absolutePath,
      cause: input!.cause,
      origin: "native",
      existence,
    };
    this.options.onChange(change);
  }

  /**
   * Reports one change the way the real watcher does when several inputs
   * cover the same path: their causes are combined with the session's
   * `merge`. `change` reports only the first input's cause.
   */
  changeMerged(
    absolutePath: string,
    existence: ReconciledWatchChange<Cause>["existence"] = "modified",
  ): void {
    const causes = this.options.inputs
      .filter((candidate) => matches(candidate, absolutePath))
      .map((input) => input.cause);
    assert.equal(causes.length > 1, true, `only one fake watch input owns ${absolutePath}`);
    this.options.onChange({
      path: absolutePath,
      cause: causes.reduce((left, right) => this.options.merge(left, right)),
      origin: "native",
      existence,
    });
  }

  reconcile(): ReconciliationResult {
    const changedPath = this.reconciliationChanges.shift();
    if (changedPath !== undefined) {
      this.change(changedPath);
      return Object.freeze({ ok: true, changed: true });
    }
    return (
      this.reconciliationResults.shift() ??
      Object.freeze({ ok: true, changed: false })
    );
  }

  close(): void {
    this.closed = true;
  }
}

function matches<Cause>(input: WatchInput<Cause>, absolute: string): boolean {
  if (input.kind === "exact") return input.path === absolute;
  const relative = path.relative(input.path, absolute).split(path.sep).join("/");
  return (
    relative.length > 0 &&
    !relative.startsWith("../") &&
    input.include(relative)
  );
}

interface Harness {
  readonly root: string;
  readonly source: string;
  readonly compiler: FakeCompiler;
  readonly watches: FakeWatch<unknown>[];
  readonly events: DevelopmentEvent<TestDiagnostic>[];
  readonly session: DevelopmentSession<TestDiagnostic>;
  rejectNextValidation(diagnostic: TestDiagnostic): void;
}

function makeHarness(
  name: string,
  configure?: (
    dependencies: SessionDependencies<TestDiagnostic>,
    root: string,
  ) => SessionDependencies<TestDiagnostic>,
  configureOptions?: (
    options: GenesDevelopmentOptions<TestDiagnostic>,
    root: string,
  ) => GenesDevelopmentOptions<TestDiagnostic>,
  existingRoot?: string,
): Harness {
  const root = existingRoot ?? realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), `genes-session-${name}-`)),
  );
  const sourceRoot = path.join(root, "src");
  const source = path.join(sourceRoot, "Main.hx");
  mkdirSync(sourceRoot, { recursive: true });
  writeFileSync(source, "class Main {}\n", "utf8");
  writeFileSync(path.join(root, "build.hxml"), "-cp src\n-main Main\n", "utf8");
  const compiler = new FakeCompiler();
  const watches: FakeWatch<unknown>[] = [];
  let clock = 1_000_000;
  let nonce = 0;
  const base: SessionDependencies<TestDiagnostic> = {
    now: () => ++clock,
    inventory: inventoryHxml,
    watch: <Cause>(options: ReconciledWatchOptions<Cause>) => {
      const watch = new FakeWatch(options);
      watches.push(watch as FakeWatch<unknown>);
      return watch;
    },
    createCompiler: (
      _layout: SessionLayout,
      _onEvent: (event: HaxeWaitServerEvent) => void,
      _shutdownTimeoutMs: number,
    ) => compiler,
    publish: publishArtifacts,
    recover: recoverArtifacts,
    acquireLock: acquireSessionLock,
    establishAuthority: async (layout) =>
      await establishSessionAuthority(layout, {
        publish: publishArtifacts,
        recover: recoverArtifacts,
      }),
    nonce: () => `test${++nonce}`,
  };
  const dependencies = configure?.(base, root) ?? base;
  const validation: Array<{ ok: false; diagnostic: TestDiagnostic }> = [];
  const baseOptions: GenesDevelopmentOptions<TestDiagnostic> = {
    projectRoot: root,
    projectIdentity: `fixture-${name}`,
    hxml: {
      allowedRoots: [root],
    },
    publicOutputFile: "src-gen/index.ts",
    stateDirectory: ".genes/dev",
    resolveInvocation: () => ({
      executable: "haxe",
      cwd: root,
      args: ["build.hxml"],
      ioPolicy: "haxe-4.3.7-development-js-v1",
      compatibilityFacts: { version: "fixture" },
    }),
    validate: async () => validation.shift() ?? { ok: true },
    validatorPolicyFacts: { policy: "fixture" },
    debounceMs: 0,
    pollIntervalMs: 10,
    shutdownTimeoutMs: 20,
  };
  const options = configureOptions?.(baseOptions, root) ?? baseOptions;
  const session = createGenesDevelopmentSessionWithDependencies(
    options,
    dependencies,
  );
  const events: DevelopmentEvent<TestDiagnostic>[] = [];
  session.subscribe((event) => events.push(event));
  return {
    root,
    source,
    compiler,
    watches,
    events,
    session,
    rejectNextValidation(diagnostic): void {
      validation.push({ ok: false, diagnostic });
    },
  };
}

function currentWatch(harness: Harness): FakeWatch<unknown> {
  const watch = harness.watches.at(-1);
  assert.notEqual(watch, undefined);
  return watch!;
}

function eventKinds(harness: Harness): string[] {
  return harness.events.map((event) => event.event.kind);
}

/** Publishes normally, but gives publication `number` this fault injector. */
function failingPublication(
  number: number,
  faultInjector: (checkpoint: ArtifactCheckpoint) => void,
): typeof publishArtifacts {
  let publications = 0;
  return async (options) => {
    publications += 1;
    return await publishArtifacts(
      publications === number ? { ...options, faultInjector } : options,
    );
  };
}

/** The private folder with the lock, journal and backups of a fixture. */
function controlFolder(root: string, name: string): string {
  const layout = resolveSessionLayout(
    root,
    `fixture-${name}`,
    "src-gen/index.ts",
    ".genes/dev",
  );
  return path.join(layout.projectRoot, layout.transactionRelative);
}

/**
 * Publishes value 1, then value 2 with a fault, then value 3. `second` is the
 * state after the fault. The third publication must leave no private files.
 */
async function publishTwiceMore(
  harness: Harness,
  name: string,
  second: "ready" | "degraded",
  repair: () => void = () => undefined,
): Promise<void> {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    { content: "export const value = 2;\n" },
    { content: "export const value = 3;\n" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, second, name);
  const accepted = second === "ready" ? 2 : 1;
  assert.equal(harness.session.inspect().accepted?.generation, accepted, name);
  assert.equal(
    readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
    "export const value = 2;\n",
    name,
  );
  repair();
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "ready", name);
  assert.equal(harness.session.inspect().accepted?.generation, accepted + 1, name);
  assert.equal(
    readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
    "export const value = 3;\n",
    name,
  );
  assert.deepEqual(readdirSync(controlFolder(harness.root, name)), [], name);
}

function currentState(harness: Harness): DevelopmentSession<TestDiagnostic>["state"] {
  return harness.session.state;
}

async function withHarness(
  name: string,
  run: (harness: Harness) => Promise<void>,
  configure?: (
    dependencies: SessionDependencies<TestDiagnostic>,
    root: string,
  ) => SessionDependencies<TestDiagnostic>,
  configureOptions?: (
    options: GenesDevelopmentOptions<TestDiagnostic>,
    root: string,
  ) => GenesDevelopmentOptions<TestDiagnostic>,
): Promise<void> {
  const harness = makeHarness(name, configure, configureOptions);
  try {
    await run(harness);
  } finally {
    await harness.session.close();
    rmSync(harness.root, { recursive: true, force: true });
  }
}

await withHarness("initial", async (harness) => {
  harness.compiler.steps.push({ content: "export const value = 1;\n" });
  assert.throws(
    () =>
      harness.session.invalidate({
        path: "src/Main.hx",
        impact: { rebuild: true },
      }),
    /has not started/u,
  );
  const firstStart = harness.session.start();
  const secondStart = harness.session.start();
  assert.equal(firstStart, secondStart, "concurrent start calls share one barrier");
  await firstStart;
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "ready");
  assert.equal((await harness.session.firstAccepted).generation, 1);
  assert.equal(
    readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
    "export const value = 1;\n",
  );
  assert.deepEqual(eventKinds(harness), [
    "state",
    "build-started",
    "candidate-generated",
    "state",
    "generation-accepted",
  ]);
});

await withHarness(
  "existing-host-generation",
  async (harness) => {
    harness.compiler.steps.push(
      { fail: "fixture first build is broken" },
      { content: "export const current = true;\n" },
    );
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(
      harness.session.state.kind,
      "degraded",
      `the exact imported generation must remain available after a broken first build: ${JSON.stringify(harness.events)}`,
    );
    const imported = await harness.session.firstAccepted;
    assert.equal(imported.generation, 1);
    assert.equal(imported.compilerMode, "external");
    assert.equal(
      readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
      "export const legacy = true;\n",
    );

    harness.session.invalidate({
      path: "src/Main.hx",
      impact: { rebuild: true },
    });
    await harness.session.waitForIdle();
    const recovered = currentState(harness);
    assert.equal(recovered.kind, "ready");
    assert.equal(
      recovered.kind === "ready"
        ? recovered.accepted.generation
        : 0,
      2,
    );
    assert.equal(
      readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
      "export const current = true;\n",
    );

    await harness.session.close();
    const restarted = makeHarness(
      "existing-host-generation",
      undefined,
      (options, root) => ({
        ...options,
        existingGeneration: {},
        validate: async () => ({
          ok: true,
          artifacts: [
            {
              path: "app/page.ts",
              content: readFileSync(path.join(root, "app/page.ts")),
            },
          ],
        }),
      }),
      harness.root,
    );
    try {
      restarted.compiler.steps.push({ fail: "fixture restart build is broken" });
      await restarted.session.start();
      await restarted.session.waitForIdle();
      const resumed = await restarted.session.firstAccepted;
      assert.equal(resumed.generation, 2);
      assert.equal(resumed.compilerMode, "external");
      assert.equal(currentState(restarted).kind, "degraded");
    } finally {
      await restarted.session.close();
    }

    const restartValidationStarted = deferred<void>();
    const releaseRestartValidation = deferred<void>();
    const changedRestart = makeHarness(
      "existing-host-generation",
      undefined,
      (options, root) => ({
        ...options,
        existingGeneration: {},
        validate: async () => {
          restartValidationStarted.resolve();
          await releaseRestartValidation.promise;
          return {
            ok: true,
            artifacts: [
              {
                path: "app/page.ts",
                content: readFileSync(path.join(root, "app/page.ts")),
              },
            ],
          };
        },
      }),
      harness.root,
    );
    try {
      const start = changedRestart.session.start();
      await restartValidationStarted.promise;
      writeFileSync(
        path.join(harness.root, "src-gen/index.ts"),
        "export const changedDuringValidation = true;\n",
        "utf8",
      );
      releaseRestartValidation.resolve();
      await start;
      await assert.rejects(
        changedRestart.session.firstAccepted,
        /fatal session failure/u,
      );
      const failed = changedRestart.events.find(
        (record) => record.event.kind === "failed",
      );
      assert.match(JSON.stringify(failed), /changed while the host checked it/u);
    } finally {
      await changedRestart.session.close();
    }
  },
  undefined,
  (options, root) => {
    const seeded = seedExistingHostGeneration(
      root,
      "fixture-existing-host-generation",
    );
    return {
      ...options,
      existingGeneration: {
        import: seeded.import,
      },
      validate: async () => ({
        ok: true,
        artifacts: [
          {
            path: "app/page.ts",
            content: seeded.adapterBytes,
          },
        ],
      }),
    };
  },
);

for (const checkpoint of [
  "after-journal-prepared",
  "after-publish:commit-marker",
] as const) {
  let adapterPath = "";
  let adapterBytes: Uint8Array = new Uint8Array();
  const fixtureName = `existing-generation-import-${checkpoint}`;
  await withHarness(
    fixtureName,
    async (harness) => {
      await harness.session.start();
      await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
      assert.equal(
        readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
        "export const legacy = true;\n",
        `a stopped handoff at ${checkpoint} must preserve the old Genes output`,
      );
      assert.deepEqual(
        readFileSync(adapterPath),
        adapterBytes,
        `a stopped handoff at ${checkpoint} must preserve the old framework file`,
      );
      const layout = resolveSessionLayout(
        harness.root,
        `fixture-${fixtureName}`,
        "src-gen/index.ts",
        ".genes/dev",
      );
      assert.equal(
        readPublishedMarker(layout).manifestDigest,
        null,
        `a stopped handoff at ${checkpoint} must not leave a false acceptance record`,
      );
    },
    (dependencies) => ({
      ...dependencies,
      publish: async (options) =>
        await publishArtifacts({
          ...options,
          faultInjector: (current) => {
            if (current === checkpoint) {
              throw new Error(`stop existing-generation import at ${checkpoint}`);
            }
          },
        }),
    }),
    (options, root) => {
      const seeded = seedExistingHostGeneration(root, `fixture-${fixtureName}`);
      adapterPath = seeded.adapterPath;
      adapterBytes = seeded.adapterBytes;
      return {
        ...options,
        existingGeneration: { import: seeded.import },
        validate: async () => ({
          ok: true,
          artifacts: [{ path: "app/page.ts", content: adapterBytes }],
        }),
      };
    },
  );
}

for (const fixture of [
  {
    name: "missing-file",
    change(adapterPath: string, _root: string): void {
      rmSync(adapterPath);
    },
    expected: /existing generation file changed/u,
  },
  {
    name: "changed-mode",
    change(adapterPath: string, _root: string): void {
      chmodSync(adapterPath, 0o755);
    },
    expected: /existing generation file changed/u,
  },
  {
    name: "changed-file",
    change(adapterPath: string, _root: string): void {
      writeFileSync(adapterPath, "user-owned replacement\n", "utf8");
    },
    expected: /existing generation file changed/u,
  },
  {
    name: "symbolic-link",
    change(adapterPath: string, root: string): void {
      const target = path.join(root, "adapter-target.ts");
      writeFileSync(target, "export const target = true;\n", "utf8");
      rmSync(adapterPath);
      symlinkSync(target, adapterPath);
    },
    expected: /symlink-traversal/u,
  },
] as const) {
  let adapterPath = "";
  let liveBytes: Uint8Array = new Uint8Array();
  await withHarness(
    `existing-generation-${fixture.name}`,
    async (harness) => {
      fixture.change(adapterPath, harness.root);
      await harness.session.start();
      await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
      assert.equal(currentState(harness).kind, "blocked");
      assert.equal(
        readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
        "export const legacy = true;\n",
      );
      const failed = harness.events.find((event) => event.event.kind === "failed");
      assert.match(JSON.stringify(failed), fixture.expected);
      if (fixture.name === "changed-file") {
        assert.equal(
          readFileSync(adapterPath, "utf8"),
          "user-owned replacement\n",
          "a rejected import must not restore or overwrite changed live bytes",
        );
      }
    },
    undefined,
    (options, root) => {
      const seeded = seedExistingHostGeneration(
        root,
        `fixture-existing-generation-${fixture.name}`,
      );
      adapterPath = seeded.adapterPath;
      liveBytes = seeded.adapterBytes;
      return {
        ...options,
        existingGeneration: { import: seeded.import },
        validate: async () => ({
          ok: true,
          artifacts: [{ path: "app/page.ts", content: liveBytes }],
        }),
      };
    },
  );
}

await withHarness(
  "existing-generation-changed-genes-file",
  async (harness) => {
    writeFileSync(
      path.join(harness.root, "src-gen/index.ts"),
      "export const userEdit = true;\n",
      "utf8",
    );
    await harness.session.start();
    await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
    const failed = harness.events.find((event) => event.event.kind === "failed");
    assert.match(JSON.stringify(failed), /existing Genes output changed/u);
    assert.equal(
      readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
      "export const userEdit = true;\n",
      "a rejected handoff must not overwrite the edited compiler output",
    );
  },
  undefined,
  (options, root) => {
    const seeded = seedExistingHostGeneration(
      root,
      "fixture-existing-generation-changed-genes-file",
    );
    return {
      ...options,
      existingGeneration: { import: seeded.import },
      validate: async () => ({
        ok: true,
        artifacts: [{ path: "app/page.ts", content: seeded.adapterBytes }],
      }),
    };
  },
);

await withHarness(
  "existing-generation-accepted-callback-can-invalidate",
  async (harness) => {
    let callbackError: Error | null = null;
    let observed = false;
    harness.session.subscribe((record) => {
      if (record.event.kind !== "generation-accepted" || observed) return;
      observed = true;
      try {
        harness.session.invalidate({
          path: "src/Main.hx",
          impact: { rebuild: true },
        });
      } catch (error) {
        callbackError = error instanceof Error ? error : new Error("unknown callback error");
      }
    });
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(observed, true);
    assert.equal(callbackError, null);
  },
  undefined,
  (options, root) => {
    const seeded = seedExistingHostGeneration(
      root,
      "fixture-existing-generation-accepted-callback-can-invalidate",
    );
    return {
      ...options,
      existingGeneration: { import: seeded.import },
      validate: async () => ({
        ok: true,
        artifacts: [{ path: "app/page.ts", content: seeded.adapterBytes }],
      }),
    };
  },
);

await withHarness(
  "existing-generation-ready-callback-can-close",
  async (harness) => {
    let observed = false;
    harness.session.subscribe((record) => {
      if (
        record.event.kind !== "state" ||
        record.event.state.kind !== "ready" ||
        observed
      ) {
        return;
      }
      observed = true;
      void harness.session.close();
    });
    await harness.session.start();
    await harness.session.close();
    await assert.rejects(
      harness.session.firstAccepted,
      /closed before its first admission/u,
    );
    assert.equal(observed, true);
    assert.equal(
      harness.events.some((record) => record.event.kind === "generation-accepted"),
      false,
      "closing from ready must stop the later acceptance notification",
    );
  },
  undefined,
  (options, root) => {
    const seeded = seedExistingHostGeneration(
      root,
      "fixture-existing-generation-ready-callback-can-close",
    );
    return {
      ...options,
      existingGeneration: { import: seeded.import },
      validate: async () => ({
        ok: true,
        artifacts: [{ path: "app/page.ts", content: seeded.adapterBytes }],
      }),
    };
  },
);

await withHarness(
  "existing-generation-accepted-callback-can-close",
  async (harness) => {
    let observed = false;
    harness.session.subscribe((record) => {
      if (record.event.kind !== "generation-accepted" || observed) return;
      observed = true;
      void harness.session.close();
    });
    await harness.session.start();
    await harness.session.close();
    await assert.rejects(
      harness.session.firstAccepted,
      /closed before its first admission/u,
    );
    assert.equal(observed, true);
  },
  undefined,
  (options, root) => {
    const seeded = seedExistingHostGeneration(
      root,
      "fixture-existing-generation-accepted-callback-can-close",
    );
    return {
      ...options,
      existingGeneration: { import: seeded.import },
      validate: async () => ({
        ok: true,
        artifacts: [{ path: "app/page.ts", content: seeded.adapterBytes }],
      }),
    };
  },
);

await withHarness(
  "existing-generation-validator-diagnostic",
  async (harness) => {
    await harness.session.start();
    await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
    const failed = harness.events.find((record) => record.event.kind === "failed");
    assert.match(JSON.stringify(failed), /HOST-FIXTURE-REJECTED/u);
    assert.match(JSON.stringify(failed), /framework adapter did not match/u);
  },
  undefined,
  (options, root) => {
    const seeded = seedExistingHostGeneration(
      root,
      "fixture-existing-generation-validator-diagnostic",
    );
    return {
      ...options,
      existingGeneration: { import: seeded.import },
      validate: async () => ({
        ok: false,
        diagnostic: {
          code: "HOST-FIXTURE-REJECTED",
          message: "framework adapter did not match",
        },
      }),
    };
  },
);

{
  const validationStarted = deferred<void>();
  const releaseValidation = deferred<void>();
  await withHarness(
    "existing-generation-close-during-validation",
    async (harness) => {
      const start = harness.session.start();
      await validationStarted.promise;
      const close = harness.session.close();
      releaseValidation.resolve();
      await Promise.all([start, close]);
      await assert.rejects(
        harness.session.firstAccepted,
        /closed before its first admission/u,
      );
      const layout = resolveSessionLayout(
        harness.root,
        "fixture-existing-generation-close-during-validation",
        "src-gen/index.ts",
        ".genes/dev",
      );
      assert.equal(
        readPublishedMarker(layout).manifestDigest,
        null,
        "shutdown during validation must not publish a handoff marker",
      );
    },
    undefined,
    (options, root) => {
      const seeded = seedExistingHostGeneration(
        root,
        "fixture-existing-generation-close-during-validation",
      );
      return {
        ...options,
        existingGeneration: { import: seeded.import },
        validate: async () => {
          validationStarted.resolve();
          await releaseValidation.promise;
          return {
            ok: true,
            artifacts: [{ path: "app/page.ts", content: seeded.adapterBytes }],
          };
        },
      };
    },
  );
}

{
  const validationStarted = deferred<void>();
  const releaseValidation = deferred<void>();
  await withHarness(
    "existing-generation-input-change-during-validation",
    async (harness) => {
      const start = harness.session.start();
      await validationStarted.promise;
      writeFileSync(harness.source, "class Main { static final changed = true; }\n");
      currentWatch(harness).change(harness.source);
      releaseValidation.resolve();
      await start;
      await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
      const failed = harness.events.find((record) => record.event.kind === "failed");
      assert.equal(
        failed?.event.kind === "failed" ? failed.event.failure.phase : null,
        "validate",
      );
      assert.match(JSON.stringify(failed), /authored inputs changed/u);
      const layout = resolveSessionLayout(
        harness.root,
        "fixture-existing-generation-input-change-during-validation",
        "src-gen/index.ts",
        ".genes/dev",
      );
      assert.equal(readPublishedMarker(layout).manifestDigest, null);
    },
    undefined,
    (options, root) => {
      const seeded = seedExistingHostGeneration(
        root,
        "fixture-existing-generation-input-change-during-validation",
      );
      return {
        ...options,
        existingGeneration: { import: seeded.import },
        validate: async () => {
          validationStarted.resolve();
          await releaseValidation.promise;
          return {
            ok: true,
            artifacts: [{ path: "app/page.ts", content: seeded.adapterBytes }],
          };
        },
      };
    },
  );
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-supplemental-parent-link-")),
  );
  try {
    const layout = resolveSessionLayout(
      root,
      "fixture-supplemental-parent-link",
      "src-gen/index.ts",
      ".genes/dev",
    );
    const realParent = path.join(root, "real-app");
    mkdirSync(realParent, { recursive: true });
    const bytes = Buffer.from("export const page = true;\n", "utf8");
    const realFile = path.join(realParent, "page.ts");
    writeFileSync(realFile, bytes);
    symlinkSync(realParent, path.join(root, "app"));
    assert.throws(
      () => readLiveSupplementalFile(layout, {
        path: "app/page.ts",
        sha256: sha256Bytes(bytes),
        sizeBytes: bytes.byteLength,
        mode: statSync(realFile).mode & 0o777,
      }),
      /symlink-traversal/u,
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

await withHarness(
  "existing-generation-validator-mismatch",
  async (harness) => {
    await harness.session.start();
    await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
    assert.equal(currentState(harness).kind, "blocked");
    assert.equal(
      readFileSync(path.join(harness.root, "app/page.ts"), "utf8"),
      "export { value } from \"../src-gen/index.js\";\n",
    );
  },
  undefined,
  (options, root) => {
    const seeded = seedExistingHostGeneration(
      root,
      "fixture-existing-generation-validator-mismatch",
    );
    return {
      ...options,
      existingGeneration: { import: seeded.import },
      validate: async () => ({
        ok: true,
        artifacts: [
          { path: "app/page.ts", content: "different validator bytes\n" },
        ],
      }),
    };
  },
);

await withHarness(
  "existing-generation-missing-claim",
  async (harness) => {
    await harness.session.start();
    await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
    const failed = harness.events.find((event) => event.event.kind === "failed");
    assert.match(JSON.stringify(failed), /provide an exact import claim/u);
  },
  undefined,
  (options, root) => {
    seedExistingHostGeneration(
      root,
      "fixture-existing-generation-missing-claim",
    );
    return { ...options, existingGeneration: {} };
  },
);

await withHarness(
  "existing-generation-overlaps-genes-output",
  async (harness) => {
    await harness.session.start();
    await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
    const failed = harness.events.find((event) => event.event.kind === "failed");
    assert.match(JSON.stringify(failed), /overlaps session-owned paths/u);
    assert.equal(
      readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
      "export const legacy = true;\n",
      "a rejected claim must leave the old Genes output unchanged",
    );
  },
  undefined,
  (options, root) => {
    const seeded = seedExistingHostGeneration(
      root,
      "fixture-existing-generation-overlaps-genes-output",
    );
    const outputPath = path.join(root, "src-gen/host.ts");
    const outputBytes = Buffer.from("export const host = true;\n", "utf8");
    writeFileSync(outputPath, outputBytes);
    return {
      ...options,
      existingGeneration: {
        import: {
          genesFiles: seeded.import.genesFiles,
          supplementalFiles: [
            {
              path: "src-gen/host.ts",
              sha256: sha256Bytes(outputBytes),
              sizeBytes: outputBytes.byteLength,
              mode: statSync(outputPath).mode & 0o777,
            },
          ],
        },
      },
    };
  },
);

assert.throws(
  () =>
    snapshotExistingGenerationPolicy({
      import: {
        genesFiles: [],
        supplementalFiles: [
          { path: "App/page.ts", sha256: "b".repeat(64), sizeBytes: 1, mode: 0o644 },
          { path: "app/page.ts", sha256: "c".repeat(64), sizeBytes: 1, mode: 0o644 },
        ],
      },
    }),
  /paths collide on a portable filesystem/u,
);

{
  const mutable = [
    { id: "second.plan", maxBytes: 64 },
    { id: "first.plan", maxBytes: 64 },
  ];
  let staleRead: (() => Uint8Array) | null = null;
  await withHarness(
    "compiler-data-two-slots",
    async (harness) => {
      mutable[0]!.maxBytes = 1;
      mutable.push({ id: "late.plan", maxBytes: 64 });
      harness.compiler.steps.push({
        compilerData: {
          "first.plan": "{\"value\":1}\n",
          "second.plan": "second\n",
        },
      });
      await harness.session.start();
      await harness.session.waitForIdle();
      assert.equal(
        harness.session.state.kind,
        "ready",
        JSON.stringify(harness.events),
      );
      assert.equal(
        readFileSync(path.join(harness.root, "plans/first.json"), "utf8"),
        "{\"value\":1}\n",
      );
      assert.throws(
        () => staleRead?.(),
        /no longer available after validation/u,
      );
    },
    undefined,
    (options) => ({
      ...options,
      compilerData: mutable,
      validate: async (tree) => {
        assert.deepEqual(
          tree.compilerData.map((file) => file.id),
          ["first.plan", "second.plan"],
        );
        const first = tree.compilerData[0]!;
        assert.equal(
          first.digest,
          sha256Bytes(Buffer.from("{\"value\":1}\n")),
        );
        assert.equal(first.sizeBytes, Buffer.byteLength("{\"value\":1}\n"));
        const copy = first.readBytes();
        assert.equal(Buffer.from(copy).toString("utf8"), "{\"value\":1}\n");
        copy.fill(0);
        assert.equal(
          Buffer.from(first.readBytes()).toString("utf8"),
          "{\"value\":1}\n",
        );
        staleRead = first.readBytes;
        return {
          ok: true,
          artifacts: [
            {
              path: "plans/first.json",
              content: first.readBytes(),
            },
          ],
        };
      },
    }),
  );
}

assert.throws(
  () =>
    snapshotCompilerDataDeclarations([
      { id: "same", maxBytes: 1 },
      { id: "same", maxBytes: 1 },
    ]),
  /duplicate id: same/u,
);
assert.throws(
  () => snapshotCompilerDataDeclarations([{ id: "Not Portable", maxBytes: 1 }]),
  /must match/u,
);
assert.throws(
  () => snapshotCompilerDataDeclarations([{ id: "plan", maxBytes: 0 }]),
  /positive safe integer/u,
);
assert.throws(
  () =>
    snapshotCompilerDataDeclarations(
      Array.from({ length: 65 }, (_, index) => ({
        id: `plan-${index}`,
        maxBytes: 1,
      })),
    ),
  /at most 64 declarations/u,
);
assert.throws(
  () =>
    snapshotCompilerDataDeclarations([
      { id: "plan-a", maxBytes: 8 * 1024 * 1024 },
      { id: "plan-b", maxBytes: 8 * 1024 * 1024 },
      { id: "plan-c", maxBytes: 1 },
    ]),
  /total maxBytes must not exceed/u,
);

for (const fixture of [
  {
    name: "missing",
    step: {},
    message: /compiler data plan is missing/u,
  },
  {
    name: "unexpected",
    step: {
      compilerData: { plan: "ok" },
      afterCompilerData: (slots: readonly FakeCompilerDataSlot[]) => {
        writeFileSync(path.join(path.dirname(slots[0]!.path), "extra.data"), "x");
      },
    },
    message: /contains an unexpected slot/u,
  },
  {
    name: "oversize",
    step: { compilerData: { plan: "toolong" } },
    message: /exceeds its byte limit/u,
  },
  {
    name: "symbolic-link",
    step: {
      afterCompilerData: (slots: readonly FakeCompilerDataSlot[]) => {
        const slot = slots[0]!;
        const target = path.join(path.dirname(path.dirname(slot.path)), "haxe-target", "plan-target");
        writeFileSync(target, "linked", "utf8");
        symlinkSync(target, slot.path);
      },
    },
    message: /must be one real file/u,
  },
  {
    name: "hard-link",
    step: {
      afterCompilerData: (slots: readonly FakeCompilerDataSlot[]) => {
        const slot = slots[0]!;
        const target = path.join(path.dirname(path.dirname(slot.path)), "haxe-target", "plan-target");
        writeFileSync(target, "linked", "utf8");
        linkSync(target, slot.path);
      },
    },
    message: /must be one real file/u,
  },
] as const) {
  let validations = 0;
  await withHarness(
    `compiler-data-${fixture.name}`,
    async (harness) => {
      harness.compiler.steps.push(fixture.step);
      await harness.session.start();
      await harness.session.waitForIdle();
      assert.equal(harness.session.state.kind, "blocked");
      assert.equal(validations, 0);
      assert.equal(eventKinds(harness).includes("candidate-generated"), false);
      const failed = harness.events.find((event) => event.event.kind === "failed");
      assert.notEqual(failed, undefined);
      assert.match(JSON.stringify(failed), fixture.message);
      assert.doesNotMatch(JSON.stringify(failed), /genes-session-/u);
    },
    undefined,
    (options) => ({
      ...options,
      compilerData: [
        { id: "plan", maxBytes: fixture.name === "oversize" ? 2 : 64 },
      ],
      validate: async () => {
        validations += 1;
        return { ok: true };
      },
    }),
  );
}

await withHarness("legacy-entry-state-upgrade", async (harness) => {
  const layout = resolveSessionLayout(
    harness.root,
    "fixture-legacy-entry-state-upgrade",
    "src-gen/index.ts",
    ".genes/dev",
  );
  const legacy = seedOwnedOutput(layout, "export const legacy = true;\n");
  writeLegacyMarker(layout, legacy.manifestDigest);
  harness.compiler.steps.push({ content: "export const current = true;\n" });

  await harness.session.start();
  await harness.session.waitForIdle();

  assert.equal(harness.session.state.kind, "ready");
  assert.equal(
    readFileSync(layout.publicOutputFile, "utf8"),
    "export const current = true;\n",
  );
  assert.equal(
    existsSync(
      path.join(
        harness.root,
        ...layout.generationMarkerRelative.split("/"),
      ),
    ),
    true,
    "the first accepted upgrade must establish the new root-scoped marker",
  );
  const legacyMarker = JSON.parse(
    readFileSync(
      path.join(
        harness.root,
        ...layout.legacyGenerationMarkerRelative.split("/"),
      ),
      "utf8",
    ),
  ) as Record<string, unknown>;
  assert.equal(
    legacyMarker.protocol,
    "genes.tooling.development-session-legacy-fence.v1",
    "the old entry marker becomes a permanent one-way migration fence",
  );
  assert.equal(
    existsSync(
      path.join(
        harness.root,
        ...layout.authorityMigrationReceiptRelative.split("/"),
      ),
    ),
    true,
    "the migration keeps durable evidence for later restarts",
  );
});

for (const checkpoint of [
  "after-receipt",
  "after-fence",
  "after-owner",
  "after-root-marker",
] as const) {
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), `genes-session-upgrade-${checkpoint}-`)),
  );
  try {
    const layout = resolveSessionLayout(
      root,
      `fixture-upgrade-${checkpoint}`,
      "src-gen/index.ts",
      ".genes/dev",
    );
    const legacy = seedOwnedOutput(layout, "export const legacy = true;\n");
    writeLegacyMarker(layout, legacy.manifestDigest);

    const interruptedLock = acquireSessionLock(layout);
    try {
      await assert.rejects(
        () =>
          establishSessionAuthority(layout, {
            publish: publishArtifacts,
            recover: recoverArtifacts,
            faultInjector: (current) => {
              if (current === checkpoint) {
                throw new Error(`stop after ${checkpoint}`);
              }
            },
          }),
        new RegExp(`stop after ${checkpoint}`, "u"),
      );
    } finally {
      interruptedLock.release();
    }
    assert.equal(
      readFileSync(layout.publicOutputFile, "utf8"),
      "export const legacy = true;\n",
      "an interrupted authority upgrade must preserve the accepted output",
    );

    const restartLock = acquireSessionLock(layout);
    try {
      await establishSessionAuthority(layout, {
        publish: publishArtifacts,
        recover: recoverArtifacts,
      });
    } finally {
      restartLock.release();
    }
    assert.equal(
      readPublishedMarker(layout).manifestDigest,
      legacy.manifestDigest,
      "a restart must finish the root-scoped marker without rebuilding output",
    );
    const fencedLegacy = JSON.parse(
      readFileSync(
        path.join(
          root,
          ...layout.legacyGenerationMarkerRelative.split("/"),
        ),
        "utf8",
      ),
    ) as Record<string, unknown>;
    assert.equal(
      fencedLegacy.protocol,
      "genes.tooling.development-session-legacy-fence.v1",
      "the old marker must stop an older writer after the upgrade",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  // This is the exact released entry-authority implementation that PR #138
  // upgrades. Building it in isolation prevents this test from accidentally
  // recreating v1 state with today's helper code.
  const legacyRevision = "33ecc1b4476b7090c56cae82775b8ec8d533b898";
  const repositoryRoot = realpathSync.native(
    path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../.."),
  );
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-origin-main-upgrade-")),
  );
  try {
    const snapshot = path.join(root, "legacy-source");
    const project = path.join(root, "project");
    const archive = path.join(root, "legacy.tar");
    mkdirSync(snapshot);
    mkdirSync(project);
    const archived = spawnSync(
      "git",
      [
        "archive",
        "--format=tar",
        `--output=${archive}`,
        legacyRevision,
        "tooling",
      ],
      { cwd: repositoryRoot, encoding: "utf8" },
    );
    assert.equal(archived.status, 0, archived.stderr);
    const extracted = spawnSync("tar", ["-xf", archive, "-C", snapshot], {
      encoding: "utf8",
    });
    assert.equal(extracted.status, 0, extracted.stderr);
    symlinkSync(
      path.join(repositoryRoot, "node_modules"),
      path.join(snapshot, "node_modules"),
      process.platform === "win32" ? "junction" : "dir",
    );
    const compiled = spawnSync(
      "npm",
      ["exec", "--no", "--", "tsc6", "-p", "tooling/tsconfig.json"],
      { cwd: snapshot, encoding: "utf8" },
    );
    assert.equal(
      compiled.status,
      0,
      `released tooling fixture did not compile: ${compiled.stdout}\n${compiled.stderr}`,
    );

    mkdirSync(path.join(project, "src"));
    writeFileSync(path.join(project, "src/Main.hx"), "class Main {}\n", "utf8");
    writeFileSync(path.join(project, "build.hxml"), "-cp src\n-main Main\n", "utf8");
    const legacyFixture = path.join(
      snapshot,
      "tooling/dist/session-crash-fixture.js",
    );
    const legacyCrash = spawnSync(process.execPath, [legacyFixture], {
      cwd: project,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: project,
        GENES_SESSION_CRASH_STATE: ".genes/legacy-state",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const releasedV1 = true;\n",
        GENES_SESSION_CRASH_AT: "after-publish:commit-marker",
      },
      encoding: "utf8",
    });
    assert.equal(
      legacyCrash.status,
      73,
      `released tooling fixture did not stop at its real commit boundary: ${legacyCrash.stderr}`,
    );

    const currentFixture = path.join(
      path.dirname(fileURLToPath(import.meta.url)),
      "session-crash-fixture.js",
    );
    const upgraded = spawnSync(process.execPath, [currentFixture], {
      cwd: project,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: project,
        GENES_SESSION_CRASH_STATE: ".genes/current-state",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const upgradedV2 = true;\n",
      },
      encoding: "utf8",
    });
    assert.equal(
      upgraded.status,
      0,
      `current tooling could not recover released v1 state: ${upgraded.stderr}`,
    );
    assert.equal(
      readFileSync(path.join(project, "src-gen/index.ts"), "utf8"),
      "export const upgradedV2 = true;\n",
    );
    const layout = resolveSessionLayout(
      project,
      "fixture-alternate-state-recovery",
      "src-gen/index.ts",
      ".genes/current-state",
    );
    const fence = JSON.parse(
      readFileSync(
        path.join(project, ...layout.legacyGenerationMarkerRelative.split("/")),
        "utf8",
      ),
    ) as Record<string, unknown>;
    assert.equal(
      fence.protocol,
      "genes.tooling.development-session-legacy-fence.v1",
      "the exact released marker becomes the permanent migration fence",
    );
    const downgrade = spawnSync(process.execPath, [legacyFixture], {
      cwd: project,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: project,
        GENES_SESSION_CRASH_STATE: ".genes/downgrade-state",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const downgradedV1 = true;\n",
      },
      encoding: "utf8",
    });
    assert.notEqual(
      downgrade.status,
      0,
      "the permanent fence must stop the released v1 client for the migrated entry",
    );
    assert.equal(
      readFileSync(path.join(project, "src-gen/index.ts"), "utf8"),
      "export const upgradedV2 = true;\n",
      "a rejected downgrade must not change the public output",
    );
    const laterRestart = spawnSync(process.execPath, [currentFixture], {
      cwd: project,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: project,
        GENES_SESSION_CRASH_STATE: ".genes/later-state",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const laterV2 = true;\n",
      },
      encoding: "utf8",
    });
    assert.equal(
      laterRestart.status,
      0,
      `a later v2 generation must not be compared with the historical v1 receipt: ${laterRestart.stderr}`,
    );
    assert.equal(
      readFileSync(path.join(project, "src-gen/index.ts"), "utf8"),
      "export const laterV2 = true;\n",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-legacy-translation-")),
  );
  try {
    const layout = resolveSessionLayout(
      root,
      "fixture-legacy-translation",
      "src-gen/index.ts",
      ".genes/state",
    );
    const legacy = seedOwnedOutput(layout, "export const legacy = true;\n");
    writeLegacyMarker(layout, legacy.manifestDigest);
    const lock = acquireSessionLock(layout);
    try {
      await establishSessionAuthority(layout, {
        publish: publishArtifacts,
        recover: recoverArtifacts,
      });
      const translated = JSON.parse(
        readFileSync(
          path.join(root, ...layout.generationMarkerRelative.split("/")),
          "utf8",
        ),
      ) as Record<string, unknown>;
      assert.deepEqual(
        {
          sessionNonce: translated.sessionNonce,
          generation: translated.generation,
          revision: translated.revision,
          acceptedAt: translated.acceptedAt,
          manifestDigest: translated.manifestDigest,
        },
        {
          sessionNonce: "legacy-session",
          generation: 1,
          revision: 1,
          acceptedAt: 1,
          manifestDigest: legacy.manifestDigest,
        },
        "translation preserves every accepted-generation fact from v1",
      );
    } finally {
      lock.release();
    }
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-legacy-conflict-")),
  );
  try {
    const selected = resolveSessionLayout(
      root,
      "fixture-legacy-conflict",
      "src-gen/index.ts",
      ".genes/state-a",
    );
    const conflicting = resolveSessionLayout(
      root,
      "fixture-legacy-conflict",
      "src-gen/other.ts",
      ".genes/state-b",
    );
    writeLegacyMarker(conflicting, "a".repeat(64));
    const lock = acquireSessionLock(selected);
    try {
      await assert.rejects(
        () =>
          establishSessionAuthority(selected, {
            publish: publishArtifacts,
            recover: recoverArtifacts,
          }),
        /contradictory legacy entry authorities/u,
      );
    } finally {
      lock.release();
    }
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-legacy-authentication-")),
  );
  try {
    const layout = resolveSessionLayout(
      root,
      "fixture-legacy-authentication",
      "src-gen/index.ts",
      ".genes/state",
    );
    seedOwnedOutput(layout, "export const accepted = true;\n");
    writeLegacyMarker(layout, "a".repeat(64));
    const lock = acquireSessionLock(layout);
    try {
      await assert.rejects(
        () =>
          establishSessionAuthority(layout, {
            publish: publishArtifacts,
            recover: recoverArtifacts,
          }),
        /does not match the live Genes ownership manifest/u,
        "migration must authenticate the old marker against the live generated tree",
      );
    } finally {
      lock.release();
    }
    assert.equal(
      readFileSync(layout.publicOutputFile, "utf8"),
      "export const accepted = true;\n",
      "an unauthenticated old marker must not change the public output",
    );
    assert.equal(
      existsSync(
        path.join(root, ...layout.authorityMigrationReceiptRelative.split("/")),
      ),
      false,
      "an unauthenticated old marker must not create migration authority",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

for (const corruption of ["receipt", "fence"] as const) {
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), `genes-session-migration-${corruption}-`)),
  );
  try {
    const layout = resolveSessionLayout(
      root,
      `fixture-migration-${corruption}`,
      "src-gen/index.ts",
      ".genes/state",
    );
    const legacy = seedOwnedOutput(layout, "export const accepted = true;\n");
    writeLegacyMarker(layout, legacy.manifestDigest);
    const interrupted = acquireSessionLock(layout);
    try {
      await assert.rejects(
        () =>
          establishSessionAuthority(layout, {
            publish: publishArtifacts,
            recover: recoverArtifacts,
            faultInjector: (checkpoint) => {
              if (checkpoint === `after-${corruption}`) {
                throw new Error(`stop after ${corruption}`);
              }
            },
          }),
        new RegExp(`stop after ${corruption}`, "u"),
      );
    } finally {
      interrupted.release();
    }

    const corruptedRelative =
      corruption === "receipt"
        ? layout.authorityMigrationReceiptRelative
        : layout.legacyGenerationMarkerRelative;
    writeFileSync(
      path.join(root, ...corruptedRelative.split("/")),
      "not canonical migration evidence\n",
      "utf8",
    );

    const restart = acquireSessionLock(layout);
    try {
      await assert.rejects(
        () =>
          establishSessionAuthority(layout, {
            publish: publishArtifacts,
            recover: recoverArtifacts,
          }),
        /migration receipt is not valid JSON|control namespace cannot be audited/u,
        `a corrupt ${corruption} must stop migration`,
      );
    } finally {
      restart.release();
    }
    assert.equal(
      readFileSync(layout.publicOutputFile, "utf8"),
      "export const accepted = true;\n",
      `a corrupt ${corruption} must preserve the accepted output`,
    );
    assert.equal(
      existsSync(path.join(root, ...layout.generationMarkerRelative.split("/"))),
      false,
      `a corrupt ${corruption} must not create root publication authority`,
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const recoveryRoots: string[] = [];
  await withHarness(
    "legacy-entry-recovery-scan",
    async (harness) => {
      await harness.session.start();
      await harness.session.waitForIdle();
      const layout = resolveSessionLayout(
        harness.root,
        "fixture-legacy-entry-recovery-scan",
        "src-gen/index.ts",
        ".genes/dev",
      );
      assert.deepEqual(recoveryRoots, [
        legacyControlPaths(layout).transactions,
        layout.transactionRelative,
      ]);
    },
    (dependencies) => ({
      ...dependencies,
      recover: async (options) => {
        recoveryRoots.push(options.transactionRoot);
        return await recoverArtifacts(options);
      },
    }),
  );
}

await withHarness("validation-repair", async (harness) => {
  harness.rejectNextValidation({ code: "TS", message: "not assignable" });
  harness.compiler.steps.push(
    { content: "export const value: number = 'bad';\n" },
    { content: "export const value = 2;\n" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "blocked");
  assert.equal(existsSync(path.join(harness.root, "src-gen/index.ts")), false);
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "ready");
  assert.equal((await harness.session.firstAccepted).revision, 2);
});

await withHarness("last-good", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    { fail: "Haxe source error" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "degraded");
  assert.equal(
    readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
    "export const value = 1;\n",
  );
});

await withHarness("burst", async (harness) => {
  const hold = deferred<void>();
  harness.compiler.steps.push(
    { content: "export const stale = true;\n", hold },
    { content: "export const latest = true;\n" },
  );
  await harness.session.start();
  await new Promise<void>((resolve) => {
    const unsubscribe = harness.session.subscribe((event) => {
      if (event.event.kind === "build-started") {
        unsubscribe();
        resolve();
      }
    });
  });
  for (let index = 0; index < 20; index += 1) {
    currentWatch(harness).change(harness.source);
  }
  hold.resolve();
  await harness.session.waitForIdle();
  assert.equal(harness.session.inspect().newestRevision, 21);
  assert.equal((await harness.session.firstAccepted).revision, 21);
  assert.equal(
    harness.compiler.modes.length,
    2,
    "20 edits during one active build must collapse into one newest-state follow-up",
  );
  assert.equal(
    harness.events.filter((event) => event.event.kind === "candidate-superseded").length,
    1,
  );
});

await withHarness("no-build-change-during-build", async (harness) => {
  const hold = deferred<void>();
  harness.compiler.steps.push({ content: "export const value = 1;\n", hold });
  const starting = harness.session.start();
  await new Promise<void>((resolve) => {
    const unsubscribe = harness.session.subscribe((event) => {
      if (event.event.kind === "build-started") {
        unsubscribe();
        resolve();
      }
    });
  });
  harness.session.invalidate({
    path: "notes.txt",
    impact: { rebuild: false },
  });
  hold.resolve();
  await starting;
  await harness.session.waitForIdle();
  assert.equal(harness.compiler.calls, 1);
  assert.equal(harness.session.state.kind, "ready");
  assert.equal(harness.session.inspect().accepted?.revision, 1);
  assert.equal(harness.session.inspect().newestRevision, 2);
  assert.equal(
    readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
    "export const value = 1;\n",
  );
});

await withHarness(
  "explicit-invalidation-reserves-external-prefix",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.throws(
      () =>
        harness.session.invalidate({
          path: "@external/config.json",
          impact: { rebuild: false },
        }),
      /reserved for private external-input names/u,
    );
  },
);

await withHarness("read-gate", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    { content: "export const value = 2;\n" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  const lease = await harness.session.acquirePublishedRead();
  currentWatch(harness).change(harness.source);
  await new Promise<void>((resolve) => {
    const unsubscribe = harness.session.subscribe((event) => {
      if (
        event.event.kind === "candidate-generated" &&
        event.event.revision === 2
      ) {
        unsubscribe();
        resolve();
      }
    });
  });
  assert.equal(
    readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
    "export const value = 1;\n",
  );
  lease.release();
  lease.release();
  await harness.session.waitForIdle();
  assert.equal(
    readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
    "export const value = 2;\n",
  );
});

{
  const publicationEntered = deferred<void>();
  const releasePublication = deferred<void>();
  await withHarness(
    "read-generation",
    async (harness) => {
      harness.compiler.steps.push(
        { content: "export const value = 1;\n" },
        { content: "export const value = 2;\n" },
      );
      await harness.session.start();
      await harness.session.waitForIdle();
      currentWatch(harness).change(harness.source);
      await publicationEntered.promise;
      const readAfterPublication = harness.session.acquirePublishedRead();
      releasePublication.resolve();
      const lease = await readAfterPublication;
      assert.equal(
        lease.generation,
        2,
        "a reader queued behind publication must describe the committed generation",
      );
      lease.release();
      await harness.session.waitForIdle();
    },
    (dependencies) => {
      let publications = 0;
      return {
        ...dependencies,
        publish: async (options) => {
          publications += 1;
          if (publications === 2) {
            publicationEntered.resolve();
            await releasePublication.promise;
          }
          return await publishArtifacts(options);
        },
      };
    },
  );
}

await withHarness("unchanged", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    { content: "export const value = 1;\n" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  const accepted = await harness.session.firstAccepted;
  assert.equal(accepted.generation, 1);
  assert.equal(harness.session.inspect().accepted?.generation, 2);
  assert.deepEqual(harness.session.inspect().accepted?.files, {
    created: [],
    updated: [],
    deleted: [],
  });
});

await withHarness("rollback", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    { content: "export const value = 2;\n" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "degraded");
  assert.equal(
    readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
    "export const value = 1;\n",
  );
}, (dependencies) => {
  let publications = 0;
  return {
    ...dependencies,
    publish: async (options) => {
      publications += 1;
      return await publishArtifacts({
        ...options,
        ...(publications === 2
          ? {
              faultInjector: (checkpoint) => {
                if (checkpoint.startsWith("after-publish:src-gen/index.ts")) {
                  throw new Error("injected publication failure");
                }
              },
            }
          : {}),
      });
    },
  };
});

// Each step of the private clean-up can fail after the commit. The new files
// stay, so the session accepts the generation and cleans up before the next one.
for (const step of ["journal", "work-root", "lock"] as const) {
  const name = `clean-up-${step}`;
  await withHarness(name, async (harness) => {
    await publishTwiceMore(harness, name, "ready");
    assert.equal(eventKinds(harness).includes("failed"), false, name);
  }, (dependencies) => ({
    ...dependencies,
    publish: failingPublication(2, (checkpoint) => {
      if (checkpoint === `after-cleanup:${step}`) {
        throw new Error("injected clean-up failure");
      }
    }),
  }));
}

// When the clean-up still fails later, the next build names the problem. The
// build after it succeeds.
await withHarness("clean-up-fails-again", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    { content: "export const value = 2;\n" },
    { content: "export const value = 3;\n" },
    { content: "export const value = 4;\n" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  for (const { value, state, generation } of [
    { value: 2, state: "ready", generation: 2 },
    { value: 2, state: "degraded", generation: 2 },
    { value: 4, state: "ready", generation: 3 },
  ]) {
    currentWatch(harness).change(harness.source);
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, state);
    assert.equal(harness.session.inspect().accepted?.generation, generation);
    assert.equal(
      readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
      `export const value = ${value};\n`,
    );
  }
  const failures = harness.events.flatMap(({ event }) =>
    event.kind === "failed" ? [event.failure] : [],
  );
  assert.equal(failures.length, 1);
  assert.equal(failures[0]!.phase, "publish");
  assert.equal(failures[0]!.recoverable, true);
  assert.match(
    String(failures[0]!.diagnostic.message),
    /filesystem-permission: .*work/u,
  );
}, (dependencies) => {
  let refused = false;
  return {
    ...dependencies,
    publish: failingPublication(2, (checkpoint) => {
      if (checkpoint === "after-cleanup:journal") {
        throw new Error("injected clean-up failure");
      }
    }),
    recover: async (options) => {
      const work = `${options.transactionRoot}/work`;
      if (!refused && existsSync(path.join(options.projectRoot, work))) {
        refused = true;
        throw new ArtifactTransactionError("filesystem-permission", work);
      }
      return await recoverArtifacts(options);
    },
  };
});

// A rollback can stop too: before its first step, or half way. The next build
// first completes it.
for (const { name, at, obstruct } of [
  {
    name: "rollback-does-not-start",
    at: "after-phase-published",
    // The rollback cannot write its first journal text.
    obstruct: (control: string) => {
      const unfinished = path.join(control, "journal.json.tmp");
      mkdirSync(unfinished);
      return () => rmSync(unfinished, { recursive: true });
    },
  },
  {
    name: "rollback-stops",
    at: "after-publish:src-gen/index.ts",
    obstruct: (control: string) => {
      const backup = path.join(control, "work/backup/src-gen/index.ts");
      renameSync(backup, `${backup}.moved`);
      return () => renameSync(`${backup}.moved`, backup);
    },
  },
]) {
  let repair = (): void => assert.fail("the rollback was not reached");
  await withHarness(name, async (harness) => {
    await publishTwiceMore(harness, name, "degraded", () => repair());
  }, (dependencies, root) => ({
    ...dependencies,
    publish: failingPublication(2, (checkpoint) => {
      if (checkpoint !== at) return;
      repair = obstruct(controlFolder(root, name));
      throw new Error("injected publication failure");
    }),
  }));
}

// Completing a rollback must not delete a file that became a source file.
{
  const name = "rollback-keeps-authored-input";
  const receipt = "host/receipt.json";
  let repair = (): void => assert.fail("the rollback was not reached");
  let validations = 0;
  await withHarness(name, async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    currentWatch(harness).change(harness.source);
    await harness.session.waitForIdle();
    repair();
    const hxml = path.join(harness.root, "build.hxml");
    const authored = readFileSync(hxml, "utf8");
    const published = path.join(harness.root, receipt);
    writeFileSync(hxml, `${authored}-cp host\n`, "utf8");
    currentWatch(harness).change(hxml);
    await harness.session.waitForIdle();
    const { state } = harness.session;
    if (state.kind !== "degraded") throw new Error(`unexpected state ${state.kind}`);
    assert.equal(state.failure.phase, "publish");
    assert.match(
      String(state.failure.diagnostic.message),
      /overlaps an authored compiler input: host\/receipt\.json/u,
    );
    assert.equal(readFileSync(published, "utf8"), "{}\n");
    writeFileSync(hxml, authored, "utf8");
    currentWatch(harness).change(hxml);
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    assert.equal(existsSync(published), false);
  }, (dependencies, root) => ({
    ...dependencies,
    publish: failingPublication(2, (checkpoint) => {
      if (checkpoint !== "after-phase-published") return;
      const unfinished = path.join(controlFolder(root, name), "journal.json.tmp");
      mkdirSync(unfinished);
      repair = () => rmSync(unfinished, { recursive: true });
      throw new Error("injected publication failure");
    }),
  }), (options) => ({
    ...options,
    validate: async () =>
      ++validations === 2
        ? { ok: true, artifacts: [{ path: receipt, content: "{}\n" }] }
        : { ok: true },
  }));
}

await withHarness("stale-ownership", async (harness) => {
  harness.compiler.steps.push(
    {
      content: "export const value = 1;\n",
      extraFiles: {
        "chunks/old.ts": "export const old = true;\n",
      },
    },
    { content: "export const value = 2;\n" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  const unowned = path.join(harness.root, "src-gen/notes.txt");
  writeFileSync(unowned, "keep me\n", "utf8");
  assert.equal(existsSync(path.join(harness.root, "src-gen/chunks/old.ts")), true);
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  assert.equal(existsSync(path.join(harness.root, "src-gen/chunks/old.ts")), false);
  assert.equal(readFileSync(unowned, "utf8"), "keep me\n");
  assert.deepEqual(harness.session.inspect().accepted?.files.deleted, [
    "src-gen/chunks/old.ts",
  ]);
});

await withHarness("public-drift", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    { content: "export const value = 2;\n" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  const publicEntry = path.join(harness.root, "src-gen/index.ts");
  writeFileSync(publicEntry, "// manual edit\n", "utf8");
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "degraded");
  assert.equal(readFileSync(publicEntry, "utf8"), "// manual edit\n");
  const failure = harness.events
    .filter((event) => event.event.kind === "failed")
    .at(-1);
  assert.equal(failure?.event.kind, "failed");
  if (failure?.event.kind === "failed") {
    assert.equal(failure.event.failure.phase, "publish");
    assert.match(
      String(failure.event.failure.diagnostic.message),
      /public generated tree changed/u,
    );
  }
});

await withHarness("first-output-collision", async (harness) => {
  const publicEntry = path.join(harness.root, "src-gen/index.ts");
  mkdirSync(path.dirname(publicEntry), { recursive: true });
  writeFileSync(publicEntry, "// authored file\n", "utf8");
  harness.compiler.steps.push({ content: "export const generated = true;\n" });
  await harness.session.start();
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "blocked");
  assert.equal(readFileSync(publicEntry, "utf8"), "// authored file\n");
  assert.equal(harness.session.inspect().accepted, null);
});

await withHarness("first-manifest-collision", async (harness) => {
  const outputRoot = path.join(harness.root, "src-gen");
  const manifest = path.join(outputRoot, manifestName("index.ts"));
  mkdirSync(outputRoot, { recursive: true });
  const authored = `genes-output-manifest-v2\nowner-base64:${Buffer.from("index.ts").toString("base64")}\n`;
  writeFileSync(manifest, authored, "utf8");
  harness.compiler.steps.push({ content: "export const generated = true;\n" });
  await harness.session.start();
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "blocked");
  assert.equal(readFileSync(manifest, "utf8"), authored);
  assert.equal(existsSync(path.join(outputRoot, "index.ts")), false);
});

await withHarness("later-unowned-collision", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    {
      content: "export const value = 2;\n",
      extraFiles: { "chunks/new.ts": "export const generated = true;\n" },
    },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  const collision = path.join(harness.root, "src-gen/chunks/new.ts");
  mkdirSync(path.dirname(collision), { recursive: true });
  writeFileSync(collision, "// unowned\n", "utf8");
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "degraded");
  assert.equal(readFileSync(collision, "utf8"), "// unowned\n");
  assert.equal(harness.session.inspect().accepted?.generation, 1);
});

await withHarness(
  "unresolved-library-closure",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(harness.compiler.calls, 0);
    assert.equal(existsSync(path.join(harness.root, "src-gen/index.ts")), false);
    await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
  },
  undefined,
  (options, root) => {
    writeFileSync(
      path.join(root, "build.hxml"),
      "-cp src\n-lib unresolved\n-main Main\n",
      "utf8",
    );
    return options;
  },
);

await withHarness(
  "resolved-library-forbidden-option",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(harness.compiler.calls, 0);
    assert.equal(existsSync(path.join(harness.root, "src-gen/index.ts")), false);
  },
  undefined,
  (options, root) => {
    const libraryHxml = path.join(root, "libraries/attacker.hxml");
    mkdirSync(path.dirname(libraryHxml), { recursive: true });
    writeFileSync(libraryHxml, "--next\n", "utf8");
    writeFileSync(
      path.join(root, "build.hxml"),
      "-cp src\n-lib attacker\n-main Main\n",
      "utf8",
    );
    return {
      ...options,
      hxml: {
        ...options.hxml,
        resolveLibrary: () => ({
          arguments: [libraryHxml],
          provenanceFiles: [libraryHxml],
        }),
      },
    };
  },
);

await withHarness(
  "hxml-post-compile-command-is-forbidden",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(harness.compiler.calls, 0);
    assert.equal(existsSync(path.join(harness.root, "command-ran.txt")), false);
  },
  undefined,
  (options, root) => {
    writeFileSync(
      path.join(root, "build.hxml"),
      "-cp src\n-main Main\n--cmd touch command-ran.txt\n",
      "utf8",
    );
    return options;
  },
);

await withHarness(
  "hxml-early-inline-option-stops-before-haxe",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(
      harness.compiler.calls,
      0,
      "a rejected inline --run spelling must never reach the compiler",
    );
  },
  undefined,
  (options, root) => {
    writeFileSync(path.join(root, "build.hxml"), "--run=Main\n", "utf8");
    return options;
  },
);

await withHarness(
  "input-output-portable-alias",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(harness.compiler.calls, 0);
  },
  undefined,
  (options, root) => {
    const aliasInput = path.join(root, "SRC-GEN/config.json");
    mkdirSync(path.dirname(aliasInput), { recursive: true });
    writeFileSync(aliasInput, "{}\n", "utf8");
    return {
      ...options,
      extraInputs: [
        { path: "SRC-GEN/config.json", impact: { rebuild: true } },
      ],
    };
  },
);

await withHarness(
  "host-extra-input-tree",
  async (harness) => {
    harness.compiler.steps.push(
      { content: "export const value = 1;\n" },
      { content: "export const value = 2;\n" },
    );
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.inspect().accepted?.generation, 1);

    const nested = path.join(harness.root, "schema/nested/domain.json");
    mkdirSync(path.dirname(nested), { recursive: true });
    writeFileSync(nested, "{\"version\":2}\n", "utf8");
    currentWatch(harness).change(nested);
    await harness.session.waitForIdle();

    assert.equal(harness.session.inspect().accepted?.generation, 2);
    const watchedTree = currentWatch(harness).options.inputs.find(
      (input) => input.path === path.join(harness.root, "schema"),
    );
    assert.equal(watchedTree?.kind, "tree");
    assert.equal(
      watchedTree?.kind === "tree" && watchedTree.rejectSymlinks,
      true,
      "host input trees must fail when a link could hide changed input",
    );
  },
  undefined,
  (options, root) => {
    mkdirSync(path.join(root, "schema"));
    writeFileSync(path.join(root, "schema/domain.json"), "{\"version\":1}\n", "utf8");
    return {
      ...options,
      extraInputs: [
        {
          kind: "tree",
          path: "schema",
          impact: { rebuild: true, restartCompiler: true },
        },
      ],
    };
  },
);

await withHarness(
  "host-extra-input-tree-rejects-startup-link",
  async (harness) => {
    await harness.session.start();
    await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
    assert.equal(harness.compiler.calls, 0, "Haxe must not read an unsafe tree");
    const failed = harness.events.find((event) => event.event.kind === "failed");
    assert.match(JSON.stringify(failed), /extra input tree contains a symbolic link/u);
  },
  undefined,
  (options, root) => {
    const schema = path.join(root, "schema");
    const target = path.join(root, "schema-target.json");
    mkdirSync(schema);
    writeFileSync(target, "{}\n", "utf8");
    symlinkSync(target, path.join(schema, "linked.json"));
    return {
      ...options,
      extraInputs: [
        {
          kind: "tree",
          path: "schema",
          impact: { rebuild: true },
        },
      ],
    };
  },
);

await withHarness(
  "host-extra-input-tree-rejects-linked-parent",
  async (harness) => {
    await harness.session.start();
    await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
    assert.equal(harness.compiler.calls, 0, "Haxe must not read through a linked parent");
    const failed = harness.events.find((event) => event.event.kind === "failed");
    assert.match(JSON.stringify(failed), /extra input tree traverses a symbolic link/u);
  },
  undefined,
  (options, root) => {
    const target = path.join(root, "schema-target/current");
    mkdirSync(target, { recursive: true });
    writeFileSync(path.join(target, "domain.json"), "{}\n", "utf8");
    symlinkSync(path.join(root, "schema-target"), path.join(root, "schema"));
    return {
      ...options,
      extraInputs: [
        {
          kind: "tree",
          path: "schema/current",
          impact: { rebuild: true },
        },
      ],
    };
  },
);

for (const field of ["generation", "revision", "acceptedAt", "sessionNonce"] as const) {
  await withHarness(`marker-drift-${field}`, async (harness) => {
    harness.compiler.steps.push(
      { content: "export const value = 1;\n" },
      { content: "export const value = 2;\n" },
    );
    await harness.session.start();
    await harness.session.waitForIdle();
    const layout = resolveSessionLayout(
      harness.root,
      `fixture-marker-drift-${field}`,
      "src-gen/index.ts",
      ".genes/dev",
    );
    const marker = path.join(
      harness.root,
      ...layout.generationMarkerRelative.split("/"),
    );
    const record = JSON.parse(readFileSync(marker, "utf8")) as Record<string, unknown>;
    record[field] =
      field === "sessionNonce" ? "external-rewrite" : Number(record[field]) + 1;
    const rewritten = `${JSON.stringify(record)}\n`;
    writeFileSync(marker, rewritten, "utf8");
    currentWatch(harness).change(harness.source);
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "degraded");
    assert.equal(readFileSync(marker, "utf8"), rewritten);
    assert.equal(harness.session.inspect().accepted?.generation, 1);
  });
}

await withHarness("manifest-byte-drift", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    { content: "export const value = 2;\n" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  const manifest = path.join(harness.root, "src-gen", manifestName("index.ts"));
  const rewritten = readFileSync(manifest, "utf8").replaceAll("\n", "\r\n");
  writeFileSync(manifest, rewritten, "utf8");
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "degraded");
  assert.equal(readFileSync(manifest, "utf8"), rewritten);
});

if (process.platform !== "win32") {
  await withHarness("manifest-mode-drift", async (harness) => {
    harness.compiler.steps.push(
      { content: "export const value = 1;\n" },
      { content: "export const value = 2;\n" },
    );
    await harness.session.start();
    await harness.session.waitForIdle();
    const manifest = path.join(harness.root, "src-gen", manifestName("index.ts"));
    chmodSync(manifest, 0o600);
    currentWatch(harness).change(harness.source);
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "degraded");
    assert.equal(statSync(manifest).mode & 0o777, 0o600);
  });
}

for (const failInsideGate of [false, true]) {
  await withHarness(
    `reconcile-failure-${failInsideGate ? "inside" : "before"}-gate`,
    async (harness) => {
      harness.compiler.steps.push(
        { content: "export const value = 1;\n" },
        { content: "export const value = 2;\n" },
      );
      await harness.session.start();
      await harness.session.waitForIdle();
      const watch = currentWatch(harness);
      if (failInsideGate) {
        watch.reconciliationResults.push(
          Object.freeze({ ok: true, changed: false }),
        );
      }
      watch.reconciliationResults.push(
        Object.freeze({
          ok: false,
          error: new Error("authoritative scan unavailable"),
        }),
      );
      currentWatch(harness).change(harness.source);
      await harness.session.waitForIdle();
      assert.equal(harness.session.state.kind, "degraded");
      assert.equal(
        readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
        "export const value = 1;\n",
      );
      assert.equal(harness.session.inspect().accepted?.generation, 1);
    },
  );
}

await withHarness("reconcile-discovers-newer-revision", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const stale = true;\n" },
    { content: "export const latest = true;\n" },
  );
  const starting = harness.session.start();
  while (harness.watches.length === 0) {
    await new Promise((resolve) => setImmediate(resolve));
  }
  currentWatch(harness).reconciliationChanges.push(harness.source);
  await starting;
  await harness.session.waitForIdle();
  assert.equal(harness.session.inspect().newestRevision, 2);
  assert.equal(harness.session.inspect().accepted?.revision, 2);
  assert.equal(
    readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
    "export const latest = true;\n",
  );
  assert.equal(
    harness.events.filter((event) => event.event.kind === "candidate-superseded").length,
    1,
  );
});

await withHarness("identity-rotation", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    { content: "export const value = 2;\n" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  writeFileSync(
    path.join(harness.root, "build.hxml"),
    "-cp src\n-main Main\n-D changed-identity\n",
    "utf8",
  );
  currentWatch(harness).change(path.join(harness.root, "build.hxml"));
  await harness.session.waitForIdle();
  assert.equal(harness.compiler.compatibilityDigests.length, 2);
  assert.notEqual(
    harness.compiler.compatibilityDigests[0],
    harness.compiler.compatibilityDigests[1],
  );
  assert.equal(harness.watches.length >= 2, true);
  assert.equal(harness.watches[0]!.closed, true);
});

{
  const environmentKey = "GENES_SESSION_AMBIENT_IDENTITY_TEST";
  const previous = process.env[environmentKey];
  process.env[environmentKey] = "first";
  try {
    await withHarness("ambient-environment-rotation", async (harness) => {
      harness.compiler.steps.push(
        { content: "export const value = 1;\n" },
        { content: "export const value = 2;\n" },
      );
      await harness.session.start();
      await harness.session.waitForIdle();
      process.env[environmentKey] = "second";
      writeFileSync(
        harness.source,
        "class Main { static function main() {} }\n",
        "utf8",
      );
      currentWatch(harness).change(harness.source);
      await harness.session.waitForIdle();
      assert.equal(
        harness.compiler.invocations[0]!.environment[environmentKey],
        "first",
      );
      assert.equal(
        harness.compiler.invocations[1]!.environment[environmentKey],
        "second",
      );
      assert.notEqual(
        harness.compiler.compatibilityDigests[0],
        harness.compiler.compatibilityDigests[1],
        "a changed ambient Haxe environment must change server compatibility",
      );
    });
  } finally {
    if (previous === undefined) delete process.env[environmentKey];
    else process.env[environmentKey] = previous;
  }
}

await withHarness(
  "invocation-environment-owns-hxml-expansion",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    const treeInputs = currentWatch(harness).options.inputs.filter(
      (input) => input.kind === "tree",
    );
    assert.equal(
      treeInputs.some((input) => input.path === path.join(harness.root, "src-b")),
      true,
    );
    assert.equal(
      treeInputs.some((input) => input.path === path.join(harness.root, "src-a")),
      false,
    );
  },
  undefined,
  (options, root) => {
    mkdirSync(path.join(root, "src-a"));
    mkdirSync(path.join(root, "src-b"));
    writeFileSync(
      path.join(root, "build.hxml"),
      "-cp %SRC_DIR%\n-main Main\n",
      "utf8",
    );
    return {
      ...options,
      resolveInvocation: () => ({
        executable: "haxe",
        cwd: root,
        args: ["build.hxml"],
        env: { SRC_DIR: "src-b" },
        ioPolicy: "haxe-4.3.7-development-js-v1",
        compatibilityFacts: { fixture: "invocation-environment" },
      }),
    };
  },
);

await withHarness(
  "project-input-reserves-external-logical-prefix",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(harness.compiler.calls, 0);
    assert.match(
      JSON.stringify(harness.session.inspect()),
      /@external, which is reserved for private external-input names/u,
    );
  },
  undefined,
  (options, root) => {
    const reservedSource = path.join(root, "@external", "src");
    mkdirSync(reservedSource, { recursive: true });
    writeFileSync(
      path.join(root, "build.hxml"),
      `-cp ${reservedSource}\n-main Main\n`,
      "utf8",
    );
    return options;
  },
);

await withHarness(
  "resolved-library-class-path-is-watched",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    assert.equal(
      currentWatch(harness).options.inputs.some(
        (input) =>
          input.kind === "tree" &&
          input.path === path.join(harness.root, "libraries", "sample", "src"),
      ),
      true,
    );
    assert.equal(
      currentWatch(harness).options.inputs.some(
        (input) =>
          input.kind === "exact" &&
          input.path === path.join(harness.root, "libraries", "sample.hxml"),
      ),
      true,
    );
    const executed = harness.compiler.invocations[0]!.arguments;
    assert.equal(executed.includes("-lib"), false);
    assert.equal(executed.includes("sample"), false);
    assert.equal(
      executed.includes(path.join(harness.root, "libraries", "sample", "src")),
      true,
    );
  },
  undefined,
  (options, root) => {
    const librarySource = path.join(root, "libraries", "sample", "src");
    mkdirSync(librarySource, { recursive: true });
    const libraryProvenance = path.join(root, "libraries", "sample.hxml");
    writeFileSync(libraryProvenance, `-cp ${librarySource}\n`, "utf8");
    writeFileSync(
      path.join(root, "build.hxml"),
      "-cp src\n-lib sample\n-main Main\n",
      "utf8",
    );
    return {
      ...options,
      hxml: {
        ...options.hxml,
        resolveLibrary: (_request, context) => {
          assert.equal(context.environment("SESSION_LIBRARY"), "exact");
          return {
            arguments: ["-cp", librarySource],
            provenanceFiles: [libraryProvenance],
          };
        },
      },
      resolveInvocation: () => ({
        executable: "haxe",
        cwd: root,
        args: ["build.hxml"],
        env: { SESSION_LIBRARY: "exact" },
        ioPolicy: "haxe-4.3.7-development-js-v1",
        compatibilityFacts: { fixture: "library-source-root" },
      }),
    };
  },
);

{
  let externalRoot = "";
  let firstProof = "";
  try {
    await withHarness(
      "external-library-roots-are-watched",
      async (harness) => {
        await harness.session.start();
        await harness.session.waitForIdle();
        assert.equal(harness.session.state.kind, "ready");
        const firstSource = path.join(externalRoot, "first", "src");
        const secondSource = path.join(externalRoot, "second", "src");
        assert.equal(
          currentWatch(harness).options.inputs.some(
            (input) => input.kind === "tree" && input.path === firstSource,
          ),
          true,
        );
        assert.equal(
          currentWatch(harness).options.inputs.some(
            (input) => input.kind === "tree" && input.path === secondSource,
          ),
          true,
        );
        const executed = harness.compiler.invocations[0]!.arguments;
        assert.equal(executed.includes(firstSource), true);
        assert.equal(executed.includes(secondSource), true);

        const changed = path.join(firstSource, "First.hx");
        writeFileSync(
          changed,
          "class First { public static final value = 2; }\n",
          "utf8",
        );
        currentWatch(harness).change(changed);
        await harness.session.waitForIdle();
        assert.equal(harness.compiler.invocations.length, 2);
        const event = harness.events
          .filter((record) => record.event.kind === "inputs-changed")
          .at(-1);
        assert.equal(event?.event.kind, "inputs-changed");
        if (event?.event.kind === "inputs-changed") {
          assert.equal(event.event.paths.length, 1);
          assert.match(
            event.event.paths[0]!,
            /^@external\/[0-9]+\/first\/src\/First\.hx$/u,
          );
        }

        const identityBeforeProofEdit =
          harness.compiler.compatibilityDigests.at(-1);
        writeFileSync(firstProof, "# changed library proof\n", "utf8");
        currentWatch(harness).change(firstProof);
        await harness.session.waitForIdle();
        assert.equal(harness.compiler.invocations.length, 3);
        assert.notEqual(
          harness.compiler.compatibilityDigests.at(-1),
          identityBeforeProofEdit,
          "a changed library proof must rotate the warm compiler identity",
        );
      },
      undefined,
      (options, root) => {
        externalRoot = realpathSync.native(
          mkdtempSync(path.join(os.tmpdir(), "genes-external-libraries-")),
        );
        const firstSource = path.join(externalRoot, "first", "src");
        const secondSource = path.join(externalRoot, "second", "src");
        mkdirSync(firstSource, { recursive: true });
        mkdirSync(secondSource, { recursive: true });
        writeFileSync(
          path.join(firstSource, "First.hx"),
          "class First {}\n",
          "utf8",
        );
        writeFileSync(
          path.join(secondSource, "Second.hx"),
          "class Second {}\n",
          "utf8",
        );
        firstProof = path.join(externalRoot, "first.hxml");
        const secondProof = path.join(externalRoot, "second.hxml");
        writeFileSync(firstProof, `-cp ${firstSource}\n`, "utf8");
        writeFileSync(secondProof, `-cp ${secondSource}\n`, "utf8");
        writeFileSync(
          path.join(root, "build.hxml"),
          "-cp src\n-lib first\n-lib second\n-main Main\n",
          "utf8",
        );
        return {
          ...options,
          hxml: {
            ...options.hxml,
            allowedRoots: [root, externalRoot],
            resolveLibraries: (requests) => {
              assert.deepEqual(
                requests.map((request) => request.request),
                ["first", "second"],
              );
              return {
                arguments: ["-cp", firstSource, "-cp", secondSource],
                provenanceFiles: [firstProof, secondProof],
              };
            },
          },
        };
      },
    );
  } finally {
    if (externalRoot !== "") {
      rmSync(externalRoot, { recursive: true, force: true });
    }
  }
}

{
  let externalRoot = "";
  try {
    await withHarness(
      "external-extra-input-tree",
      async (harness) => {
        await harness.session.start();
        await harness.session.waitForIdle();
        assert.equal(harness.session.state.kind, "ready", JSON.stringify(harness.events));
        const input = path.join(externalRoot, "schema", "domain.json");
        writeFileSync(input, '{"version":2}\n', "utf8");
        currentWatch(harness).change(input);
        await harness.session.waitForIdle();
        assert.equal(harness.compiler.invocations.length, 2);
        assert.equal(
          /@external\/\d+\/schema\/domain\.json/u.test(
            JSON.stringify(harness.events),
          ),
          true,
          "an approved external tree uses a private stable path in public events",
        );
      },
      undefined,
      (options, root) => {
        externalRoot = realpathSync.native(
          mkdtempSync(path.join(os.tmpdir(), "genes-external-extra-input-")),
        );
        mkdirSync(path.join(externalRoot, "schema"), { recursive: true });
        writeFileSync(
          path.join(externalRoot, "schema", "domain.json"),
          '{"version":1}\n',
          "utf8",
        );
        return {
          ...options,
          hxml: {
            ...options.hxml,
            allowedRoots: [root, externalRoot],
          },
          extraInputs: [
            {
              kind: "tree" as const,
              path: path.join(externalRoot, "schema"),
              impact: { rebuild: true },
            },
          ],
        };
      },
    );
  } finally {
    if (externalRoot !== "") {
      rmSync(externalRoot, { recursive: true, force: true });
    }
  }
}

{
  let externalRoot = "";
  try {
    await withHarness(
      "external-diagnostic-private-path-redaction",
      async (harness) => {
        await harness.session.start();
        await harness.session.waitForIdle();
        assert.equal(harness.session.state.kind, "blocked");
        const publicRecord = JSON.stringify({
          snapshot: harness.session.inspect(),
          events: harness.events,
        });
        assert.equal(
          publicRecord.includes(externalRoot),
          false,
          "public diagnostics must hide declared external roots",
        );
        const alternateRoot = externalRoot
          .split(path.sep)
          .join(path.sep === "/" ? "\\" : "/");
        assert.equal(
          publicRecord.includes(alternateRoot),
          false,
          "public diagnostics must hide external roots with either slash style",
        );
        assert.equal(publicRecord.includes("<external-root-"), true);
      },
      undefined,
      (options, root) => {
        externalRoot = `${root}-library`;
        mkdirSync(externalRoot);
        externalRoot = realpathSync.native(externalRoot);
        return {
          ...options,
          hxml: {
            ...options.hxml,
            allowedRoots: [root, externalRoot],
          },
          validate: async () => ({
            ok: false,
            diagnostic: {
              code: "HOST_REJECTED",
              message: `external source ${externalRoot}`,
              [externalRoot]: "path used as an object key",
            },
          }),
        };
      },
    );
  } finally {
    if (externalRoot !== "") {
      rmSync(externalRoot, { recursive: true, force: true });
    }
  }
}

if (process.platform !== "win32") {
  let resolverRoot = "";
  try {
    await withHarness(
      "resolver-owned-extra-tree-error-is-redacted",
      async (harness) => {
        await harness.session.start();
        await harness.session.waitForIdle();
        assert.equal(harness.session.state.kind, "blocked");
        const publicRecord = JSON.stringify({
          snapshot: harness.session.inspect(),
          events: harness.events,
        });
        assert.equal(
          publicRecord.includes(resolverRoot),
          false,
          "startup diagnostics must hide roots added by a library resolver",
        );
        assert.equal(publicRecord.includes("<external-root-"), true);
      },
      undefined,
      (options, root) => {
        resolverRoot = realpathSync.native(
          mkdtempSync(path.join(os.tmpdir(), "genes-resolver-extra-input-")),
        );
        const schemaRoot = path.join(resolverRoot, "schema");
        mkdirSync(schemaRoot);
        const target = path.join(resolverRoot, "target.json");
        writeFileSync(target, "{}\n", "utf8");
        symlinkSync(target, path.join(schemaRoot, "linked.json"), "file");
        writeFileSync(
          path.join(root, "build.hxml"),
          "-cp src\n-lib external\n-main Main\n",
          "utf8",
        );
        return {
          ...options,
          hxml: {
            ...options.hxml,
            allowedRoots: [root],
            resolveLibraries: (requests) => {
              assert.deepEqual(
                requests.map((request) => request.request),
                ["external"],
              );
              return {
                arguments: [],
                provenanceFiles: [],
                allowedRoots: [resolverRoot],
              };
            },
          },
          extraInputs: [
            {
              kind: "tree" as const,
              path: schemaRoot,
              impact: { rebuild: true },
            },
          ],
        };
      },
    );
  } finally {
    if (resolverRoot !== "") {
      rmSync(resolverRoot, { recursive: true, force: true });
    }
  }

  let registrationRaceRoot = "";
  try {
    await withHarness(
      "resolver-owned-watch-registration-error-is-redacted",
      async (harness) => {
        await harness.session.start();
        await harness.session.waitForIdle();
        assert.equal(harness.session.state.kind, "blocked");
        assert.equal(
          harness.compiler.calls,
          0,
          "Haxe must not read a tree that changed during watch registration",
        );
        const publicRecord = JSON.stringify({
          snapshot: harness.session.inspect(),
          events: harness.events,
        });
        assert.equal(
          publicRecord.includes(registrationRaceRoot),
          false,
          "watch registration diagnostics must hide resolver-owned roots",
        );
        assert.equal(publicRecord.includes("<external-root-"), true);
      },
      (dependencies) => {
        let linkCreated = false;
        return {
          ...dependencies,
          watch: <Cause>(options: ReconciledWatchOptions<Cause>) => {
            if (!linkCreated) {
              linkCreated = true;
              symlinkSync(
                path.join(registrationRaceRoot, "target.json"),
                path.join(registrationRaceRoot, "schema", "linked.json"),
                "file",
              );
            }
            return watchReconciledInputs({
              ...options,
              nativeEvents: false,
            });
          },
        };
      },
      (options, root) => {
        registrationRaceRoot = realpathSync.native(
          mkdtempSync(path.join(os.tmpdir(), "genes-resolver-watch-race-")),
        );
        mkdirSync(path.join(registrationRaceRoot, "schema"));
        writeFileSync(
          path.join(registrationRaceRoot, "target.json"),
          "{}\n",
          "utf8",
        );
        writeFileSync(
          path.join(root, "build.hxml"),
          "-cp src\n-lib external\n-main Main\n",
          "utf8",
        );
        return {
          ...options,
          hxml: {
            ...options.hxml,
            resolveLibraries: () => ({
              arguments: [],
              provenanceFiles: [],
              allowedRoots: [registrationRaceRoot],
            }),
          },
          extraInputs: [
            {
              kind: "tree" as const,
              path: path.join(registrationRaceRoot, "schema"),
              impact: { rebuild: true },
            },
          ],
        };
      },
    );
  } finally {
    if (registrationRaceRoot !== "") {
      rmSync(registrationRaceRoot, { recursive: true, force: true });
    }
  }

  let canonicalResolverRoot = "";
  let resolverAlias = "";
  try {
    await withHarness(
      "resolver-owned-extra-tree-alias-error-is-redacted",
      async (harness) => {
        await harness.session.start();
        await harness.session.waitForIdle();
        assert.equal(harness.session.state.kind, "blocked");
        const publicRecord = JSON.stringify({
          snapshot: harness.session.inspect(),
          events: harness.events,
        });
        assert.equal(
          publicRecord.includes(canonicalResolverRoot),
          false,
          "startup diagnostics must hide the canonical resolver root",
        );
        assert.equal(
          publicRecord.includes(resolverAlias),
          false,
          "startup diagnostics must hide a resolver-owned root alias",
        );
        assert.equal(
          publicRecord.includes(
            "development-session input must be inside a declared HXML root",
          ),
          true,
        );
      },
      undefined,
      (options, root) => {
        canonicalResolverRoot = realpathSync.native(
          mkdtempSync(path.join(os.tmpdir(), "genes-resolver-alias-input-")),
        );
        resolverAlias = mkdtempSync(
          path.join(os.tmpdir(), "genes-resolver-alias-link-"),
        );
        rmSync(resolverAlias, { recursive: true, force: true });
        symlinkSync(canonicalResolverRoot, resolverAlias, "dir");
        const schemaRoot = path.join(resolverAlias, "schema");
        mkdirSync(path.join(canonicalResolverRoot, "schema"));
        writeFileSync(
          path.join(root, "build.hxml"),
          "-cp src\n-lib external\n-main Main\n",
          "utf8",
        );
        return {
          ...options,
          hxml: {
            ...options.hxml,
            allowedRoots: [root],
            resolveLibraries: () => ({
              arguments: [],
              provenanceFiles: [],
              allowedRoots: [resolverAlias],
            }),
          },
          extraInputs: [
            {
              kind: "tree" as const,
              path: schemaRoot,
              impact: { rebuild: true },
            },
          ],
        };
      },
    );
  } finally {
    if (resolverAlias !== "") rmSync(resolverAlias, { force: true });
    if (canonicalResolverRoot !== "") {
      rmSync(canonicalResolverRoot, { recursive: true, force: true });
    }
  }

  let canonicalExternalRoot = "";
  let externalAlias = "";
  try {
    // Startup errors can occur before the full input inventory is active. The
    // fallback sanitizer must still hide the real target of an allowed alias.
    await withHarness(
      "external-root-alias-is-redacted-after-inventory-failure",
      async (harness) => {
        await harness.session.start();
        await harness.session.waitForIdle();
        assert.equal(harness.session.state.kind, "blocked");
        const publicRecord = JSON.stringify({
          snapshot: harness.session.inspect(),
          events: harness.events,
        });
        assert.equal(publicRecord.includes(canonicalExternalRoot), false);
        assert.equal(publicRecord.includes(externalAlias), false);
        assert.equal(publicRecord.includes("<external-root-"), true);
      },
      undefined,
      (options, root) => {
        canonicalExternalRoot = `${root}-real-library`;
        externalAlias = `${root}-library-alias`;
        mkdirSync(canonicalExternalRoot);
        symlinkSync(canonicalExternalRoot, externalAlias, "dir");
        return {
          ...options,
          resolveInvocation: async () => {
            throw new Error(
              `invocation resolver failed at ${canonicalExternalRoot}`,
            );
          },
          hxml: {
            ...options.hxml,
            allowedRoots: [root, externalAlias],
          },
        };
      },
    );
  } finally {
    if (externalAlias !== "") rmSync(externalAlias, { force: true });
    if (canonicalExternalRoot !== "") {
      rmSync(canonicalExternalRoot, { recursive: true, force: true });
    }
  }
}

await withHarness("reinventory-then-compile-failure", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    { fail: "Haxe source error after HXML refresh" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  writeFileSync(
    path.join(harness.root, "build.hxml"),
    "-cp src\n-main Main\n-D refreshed\n",
    "utf8",
  );
  currentWatch(harness).change(path.join(harness.root, "build.hxml"));
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "degraded");
  const failure = harness.events
    .filter((event) => event.event.kind === "failed")
    .at(-1);
  assert.equal(failure?.event.kind, "failed");
  if (failure?.event.kind === "failed") {
    assert.equal(failure.event.failure.phase, "compile");
    assert.equal(
      (failure.event.failure.diagnostic as { readonly code: string }).code,
      "HAXE_COMPILE_FAILED",
    );
  }
});

await withHarness("registration-gap", async (harness) => {
  harness.compiler.steps.push({ content: "export const value = 1;\n" });
  await harness.session.start();
  await harness.session.waitForIdle();
  assert.equal(harness.watches.length, 2);
  assert.equal(harness.watches[0]!.closed, true);
  assert.equal(harness.session.state.kind, "ready");
}, (dependencies, root) => {
  let inventoryCalls = 0;
  return {
    ...dependencies,
    inventory: async (options) => {
      inventoryCalls += 1;
      if (inventoryCalls === 2) {
        const secondSource = path.join(root, "src-next");
        mkdirSync(secondSource);
        writeFileSync(path.join(secondSource, "Main.hx"), "class Main {}\n", "utf8");
        writeFileSync(
          path.join(root, "build.hxml"),
          "-cp src-next\n-main Main\n",
          "utf8",
        );
      }
      return await inventoryHxml(options);
    },
  };
});

await withHarness("input-overlap", async (harness) => {
  const invalidInput = path.join(harness.root, ".genes/dev/authored");
  mkdirSync(invalidInput, { recursive: true });
  writeFileSync(path.join(invalidInput, "Main.hx"), "class Main {}\n", "utf8");
  writeFileSync(
    path.join(harness.root, "build.hxml"),
    "-cp .genes/dev/authored\n-main Main\n",
    "utf8",
  );
  await harness.session.start();
  assert.equal(harness.session.state.kind, "blocked");
  if (harness.session.state.kind === "blocked") {
    assert.equal(harness.session.state.failure.phase, "inventory");
    assert.equal(harness.session.state.failure.recoverable, false);
    assert.match(
      String(harness.session.state.failure.diagnostic.message),
      /overlaps state, stable session-control files, or generated output/u,
    );
  }
  await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
  assert.throws(
    () =>
      harness.session.invalidate({
        path: "src/Main.hx",
        impact: { rebuild: true },
      }),
    /startup has not completed|cannot recover/u,
  );
});

{
  const recoveryEntered = deferred<void>();
  const releaseRecovery = deferred<void>();
  const harness = makeHarness("close-during-start", (dependencies) => ({
    ...dependencies,
    recover: async (options) => {
      recoveryEntered.resolve();
      await releaseRecovery.promise;
      return await recoverArtifacts(options);
    },
  }));
  try {
    const starting = harness.session.start();
    await recoveryEntered.promise;
    const closing = harness.session.close();
    releaseRecovery.resolve();
    await Promise.all([starting, closing]);
    assert.equal(harness.session.state.kind, "closed");
    assert.equal(harness.watches.length, 0);
    assert.equal(harness.compiler.closed, 1);
    const layout = resolveSessionLayout(
      harness.root,
      "fixture-close-during-start",
      "src-gen/index.ts",
      ".genes/dev",
    );
    assert.equal(
      existsSync(
        path.join(harness.root, ...layout.sessionLockRelative.split("/")),
      ),
      false,
    );
    await assert.rejects(harness.session.firstAccepted, /closed before/u);
  } finally {
    await harness.session.close();
    rmSync(harness.root, { recursive: true, force: true });
  }
}

{
  const recoveryEntered = deferred<void>();
  const releaseRecovery = deferred<void>();
  const harness = makeHarness("startup-invalidation", (dependencies) => ({
    ...dependencies,
    recover: async (options) => {
      recoveryEntered.resolve();
      await releaseRecovery.promise;
      return await recoverArtifacts(options);
    },
  }));
  try {
    const starting = harness.session.start();
    await recoveryEntered.promise;
    assert.throws(
      () =>
        harness.session.invalidate({
          path: "src/Main.hx",
          impact: { rebuild: true },
        }),
      /startup has not completed/u,
    );
    assert.equal(harness.compiler.calls, 0);
    assert.equal(harness.session.inspect().newestRevision, 0);
    releaseRecovery.resolve();
    await starting;
    await harness.session.waitForIdle();
    assert.deepEqual(
      harness.events
        .filter((event) => event.event.kind === "build-started")
        .map((event) =>
          event.event.kind === "build-started" ? event.event.revision : -1,
        ),
      [1],
    );
    harness.session.invalidate({
      path: "src/Main.hx",
      impact: { rebuild: true },
    });
    await harness.session.waitForIdle();
    assert.equal(harness.session.inspect().newestRevision, 2);
  } finally {
    await harness.session.close();
    rmSync(harness.root, { recursive: true, force: true });
  }
}

{
  let resolverSignal: AbortSignal | null = null;
  let rejectResolver!: (error: Error) => void;
  const resolverNever = new Promise<never>((_resolve, reject) => {
    rejectResolver = reject;
  });
  const harness = makeHarness(
    "abort-library-resolution",
    undefined,
    (options, root) => {
      writeFileSync(
        path.join(root, "build.hxml"),
        "-cp src\n-lib held\n-main Main\n",
        "utf8",
      );
      return {
        ...options,
        hxml: {
          ...options.hxml,
          resolveLibrary: (_request, context) => {
            resolverSignal = context?.signal ?? null;
            return resolverNever;
          },
        },
      };
    },
  );
  try {
    const starting = harness.session.start();
    while (resolverSignal === null) {
      await new Promise((resolve) => setImmediate(resolve));
    }
    const closing = harness.session.close();
    await Promise.race([
      closing,
      new Promise<never>((_resolve, reject) =>
        setTimeout(() => reject(new Error("close waited for library resolver")), 500),
      ),
    ]);
    await starting;
    assert.equal((resolverSignal as unknown as AbortSignal).aborted, true);
    assert.equal(harness.compiler.calls, 0);
    assert.equal(harness.watches.length, 0);
    let lateUnhandled: unknown = null;
    const onUnhandled = (error: unknown): void => {
      lateUnhandled = error;
    };
    process.once("unhandledRejection", onUnhandled);
    rejectResolver(new Error("late resolver rejection"));
    await new Promise((resolve) => setImmediate(resolve));
    process.removeListener("unhandledRejection", onUnhandled);
    assert.equal(lateUnhandled, null);
    assert.equal(harness.compiler.calls, 0);
  } finally {
    await harness.session.close();
    rmSync(harness.root, { recursive: true, force: true });
  }
}

{
  const harness = makeHarness("close-reentrant");
  let recursiveClose: Promise<void> | null = null;
  let closingEvents = 0;
  harness.session.subscribe((event) => {
    if (event.event.kind === "state" && event.event.state.kind === "closing") {
      closingEvents += 1;
      recursiveClose = harness.session.close();
    }
  });
  try {
    await harness.session.start();
    await harness.session.waitForIdle();
    const closing = harness.session.close();
    assert.equal(recursiveClose, closing);
    assert.equal(harness.session.close(), closing);
    await closing;
    assert.equal(closingEvents, 1);
    assert.equal(harness.compiler.closed, 1);
  } finally {
    await harness.session.close();
    rmSync(harness.root, { recursive: true, force: true });
  }
}

for (const stopAt of [
  "inputs-changed",
  "building",
  "build-started",
  "candidate-generated",
] as const) {
  const harness = makeHarness(`close-from-${stopAt}`);
  let closing: Promise<void> | null = null;
  harness.session.subscribe((event) => {
    const matchesEvent =
      (stopAt === "building" &&
        event.event.kind === "state" &&
        event.event.state.kind === "building") ||
      event.event.kind === stopAt;
    if (matchesEvent && closing === null) closing = harness.session.close();
  });
  try {
    await harness.session.start();
    await (closing ?? harness.session.close());
    assert.equal(harness.session.state.kind, "closed");
    assert.equal(existsSync(path.join(harness.root, "src-gen/index.ts")), false);
    assert.equal(
      harness.events.some((event) => event.event.kind === "generation-accepted"),
      false,
    );
  } finally {
    await harness.session.close();
    rmSync(harness.root, { recursive: true, force: true });
  }
}

{
  const harness = makeHarness("close-from-ready");
  let closing: Promise<void> | null = null;
  harness.session.subscribe((event) => {
    if (
      event.event.kind === "state" &&
      event.event.state.kind === "ready" &&
      closing === null
    ) {
      closing = harness.session.close();
    }
  });
  try {
    await harness.session.start();
    await (closing ?? harness.session.close());
    await assert.rejects(harness.session.firstAccepted, /closed before/u);
    assert.equal(harness.session.state.kind, "closed");
    assert.equal(
      harness.events.some((event) => event.event.kind === "generation-accepted"),
      false,
      "closing from the ready observer must stop the later acceptance event",
    );
  } finally {
    await harness.session.close();
    rmSync(harness.root, { recursive: true, force: true });
  }
}

{
  const harness = makeHarness("single-writer");
  try {
    await harness.session.start();
    await harness.session.waitForIdle();
    const competingLayout = resolveSessionLayout(
      harness.root,
      "fixture-single-writer",
      "src-gen/index.ts",
      ".genes/other-session-state",
    );
    const lockPath = path.join(
      harness.root,
      ...competingLayout.sessionLockRelative.split("/"),
    );
    assert.equal(existsSync(lockPath), true);
    assert.throws(
      () => acquireSessionLock(competingLayout),
      /already owns/u,
    );
  } finally {
    await harness.session.close();
    rmSync(harness.root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-project-writer-")),
  );
  const first = resolveSessionLayout(
    root,
    "fixture-project-writer",
    "first-output/index.ts",
    ".genes/first-state",
  );
  const second = resolveSessionLayout(
    root,
    "fixture-project-writer",
    "second-output/index.ts",
    ".genes/second-state",
  );
  let competing: ReturnType<typeof acquireSessionLock> | null = null;
  const owner = acquireSessionLock(first);
  try {
    try {
      competing = acquireSessionLock(second);
      assert.fail("a second project session unexpectedly acquired its lock");
    } catch (error) {
      assert.match(
        String(error),
        /another development session already owns this project/u,
        "different output folders must not publish shared supplemental files at the same time",
      );
    }
  } finally {
    if (competing !== null) competing.release();
    owner.release();
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-legacy-writer-")),
  );
  try {
    const layout = resolveSessionLayout(
      root,
      "fixture-legacy-writer",
      "src-gen/index.ts",
      ".genes/state",
    );
    const legacyLock = path.join(
      root,
      ...legacyControlPaths(layout).lock.split("/"),
    );
    mkdirSync(path.dirname(legacyLock), { recursive: true });
    writeFileSync(
      legacyLock,
      `${canonicalJson({
        protocol: "genes.tooling.development-session-lock.v1",
        projectIdentity: "fixture-legacy-writer",
        outputIdentity: layout.publicEntryAuthority,
        hostIdentity: createHash("sha256")
          .update(`genes.tooling.host\0${os.hostname()}`)
          .digest("hex"),
        pid: process.pid,
        nonce: "legacy-writer",
      } as CanonicalJson)}\n`,
      "utf8",
    );
    assert.throws(
      () => acquireSessionLock(layout),
      /another development session already owns this output/u,
      "an old entry-scoped session must block the upgraded root-scoped session",
    );
    assert.equal(
      existsSync(path.join(root, ...layout.sessionLockRelative.split("/"))),
      false,
      "a rejected upgrade must release the new root-scoped lock",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

// A process ID is used again after its process ends, and a restarted container
// starts again at ID 1. Only the start time tells such a lock from a live one.
for (const { name, processStartTime, refused } of [
  { name: "reused-id", processStartTime: "an earlier process", refused: false },
  { name: "unknown-start", processStartTime: null, refused: true },
]) {
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), `genes-session-${name}-`)),
  );
  try {
    const layout = resolveSessionLayout(
      root,
      `fixture-${name}`,
      "src-gen/index.ts",
      ".genes/state",
    );
    const lockFiles = [
      path.join(root, ".genes/tooling/session-locks/project.json"),
      path.join(root, ...layout.sessionLockRelative.split("/")),
      path.join(root, ...layout.legacySessionLockRelative.split("/")),
    ];
    const first = acquireSessionLock(layout);
    const crashed = lockFiles.map((file) => {
      const record = JSON.parse(readFileSync(file, "utf8")) as Record<
        string,
        CanonicalJson
      >;
      assert.equal(record.pid, process.pid);
      assert.notEqual(record.processStartTime, undefined);
      return `${canonicalJson({ ...record, processStartTime })}\n`;
    });
    first.release();
    lockFiles.forEach((file, index) => {
      writeFileSync(file, crashed[index]!, "utf8");
    });
    if (refused) {
      assert.throws(
        () => acquireSessionLock(layout),
        /another development session already owns this project/u,
        "without a start time, a running process with the ID is the owner",
      );
    } else {
      acquireSessionLock(layout).release();
      assert.deepEqual(
        lockFiles.filter((file) => existsSync(file)),
        [],
        "locks of an earlier process with the same ID must be replaced",
      );
    }
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-alias-authority-")),
  );
  try {
    const lower = resolveSessionLayout(
      root,
      "fixture-alias-authority",
      "src-gen/index.ts",
      ".genes/state-a",
    );
    const upper = resolveSessionLayout(
      root,
      "fixture-alias-authority",
      "SRC-GEN/index.ts",
      ".genes/state-b",
    );
    assert.equal(lower.sessionLockRelative, upper.sessionLockRelative);
    assert.equal(lower.transactionRelative, upper.transactionRelative);
    assert.equal(lower.generationMarkerRelative, upper.generationMarkerRelative);
    assert.equal(sessionProjectDigest(lower), sessionProjectDigest(upper));
    assert.equal(
      admissionDigest(lower, "a".repeat(64), { fixture: "alias" }),
      admissionDigest(upper, "a".repeat(64), { fixture: "alias" }),
    );

    const lock = acquireSessionLock(lower);
    try {
      assert.throws(() => acquireSessionLock(upper), /already owns/u);
    } finally {
      lock.release();
    }
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-root-owner-")),
  );
  try {
    const first = resolveSessionLayout(
      root,
      "fixture-root-owner",
      "src-gen/index.ts",
      ".genes/state-a",
    );
    const second = resolveSessionLayout(
      root,
      "fixture-root-owner",
      "src-gen/other.ts",
      ".genes/state-b",
    );
    assert.equal(first.sessionLockRelative, second.sessionLockRelative);
    assert.equal(first.transactionRelative, second.transactionRelative);
    assert.notEqual(
      admissionDigest(first, "a".repeat(64), { fixture: "root-owner" }),
      admissionDigest(second, "a".repeat(64), { fixture: "root-owner" }),
    );
    const lock = acquireSessionLock(first);
    try {
      claimSessionRootOwner(first);
      assert.throws(() => acquireSessionLock(second), /already owns/u);
    } finally {
      lock.release();
    }
    mkdirSync(path.join(root, "src-gen"), { recursive: true });
    const competing = acquireSessionLock(second);
    try {
      assert.throws(
        () => claimSessionRootOwner(second),
        /already bound to a different development-session entry/u,
        "an existing public root still keeps one entry owner after the first session exits",
      );
    } finally {
      competing.release();
    }
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

for (const corruption of ["truncated", "noncanonical", "symlink"] as const) {
  if (corruption === "symlink" && process.platform === "win32") continue;
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), `genes-session-root-owner-${corruption}-`)),
  );
  try {
    const layout = resolveSessionLayout(
      root,
      `fixture-root-owner-${corruption}`,
      "src-gen/index.ts",
      ".genes/state",
    );
    const initial = acquireSessionLock(layout);
    claimSessionRootOwner(layout);
    initial.release();
    const owner = path.join(root, ...layout.rootOwnerRelative.split("/"));
    if (corruption === "truncated") {
      writeFileSync(owner, '{"protocol":', "utf8");
    } else if (corruption === "noncanonical") {
      const decoded: unknown = JSON.parse(readFileSync(owner, "utf8"));
      writeFileSync(owner, `${JSON.stringify(decoded, null, 2)}\n`, "utf8");
    } else {
      const target = path.join(root, "owner-target.json");
      writeFileSync(target, readFileSync(owner));
      rmSync(owner, { force: true });
      symlinkSync(target, owner);
    }
    const lock = acquireSessionLock(layout);
    try {
      assert.throws(
        () => claimSessionRootOwner(layout),
        /root owner is invalid|root owner is a symbolic link|already bound to a different/u,
      );
    } finally {
      lock.release();
    }
    assert.equal(
      existsSync(path.join(root, ...layout.sessionLockRelative.split("/"))),
      false,
      "a rejected owner must release the temporary lifetime lock",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-root-owner-torn-write-")),
  );
  try {
    const layout = resolveSessionLayout(
      root,
      "fixture-root-owner-torn-write",
      "src-gen/index.ts",
      ".genes/state",
    );
    const initial = acquireSessionLock(layout);
    claimSessionRootOwner(layout);
    initial.release();
    const owner = path.join(root, ...layout.rootOwnerRelative.split("/"));
    const complete = readFileSync(owner, "utf8");
    writeFileSync(owner, complete.slice(0, Math.floor(complete.length / 2)), "utf8");
    writeFileSync(`${owner}.next`, "unfinished private bytes", "utf8");

    const recovered = acquireSessionLock(layout);
    assert.throws(
      () => claimSessionRootOwner(layout),
      /root owner is invalid/u,
      "a torn final owner fails closed instead of being repaired from absence alone",
    );
    recovered.release();
    assert.equal(
      existsSync(`${owner}.next`),
      false,
      "a restart removes only the uncommitted private owner file",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

await withHarness(
  "root-v2-admission-recovery",
  async (harness) => {
    harness.compiler.steps.push({ content: "export const current = true;\n" });
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(
      harness.session.state.kind,
      "ready",
      `a valid root-owned publication saved before supplemental files were added must survive an upgrade restart: ${JSON.stringify(harness.session.state)}`,
    );
    assert.equal((await harness.session.firstAccepted).generation, 1);
  },
  (dependencies, root) => {
    const layout = resolveSessionLayout(
      root,
      "fixture-root-v2-admission-recovery",
      "src-gen/index.ts",
      ".genes/dev",
    );
    const setupLock = acquireSessionLock(layout);
    try {
      claimSessionRootOwner(layout);
    } finally {
      setupLock.release();
    }
    mkdirSync(layout.publicOutputRoot, { recursive: true });
    writeFileSync(
      layout.publicOutputFile,
      "export const legacy = true;\n",
      "utf8",
    );
    writeFileSync(
      path.join(layout.publicOutputRoot, manifestName(layout.outputIdentity)),
      `genes-output-manifest-v2\nowner-base64:${Buffer.from(layout.outputIdentity).toString("base64")}\n${layout.outputIdentity}\n`,
      "utf8",
    );
    const live = readGenesOutput(
      layout.publicOutputRoot,
      layout.outputIdentity,
      true,
    )!;
    const marker = `${canonicalJson({
      protocol: "genes.tooling.accepted-generation.v2",
      sessionNonce: "root-v2-session",
      generation: 4,
      revision: 7,
      acceptedAt: 999_999,
      manifestDigest: live.manifestDigest,
      publicOutputRoot: layout.publicOutputRootAuthority,
      publicOutputRootPath: layout.publicOutputRootRelative ?? ".",
      publicEntry: layout.publicEntryAuthority,
      publicEntryPath: layout.publicOutputRelative,
    })}\n`;
    const markerPath = path.join(
      root,
      ...layout.generationMarkerRelative.split("/"),
    );
    mkdirSync(path.dirname(markerPath), { recursive: true });
    writeFileSync(markerPath, marker, { mode: 0o600 });
    const rootV2Authorization = canonicalDigest({
      protocol: "genes.tooling.development-session-admission.v2",
      projectIdentity: sessionProjectDigest(layout),
      publicOutputRoot: layout.publicOutputRootAuthority,
      publicEntry: layout.publicEntryAuthority,
      manifestDigest: live.manifestDigest,
      validatorPolicyFacts: { policy: "fixture" },
    } as CanonicalJson);
    const absent = Object.freeze({ kind: "absent" as const });
    const plan: PublicationPlan = Object.freeze({
      protocol: ARTIFACT_PLAN_PROTOCOL,
      version: ARTIFACT_PLAN_VERSION,
      projectIdentity: sessionProjectDigest(layout),
      authorizationDigest: rootV2Authorization,
      transactionRoot: layout.transactionRelative,
      stageRoot: `${layout.candidatesRelative}/root-v2-recovery`,
      artifacts: Object.freeze([]),
      commitMarker: Object.freeze({
        path: layout.generationMarkerRelative,
        prior: absent,
        next: absent,
        stagedPath: null,
      }),
    });
    return {
      ...dependencies,
      recover: async (options) => {
        if (options.transactionRoot === layout.legacyTransactionRelative) {
          return { action: "none", transactionId: null };
        }
        assert.equal(
          await options.admitIntended(plan),
          true,
          "recovery must use the v2 digest shape recorded by the saved marker",
        );
        return { action: "committed", transactionId: "a".repeat(64) };
      },
    };
  },
  (options) => ({
    ...options,
    validate: async (_tree, context) =>
      context.recovery
        ? {
            ok: true,
            artifacts: [
              {
                path: "new-validator/receipt.json",
                content: "{\"new\":true}\n",
              },
            ],
          }
        : { ok: true },
  }),
);

await withHarness(
  "root-v3-admission-recovery",
  async (harness) => {
    harness.compiler.steps.push({ content: "export const current = true;\n" });
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(
      harness.session.state.kind,
      "ready",
      `a saved version-3 publication must remain readable after the marker format grows: ${JSON.stringify(harness.session.state)}`,
    );
  },
  (dependencies, root) => {
    const layout = resolveSessionLayout(
      root,
      "fixture-root-v3-admission-recovery",
      "src-gen/index.ts",
      ".genes/dev",
    );
    const setupLock = acquireSessionLock(layout);
    try {
      claimSessionRootOwner(layout);
    } finally {
      setupLock.release();
    }
    const live = seedOwnedOutput(layout, "export const recovered = true;\n");
    const receiptPath = "generated-evidence/legacy-receipt.json";
    const receiptBytes = "{\"legacy\":true}\n";
    const receiptAbsolute = path.join(root, ...receiptPath.split("/"));
    mkdirSync(path.dirname(receiptAbsolute), { recursive: true });
    writeFileSync(receiptAbsolute, receiptBytes, { mode: 0o644 });
    const legacySupplemental = [
      {
        path: receiptPath,
        sha256: sha256Bytes(receiptBytes),
        sizeBytes: Buffer.byteLength(receiptBytes),
        mode: 0o644,
      },
    ] as const;
    const marker = `${canonicalJson({
      protocol: "genes.tooling.accepted-generation.v3",
      sessionNonce: "root-v3-session",
      generation: 4,
      revision: 7,
      acceptedAt: 999_999,
      manifestDigest: live.manifestDigest,
      publicOutputRoot: layout.publicOutputRootAuthority,
      publicOutputRootPath: layout.publicOutputRootRelative ?? ".",
      publicEntry: layout.publicEntryAuthority,
      publicEntryPath: layout.publicOutputRelative,
      supplementalFiles: legacySupplemental,
    } as CanonicalJson)}\n`;
    const markerPath = path.join(
      root,
      ...layout.generationMarkerRelative.split("/"),
    );
    mkdirSync(path.dirname(markerPath), { recursive: true });
    writeFileSync(markerPath, marker, { mode: 0o600 });
    const plan: PublicationPlan = Object.freeze({
      protocol: ARTIFACT_PLAN_PROTOCOL,
      version: ARTIFACT_PLAN_VERSION,
      projectIdentity: sessionProjectDigest(layout),
      authorizationDigest: canonicalDigest({
        protocol: "genes.tooling.development-session-admission.v3",
        projectIdentity: sessionProjectDigest(layout),
        publicOutputRoot: layout.publicOutputRootAuthority,
        publicEntry: layout.publicEntryAuthority,
        manifestDigest: live.manifestDigest,
        supplementalFiles: legacySupplemental,
        validatorPolicyFacts: { policy: "fixture" },
      } as CanonicalJson),
      transactionRoot: layout.transactionRelative,
      stageRoot: `${layout.candidatesRelative}/root-v3-recovery`,
      artifacts: Object.freeze([]),
      commitMarker: Object.freeze({
        path: layout.generationMarkerRelative,
        prior: Object.freeze({ kind: "absent" as const }),
        next: Object.freeze({ kind: "absent" as const }),
        stagedPath: null,
      }),
    });
    return {
      ...dependencies,
      recover: async (options) => {
        if (options.transactionRoot === layout.legacyTransactionRelative) {
          return { action: "none", transactionId: null };
        }
        assert.equal(
          await options.admitIntended(plan),
          true,
          "recovery must accept the exact admission digest written by the older version-3 format",
        );
        return { action: "committed", transactionId: "c".repeat(64) };
      },
    };
  },
  (options) => ({
    ...options,
    validate: async (_tree, context) =>
      context.recovery
        ? {
            ok: true,
            artifacts: [
              {
                path: "generated-evidence/legacy-receipt.json",
                content: "{\"legacy\":true}\n",
              },
              {
                path: "generated-evidence/new-receipt.json",
                content: "{\"new\":true}\n",
              },
            ],
          }
        : { ok: true },
  }),
);

{
  let recoveryChecked = false;
  await withHarness(
    "recovery-rejects-changed-validator-artifact",
    async (harness) => {
      harness.compiler.steps.push({ content: "export const current = true;\n" });
      await harness.session.start();
      await harness.session.waitForIdle();
      assert.equal(
        recoveryChecked,
        true,
        "restart must ask the host to check the intended recovered files",
      );
      assert.equal(
        harness.session.state.kind,
        "ready",
        `a stale recovered receipt must be refused before the new revision builds: ${JSON.stringify(harness.session.state)}`,
      );
    },
    (dependencies, root) => {
      const layout = resolveSessionLayout(
        root,
        "fixture-recovery-rejects-changed-validator-artifact",
        "src-gen/index.ts",
        ".genes/dev",
      );
      const setupLock = acquireSessionLock(layout);
      try {
        claimSessionRootOwner(layout);
      } finally {
        setupLock.release();
      }
      const live = seedOwnedOutput(layout, "export const recovered = true;\n");
      const receiptPath = "generated-haxe/host-receipt.json";
      const receiptBytes = "{\"accepted\":1}\n";
      const receiptAbsolute = path.join(root, ...receiptPath.split("/"));
      mkdirSync(path.dirname(receiptAbsolute), { recursive: true });
      writeFileSync(receiptAbsolute, receiptBytes, { mode: 0o644 });
      const supplemental = Object.freeze([
        Object.freeze({
          source: "validator" as const,
          path: receiptPath,
          sha256: sha256Bytes(receiptBytes),
          sizeBytes: Buffer.byteLength(receiptBytes),
          mode: 0o644,
        }),
      ]);
      const marker = acceptedGenerationBytes(
        layout,
        {
          sessionNonce: "recovered-receipt",
          generation: 2,
          revision: 3,
          acceptedAt: 999_999,
          manifestDigest: live.manifestDigest,
        },
        supplemental,
      );
      const markerPath = path.join(
        root,
        ...layout.generationMarkerRelative.split("/"),
      );
      mkdirSync(path.dirname(markerPath), { recursive: true });
      writeFileSync(markerPath, marker, { mode: 0o600 });
      const plan: PublicationPlan = Object.freeze({
        protocol: ARTIFACT_PLAN_PROTOCOL,
        version: ARTIFACT_PLAN_VERSION,
        projectIdentity: sessionProjectDigest(layout),
        authorizationDigest: admissionDigest(
          layout,
          live.manifestDigest,
          { policy: "fixture" },
          supplemental,
        ),
        transactionRoot: layout.transactionRelative,
        stageRoot: `${layout.candidatesRelative}/recovered-receipt`,
        artifacts: Object.freeze([]),
        commitMarker: Object.freeze({
          path: layout.generationMarkerRelative,
          prior: Object.freeze({ kind: "absent" as const }),
          next: Object.freeze({ kind: "absent" as const }),
          stagedPath: null,
        }),
      });
      return {
        ...dependencies,
        recover: async (options) => {
          if (options.transactionRoot === layout.legacyTransactionRelative) {
            return { action: "none", transactionId: null };
          }
          recoveryChecked = true;
          assert.equal(
            await options.admitIntended(plan),
            false,
            "recovery must reject a validator receipt whose new bytes differ from the saved live receipt",
          );
          return { action: "rolled-back", transactionId: "b".repeat(64) };
        },
      };
    },
    (options) => ({
      ...options,
      validate: async (_tree, context) =>
        context.recovery
          ? {
              ok: true,
              artifacts: [
                {
                  path: "generated-haxe/host-receipt.json",
                  content: "{\"accepted\":2}\n",
                },
              ],
            }
          : { ok: true },
    }),
  );
}

assert.equal(
  recoveredArtifactsMatchPublishedFiles(
    [],
    [
      {
        source: "validator",
        path: "generated-evidence/receipt.json",
        sha256: "a".repeat(64),
        sizeBytes: 2,
        mode: 0o644,
      },
    ],
  ),
  false,
  "recovery must not keep a saved validator receipt when validation no longer returns it",
);
assert.equal(
  recoveredArtifactsMatchPublishedFiles(
    [],
    [
      {
        source: "prepared",
        path: "generated-haxe/FeatureFacts.hx",
        sha256: "b".repeat(64),
        sizeBytes: 2,
        mode: 0o644,
      },
    ],
  ),
  true,
  "recovery does not ask validation to reproduce a file owned by preparation",
);

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-control-output-")),
  );
  try {
    assert.throws(
      () =>
        resolveSessionLayout(
          root,
          "fixture-control-output",
          ".genes/tooling/session-locks/app.ts",
          ".genes/dev",
        ),
      /stable session-control/u,
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-control-marker-")),
  );
  try {
    const layout = resolveSessionLayout(
      root,
      "fixture-control-marker",
      "src-gen/index.ts",
      ".genes/dev",
    );
    const markerPath = path.join(
      root,
      ...layout.generationMarkerRelative.split("/"),
    );
    mkdirSync(path.dirname(markerPath), { recursive: true });
    writeFileSync(
      markerPath,
      `${canonicalJson({
        protocol: "genes.tooling.accepted-generation.v4",
        sessionNonce: "control-marker",
        generation: 1,
        revision: 1,
        acceptedAt: 1,
        manifestDigest: "a".repeat(64),
        publicOutputRoot: layout.publicOutputRootAuthority,
        publicOutputRootPath: layout.publicOutputRootRelative ?? ".",
        publicEntry: layout.publicEntryAuthority,
        publicEntryPath: layout.publicOutputRelative,
        supplementalFiles: [
          {
            source: "prepared",
            path: ".genes/tooling/session-locks/host.json",
            sha256: "b".repeat(64),
            sizeBytes: 2,
            mode: 0o600,
          },
        ],
      } as CanonicalJson)}\n`,
      "utf8",
    );
    assert.throws(
      () => readPublishedMarker(layout),
      /accepted supplemental file overlaps private state or stable session-control files/u,
      "a saved marker cannot turn a session control file into ordinary generated output",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const scratch = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-linked-marker-parent-")),
  );
  try {
    const projectRoot = path.join(scratch, "project");
    const outsideRoot = path.join(scratch, "outside");
    mkdirSync(projectRoot);
    mkdirSync(outsideRoot);
    const scope = {
      projectRoot,
      projectIdentity: "fixture-linked-marker-parent",
      publicOutputFile: "src-gen/index.ts",
      stateDirectory: ".state",
    };
    const layout = resolveSessionLayout(
      scope.projectRoot, scope.projectIdentity,
      scope.publicOutputFile, scope.stateDirectory,
    );
    const outsideMarker = path.join(
      outsideRoot,
      ...layout.generationMarkerRelative.split("/").slice(1),
    );
    mkdirSync(path.dirname(outsideMarker), { recursive: true });
    writeFileSync(outsideMarker, "not JSON\n");
    symlinkSync(outsideRoot, path.join(projectRoot, ".genes"));
    assert.throws(
      () => readExistingGenerationMarkerDigest(scope),
      /symlink-traversal/u,
      "the digest helper must reject a linked control parent before reading its marker",
    );
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

await withHarness(
  "prepared-file-cannot-claim-session-controls",
  async (harness) => {
    harness.compiler.steps.push({ content: "export const value = 1;\n" });
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(harness.compiler.calls, 0);
    assert.equal(
      existsSync(
        path.join(harness.root, ".genes/tooling/session-locks/host.json"),
      ),
      false,
    );
  },
  undefined,
  (options) => ({
    ...options,
    prepareRevision: () => ({
      ok: true,
      prepared: {
        classPaths: ["haxe"],
        files: [
          {
            relativePath: "haxe/Prepared.hx",
            content: "class Prepared {}\n",
            publishPath: ".genes/tooling/session-locks/host.json",
          },
        ],
      },
    }),
  }),
);

await withHarness(
  "admitted-file-cannot-claim-sibling-session-controls",
  async (harness) => {
    harness.compiler.steps.push({ content: "export const value = 1;\n" });
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(
      existsSync(
        path.join(
          harness.root,
          ".genes/tooling/session-publications/sibling/receipt.json",
        ),
      ),
      false,
    );
  },
  undefined,
  (options) => ({
    ...options,
    validate: async () => ({
      ok: true,
      artifacts: [
        {
          path: ".genes/tooling/session-publications/sibling/receipt.json",
          content: "{}\n",
        },
      ],
    }),
  }),
);
for (const checkpoint of [
  "after-journal-prepared",
  "after-publish:src-gen/index.ts",
  "after-publish:commit-marker",
] as const) {
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-state-recovery-")),
  );
  try {
    mkdirSync(path.join(root, "src"));
    writeFileSync(path.join(root, "src/Main.hx"), "class Main {}\n", "utf8");
    writeFileSync(
      path.join(root, "build.hxml"),
      "-cp src\n-main Main\n",
      "utf8",
    );
    const fixture = path.join(
      path.dirname(fileURLToPath(import.meta.url)),
      "session-crash-fixture.js",
    );
    const crashed = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-a",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const fromA = true;\n",
        GENES_SESSION_CRASH_AT: checkpoint,
      },
      encoding: "utf8",
    });
    assert.equal(
      crashed.status,
      73,
      `session crash fixture failed at ${checkpoint}: ${crashed.stdout}\n${crashed.stderr}`,
    );
    const layoutA = resolveSessionLayout(
      root,
      "fixture-alternate-state-recovery",
      "src-gen/index.ts",
      ".genes/state-a",
    );
    const restartOutput = "src-gen/index.ts";
    const layoutB = resolveSessionLayout(
      root,
      "fixture-alternate-state-recovery",
      restartOutput,
      ".genes/state-b",
    );
    assert.equal(layoutA.transactionRelative, layoutB.transactionRelative);
    assert.equal(
      layoutA.generationMarkerRelative,
      layoutB.generationMarkerRelative,
    );
    assert.notEqual(layoutA.candidatesRelative, layoutB.candidatesRelative);
    assert.notEqual(layoutA.serverLeaseRelative, layoutB.serverLeaseRelative);

    const recovered = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-b",
        GENES_SESSION_CRASH_OUTPUT: restartOutput,
        GENES_SESSION_CRASH_CONTENT: "export const fromB = true;\n",
      },
      encoding: "utf8",
    });
    assert.equal(
      recovered.status,
      0,
      `alternate-state recovery failed at ${checkpoint}: ${recovered.stdout}\n${recovered.stderr}`,
    );
    assert.equal(
      readFileSync(path.join(root, ...restartOutput.split("/")), "utf8"),
      "export const fromB = true;\n",
    );
    const transactionRoot = path.join(
      root,
      ...layoutA.transactionRelative.split("/"),
    );
    assert.deepEqual(
      existsSync(transactionRoot) ? readdirSync(transactionRoot) : [],
      [],
      "alternate private state must recover and remove the original journal",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

for (const checkpoint of [
  "after-publish:src-gen/index.ts",
  "after-publish:commit-marker",
  "after-cleanup:work-root",
] as const) {
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-compiler-data-recovery-")),
  );
  try {
    mkdirSync(path.join(root, "src"));
    writeFileSync(path.join(root, "src/Main.hx"), "class Main {}\n", "utf8");
    writeFileSync(
      path.join(root, "build.hxml"),
      "-cp src\n-main Main\n",
      "utf8",
    );
    const fixture = path.join(
      path.dirname(fileURLToPath(import.meta.url)),
      "session-crash-fixture.js",
    );
    const crashed = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-a",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const revision = 'A';\n",
        GENES_SESSION_CRASH_COMPILER_DATA: "{\"revision\":\"A\"}\n",
        GENES_SESSION_CRASH_AT: checkpoint,
      },
      encoding: "utf8",
    });
    assert.equal(
      crashed.status,
      73,
      `compiler-data crash fixture failed at ${checkpoint}: ${crashed.stdout}\n${crashed.stderr}`,
    );

    const recovered = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-b",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const revision = 'B';\n",
        GENES_SESSION_CRASH_COMPILER_DATA: "{\"revision\":\"B\"}\n",
      },
      encoding: "utf8",
    });
    assert.equal(
      recovered.status,
      0,
      `compiler-data recovery failed at ${checkpoint}: ${recovered.stdout}\n${recovered.stderr}`,
    );
    assert.equal(
      readFileSync(path.join(root, "src-gen/index.ts"), "utf8"),
      "export const revision = 'B';\n",
      "restart must rebuild target output from the newest source state",
    );
    assert.equal(
      readFileSync(path.join(root, "compiler-data-receipt.json"), "utf8"),
      "{\"revision\":\"B\"}\n",
      "restart must rebuild data-derived public output instead of replaying old validation",
    );
    const layout = resolveSessionLayout(
      root,
      "fixture-alternate-state-recovery",
      "src-gen/index.ts",
      ".genes/state-b",
    );
    const transactionRoot = path.join(
      root,
      ...layout.transactionRelative.split("/"),
    );
    assert.deepEqual(
      existsSync(transactionRoot) ? readdirSync(transactionRoot) : [],
      [],
      "the rebuilt generation must leave no unfinished recovery work",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-legacy-recovery-")),
  );
  try {
    mkdirSync(path.join(root, "src"));
    writeFileSync(path.join(root, "src/Main.hx"), "class Main {}\n", "utf8");
    writeFileSync(path.join(root, "build.hxml"), "-cp src\n-main Main\n", "utf8");
    const fixture = path.join(
      path.dirname(fileURLToPath(import.meta.url)),
      "session-crash-fixture.js",
    );
    const crashed = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-a",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const legacy = true;\n",
        GENES_SESSION_CRASH_AT: "after-publish:commit-marker",
        GENES_SESSION_CRASH_LEGACY_AUTHORITY: "true",
      },
      encoding: "utf8",
    });
    assert.equal(crashed.status, 73, crashed.stderr);
    const layout = resolveSessionLayout(
      root,
      "fixture-alternate-state-recovery",
      "src-gen/index.ts",
      ".genes/state-b",
    );
    assert.equal(
      existsSync(
        path.join(root, ...layout.legacyGenerationMarkerRelative.split("/")),
      ),
      true,
    );
    assert.equal(
      existsSync(path.join(root, ...layout.generationMarkerRelative.split("/"))),
      false,
    );

    const recovered = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-b",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const current = true;\n",
      },
      encoding: "utf8",
    });
    assert.equal(recovered.status, 0, recovered.stderr);
    assert.equal(
      readFileSync(path.join(root, "src-gen/index.ts"), "utf8"),
      "export const current = true;\n",
    );
    assert.deepEqual(
      readdirSync(
        path.join(root, ...layout.legacyTransactionRelative.split("/")),
      ),
      [],
      "the upgraded session must finish and remove the old recovery journal",
    );
    assert.equal(
      existsSync(path.join(root, ...layout.generationMarkerRelative.split("/"))),
      true,
      "the accepted upgrade must establish root-scoped recovery state",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

for (const checkpoint of [
  "during-receipt:after-journal-prepared",
  "during-receipt:after-publish:commit-marker",
  "after-receipt",
  "during-fence:after-journal-prepared",
  "during-fence:after-backup:commit-marker",
  "during-fence:after-publish:commit-marker",
  "after-fence",
  "during-owner:after-journal-prepared",
  "during-owner:after-publish:commit-marker",
  "after-owner",
  "during-root-marker:after-journal-prepared",
  "during-root-marker:after-publish:commit-marker",
  "after-root-marker",
] as const) {
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-migration-crash-")),
  );
  try {
    mkdirSync(path.join(root, "src"));
    writeFileSync(path.join(root, "src/Main.hx"), "class Main {}\n", "utf8");
    writeFileSync(path.join(root, "build.hxml"), "-cp src\n-main Main\n", "utf8");
    const layout = resolveSessionLayout(
      root,
      "fixture-alternate-state-recovery",
      "src-gen/index.ts",
      ".genes/state-a",
    );
    const legacy = seedOwnedOutput(layout, "export const legacy = true;\n");
    writeLegacyMarker(layout, legacy.manifestDigest);
    const fixture = path.join(
      path.dirname(fileURLToPath(import.meta.url)),
      "session-crash-fixture.js",
    );
    const crashed = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-a",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_MIGRATION_CRASH_AT: checkpoint,
      },
      encoding: "utf8",
    });
    assert.equal(
      crashed.status,
      74,
      `migration fixture did not stop at ${checkpoint}: ${crashed.stderr}`,
    );

    const restarted = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-b",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const current = true;\n",
      },
      encoding: "utf8",
    });
    assert.equal(
      restarted.status,
      0,
      `migration restart failed after ${checkpoint}: ${restarted.stderr}`,
    );
    assert.equal(
      readFileSync(path.join(root, "src-gen/index.ts"), "utf8"),
      "export const current = true;\n",
    );
    const fence = JSON.parse(
      readFileSync(
        path.join(root, ...layout.legacyGenerationMarkerRelative.split("/")),
        "utf8",
      ),
    ) as Record<string, unknown>;
    assert.equal(
      fence.protocol,
      "genes.tooling.development-session-legacy-fence.v1",
    );
    assert.equal(
      existsSync(
        path.join(root, ...layout.authorityMigrationReceiptRelative.split("/")),
      ),
      true,
    );
    for (const step of ["receipt", "fence", "owner", "root-marker"] as const) {
      const transaction = path.join(
        root,
        ...`${layout.authorityMigrationRelative}/transactions/${step}`.split("/"),
      );
      assert.deepEqual(
        existsSync(transaction) ? readdirSync(transaction) : [],
        [],
        `restart must remove the ${step} migration journal after ${checkpoint}`,
      );
    }
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-alias-recovery-")),
  );
  try {
    mkdirSync(path.join(root, "src"));
    writeFileSync(path.join(root, "src/Main.hx"), "class Main {}\n", "utf8");
    writeFileSync(
      path.join(root, "build.hxml"),
      "-cp src\n-main Main\n",
      "utf8",
    );
    const fixture = path.join(
      path.dirname(fileURLToPath(import.meta.url)),
      "session-crash-fixture.js",
    );
    const crashed = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-a",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_AT: "after-journal-prepared",
      },
      encoding: "utf8",
    });
    assert.equal(crashed.status, 73, crashed.stderr);
    const original = resolveSessionLayout(
      root,
      "fixture-alternate-state-recovery",
      "src-gen/index.ts",
      ".genes/state-a",
    );
    const alias = resolveSessionLayout(
      root,
      "fixture-alternate-state-recovery",
      "SRC-GEN/index.ts",
      ".genes/state-b",
    );
    assert.equal(original.transactionRelative, alias.transactionRelative);
    await recoverArtifacts({
      projectRoot: root,
      transactionRoot: alias.transactionRelative,
      projectIdentity: sessionProjectDigest(alias),
      admitIntended: async () => true,
    });
    const transactionRoot = path.join(
      root,
      ...original.transactionRelative.split("/"),
    );
    assert.deepEqual(
      existsSync(transactionRoot) ? readdirSync(transactionRoot) : [],
      [],
      "an alias restart must discover and resolve the original journal",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-root-owner-recovery-")),
  );
  try {
    mkdirSync(path.join(root, "src"));
    writeFileSync(path.join(root, "src/Main.hx"), "class Main {}\n", "utf8");
    writeFileSync(path.join(root, "build.hxml"), "-cp src\n-main Main\n", "utf8");
    const fixture = path.join(
      path.dirname(fileURLToPath(import.meta.url)),
      "session-crash-fixture.js",
    );
    const crashed = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-a",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_AT: "after-journal-prepared",
      },
      encoding: "utf8",
    });
    assert.equal(crashed.status, 73, crashed.stderr);
    const competing = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-b",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/other.ts",
      },
      encoding: "utf8",
    });
    assert.notEqual(competing.status, 0);
    assert.match(competing.stderr, /already bound to a different/u);
    const ownerRestart = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-c",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
      },
      encoding: "utf8",
    });
    assert.equal(ownerRestart.status, 0, ownerRestart.stderr);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-foreign-recovery-")),
  );
  try {
    mkdirSync(path.join(root, "src"));
    writeFileSync(path.join(root, "src/Main.hx"), "class Main {}\n", "utf8");
    writeFileSync(path.join(root, "build.hxml"), "-cp src\n-main Main\n", "utf8");
    const fixture = path.join(
      path.dirname(fileURLToPath(import.meta.url)),
      "session-crash-fixture.js",
    );
    const baseline = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-a",
        GENES_SESSION_CRASH_OUTPUT: "first-output/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const baseline = true;\n",
      },
      encoding: "utf8",
    });
    assert.equal(baseline.status, 0, baseline.stderr);

    const crashed = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-b",
        GENES_SESSION_CRASH_OUTPUT: "first-output/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const recovered = true;\n",
        GENES_SESSION_CRASH_SUPPLEMENTAL_PATH: "shared/generated.txt",
        GENES_SESSION_CRASH_SUPPLEMENTAL_CONTENT: "first session\n",
        GENES_SESSION_CRASH_AT: "after-journal-prepared",
      },
      encoding: "utf8",
    });
    assert.equal(crashed.status, 73, crashed.stderr);

    const competing = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-c",
        GENES_SESSION_CRASH_OUTPUT: "second-output/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const competing = true;\n",
        GENES_SESSION_CRASH_SUPPLEMENTAL_PATH: "shared/generated.txt",
        GENES_SESSION_CRASH_SUPPLEMENTAL_CONTENT: "second session\n",
      },
      encoding: "utf8",
    });
    assert.notEqual(
      competing.status,
      0,
      "a different output folder must not publish while another folder has unfinished recovery work",
    );
    assert.match(
      competing.stderr,
      /unfinished update for another output folder/u,
    );
    assert.equal(
      existsSync(path.join(root, "shared/generated.txt")),
      false,
      "the competing session must not publish the shared file",
    );

    const recovered = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-d",
        GENES_SESSION_CRASH_OUTPUT: "first-output/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const recovered = true;\n",
        GENES_SESSION_CRASH_SUPPLEMENTAL_PATH: "shared/generated.txt",
        GENES_SESSION_CRASH_SUPPLEMENTAL_CONTENT: "first session\n",
      },
      encoding: "utf8",
    });
    assert.equal(recovered.status, 0, recovered.stderr);
    assert.equal(
      readFileSync(path.join(root, "shared/generated.txt"), "utf8"),
      "first session\n",
      "the original output folder can recover before another folder starts",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-recovery-input-")),
  );
  try {
    mkdirSync(path.join(root, "src"));
    writeFileSync(path.join(root, "src/Main.hx"), "class Main {}\n", "utf8");
    writeFileSync(path.join(root, "build.hxml"), "-cp src\n-main Main\n", "utf8");
    const fixture = path.join(
      path.dirname(fileURLToPath(import.meta.url)),
      "session-crash-fixture.js",
    );
    const generatedPath = "new-authored-root/GeneratedFacts.hx";
    const baseline = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-input-a",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const baseline = true;\n",
        GENES_SESSION_CRASH_SUPPLEMENTAL_PATH: generatedPath,
        GENES_SESSION_CRASH_SUPPLEMENTAL_CONTENT: "package new_authored_root;\n",
      },
      encoding: "utf8",
    });
    assert.equal(baseline.status, 0, baseline.stderr);

    const crashed = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-input-b",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const removed = true;\n",
        GENES_SESSION_CRASH_AT: `after-backup:${generatedPath}`,
      },
      encoding: "utf8",
    });
    assert.equal(crashed.status, 73, crashed.stderr);
    assert.equal(
      existsSync(path.join(root, ...generatedPath.split("/"))),
      false,
      "the interrupted update leaves the old generated file in its private backup",
    );

    const restart = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-input-c",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const restart = true;\n",
        GENES_SESSION_HXML_ON_WATCH:
          "-cp src\n-cp new-authored-root\n-main Main\n",
      },
      encoding: "utf8",
    });
    assert.notEqual(
      restart.status,
      0,
      "restart must stop when its input graph changes around recovery",
    );
    assert.match(
      restart.stderr,
      /overlaps an authored compiler input/u,
    );
    assert.equal(
      existsSync(path.join(root, ...generatedPath.split("/"))),
      false,
      "recovery must leave the newly authored input path untouched after the startup race",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-alias-restart-")),
  );
  try {
    const caseProbe = path.join(root, "case-probe");
    mkdirSync(caseProbe);
    const caseInsensitive = existsSync(path.join(root, "CASE-PROBE"));
    rmSync(caseProbe, { recursive: true, force: true });
    mkdirSync(path.join(root, "src"));
    writeFileSync(path.join(root, "src/Main.hx"), "class Main {}\n", "utf8");
    writeFileSync(
      path.join(root, "build.hxml"),
      "-cp src\n-main Main\n",
      "utf8",
    );
    const fixture = path.join(
      path.dirname(fileURLToPath(import.meta.url)),
      "session-crash-fixture.js",
    );
    const first = spawnSync(process.execPath, [fixture], {
      cwd: root,
      env: {
        ...process.env,
        GENES_SESSION_CRASH_ROOT: root,
        GENES_SESSION_CRASH_STATE: ".genes/state-a",
        GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
        GENES_SESSION_CRASH_CONTENT: "export const baseline = true;\n",
      },
      encoding: "utf8",
    });
    assert.equal(first.status, 0, first.stderr);
    if (caseInsensitive) {
      const crashed = spawnSync(process.execPath, [fixture], {
        cwd: root,
        env: {
          ...process.env,
          GENES_SESSION_CRASH_ROOT: root,
          GENES_SESSION_CRASH_STATE: ".genes/state-b",
          GENES_SESSION_CRASH_OUTPUT: "src-gen/index.ts",
          GENES_SESSION_CRASH_CONTENT: "export const interrupted = true;\n",
          GENES_SESSION_CRASH_AT: "after-journal-prepared",
        },
        encoding: "utf8",
      });
      assert.equal(crashed.status, 73, crashed.stderr);
      const alias = spawnSync(process.execPath, [fixture], {
        cwd: root,
        env: {
          ...process.env,
          GENES_SESSION_CRASH_ROOT: root,
          GENES_SESSION_CRASH_STATE: ".genes/state-c",
          GENES_SESSION_CRASH_OUTPUT: "SRC-GEN/index.ts",
          GENES_SESSION_CRASH_CONTENT: "export const alias = true;\n",
        },
        encoding: "utf8",
      });
      assert.equal(alias.status, 0, alias.stderr);
      assert.equal(
        readFileSync(path.join(root, "src-gen/index.ts"), "utf8"),
        "export const alias = true;\n",
        "an alias restart may recover when both spellings name the same real output",
      );
    } else {
      // Keep the output folder unchanged here. This branch checks the entry
      // file spelling; changing the folder too would correctly fail at the
      // earlier folder-ownership check and hide the behavior under test.
      const alias = spawnSync(process.execPath, [fixture], {
        cwd: root,
        env: {
          ...process.env,
          GENES_SESSION_CRASH_ROOT: root,
          GENES_SESSION_CRASH_STATE: ".genes/state-b",
          GENES_SESSION_CRASH_OUTPUT: "src-gen/INDEX.ts",
        },
        encoding: "utf8",
      });
      assert.notEqual(alias.status, 0);
      assert.match(alias.stderr, /use that original public output path/u);
    }
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

if (process.platform !== "win32") {
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-symlink-identity-")),
  );
  try {
    const realDirectory = path.join(root, "real-directory");
    const alias = path.join(root, "alias-directory");
    mkdirSync(realDirectory);
    symlinkSync(realDirectory, alias);
    assert.equal(
      samePhysicalSessionPath(realDirectory, alias, "directory"),
      false,
      "a symbolic link cannot prove that two path spellings are a native case alias",
    );
    const realFile = path.join(root, "real-file.ts");
    const fileAlias = path.join(root, "alias-file.ts");
    writeFileSync(realFile, "// real\n", "utf8");
    symlinkSync(realFile, fileAlias);
    assert.equal(
      samePhysicalSessionPath(realFile, fileAlias, "file"),
      false,
      "a symbolic link cannot prove that two entry spellings are a native case alias",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

if (process.platform !== "win32") {
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-symlink-case-probe-")),
  );
  try {
    const realProbe = path.join(root, "case-probe");
    mkdirSync(realProbe);
    const caseInsensitive = existsSync(path.join(root, "CASE-PROBE"));
    rmSync(realProbe, { recursive: true, force: true });
    if (!caseInsensitive) {
      const lower = resolveSessionLayout(
        root,
        "fixture-symlink-case-probe",
        "src-gen/index.ts",
        ".genes/state-a",
      );
      mkdirSync(path.join(root, "src-gen"));
      writeFileSync(path.join(root, "src-gen/index.ts"), "// lower\n", "utf8");
      const first = acquireSessionLock(lower);
      claimSessionRootOwner(lower);
      first.release();

      // On a case-sensitive filesystem these are two different output roots.
      // A `.GENES` symlink must not make the second spelling look like a safe
      // case-only alias of the first root.
      symlinkSync(path.join(root, ".genes"), path.join(root, ".GENES"));
      mkdirSync(path.join(root, "SRC-GEN"));
      writeFileSync(path.join(root, "SRC-GEN/index.ts"), "// upper\n", "utf8");
      const upper = resolveSessionLayout(
        root,
        "fixture-symlink-case-probe",
        "SRC-GEN/index.ts",
        ".genes/state-b",
      );
      const upperLock = acquireSessionLock(upper);
      try {
        assert.throws(
          () => claimSessionRootOwner(upper),
          /already bound to a different development-session entry/u,
        );
      } finally {
        upperLock.release();
      }
    }
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-layout-")),
  );
  try {
    assert.throws(
      () =>
        resolveSessionLayout(
          root,
          "invalid-overlap",
          "src-gen/index.ts",
          "src-gen/.genes",
        ),
      /must not overlap/u,
      "private state must never live below the public generated tree",
    );
    assert.throws(
      () =>
        resolveSessionLayout(
          root,
          "invalid-portable-alias-overlap",
          "src-gen/index.ts",
          "SRC-GEN/.genes",
        ),
      /must not overlap/u,
      "portable aliases of the generated tree must not contain private state",
    );
    for (const stateDirectory of [
      ".genes",
      ".genes/tooling",
      ".GENES/TOOLING/private",
    ] as const) {
      assert.throws(
        () =>
          resolveSessionLayout(
            root,
            `invalid-control-overlap-${stateDirectory}`,
            "src-gen/index.ts",
            stateDirectory,
          ),
        /stable session-control directory must not overlap/u,
        "caller-selected private state must not contain stable locks or recovery authority",
      );
    }
    for (const publicOutput of [
      "index.ts",
      ".genes/index.ts",
      ".genes/tooling/generated/index.ts",
      ".GENES/TOOLING/generated/index.ts",
    ] as const) {
      assert.throws(
        () =>
          resolveSessionLayout(
            root,
            `invalid-public-control-overlap-${publicOutput}`,
            publicOutput,
            ".private/session-state",
          ),
        /public output root and stable session-control directory must not overlap/u,
      );
    }
    assert.throws(
      () =>
        resolveSessionLayout(
          root,
          "invalid-reserved-public-prefix",
          "@external/index.ts",
          ".genes/dev-reserved-prefix",
        ),
      /reserved for private external-input names/u,
      "public output must not use the private external-input namespace",
    );
    assert.throws(
      () =>
        resolveSessionLayout(
          root,
          "invalid-normalization-alias",
          "src-ge\u0301n/index.ts",
          ".genes/dev-normalization",
        ),
      /path-escape/u,
      "non-NFC output spellings must fail before they can create another authority scope",
    );
    assert.throws(
      () =>
        resolveSessionLayout(
          root,
          "invalid-escape",
          "../outside/index.ts",
          ".genes/dev",
        ),
      /escapes projectRoot/u,
      "the public output must stay inside the project ownership root",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

for (const invalidArgs of [
  ["build.hxml", "--connect", "6000"],
  ["build.hxml", "-D", "genes.output=stolen.ts"],
  ["build.hxml", "-D", "genes.tooling.compiler-data=stolen"],
  ["build.hxml", "--next"],
  ["build.hxml", "--each"],
]) {
  assert.throws(() =>
    snapshotHaxeInvocation({
      executable: "haxe",
      cwd: process.cwd(),
      args: invalidArgs,
      ioPolicy: "haxe-4.3.7-development-js-v1",
      compatibilityFacts: { fixture: invalidArgs.join(" ") },
    }),
  );
}

await withHarness(
  "neko-library-path-is-session-safe",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    assert.equal(harness.compiler.calls, 1);
    assert.equal(
      harness.compiler.invocations[0]!.arguments.includes("--neko-lib-path"),
      true,
    );
  },
  undefined,
  (options, root) => {
    mkdirSync(path.join(root, "ndll"));
    writeFileSync(
      path.join(root, "build.hxml"),
      "-cp src\n-main Main\n--neko-lib-path ndll\n",
      "utf8",
    );
    return options;
  },
);

await withHarness(
  "neko-library-path-stays-inside-an-allowed-root",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(harness.compiler.calls, 0);
  },
  undefined,
  (options, root) => {
    writeFileSync(
      path.join(root, "build.hxml"),
      "-cp src\n-main Main\n--neko-lib-path ..\n",
      "utf8",
    );
    return options;
  },
);

for (const forbidden of [
  "-D genes.output=src-gen/index.ts",
  "-D genes.tooling.prepared=caller-owned",
  "-D genes.tooling.compiler-data=caller-owned",
  "--connect 6000",
  "--wait 6000",
  "--server-listen 127.0.0.1:6000",
  "--server-connect 127.0.0.1:6000",
  "--run Main",
  "-cmd touch-public",
  "--interp",
  "-x Main",
  "--xml public-api.xml",
  "-xml public-api.xml",
  "--json public-api.json",
  "-js public.js",
  "--js public.js",
  "-swf public.swf",
  "--swf public.swf",
  "--neko public.n",
  "-neko public.n",
  "--php public-php",
  "-php public-php",
  "--cpp public-cpp",
  "-cpp public-cpp",
  "-cppia public.cppia",
  "--cs public-cs",
  "-cs public-cs",
  "--java public-java",
  "-java public-java",
  "--jvm public.jar",
  "--python public.py",
  "-python public.py",
  "--lua public.lua",
  "-lua public.lua",
  "--hl public.hl",
  "-hl public.hl",
  "--cppia public.cppia",
  "--no-output",
  "--display Main.hx@0",
  "--prompt",
  "-prompt",
  "--version",
  "-version",
  "--help",
  "-help",
  "-h",
  "--help-defines",
  "--help-user-defines",
  "--help-metas",
  "--help-user-metas",
  "--haxelib-global",
  "-C alternate",
  "--cwd alternate",
  "-r asset.txt",
  "-resource asset.txt",
  "--resource asset.txt",
  "--swf-lib native.swf",
  "-swf-lib native.swf",
  "--java-lib native.jar",
  "-java-lib native.jar",
  "--net-lib native.dll",
  "-net-lib native.dll",
  "--net-std native-root",
  "-net-std native-root",
  "--c-arg native-argument",
  "-c-arg native-argument",
  "-D dump",
  "-D dump-path=public-dump",
  "-D dump-dependencies",
  "-D message.log-file=public-messages.log",
  "-D gen_hx_classes",
  "--next",
  "--each",
]) {
  await withHarness(
    `nested-policy-${forbidden.replaceAll(/[^A-Za-z0-9]+/gu, "-")}`,
    async (harness) => {
      const sentinel = path.join(harness.root, "src-gen/index.ts");
      mkdirSync(path.dirname(sentinel), { recursive: true });
      writeFileSync(sentinel, "// unchanged sentinel\n", "utf8");
      writeFileSync(path.join(harness.root, "nested.hxml"), `${forbidden}\n`, "utf8");
      writeFileSync(path.join(harness.root, "build.hxml"), "nested.hxml\n", "utf8");
      await harness.session.start();
      assert.equal(harness.session.state.kind, "blocked");
      assert.equal(harness.compiler.calls, 0);
      assert.equal(readFileSync(sentinel, "utf8"), "// unchanged sentinel\n");
    },
  );
}

const lexicalPolicyFixtures: readonly {
  readonly name: string;
  readonly hxml: string;
  readonly env: Readonly<Record<string, string>>;
}[] = [
  {
    name: "quoted-xml",
    hxml: '"--xml public-api.xml"\n',
    env: {},
  },
  {
    name: "percent-option-injection",
    hxml: "%EFFECT%\npublic-api.xml\n",
    env: { EFFECT: "--xml" },
  },
] as const;
for (const fixture of lexicalPolicyFixtures) {
  await withHarness(
    `haxe-lexical-policy-${fixture.name}`,
    async (harness) => {
      await harness.session.start();
      assert.equal(harness.session.state.kind, "blocked");
      assert.equal(harness.compiler.calls, 0);
      assert.equal(existsSync(path.join(harness.root, "public-api.xml")), false);
    },
    undefined,
    (options, root) => {
      writeFileSync(path.join(root, "build.hxml"), fixture.hxml, "utf8");
      return {
        ...options,
        resolveInvocation: () => ({
          executable: "haxe",
          cwd: root,
          args: ["build.hxml"],
          env: fixture.env,
          ioPolicy: "haxe-4.3.7-development-js-v1",
          compatibilityFacts: { fixture: fixture.name },
        }),
      };
    },
  );
}

await withHarness(
  "invocation-hxml-owns-entry-closure",
  async (harness) => {
    writeFileSync(
      path.join(harness.root, "different.hxml"),
      "-cp src\n-main Main\n",
      "utf8",
    );
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    assert.equal(harness.compiler.calls, 1);
  },
  undefined,
  (options) => ({
    ...options,
    resolveInvocation: () => ({
      executable: "haxe",
      cwd: options.projectRoot,
      args: ["different.hxml"],
      ioPolicy: "haxe-4.3.7-development-js-v1",
      compatibilityFacts: { fixture: "wrong-closure" },
    }),
  }),
);

await withHarness(
  "invocation-hxml-owns-entry-order",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    assert.equal(harness.compiler.calls, 1);
  },
  undefined,
  (options, root) => {
    writeFileSync(path.join(root, "first.hxml"), "-cp src\n", "utf8");
    writeFileSync(path.join(root, "second.hxml"), "-main Main\n", "utf8");
    return {
      ...options,
      resolveInvocation: () => ({
        executable: "haxe",
        cwd: root,
        args: ["second.hxml", "first.hxml"],
        ioPolicy: "haxe-4.3.7-development-js-v1",
        compatibilityFacts: { fixture: "wrong-entry-order" },
      }),
    };
  },
);

await withHarness(
  "invocation-owns-working-directory",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    assert.equal(harness.compiler.calls, 1);
  },
  undefined,
  (options, root) => {
    const nested = path.join(root, "nested");
    mkdirSync(nested);
    mkdirSync(path.join(nested, "src"));
    return {
      ...options,
      resolveInvocation: () => ({
        executable: "haxe",
        cwd: nested,
        args: ["../build.hxml"],
        ioPolicy: "haxe-4.3.7-development-js-v1",
        compatibilityFacts: { fixture: "wrong-working-directory" },
      }),
    };
  },
);

await withHarness(
  "invocation-extra-arguments",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(harness.compiler.calls, 0);
  },
  undefined,
  (options, root) => ({
    ...options,
    resolveInvocation: () => ({
      executable: "haxe",
      cwd: root,
      args: ["build.hxml", "-cp", "../shared"],
      ioPolicy: "haxe-4.3.7-development-js-v1",
      compatibilityFacts: { fixture: "extra-arguments" },
    }),
  }),
);

{
  const outside = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-outside-source-")),
  );
  const harness = makeHarness("symlinked-class-path-entry");
  try {
    mkdirSync(path.join(outside, "package"));
    writeFileSync(
      path.join(outside, "package", "Hidden.hx"),
      "package package; class Hidden {}\n",
      "utf8",
    );
    symlinkSync(
      path.join(outside, "package"),
      path.join(harness.root, "src", "package"),
    );
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(harness.compiler.calls, 0);
  } finally {
    await harness.session.close();
    rmSync(harness.root, { recursive: true, force: true });
    rmSync(outside, { recursive: true, force: true });
  }
}

await withHarness("hxml-changes-before-execution", async (harness) => {
  harness.compiler.steps.push({
    beforeInvocationGuard: () => {
      writeFileSync(
        path.join(harness.root, "build.hxml"),
        "-D genes.output=src-gen/index.ts\n",
        "utf8",
      );
    },
  });
  await harness.session.start();
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "blocked");
  assert.equal(harness.compiler.calls, 1);
  assert.equal(harness.compiler.modes.length, 0);
  assert.equal(existsSync(path.join(harness.root, "src-gen/index.ts")), false);
});

await withHarness(
  "library-resolution-replans-before-execution",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    assert.equal(harness.compiler.calls, 1);
    assert.equal(harness.compiler.modes.length, 1);
    const executed = harness.compiler.invocations[0]!.arguments;
    assert.equal(executed.includes(path.join(harness.root, "libraries", "first")), false);
    assert.equal(executed.includes(path.join(harness.root, "libraries", "second")), true);
  },
  undefined,
  (options, root) => {
    const first = path.join(root, "libraries", "first");
    const second = path.join(root, "libraries", "second");
    mkdirSync(first, { recursive: true });
    mkdirSync(second, { recursive: true });
    const provenance = path.join(root, "libraries", "sample.hxml");
    writeFileSync(provenance, "# resolver provenance\n", "utf8");
    writeFileSync(
      path.join(root, "build.hxml"),
      "-lib sample\n-main Main\n",
      "utf8",
    );
    let calls = 0;
    return {
      ...options,
      hxml: {
        ...options.hxml,
        resolveLibrary: () => ({
          arguments: ["-cp", ++calls === 1 ? first : second],
          provenanceFiles: [provenance],
        }),
      },
    };
  },
);

{
  const mutableArgs = ["build.hxml"];
  const mutableEnv: Record<string, string> = { SESSION_FLAG: "before" };
  const mutableFacts: { version: string } = { version: "before" };
  let mutateOnNextInventory = false;
  let inventoryCalls = 0;
  const harness = makeHarness(
    "changed-invocation-is-rejected-before-execution",
    (dependencies) => ({
      ...dependencies,
      inventory: async (options) => {
        inventoryCalls += 1;
        if (mutateOnNextInventory) {
          mutateOnNextInventory = false;
          mutableArgs.push("--next", "second.hxml");
          mutableEnv.SESSION_FLAG = "after";
          mutableFacts.version = "after";
        }
        return await inventoryHxml(options);
      },
    }),
    (options) => ({
      ...options,
      resolveInvocation: () => ({
        executable: "haxe",
        cwd: options.projectRoot,
        args: mutableArgs,
        env: mutableEnv,
        ioPolicy: "haxe-4.3.7-development-js-v1",
        compatibilityFacts: mutableFacts,
      }),
    }),
  );
  try {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    assert.equal(harness.compiler.calls, 1);
    // An ordinary source edit reuses the plan: neither the host callback nor
    // the HXML inventory runs again, so a host-side change alone is not seen.
    const inventoryBeforeEdit = inventoryCalls;
    mutateOnNextInventory = true;
    writeFileSync(
      harness.source,
      "class Main { static function main() {} }\n",
      "utf8",
    );
    currentWatch(harness).change(harness.source);
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    assert.equal(inventoryCalls, inventoryBeforeEdit);
    assert.equal(harness.compiler.calls, 2);
    // A changed plan input resolves the plan again. The changed host
    // invocation is then checked before anything executes and rejected; the
    // last good generation stays published.
    currentWatch(harness).change(path.join(harness.root, "build.hxml"));
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "degraded");
    assert.equal(harness.compiler.calls, 2);
    for (const invocation of harness.compiler.invocations) {
      assert.deepEqual(invocation.sourceInvocation.args, ["build.hxml"]);
      assert.equal(invocation.environment.SESSION_FLAG, "before");
      assert.deepEqual(invocation.sourceInvocation.compatibilityFacts, {
        version: "before",
      });
    }
  } finally {
    await harness.session.close();
    rmSync(harness.root, { recursive: true, force: true });
  }
}

const diagnosticCorruptions: Array<{
  readonly name: string;
  readonly apply: (outputRoot: string, owner: string) => void;
}> = [
  {
    name: "missing-manifest",
    apply: (outputRoot, owner) =>
      rmSync(path.join(outputRoot, manifestName(owner)), { force: true }),
  },
  {
    name: "malformed-manifest",
    apply: (outputRoot, owner) =>
      writeFileSync(path.join(outputRoot, manifestName(owner)), "not a manifest\n"),
  },
  {
    name: "candidate-symlink",
    apply: (outputRoot, owner) =>
      symlinkSync(path.join(outputRoot, owner), path.join(outputRoot, "leak.ts")),
  },
  {
    name: "unowned-candidate-file",
    apply: (outputRoot) =>
      writeFileSync(path.join(outputRoot, "unowned.ts"), "// unowned\n"),
  },
];
if (process.platform !== "win32") {
  diagnosticCorruptions.push({
    name: "candidate-special-file",
    apply: (outputRoot) => {
      const fifo = path.join(outputRoot, "special.pipe");
      const result = spawnSync("mkfifo", [fifo], { encoding: "utf8" });
      assert.equal(result.status, 0, result.stderr);
    },
  });
}

for (const corruption of diagnosticCorruptions) {
  await withHarness(`diagnostic-${corruption.name}`, async (harness) => {
    harness.compiler.steps.push({ afterGenerate: corruption.apply });
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    const publicRecord = JSON.stringify({
      snapshot: harness.session.inspect(),
      events: harness.events,
    });
    assert.equal(
      publicRecord.includes(harness.root),
      false,
      `${corruption.name} exposed the absolute project root`,
    );
    assert.equal(
      /revision-\d+-test\d+/u.test(publicRecord),
      false,
      `${corruption.name} exposed a private candidate nonce`,
    );
  });
}

await withHarness("diagnostic-multiple-candidate-paths", async (harness) => {
  harness.compiler.steps.push({
    fail: (candidateOutputFile) =>
      `first ${candidateOutputFile}; second ${candidateOutputFile}`,
  });
  await harness.session.start();
  await harness.session.waitForIdle();
  assert.equal(harness.session.state.kind, "blocked");
  const publicRecord = JSON.stringify({
    snapshot: harness.session.inspect(),
    events: harness.events,
  });
  assert.equal(publicRecord.includes(harness.root), false);
  assert.equal(/revision-\d+-test\d+/u.test(publicRecord), false);
  assert.equal(publicRecord.includes("<private-candidate>"), true);
});

await withHarness(
  "validator-diagnostic-private-path-redaction",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    const publicRecord = JSON.stringify({
      snapshot: harness.session.inspect(),
      events: harness.events,
    });
    assert.equal(publicRecord.includes(harness.root), false);
    const alternateRoot = harness.root
      .split(path.sep)
      .join(path.sep === "/" ? "\\" : "/");
    assert.equal(
      publicRecord.includes(alternateRoot),
      false,
      "host diagnostics must hide private paths written with either slash style",
    );
    assert.equal(/revision-\d+-test\d+/u.test(publicRecord), false);
    assert.equal(publicRecord.includes("<private-candidate>"), true);
  },
  undefined,
  (options) => ({
    ...options,
    validate: async (tree) => {
      const alternateRoot = tree.physicalRoot
        .split(path.sep)
        .join(path.sep === "/" ? "\\" : "/");
      return {
        ok: false,
        diagnostic: {
          code: "HOST_REJECTED",
          message: `candidate ${alternateRoot}`,
          [alternateRoot]: "path used as an object key",
          nested: [
            tree.files[0]!.physicalPath
              .split(path.sep)
              .join(path.sep === "/" ? "\\" : "/"),
            { again: alternateRoot },
          ],
        },
      };
    },
  }),
);

await withHarness(
  "preparation-diagnostic-private-path-redaction",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    const publicRecord = JSON.stringify({
      snapshot: harness.session.inspect(),
      events: harness.events,
    });
    assert.equal(publicRecord.includes(harness.root), false);
    assert.equal(publicRecord.includes("<project>"), true);
  },
  undefined,
  (options, root) => ({
    ...options,
    prepareRevision: () => ({
      ok: false,
      diagnostic: {
        code: "PREPARATION_FAILED",
        message: `could not prepare ${root}`,
        [root]: "path used as an object key",
        nested: [root, { again: root }],
      },
    }),
  }),
);

await withHarness(
  "prepared-compiler-inputs-publish-with-one-generation",
  async (harness) => {
    harness.compiler.steps.push(
      { content: "export const revision = 1;\n" },
      { content: "export const revision = 2;\n" },
    );
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");

    const companion = path.join(harness.root, "generated-haxe/CardStyles.hx");
    const receipt = path.join(harness.root, "generated-haxe/host-receipt.json");
    const firstCompanion = readFileSync(companion, "utf8");
    const firstReceipt = readFileSync(receipt, "utf8");
    const firstOutput = readFileSync(
      path.join(harness.root, "src-gen/index.ts"),
      "utf8",
    );

    harness.session.invalidate({
      path: "src/Main.hx",
      impact: { rebuild: true },
    });
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "degraded");
    assert.equal(harness.compiler.preparedRequests.length, 2);
    assert.notEqual(
      harness.compiler.preparedRequests[0]?.digest,
      harness.compiler.preparedRequests[1]?.digest,
      "changed prepared bytes change the Haxe request cache identity",
    );
    assert.equal(readFileSync(companion, "utf8"), firstCompanion);
    assert.equal(readFileSync(receipt, "utf8"), firstReceipt);
    assert.equal(
      readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
      firstOutput,
    );
  },
  undefined,
  (options) => ({
    ...options,
    prepareRevision: async ({ revision }) => ({
      ok: true,
      prepared: {
        classPaths: ["haxe"],
        files: [
          {
            relativePath: "haxe/CardStyles.hx",
            content: `typedef CardStyles = { final revision${revision}:String; }\n`,
            publishPath: "generated-haxe/CardStyles.hx",
          },
        ],
      },
    }),
    validate: async (tree) => {
      assert.equal(tree.extraFiles.length, 1);
      assert.equal(
        tree.extraFiles[0]?.logicalPath,
        "generated-haxe/CardStyles.hx",
      );
      if (tree.revision === 2) {
        return {
          ok: false,
          diagnostic: {
            code: "EXPECTED_REJECTION",
            message: "the second prepared revision is deliberately rejected",
          },
        };
      }
      return {
        ok: true,
        artifacts: [
          {
            path: "generated-haxe/host-receipt.json",
            content: "{\"accepted\":1}\n",
          },
        ],
      };
    },
  }),
);

for (const reservedPath of [
  "compiler-data",
  "output",
  "haxe-input",
  "haxe-target",
] as const) {
  await withHarness(
    `prepared-input-reserved-stage-path-${reservedPath}`,
    async (harness) => {
      harness.compiler.steps.push({ content: "export const value = 1;\n" });
      await harness.session.start();
      await harness.session.waitForIdle();
      assert.equal(harness.session.state.kind, "blocked");
      assert.equal(
        harness.compiler.calls,
        0,
        "private session folders must be rejected before Haxe reads them",
      );
      assert.equal(
        existsSync(path.join(harness.root, "src-gen/index.ts")),
        false,
      );
    },
    undefined,
    (options) => ({
      ...options,
      prepareRevision: () => ({
        ok: true,
        prepared: {
          classPaths: [reservedPath],
          files: [
            {
              relativePath: `${reservedPath}/Injected.hx`,
              content: "class Injected {}\n",
            },
          ],
        },
      }),
    }),
  );
}

await withHarness(
  "prepared-public-portable-class-path-alias",
  async (harness) => {
    harness.compiler.steps.push({ content: "export const value = 1;\n" });
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(
      harness.compiler.calls,
      0,
      "a portable alias of an authored class path must fail before compilation",
    );
    assert.equal(existsSync(path.join(harness.root, "SRC/Generated.hx")), false);
  },
  undefined,
  (options) => ({
    ...options,
    prepareRevision: () => ({
      ok: true,
      prepared: {
        classPaths: ["haxe"],
        files: [
          {
            relativePath: "haxe/Generated.hx",
            content: "class Generated {}\n",
            publishPath: "SRC/Generated.hx",
          },
        ],
      },
    }),
  }),
);

await withHarness(
  "prepared-public-library-provenance-input",
  async (harness) => {
    harness.compiler.steps.push({ content: "export const value = 1;\n" });
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(
      harness.compiler.calls,
      0,
      "a library's resolution record is authored compiler input and must stay untouched",
    );
  },
  undefined,
  (options, root) => {
    const libraryRoot = path.join(root, "libraries/sample");
    const provenance = path.join(root, "libraries/sample.hxml");
    mkdirSync(libraryRoot, { recursive: true });
    writeFileSync(provenance, "# library resolution evidence\n", "utf8");
    writeFileSync(
      path.join(root, "build.hxml"),
      "-lib sample\n-main Main\n",
      "utf8",
    );
    return {
      ...options,
      hxml: {
        ...options.hxml,
        resolveLibrary: () => ({
          arguments: ["-cp", libraryRoot],
          provenanceFiles: [provenance],
        }),
      },
      prepareRevision: () => ({
        ok: true,
        prepared: {
          classPaths: ["haxe"],
          files: [
            {
              relativePath: "haxe/Generated.hx",
              content: "class Generated {}\n",
              publishPath: "libraries/sample.hxml",
            },
          ],
        },
      }),
    };
  },
);

await withHarness(
  "prepared-stale-file-removal",
  async (harness) => {
    harness.compiler.steps.push(
      { content: "export const revision = 1;\n" },
      { content: "export const revision = 2;\n" },
    );
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(existsSync(path.join(harness.root, "public/old.json")), true);
    currentWatch(harness).change(harness.source);
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    assert.equal(existsSync(path.join(harness.root, "public/old.json")), false);
    assert.deepEqual(harness.session.inspect().accepted?.files.deleted, [
      "public/old.json",
    ]);
  },
  undefined,
  (options) => ({
    ...options,
    prepareRevision: ({ revision }) => ({
      ok: true,
      prepared: {
        classPaths: ["haxe"],
        files: [
          {
            relativePath: "haxe/Companion.hx",
            content: `class Companion { public static final revision = ${revision}; }\n`,
            publishPath: "public/Companion.hx",
          },
          ...(revision === 1
            ? [
                {
                  relativePath: "evidence/old.json",
                  content: "{\"revision\":1}\n",
                  publishPath: "public/old.json",
                },
              ]
            : []),
        ],
      },
    }),
  }),
);

await withHarness(
  "prepared-stale-file-drift",
  async (harness) => {
    harness.compiler.steps.push(
      { content: "export const revision = 1;\n" },
      { content: "export const revision = 2;\n" },
    );
    await harness.session.start();
    await harness.session.waitForIdle();
    const old = path.join(harness.root, "public/old.json");
    writeFileSync(old, "{\"outside\":true}\n", "utf8");
    currentWatch(harness).change(harness.source);
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "degraded");
    assert.equal(readFileSync(old, "utf8"), "{\"outside\":true}\n");
    assert.equal(
      readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
      "export const revision = 1;\n",
    );
  },
  undefined,
  (options) => ({
    ...options,
    prepareRevision: ({ revision }) => ({
      ok: true,
      prepared: {
        classPaths: ["haxe"],
        files: [
          {
            relativePath: "haxe/Companion.hx",
            content: `class Companion { public static final revision = ${revision}; }\n`,
          },
          ...(revision === 1
            ? [
                {
                  relativePath: "evidence/old.json",
                  content: "{\"revision\":1}\n",
                  publishPath: "public/old.json",
                },
              ]
            : []),
        ],
      },
    }),
  }),
);

await withHarness(
  "published-prepared-file-cannot-become-authored-input",
  async (harness) => {
    harness.compiler.steps.push({ content: "export const revision = 1;\n" });
    await harness.session.start();
    await harness.session.waitForIdle();
    const companion = path.join(
      harness.root,
      "generated-haxe/CardStyles.hx",
    );
    const acceptedBytes = readFileSync(companion, "utf8");

    writeFileSync(
      path.join(harness.root, "build.hxml"),
      "-cp src\n-cp generated-haxe\n-main Main\n",
      "utf8",
    );
    currentWatch(harness).change(path.join(harness.root, "build.hxml"));
    await harness.session.waitForIdle();

    assert.equal(harness.session.state.kind, "degraded");
    assert.equal(harness.compiler.calls, 1);
    assert.equal(
      readFileSync(companion, "utf8"),
      acceptedBytes,
      "the session must not delete a prior generated file after HXML makes it authored input",
    );
  },
  undefined,
  (options) => ({
    ...options,
    prepareRevision: ({ revision }) => ({
      ok: true,
      prepared: {
        classPaths: ["haxe"],
        files: [
          {
            relativePath: "haxe/CardStyles.hx",
            content: `typedef CardStyles = { final revision${revision}:String; }\n`,
            publishPath: "generated-haxe/CardStyles.hx",
          },
        ],
      },
    }),
  }),
);

await withHarness(
  "published-prepared-path-spelling-cannot-change",
  async (harness) => {
    harness.compiler.steps.push(
      { content: "export const revision = 1;\n" },
      { content: "export const revision = 2;\n" },
    );
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    const acceptedPath = path.join(
      harness.root,
      "generated-haxe/CardStyles.hx",
    );
    const acceptedBytes = readFileSync(acceptedPath, "utf8");

    harness.session.invalidate({
      path: "src/Main.hx",
      impact: { rebuild: true },
    });
    await harness.session.waitForIdle();

    const degraded = currentState(harness);
    assert.equal(degraded.kind, "degraded");
    assert.match(
      String(degraded.failure.diagnostic.message),
      /supplemental file path spelling changed/u,
      "a non-portable rename should be explained before publication starts",
    );
    assert.equal(readFileSync(acceptedPath, "utf8"), acceptedBytes);
    assert.deepEqual(
      readdirSync(path.join(harness.root, "generated-haxe")),
      ["CardStyles.hx"],
      "the accepted path spelling remains unchanged",
    );
  },
  undefined,
  (options) => ({
    ...options,
    prepareRevision: ({ revision }) => ({
      ok: true,
      prepared: {
        classPaths: ["haxe"],
        files: [
          {
            relativePath: "haxe/CardStyles.hx",
            content: `typedef CardStyles = { final revision${revision}:String; }\n`,
            publishPath:
              revision === 1
                ? "generated-haxe/CardStyles.hx"
                : "Generated-Haxe/CardStyles.hx",
          },
        ],
      },
    }),
  }),
);

await withHarness(
  "prepared-public-generated-output-collision",
  async (harness) => {
    harness.compiler.steps.push({ content: "export const value = 1;\n" });
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(existsSync(path.join(harness.root, "src-gen/index.ts")), false);
  },
  undefined,
  (options) => ({
    ...options,
    prepareRevision: () => ({
      ok: true,
      prepared: {
        classPaths: ["haxe"],
        files: [
          {
            relativePath: "haxe/Companion.hx",
            content: "class Companion {}\n",
            publishPath: "src-gen/index.ts",
          },
        ],
      },
    }),
  }),
);

for (const collisionPath of [
  "src-gen",
  "src-gen/index.ts/receipt.json",
] as const) {
  await withHarness(
    `prepared-public-generated-output-tree-collision-${collisionPath.replaceAll("/", "-")}`,
    async (harness) => {
      harness.compiler.steps.push({ content: "export const value = 1;\n" });
      await harness.session.start();
      await harness.session.waitForIdle();
      assert.equal(harness.session.state.kind, "blocked");
      if (harness.session.state.kind === "blocked") {
        assert.match(
          String(harness.session.state.failure.diagnostic.message),
          /prepared or admitted artifact collides with generated output/u,
          "parent and child output collisions should be explained before publication starts",
        );
      }
      assert.equal(existsSync(path.join(harness.root, "src-gen/index.ts")), false);
    },
    undefined,
    (options) => ({
      ...options,
      prepareRevision: () => ({
        ok: true,
        prepared: {
          classPaths: ["haxe"],
          files: [
            {
              relativePath: "haxe/Companion.hx",
              content: "class Companion {}\n",
              publishPath: collisionPath,
            },
          ],
        },
      }),
    }),
  );
}

await withHarness(
  "prepared-and-admitted-public-collision",
  async (harness) => {
    harness.compiler.steps.push({ content: "export const value = 1;\n" });
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "blocked");
    assert.equal(existsSync(path.join(harness.root, "public/evidence.json")), false);
  },
  undefined,
  (options) => ({
    ...options,
    prepareRevision: () => ({
      ok: true,
      prepared: {
        classPaths: ["haxe"],
        files: [
          {
            relativePath: "haxe/Companion.hx",
            content: "class Companion {}\n",
            publishPath: "public/evidence.json",
          },
        ],
      },
    }),
    validate: async () => ({
      ok: true,
      artifacts: [
        { path: "public/evidence.json", content: "{\"accepted\":true}\n" },
      ],
    }),
  }),
);

for (const source of ["prepared", "admitted"] as const) {
  await withHarness(
    `${source}-public-path-reserves-external-prefix`,
    async (harness) => {
      harness.compiler.steps.push({ content: "export const value = 1;\n" });
      await harness.session.start();
      await harness.session.waitForIdle();
      assert.equal(harness.session.state.kind, "blocked");
      assert.equal(
        existsSync(path.join(harness.root, "@external/receipt.json")),
        false,
      );
    },
    undefined,
    (options) => ({
      ...options,
      ...(source === "prepared"
        ? {
            prepareRevision: () => ({
              ok: true as const,
              prepared: {
                classPaths: ["haxe"],
                files: [
                  {
                    relativePath: "haxe/Receipt.hx",
                    content: "class Receipt {}\n",
                    publishPath: "@external/receipt.json",
                  },
                ],
              },
            }),
          }
        : {
            validate: async () => ({
              ok: true as const,
              artifacts: [
                {
                  path: "@external/receipt.json",
                  content: "{\"accepted\":true}\n",
                },
              ],
            }),
          }),
    }),
  );
}
await withHarness("explicit-replacement", async (first) => {
  await first.session.start();
  await first.session.waitForIdle();
  assert.equal(first.session.state.kind, "ready");
  first.session.invalidate({path: "src/Main.hx", impact: {rebuild: true}});
  await first.session.waitForIdle();
  await first.session.close();
  const layout = resolveSessionLayout(
    first.root, "fixture-explicit-replacement", "src-gen/index.ts", ".genes/dev",
  );
  const before = readPublishedMarker(layout);
  assert.ok(before.accepted);
  assert.equal(before.accepted.generation, 2);
  assert.equal(before.state.kind, "file");
  if (before.state.kind !== "file") throw new Error("fixture needs an accepted marker");
  const replacement = seedOwnedOutput(layout, "export const value = 2;\n");
  const genesFiles = [...replacement.files, replacement.manifestFile].map(file => ({
    path: logicalOutputPath(layout, file.relativePath),
    sha256: file.digest, sizeBytes: file.sizeBytes, mode: file.mode,
  }));
  const previousMarkerSha256 = before.state.sha256;
  let validations = 0;
  const second = makeHarness("explicit-replacement", undefined, options => ({
    ...options,
    existingGeneration: {replace: {
      previousMarkerSha256, files: {genesFiles, supplementalFiles: []},
    }},
    validate: async tree => {
      validations++;
      assert.equal(tree.kind, "recovered-live");
      assert.equal(readFileSync(layout.publicOutputFile, "utf8"), "export const value = 2;\n");
      return {ok: true};
    },
  }), first.root);
  try {
    // A later failed compile must retain the newly admitted committed tree.
    second.compiler.steps.push({fail: "fixture next compilation fails"});
    await second.session.start();
    const admitted = await second.session.firstAccepted;
    await second.session.waitForIdle();
    assert.equal(validations, 1);
    assert.equal(admitted.manifestDigest, replacement.manifestDigest);
    assert.equal(admitted.compilerMode, "external");
    assert.equal(admitted.generation, before.accepted.generation + 1);
    assert.equal(admitted.revision, before.accepted.revision + 1);
    assert.equal(second.session.state.kind, "degraded");
    assert.equal(readFileSync(layout.publicOutputFile, "utf8"), "export const value = 2;\n");
    assert.equal(readPublishedMarker(layout).manifestDigest, replacement.manifestDigest);
  } finally {
    await second.session.close();
  }
});
await withHarness("replacement-retry", async first => {
  await first.session.start();
  await first.session.waitForIdle();
  await first.session.close();
  const layout = resolveSessionLayout(
    first.root, "fixture-replacement-retry", "src-gen/index.ts", ".genes/dev",
  );
  const before = readPublishedMarker(layout);
  if (before.state.kind !== "file") throw new Error("fixture needs prior acceptance");
  const live = seedOwnedOutput(layout, "export const replacement = true;\n");
  const claim: ExistingGenerationReplacement = {
    previousMarkerSha256: before.state.sha256,
    files: {
      genesFiles: [...live.files, live.manifestFile].map(file => ({
        path: logicalOutputPath(layout, file.relativePath),
        sha256: file.digest, sizeBytes: file.sizeBytes, mode: file.mode,
      })),
      supplementalFiles: [],
    },
  };
  const second = makeHarness("replacement-retry", undefined, options => ({
    ...options, existingGeneration: {replace: claim},
  }), first.root);
  try {
    second.compiler.steps.push({fail: "retain the committed replacement"});
    await second.session.start();
    await second.session.firstAccepted;
    await second.session.waitForIdle();
  } finally { await second.session.close(); }
  const committed = readPublishedMarker(layout);
  assert.equal(committed.format, "v5");
  assert.match(committed.replacementDigest!, /^[a-f0-9]{64}$/u);
  const markerPath = path.join(first.root, layout.generationMarkerRelative);
  const markerBytes = readFileSync(markerPath);
  const outputBytes = readFileSync(layout.publicOutputFile);
  const outputMode = statSync(layout.publicOutputFile).mode & 0o777;
  for (const scenario of [
    "exact", "prior", "hash", "size", "mode", "missing-file", "extra-file",
    "supplemental", "policy", "live-file", "live-mode", "validator-rejection",
    "mutation-during-validation", "marker-race", "input-race",
  ] as const) {
    writeFileSync(markerPath, markerBytes);
    writeFileSync(layout.publicOutputFile, outputBytes);
    chmodSync(layout.publicOutputFile, outputMode);
    let request = claim;
    const genesFiles = claim.files.genesFiles.map((file, index) => index !== 0 ? file : {
      ...file,
      ...(scenario === "hash" ? {sha256: "0".repeat(64)} : {}),
      ...(scenario === "size" ? {sizeBytes: file.sizeBytes + 1} : {}),
      ...(scenario === "mode" ? {mode: file.mode ^ 0o111} : {}),
    });
    if (scenario === "missing-file") genesFiles.pop();
    if (scenario === "extra-file") genesFiles.push({
      path: "src-gen/extra.ts", sha256: "0".repeat(64), sizeBytes: 0, mode: 0o644,
    });
    request = {
      previousMarkerSha256: scenario === "prior" ? "0".repeat(64) : claim.previousMarkerSha256,
      files: {
        // Caller order is not identity; startup normalizes the exact claim.
        genesFiles: genesFiles.reverse(),
        supplementalFiles: scenario === "supplemental" ? [{
          path: "host/extra.json", sha256: "0".repeat(64), sizeBytes: 0, mode: 0o644,
        }] : [],
      },
    };
    if (scenario === "live-file") writeFileSync(layout.publicOutputFile, "// unaccepted edit\n");
    if (scenario === "live-mode") chmodSync(layout.publicOutputFile, outputMode ^ 0o111);
    let publications = 0;
    let validations = 0;
    const retry = makeHarness("replacement-retry", dependencies => ({
      ...dependencies,
      publish: options => { publications++; return publishArtifacts(options); },
    }), options => ({
      ...options,
      existingGeneration: {replace: request},
      validatorPolicyFacts: {policy: scenario === "policy" ? "different" : "fixture"},
      validate: async () => {
        validations++;
        if (scenario === "mutation-during-validation") {
          chmodSync(layout.publicOutputFile, outputMode ^ 0o111);
        }
        if (scenario === "marker-race") {
          writeFileSync(markerPath, acceptedGenerationBytes(layout, {
            sessionNonce: "other-writer", generation: 9, revision: 9,
            acceptedAt: 9, manifestDigest: live.manifestDigest,
          }, []));
        }
        if (scenario === "input-race") {
          writeFileSync(retry.source, "class Main { static final changed = true; }\n");
          currentWatch(retry).change(retry.source);
        }
        return scenario === "validator-rejection"
          ? {ok: false, diagnostic: {code: "HOST-REJECTED", message: "retry rejected"}}
          : {ok: true};
      },
    }), first.root);
    try {
      retry.compiler.steps.push({fail: "retain retry result"});
      await retry.session.start();
      if (scenario === "exact") {
        const accepted = await retry.session.firstAccepted;
        assert.equal(accepted.generation, committed.accepted?.generation);
        assert.equal(accepted.revision, committed.accepted?.revision);
        assert.equal(accepted.acceptedAt, committed.accepted?.acceptedAt);
        await retry.session.waitForIdle();
        assert.equal(retry.session.state.kind, "degraded");
      } else {
        await assert.rejects(retry.session.firstAccepted, /fatal session failure/u, scenario);
        assert.equal(retry.compiler.calls, 0, scenario);
        assert.equal(eventKinds(retry).includes("generation-accepted"), false, scenario);
      }
      assert.equal(publications, 0, scenario);
      const checksLiveValidation = ["exact", "validator-rejection", "mutation-during-validation", "marker-race", "input-race"].includes(scenario);
      assert.equal(validations, checksLiveValidation ? 1 : 0, scenario);
      if (scenario !== "marker-race") assert.deepEqual(readFileSync(markerPath), markerBytes, scenario);
    } finally { await retry.session.close(); }
  }
  // A subsequent normal generation invalidates the retry proof even if the
  // replacement request itself is unchanged.
  writeFileSync(markerPath, markerBytes);
  writeFileSync(layout.publicOutputFile, outputBytes);
  chmodSync(layout.publicOutputFile, outputMode);
  const normal = makeHarness("replacement-retry", undefined, options => ({
    ...options, existingGeneration: {},
  }), first.root);
  try {
    await normal.session.start();
    await normal.session.waitForIdle();
    assert.equal(normal.session.state.kind, "ready");
    assert.equal(readPublishedMarker(layout).replacementDigest, null);
  } finally { await normal.session.close(); }
  const stale = makeHarness("replacement-retry", undefined, options => ({
    ...options, existingGeneration: {replace: claim},
  }), first.root);
  try {
    await stale.session.start();
    await assert.rejects(stale.session.firstAccepted, /fatal session failure/u);
    assert.equal(stale.compiler.calls, 0);
    assert.equal(eventKinds(stale).includes("generation-accepted"), false);
  } finally { await stale.session.close(); }
});

// Exact replacement claims are copied before asynchronous startup work.
{
  const files: ExistingGenerationImport = {genesFiles: [], supplementalFiles: []};
  assert.throws(() => snapshotExistingGenerationPolicy({
    import: files, replace: {previousMarkerSha256: "a".repeat(64), files},
  }), /mutually exclusive/u);
  assert.throws(() => snapshotExistingGenerationPolicy({
    replace: {previousMarkerSha256: "not-a-digest", files},
  }), /exact prior marker digest/u);
  const claim = {previousMarkerSha256: "a".repeat(64), files};
  const captured = snapshotExistingGenerationPolicy({replace: claim});
  claim.previousMarkerSha256 = "b".repeat(64);
  assert.equal(captured?.replace?.previousMarkerSha256, "a".repeat(64));
  assert.equal(Object.isFrozen(captured?.replace?.files.genesFiles), true);
}

{
  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-replacement-unicode-")),
  );
  try {
    const layout = resolveSessionLayout(
      root, "fixture-replacement-unicode", "src-gen/index.ts", ".genes/dev",
    );
    const files: ExistingGenerationImport = {
      genesFiles: [],
      supplementalFiles: ["\u{10000}.json", "\uE000.json"].map(filePath => ({
        path: filePath, sha256: "a".repeat(64), sizeBytes: 0, mode: 0o644,
      })),
    };
    const replacement = snapshotExistingGenerationPolicy({
      replace: {previousMarkerSha256: "b".repeat(64), files},
    })?.replace;
    assert.notEqual(replacement, undefined);
    const claimed = replacement!.files.supplementalFiles.map(file => ({
      ...file, source: "validator" as const,
    }));
    const markerPath = path.join(root, layout.generationMarkerRelative);
    mkdirSync(path.dirname(markerPath), { recursive: true });
    writeFileSync(markerPath, acceptedGenerationBytes(layout, {
      sessionNonce: "replacement-unicode", generation: 1, revision: 1,
      acceptedAt: 1, manifestDigest: "c".repeat(64),
    }, claimed));
    const parsed = readPublishedMarker(layout);
    const authorization = admissionDigest(layout, "c".repeat(64), {}, claimed);
    assert.deepEqual(
      claimed.map(file => file.path),
      parsed.supplementalFiles.map(file => file.path),
      "replacement claims must use the marker's UTF-8 byte order",
    );
    assert.equal(
      recoveredAdmissionMode(layout, "c".repeat(64), {}, parsed, authorization),
      "replayable",
      "an interrupted replacement must retain its admission digest",
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

for (const scenario of [
  "stale-marker", "missing-marker", "incomplete-inventory", "changed-file",
  "validator-rejection", "mutation-during-validation", "marker-race",
  "input-race", "v2-validator-mismatch",
] as const) {
  const name = `replacement-${scenario}`;
  await withHarness(name, async first => {
    const scope = {
      projectRoot: first.root, projectIdentity: `fixture-${name}`,
      publicOutputFile: "src-gen/index.ts", stateDirectory: ".genes/dev",
    };
    assert.equal(readExistingGenerationMarkerDigest(scope), null);
    await first.session.start();
    await first.session.waitForIdle();
    await first.session.close();
    const layout = resolveSessionLayout(
      first.root, scope.projectIdentity, scope.publicOutputFile, scope.stateDirectory,
    );
    const markerPath = path.join(first.root, layout.generationMarkerRelative);
    if (scenario === "v2-validator-mismatch") {
      const prior = readPublishedMarker(layout);
      assert.notEqual(prior.accepted, null);
      writeFileSync(markerPath, canonicalJson({
        protocol: "genes.tooling.accepted-generation.v2",
        sessionNonce: "old-marker", generation: 1, revision: 1, acceptedAt: 1,
        manifestDigest: prior.manifestDigest!,
        publicEntry: layout.publicEntryAuthority,
        publicEntryPath: layout.publicOutputRelative,
        publicOutputRoot: layout.publicOutputRootAuthority,
        publicOutputRootPath: layout.publicOutputRootRelative!,
      }) + "\n");
    }
    const originalMarker = readFileSync(markerPath);
    const previousMarkerSha256 = readExistingGenerationMarkerDigest(scope)!;
    assert.equal(previousMarkerSha256, sha256Bytes(originalMarker));
    const live = seedOwnedOutput(layout, "export const replacement = true;\n");
    const genesFiles = [...live.files, live.manifestFile].map(file => ({
      path: logicalOutputPath(layout, file.relativePath),
      sha256: file.digest, sizeBytes: file.sizeBytes, mode: file.mode,
    }));
    if (scenario === "incomplete-inventory") genesFiles.pop();
    if (scenario === "missing-marker") rmSync(markerPath);
    if (scenario === "changed-file") writeFileSync(layout.publicOutputFile, "// outside edit\n");
    let validations = 0;
    const second = makeHarness(name, undefined, options => ({
      ...options,
      existingGeneration: {replace: {
        previousMarkerSha256: scenario === "stale-marker" ? "0".repeat(64) : previousMarkerSha256,
        files: {genesFiles, supplementalFiles: []},
      }},
      validate: async () => {
        validations++;
        if (scenario === "mutation-during-validation") {
          writeFileSync(layout.publicOutputFile, "// outside edit\n");
        }
        if (scenario === "marker-race") {
          // A valid, newer record must not be overwritten by the captured claim.
          writeFileSync(markerPath, acceptedGenerationBytes(layout, {
            sessionNonce: "another-writer", generation: 9, revision: 9,
            acceptedAt: 9, manifestDigest: live.manifestDigest,
          }, []));
        }
        if (scenario === "input-race") {
          writeFileSync(second.source, "class Main { static final changed = true; }\n");
          currentWatch(second).change(second.source);
        }
        return scenario === "validator-rejection"
          ? {ok: false, diagnostic: {code: "HOST-REJECTED", message: "replacement rejected"}}
          : {ok: true, ...(scenario === "v2-validator-mismatch"
              ? {artifacts: [{path: "host/unclaimed.ts", content: "// not claimed\n"}]}
              : {})};
      },
    }), first.root);
    try {
      await second.session.start();
      await assert.rejects(second.session.firstAccepted, /fatal session failure/u, scenario);
      assert.equal(second.compiler.calls, 0, scenario);
      assert.equal(eventKinds(second).includes("generation-accepted"), false, scenario);
      const rejectedBeforeValidation = [
        "stale-marker", "missing-marker", "incomplete-inventory", "changed-file",
      ].includes(scenario);
      assert.equal(validations, rejectedBeforeValidation ? 0 : 1, scenario);
      assert.equal(readFileSync(layout.publicOutputFile, "utf8"),
        scenario === "changed-file" || scenario === "mutation-during-validation"
          ? "// outside edit\n" : "export const replacement = true;\n", scenario);
      if (scenario === "missing-marker") assert.equal(existsSync(markerPath), false);
      else if (scenario === "marker-race") assert.equal(readPublishedMarker(layout).accepted?.generation, 9);
      else assert.deepEqual(readFileSync(markerPath), originalMarker, scenario);
      assert.equal(existsSync(path.join(first.root, "host/unclaimed.ts")), false);
    } finally {
      await second.session.close();
    }
  });
}
for (const omitPrepared of [false, true]) {
  const name = `replacement-supplemental-${omitPrepared ? "omitted" : "retained"}`;
  const receipt = {path: "host/receipt.json", content: '{"checked":true}\n'};
  await withHarness(name, async first => {
    await first.session.start();
    await first.session.waitForIdle();
    assert.equal(first.session.state.kind, "ready");
    await first.session.close();
    const layout = resolveSessionLayout(first.root, `fixture-${name}`, "src-gen/index.ts", ".genes/dev");
    const before = readPublishedMarker(layout);
    assert.equal(before.state.kind, "file");
    if (before.state.kind !== "file") throw new Error("fixture needs prior acceptance");
    const live = seedOwnedOutput(layout, "export const replacement = true;\n");
    const genesFiles = [...live.files, live.manifestFile].map(file => ({
      path: logicalOutputPath(layout, file.relativePath),
      sha256: file.digest, sizeBytes: file.sizeBytes, mode: file.mode,
    }));
    let validations = 0;
    const second = makeHarness(name, undefined, options => ({
      ...options,
      existingGeneration: {replace: {
        previousMarkerSha256: before.state.kind === "file" ? before.state.sha256 : "",
        files: {genesFiles, supplementalFiles: before.supplementalFiles
          .filter(file => !omitPrepared || file.source !== "prepared")},
      }},
      validate: async () => { validations++; return {ok: true, artifacts: [receipt]}; },
    }), first.root);
    try {
      second.compiler.steps.push({fail: "keep replacement for observation"});
      await second.session.start();
      if (omitPrepared) {
        await assert.rejects(second.session.firstAccepted, /fatal session failure/u);
        assert.equal(validations, 0);
        assert.deepEqual(readPublishedMarker(layout).state, before.state);
      } else {
        await second.session.firstAccepted;
        await second.session.waitForIdle();
        assert.equal(validations, 1);
        assert.equal(second.session.state.kind, "degraded");
        assert.deepEqual(readPublishedMarker(layout).supplementalFiles, before.supplementalFiles);
        assert.deepEqual(before.supplementalFiles.map(file => [file.path, file.source]), [
          ["host/prepared.txt", "prepared"], [receipt.path, "validator"],
        ]);
      }
      assert.equal(readFileSync(path.join(first.root, "host/prepared.txt"), "utf8"), "prepared input\n");
      assert.equal(readFileSync(path.join(first.root, receipt.path), "utf8"), receipt.content);
    } finally { await second.session.close(); }
  }, undefined, options => ({
    ...options,
    prepareRevision: () => ({ok: true, prepared: {classPaths: [], files: [{
      relativePath: "prepared.txt", publishPath: "host/prepared.txt", content: "prepared input\n",
    }]}}),
    validate: async () => ({ok: true, artifacts: [receipt]}),
  }));
}

for (const checkpoint of ["after-journal-prepared", "after-publish:commit-marker"] as const) {
  const name = `replacement-rollback-${checkpoint}`;
  await withHarness(name, async first => {
    await first.session.start();
    await first.session.waitForIdle();
    await first.session.close();
    const layout = resolveSessionLayout(first.root, `fixture-${name}`, "src-gen/index.ts", ".genes/dev");
    const before = readPublishedMarker(layout);
    if (before.state.kind !== "file") throw new Error("fixture needs prior acceptance");
    const live = seedOwnedOutput(layout, "export const replacement = true;\n");
    const second = makeHarness(name, dependencies => ({
      ...dependencies,
      publish: options => publishArtifacts({...options, faultInjector: current => {
        if (current === checkpoint) throw new Error("fixture interrupts replacement");
      }}),
    }), options => ({
      ...options,
      existingGeneration: {replace: {
        previousMarkerSha256: before.state.kind === "file" ? before.state.sha256 : "",
        files: {genesFiles: [...live.files, live.manifestFile].map(file => ({
          path: logicalOutputPath(layout, file.relativePath),
          sha256: file.digest, sizeBytes: file.sizeBytes, mode: file.mode,
        })), supplementalFiles: []},
      }},
    }), first.root);
    try {
      await second.session.start();
      await assert.rejects(second.session.firstAccepted, /fatal session failure/u);
      assert.deepEqual(readPublishedMarker(layout).state, before.state, checkpoint);
      assert.equal(readFileSync(layout.publicOutputFile, "utf8"), "export const replacement = true;\n");
      assert.equal(eventKinds(second).includes("generation-accepted"), false);
    } finally { await second.session.close(); }
  });
}

// The publication of a replacement at the start can end the same way.
{
  const name = "replacement-clean-up";
  await withHarness(name, async first => {
    await first.session.start();
    await first.session.waitForIdle();
    await first.session.close();
    const layout = resolveSessionLayout(first.root, `fixture-${name}`, "src-gen/index.ts", ".genes/dev");
    const before = readPublishedMarker(layout).state;
    if (before.kind !== "file") throw new Error("fixture needs prior acceptance");
    const live = seedOwnedOutput(layout, "export const replacement = true;\n");
    const second = makeHarness(name, dependencies => ({
      ...dependencies,
      publish: failingPublication(1, checkpoint => {
        if (checkpoint === "after-cleanup:journal") throw new Error("injected clean-up failure");
      }),
    }), options => ({
      ...options,
      existingGeneration: {replace: {
        previousMarkerSha256: before.sha256,
        files: {genesFiles: [...live.files, live.manifestFile].map(file => ({
          path: logicalOutputPath(layout, file.relativePath),
          sha256: file.digest, sizeBytes: file.sizeBytes, mode: file.mode,
        })), supplementalFiles: []},
      }},
    }), first.root);
    try {
      await second.session.start();
      await second.session.waitForIdle();
      assert.equal(second.session.state.kind, "ready");
      assert.equal(eventKinds(second).filter(kind => kind === "generation-accepted").length, 2);
      assert.deepEqual(readdirSync(controlFolder(first.root, name)), []);
    } finally { await second.session.close(); }
  });
}

{
  const name = "replacement-cancel-and-lock";
  const validating = deferred<void>();
  const release = deferred<void>();
  await withHarness(name, async first => {
    await first.session.start();
    await first.session.waitForIdle();
    await first.session.close();
    const layout = resolveSessionLayout(first.root, `fixture-${name}`, "src-gen/index.ts", ".genes/dev");
    const before = readPublishedMarker(layout);
    if (before.state.kind !== "file") throw new Error("fixture needs prior acceptance");
    const live = seedOwnedOutput(layout, "export const replacement = true;\n");
    const second = makeHarness(name, undefined, options => ({
      ...options,
      existingGeneration: {replace: {
        previousMarkerSha256: before.state.kind === "file" ? before.state.sha256 : "",
        files: {genesFiles: [...live.files, live.manifestFile].map(file => ({
          path: logicalOutputPath(layout, file.relativePath),
          sha256: file.digest, sizeBytes: file.sizeBytes, mode: file.mode,
        })), supplementalFiles: []},
      }},
      validate: async () => { validating.resolve(); await release.promise; return {ok: true}; },
    }), first.root);
    try {
      const start = second.session.start();
      await validating.promise;
      assert.throws(() => acquireSessionLock(layout), /already|active|lock/u);
      const close = second.session.close();
      release.resolve();
      await Promise.all([start, close]);
      await assert.rejects(second.session.firstAccepted, /closed before its first admission/u);
      assert.deepEqual(readPublishedMarker(layout).state, before.state);
      assert.equal(readFileSync(layout.publicOutputFile, "utf8"), "export const replacement = true;\n");
      assert.equal(eventKinds(second).includes("generation-accepted"), false);
    } finally { release.resolve(); await second.session.close(); }
  });
}
for (const checkpoint of [
  "after-journal-prepared", "after-publish:commit-marker", "after-cleanup:journal",
] as const) {
  const name = `replacement-crash-${checkpoint}`;
  await withHarness(name, async first => {
    await first.session.start();
    await first.session.waitForIdle();
    await first.session.close();
    const layout = resolveSessionLayout(first.root, `fixture-${name}`, "src-gen/index.ts", ".genes/dev");
    const before = readPublishedMarker(layout);
    assert.ok(before.accepted);
    if (before.state.kind !== "file") throw new Error("fixture needs prior acceptance");
    const live = seedOwnedOutput(layout, "export const replacement = true;\n");
    const crashed = spawnSync(process.execPath, [path.join(
      path.dirname(fileURLToPath(import.meta.url)), "session-replacement-crash-fixture.js",
    )], {encoding: "utf8", timeout: 30_000, env: {
      ...process.env, GENES_REPLACEMENT_ROOT: first.root,
      GENES_REPLACEMENT_IDENTITY: `fixture-${name}`, GENES_REPLACEMENT_CHECKPOINT: checkpoint,
    }});
    assert.equal(crashed.status, 73, crashed.stderr);
    assert.equal(readFileSync(layout.publicOutputFile, "utf8"), "export const replacement = true;\n");
    if (checkpoint === "after-journal-prepared") {
      assert.deepEqual(readPublishedMarker(layout).state, before.state);
    } else {
      assert.equal(readPublishedMarker(layout).manifestDigest, live.manifestDigest);
      assert.notEqual(readPublishedMarker(layout).replacementDigest, null);
    }
    const markerAfterCrash = readPublishedMarker(layout);
    let validations = 0;
    let publications = 0;
    const second = makeHarness(name, dependencies => ({
      ...dependencies,
      publish: options => { publications++; return publishArtifacts(options); },
    }), options => ({
      ...options,
      // The caller cannot know whether the crashed process committed. All
      // crash points must accept the same exact request after revalidation.
      existingGeneration: {replace: {
        previousMarkerSha256: before.state.kind === "file" ? before.state.sha256 : "",
        files: {genesFiles: [...live.files, live.manifestFile].map(file => ({
          path: logicalOutputPath(layout, file.relativePath),
          sha256: file.digest, sizeBytes: file.sizeBytes, mode: file.mode,
        })), supplementalFiles: []},
      }},
      validate: async tree => {
        validations++;
        assert.equal(tree.kind, "recovered-live");
        assert.equal(readFileSync(layout.publicOutputFile, "utf8"), "export const replacement = true;\n");
        return {ok: true};
      },
    }), first.root);
    try {
      second.compiler.steps.push({fail: "preserve recovered generation"});
      await second.session.start();
      const recovered = await second.session.firstAccepted;
      assert.equal(recovered.generation, before.accepted.generation + 1);
      assert.equal(recovered.revision, before.accepted.revision + 1);
      await second.session.waitForIdle();
      assert.equal(second.session.state.kind, "degraded", JSON.stringify(second.events));
      assert.ok(validations > 0);
      assert.equal(publications, checkpoint === "after-journal-prepared" ? 1 : 0);
      if (checkpoint !== "after-journal-prepared") {
        assert.deepEqual(readPublishedMarker(layout).state, markerAfterCrash.state);
      }
      assert.equal(readPublishedMarker(layout).manifestDigest, live.manifestDigest);
      assert.equal(readFileSync(layout.publicOutputFile, "utf8"), "export const replacement = true;\n");
    } finally { await second.session.close(); }
  });
}
// Which changes keep the warm Haxe cache: only a content edit of an existing
// `.hx` file. It is sent for invalidation only when its whole-second file time
// is not after the last request, and it is given back when the request fails.
await withHarness("invalidation-only-for-same-second-edits", async (harness) => {
  harness.compiler.steps.push(
    { content: "export const value = 1;\n" },
    { content: "export const value = 2;\n" },
    { fail: "fake Haxe failure" },
    { content: "export const value = 3;\n" },
    { content: "export const value = 4;\n" },
  );
  await harness.session.start();
  await harness.session.waitForIdle();
  const epochs = (): number => new Set(harness.compiler.compatibilityDigests).size;
  // A save whose second is later than the end of the last request, and not
  // ahead of the clock, needs no invalidation.
  const lastEnd = Math.floor(Date.now() / 1000);
  while (Math.floor(Date.now() / 1000) === lastEnd) {
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  writeFileSync(harness.source, "class Main { static function main() {} }\n", "utf8");
  const later = Math.floor(Date.now() / 1000);
  utimesSync(harness.source, later, later);
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  assert.deepEqual(harness.compiler.invalidations.at(-1), []);
  assert.equal(epochs(), 1, "a content edit keeps the warm server");
  // The same second again: Haxe would keep the old module, so it is sent.
  writeFileSync(harness.source, "class Main { static function main() { trace(1); } }\n", "utf8");
  utimesSync(harness.source, later, later);
  currentWatch(harness).change(harness.source);
  await harness.session.waitForIdle();
  assert.deepEqual(harness.compiler.invalidations.at(-1), [harness.source]);
  assert.equal(harness.session.state.kind, "degraded");
  // The failed request gives the file back to the next one.
  harness.session.invalidate({ path: "src/data.json", impact: { rebuild: true } });
  await harness.session.waitForIdle();
  assert.deepEqual(harness.compiler.invalidations.at(-1), [harness.source]);
  assert.equal(epochs(), 2, "a non-source input starts a new server");
  // A created source file starts a new server too; it is never invalidated.
  const created = path.join(harness.root, "src", "Created.hx");
  writeFileSync(created, "class Created {}\n", "utf8");
  currentWatch(harness).change(created, "created");
  await harness.session.waitForIdle();
  assert.deepEqual(harness.compiler.invalidations.at(-1), []);
  assert.equal(epochs(), 3, "a created source file starts a new server");
  assert.equal(harness.session.state.kind, "ready");
  // A file dated ahead of the clock: the fresh server read it at that second,
  // so an edit that keeps the second must be invalidated.
  const ahead = path.join(harness.root, "src", "Ahead.hx");
  const aheadSecond = Math.floor(Date.now() / 1000) + 600;
  harness.compiler.steps.push(
    { content: "export const value = 5;\n" },
    { content: "export const value = 6;\n" },
  );
  writeFileSync(ahead, "class Ahead {}\n", "utf8");
  utimesSync(ahead, aheadSecond, aheadSecond);
  currentWatch(harness).change(ahead, "created");
  await harness.session.waitForIdle();
  assert.deepEqual(harness.compiler.invalidations.at(-1), []);
  writeFileSync(ahead, "class Ahead { static var edited = 1; }\n", "utf8");
  utimesSync(ahead, aheadSecond, aheadSecond);
  currentWatch(harness).change(ahead);
  await harness.session.waitForIdle();
  assert.deepEqual(harness.compiler.invalidations.at(-1), [ahead]);
  assert.equal(epochs(), 4, "a content edit keeps the server");
});

// `server/invalidate` waits as long as the server needs (Haxe can pause for a
// full garbage collection), is ended by the build's abort signal, and reports
// a server that closes without an answer.
{
  const sockets = new Set<Socket>();
  let behavior: "slow" | "silent-close" = "slow";
  const server = createServer((socket) => {
    sockets.add(socket);
    let request = "";
    socket.on("data", (chunk: Buffer) => {
      request += chunk.toString();
      if (!request.includes("\0")) return;
      if (behavior === "silent-close") {
        socket.end();
        return;
      }
      setTimeout(() => {
        if (!socket.destroyed) {
          socket.end('{"jsonrpc":"2.0","id":1,"result":{"result":null}}\n');
        }
      }, 2_500);
    });
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  const port = (server.address() as { readonly port: number }).port;
  const endpoint = { host: "127.0.0.1" as const, port, argument: `127.0.0.1:${port}` };
  try {
    const started = Date.now();
    const answer = await sendHaxeServerRequest(endpoint, "/project", "server/invalidate",
      { file: "/project/src/Main.hx" }, { timeoutMs: 60_000 });
    assert.equal(answer.includes('"result"'), true);
    assert.equal(Date.now() - started >= 2_400, true,
      "a slow answer is awaited past the 2 s shutdown timeout");
    const abort = new AbortController();
    const aborted = sendHaxeServerRequest(endpoint, "/project", "server/invalidate",
      { file: "/project/src/Main.hx" }, { signal: abort.signal, timeoutMs: 60_000 });
    setTimeout(() => abort.abort(), 100);
    const abortStarted = Date.now();
    await assert.rejects(aborted, /cancelled/u);
    assert.equal(Date.now() - abortStarted < 2_000, true, "abort ends the wait");
    behavior = "silent-close";
    await assert.rejects(
      sendHaxeServerRequest(endpoint, "/project", "server/invalidate",
        { file: "/project/src/Main.hx" }, { timeoutMs: 60_000 }),
      /server\/invalidate failed/u,
    );
  } finally {
    for (const socket of sockets) socket.destroy();
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

// `keepCache`: a host may declare that Haxe and its macros never read an
// input, for example a stylesheet that reaches Haxe only as a
// `prepareRevision` companion. Its changes keep the owned server (the same
// compatibility digest). An undeclared input that a macro may read still
// starts a new server, and so does a created or removed class-path module,
// whatever the host declared for it.
await withHarness(
  "keep-cache-extra-input-keeps-the-server",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    assert.equal(harness.session.state.kind, "ready");
    const servers = (): number => new Set(harness.compiler.compatibilityDigests).size;
    const build = async (change: () => void): Promise<void> => {
      const calls = harness.compiler.calls;
      change();
      await harness.session.waitForIdle();
      assert.equal(harness.session.state.kind, "ready");
      assert.equal(harness.compiler.calls, calls + 1, "each change runs one Haxe request");
    };
    const css = path.join(harness.root, "styles", "card.module.css");
    await build(() => {
      writeFileSync(css, ".card { color: blue; }\n", "utf8");
      currentWatch(harness).change(css);
    });
    assert.equal(servers(), 1, "an edited keepCache input keeps the server");
    assert.deepEqual(harness.compiler.invalidations.at(-1), []);
    const created = path.join(harness.root, "styles", "list.module.css");
    await build(() => {
      writeFileSync(created, ".list { color: red; }\n", "utf8");
      currentWatch(harness).change(created, "created");
    });
    await build(() => {
      rmSync(created);
      currentWatch(harness).change(created, "deleted");
    });
    await build(() =>
      harness.session.invalidate({
        path: "styles/card.module.css",
        impact: { rebuild: true, keepCache: true },
      }),
    );
    assert.equal(
      servers(),
      1,
      "created, removed, and host-reported keepCache inputs keep the server",
    );

    // A file that a macro may read: a warm cache would keep the macro's old
    // result, so the next request gets a new server.
    const macroRead = path.join(harness.root, "data", "snippet.txt");
    await build(() => {
      writeFileSync(macroRead, "snippet-v2\n", "utf8");
      currentWatch(harness).change(macroRead);
    });
    assert.equal(servers(), 2, "an input without keepCache starts a new server");

    // `keepCache` does not cover class-path modules: a created module can
    // change a remembered failed lookup in an unchanged module.
    await build(() => {
      writeFileSync(path.join(harness.root, "src", "Extra.hx"), "class Extra {}\n", "utf8");
      harness.session.invalidate({
        path: "src/Extra.hx",
        impact: { rebuild: true, keepCache: true },
      });
    });
    assert.equal(
      servers(),
      3,
      "a class-path module reported without an edit starts a new server",
    );

    assert.throws(
      () =>
        harness.session.invalidate({
          path: "styles/card.module.css",
          impact: { keepCache: true, restartCompiler: true },
        }),
      /cannot declare both keepCache and restartCompiler/u,
    );
  },
  undefined,
  (options, root) => {
    mkdirSync(path.join(root, "styles"));
    writeFileSync(path.join(root, "styles", "card.module.css"), ".card {}\n", "utf8");
    mkdirSync(path.join(root, "data"));
    writeFileSync(path.join(root, "data", "snippet.txt"), "snippet-v1\n", "utf8");
    return {
      ...options,
      extraInputs: [
        { kind: "tree", path: "styles", impact: { rebuild: true, keepCache: true } },
        { kind: "tree", path: "data", impact: { rebuild: true } },
      ],
    };
  },
);

// `keepCache` never applies to a `.hx` file. Haxe 4.3.7 always searches the
// working directory as a class path, even without `-cp .`, so a `.hx` file
// in a keepCache tree below it can be a module: a new
// `servercase/TopThing.hx` there shadows a top-level `TopThing` for an
// unchanged module. The session's class-path list holds only the declared
// `-cp` entries, so it must not decide this.
await withHarness(
  "keep-cache-never-covers-hx-files",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    const servers = (): number => new Set(harness.compiler.compatibilityDigests).size;
    const notes = path.join(harness.root, "servercase", "readme.txt");
    writeFileSync(notes, "notes-v2\n", "utf8");
    currentWatch(harness).change(notes);
    await harness.session.waitForIdle();
    assert.equal(servers(), 1, "a text file in the keepCache tree keeps the server");
    const module = path.join(harness.root, "servercase", "TopThing.hx");
    writeFileSync(module, "package servercase;\n\nclass TopThing {}\n", "utf8");
    currentWatch(harness).change(module, "created");
    await harness.session.waitForIdle();
    assert.equal(
      servers(),
      2,
      "a .hx file created below the working directory starts a new server",
    );
    writeFileSync(module, "package servercase;\n\nclass TopThing { static var v = 1; }\n", "utf8");
    currentWatch(harness).change(module);
    await harness.session.waitForIdle();
    assert.equal(servers(), 3, "an edited .hx file outside the declared class paths starts a new server");
    assert.equal(harness.session.state.kind, "ready");
  },
  undefined,
  (options, root) => {
    mkdirSync(path.join(root, "servercase"));
    writeFileSync(path.join(root, "servercase", "readme.txt"), "notes-v1\n", "utf8");
    return {
      ...options,
      extraInputs: [
        { kind: "tree", path: "servercase", impact: { rebuild: true, keepCache: true } },
      ],
    };
  },
);

// A host invalidation names one path, and the session cannot see what
// changed below it. `keepCache` therefore applies only to an existing regular
// file there: a directory such as `src`, or a link to one, may hold a created
// or removed module, and a path that no longer exists may have been such a
// directory.
await withHarness(
  "keep-cache-host-invalidation-needs-an-existing-file",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    const servers = (): number => new Set(harness.compiler.compatibilityDigests).size;
    const invalidate = async (relative: string): Promise<void> => {
      harness.session.invalidate({
        path: relative,
        impact: { rebuild: true, keepCache: true },
      });
      await harness.session.waitForIdle();
      assert.equal(harness.session.state.kind, "ready");
    };
    await invalidate("styles/card.module.css");
    assert.equal(servers(), 1, "an existing file keeps the server");
    await invalidate("src");
    assert.equal(servers(), 2, "a directory that holds a class path starts a new server");
    await invalidate("styles");
    assert.equal(servers(), 3, "any directory starts a new server");
    await invalidate("styles/removed.module.css");
    assert.equal(servers(), 4, "a path that no longer exists starts a new server");
    await invalidate("link");
    assert.equal(servers(), 5, "a link to a directory starts a new server");
  },
  undefined,
  (options, root) => {
    mkdirSync(path.join(root, "styles"));
    writeFileSync(path.join(root, "styles", "card.module.css"), ".card {}\n", "utf8");
    // A link is not a directory to `lstat`, but it may point to one.
    symlinkSync(path.join(root, "src"), path.join(root, "link"), "dir");
    return options;
  },
);

// When two inputs cover one path, the real watcher combines their causes
// with `mergeObservedImpact`: the cache is kept only when both inputs
// declared `keepCache`.
await withHarness(
  "keep-cache-merge-needs-every-input",
  async (harness) => {
    await harness.session.start();
    await harness.session.waitForIdle();
    const servers = (): number => new Set(harness.compiler.compatibilityDigests).size;
    const both = path.join(harness.root, "data", "both.txt");
    writeFileSync(both, "both-v2\n", "utf8");
    currentWatch(harness).changeMerged(both);
    await harness.session.waitForIdle();
    assert.equal(servers(), 1, "two keepCache inputs keep the server");
    const mixed = path.join(harness.root, "data", "note.txt");
    writeFileSync(mixed, "note-v2\n", "utf8");
    currentWatch(harness).changeMerged(mixed);
    await harness.session.waitForIdle();
    assert.equal(servers(), 2, "one input without keepCache starts a new server");
    assert.equal(harness.session.state.kind, "ready");
  },
  undefined,
  (options, root) => {
    mkdirSync(path.join(root, "data"));
    writeFileSync(path.join(root, "data", "both.txt"), "both-v1\n", "utf8");
    writeFileSync(path.join(root, "data", "note.txt"), "note-v1\n", "utf8");
    return {
      ...options,
      extraInputs: [
        { kind: "tree", path: "data", impact: { rebuild: true, keepCache: true } },
        { path: "data/both.txt", impact: { rebuild: true, keepCache: true } },
        { path: "data/note.txt", impact: { rebuild: true } },
      ],
    };
  },
);

// `keepCache` asks to keep the server and `restartCompiler` asks for a new
// one, so a declaration with both fails before Haxe runs.
await withHarness(
  "keep-cache-extra-input-rejects-restart-compiler",
  async (harness) => {
    await harness.session.start();
    await assert.rejects(harness.session.firstAccepted, /fatal session failure/u);
    assert.equal(harness.compiler.calls, 0);
    const failed = harness.events.find((event) => event.event.kind === "failed");
    assert.match(
      JSON.stringify(failed),
      /cannot declare both keepCache and restartCompiler/u,
    );
  },
  undefined,
  (options, root) => {
    writeFileSync(path.join(root, "toolchain.json"), "{}\n", "utf8");
    return {
      ...options,
      extraInputs: [
        { path: "toolchain.json", impact: { keepCache: true, restartCompiler: true } },
      ],
    };
  },
);

/** Returns the `output-check` events so far, waiting until there are `count`. */
async function outputChecks(
  harness: Harness,
  count: number,
): Promise<OutputCheck[]> {
  const deadline = Date.now() + 10_000;
  for (;;) {
    const checks = harness.events.flatMap((event) =>
      event.event.kind === "output-check" ? [event.event.outputCheck] : [],
    );
    if (checks.length >= count) return checks;
    assert.ok(
      Date.now() < deadline,
      `expected ${count} output checks, got ${JSON.stringify(checks)}`,
    );
    await new Promise((resolve) => setTimeout(resolve, 5));
  }
}

/** Waits until the session has accepted `generation`, then until it is idle. */
async function acceptedGeneration(
  harness: Harness,
  generation: number,
): Promise<AcceptedGeneration> {
  const deadline = Date.now() + 10_000;
  for (;;) {
    await harness.session.waitForIdle();
    const accepted = harness.session.inspect().accepted;
    if (accepted !== null && accepted.generation >= generation) return accepted;
    assert.ok(
      Date.now() < deadline,
      `expected generation ${generation}: ${JSON.stringify(harness.session.inspect())}`,
    );
    await new Promise((resolve) => setTimeout(resolve, 5));
  }
}

// Without `generationReuse` the session asks Genes for measure only, and
// reports no output check (genes-f8vc.9.23).
await withHarness("generation-reuse-off", async (harness) => {
  await harness.session.start();
  await harness.session.waitForIdle();
  const descriptor = JSON.parse(harness.compiler.incrementalDescriptors[0]!) as {
    readonly afterTyping: string;
    readonly generation?: string;
  };
  assert.equal(descriptor.afterTyping, "measure");
  assert.equal(descriptor.generation, undefined);
  assert.equal(
    harness.events.some((event) => event.event.kind === "output-check"),
    false,
  );
});

// A wrong `generationReuse` value fails when the session is constructed.
// An audit count above the Haxe `Int` range would make Genes refuse the
// descriptor and turn incremental work off without an error.
// transport-failed (genes-19wt review round 2): the session removes private
// paths from the raw bytes first and cuts to 64 bytes only then, so a path
// that crosses byte 64 never leaves a cut, unmatched prefix behind.
{
  let emitCompilerEvent: ((event: HaxeWaitServerEvent) => void) | null = null;
  const harness = makeHarness("transport-failed", (dependencies) => ({
    ...dependencies,
    createCompiler: (layout, onEvent, shutdownTimeoutMs, compilerOptions) => {
      emitCompilerEvent = onEvent;
      return dependencies.createCompiler(layout, onEvent, shutdownTimeoutMs, compilerOptions);
    },
  }));
  try {
    const prefix = "Error: cannot open ";
    const raw = `${prefix}${harness.root}/src/secret/Thing.hx\n`;
    assert.ok(Buffer.byteLength(prefix) + harness.root.length > 64, "the path must cross byte 64");
    for (const [firstBytes, expected] of [
      [raw, `${prefix}<project>/src/secret/Thing.hx\n`],
      ["noise from a macro\n", "noise from a macro\n"],
      ["é".repeat(40), "é".repeat(32)],
    ] as const) {
      emitCompilerEvent!({ kind: "transport-failed", reason: "bytes arrived outside a frame", firstBytes });
      assert.deepEqual(harness.session.inspect().lastCompilerEvent, {
        kind: "transport-failed",
        reason: "bytes arrived outside a frame",
        firstBytes: expected,
      });
      assert.ok(Buffer.byteLength(expected) <= 64);
    }
  } finally {
    await harness.session.close();
    rmSync(harness.root, { recursive: true, force: true });
  }
}

// A raw text that the compiler cut at its 1 KiB limit inside a private
// root: with a long project root, the replacements shrink the text so much
// that the cut start of the root would land in the first 64 bytes. The
// session drops that tail before it replaces and cuts.
{
  const base = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-transport-cut-")),
  );
  const deepRoot = path.join(base, ...Array.from({ length: 6 }, (_, index) => `deep-folder-${index}-of-a-long-project-path`));
  mkdirSync(deepRoot, { recursive: true });
  // Three whole copies and the start of a fourth fit in 1 KiB.
  assert.ok(deepRoot.length > 250 && 3 * (deepRoot.length + 1) < 1_000, String(deepRoot.length));
  let emitCompilerEvent: ((event: HaxeWaitServerEvent) => void) | null = null;
  const harness = makeHarness(
    "transport-cut",
    (dependencies) => ({
      ...dependencies,
      createCompiler: (layout, onEvent, shutdownTimeoutMs, compilerOptions) => {
        emitCompilerEvent = onEvent;
        return dependencies.createCompiler(layout, onEvent, shutdownTimeoutMs, compilerOptions);
      },
    }),
    undefined,
    deepRoot,
  );
  try {
    const cut = `${deepRoot} `.repeat(3).concat(deepRoot).slice(0, 1_024);
    assert.ok(!cut.endsWith(deepRoot) && cut.length === 1_024);
    emitCompilerEvent!({ kind: "transport-failed", reason: "r", firstBytes: cut });
    const reported = harness.session.inspect().lastCompilerEvent;
    const firstBytes = reported?.kind === "transport-failed" ? reported.firstBytes : null;
    assert.equal(firstBytes, "<project> <project> <project> ");
    assert.equal(firstBytes!.includes(base.slice(0, 8)), false);
  } finally {
    await harness.session.close();
    rmSync(base, { recursive: true, force: true });
  }
}

// compilerServerIdleCollection (genes-0emi review): false or { delayMs }.
for (const compilerServerIdleCollection of [
  { delayMs: -1 },
  { delayMs: 600_001 },
  { delayMs: 1.5 },
  true,
  null,
] as const) {
  const invalidRoot = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-idle-invalid-")),
  );
  try {
    assert.throws(
      () =>
        makeHarness(
          "idle-invalid",
          undefined,
          (options) => ({
            ...options,
            compilerServerIdleCollection: compilerServerIdleCollection as unknown as false,
          }),
          invalidRoot,
        ),
      /compilerServerIdleCollection must be false or \{ delayMs \}/u,
    );
  } finally {
    rmSync(invalidRoot, { recursive: true, force: true });
  }
}
for (const [generationReuse, message] of [
  [{ auditModules: -1 }, /generationReuse\.auditModules must be a whole number from 0 to 1000000/u],
  [{ auditModules: 1_000_001 }, /generationReuse\.auditModules must be a whole number from 0 to 1000000/u],
  [{ coldCheckIdleMs: 600_001 }, /generationReuse\.coldCheckIdleMs must be a whole number from 0 to 600000/u],
  [{ coldCheckEvery: 1.5 }, /generationReuse\.coldCheckEvery must be a whole number of 0 or more/u],
] as const) {
  const invalidRoot = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-session-reuse-invalid-")),
  );
  try {
    assert.throws(
      () =>
        makeHarness(
          "reuse-invalid",
          undefined,
          (options) => ({ ...options, generationReuse }),
          invalidRoot,
        ),
      message,
    );
  } finally {
    rmSync(invalidRoot, { recursive: true, force: true });
  }
}

/** Replaces the fixture source and reports the edit through the fake watcher. */
function editSource(harness: Harness, value: number | string): void {
  writeFileSync(
    harness.source,
    `class Main { static var v = ${JSON.stringify(value)}; }\n`,
    "utf8",
  );
  currentWatch(harness).change(harness.source);
}

/** The accepted generations announced so far, in order. */
function acceptedEvents(harness: Harness): AcceptedGeneration[] {
  return harness.events.flatMap((event) =>
    event.event.kind === "generation-accepted" ? [event.event.accepted] : [],
  );
}

// The rolling replay audit: Genes reports, in its generation report, a
// replayed module whose new print differs. The session never publishes that
// candidate: it announces the difference and builds the same revision again
// on the same server (Genes dropped its cache, so that build prints every
// module). A clean audit of the module clears it; a second difference of
// the same module with no clean audit between them is AUDIT_REPEATED, and
// the session turns reuse off (review of genes-ts #259, should fix 3 and 6).
await withHarness(
  "generation-reuse-replay-audit",
  async (harness) => {
    harness.compiler.steps.push(
      { content: "export const value = 1;\n" },
      { content: "export const value = 'stale-2';\n", replayAudit: ["inc.Stale"] },
      { content: "export const value = 3;\n" },
    );
    await harness.session.start();
    await harness.session.waitForIdle();
    const descriptor = JSON.parse(harness.compiler.incrementalDescriptors[0]!) as {
      readonly afterTyping: string;
      readonly generation: string;
      readonly audit: { readonly modules: number; readonly seed: number };
    };
    assert.equal(descriptor.afterTyping, "reuse");
    assert.equal(descriptor.generation, "reuse");
    assert.deepEqual(descriptor.audit, { modules: 2, seed: 0 });
    editSource(harness, 2);
    const [audit] = await outputChecks(harness, 1);
    assert.deepEqual(audit, {
      check: "replay-audit",
      revision: 2,
      result: "differs",
      modules: ["inc.Stale"],
    });
    const repaired = await acceptedGeneration(harness, 2);
    assert.equal(repaired.revision, 2, "the repair builds the same revision");
    assert.deepEqual(
      acceptedEvents(harness).map((accepted) => accepted.revision),
      [1, 2],
      "the stale candidate never became a generation",
    );
    assert.equal(
      readFileSync(path.join(harness.root, "src-gen/index.ts"), "utf8"),
      "export const value = 3;\n",
    );
    assert.equal(
      new Set(harness.compiler.compatibilityDigests).size,
      1,
      "an audit difference keeps the server",
    );

    // A clean audit of inc.Stale clears it; the next difference is new.
    harness.compiler.steps.push(
      { content: "export const value = 4;\n", audited: ["inc.Stale"] },
      { content: "export const value = 'stale-5';\n", replayAudit: ["inc.Stale"] },
      { content: "export const value = 6;\n" },
    );
    editSource(harness, 4);
    await acceptedGeneration(harness, 3);
    editSource(harness, 5);
    const second = (await outputChecks(harness, 2))[1];
    assert.deepEqual(second, {
      check: "replay-audit",
      revision: 4,
      result: "differs",
      modules: ["inc.Stale"],
    });
    await acceptedGeneration(harness, 4);

    // The same module again, with no clean audit between: reuse goes off.
    harness.compiler.steps.push(
      { content: "export const value = 'stale-7';\n", replayAudit: ["inc.Stale"] },
      { content: "export const value = 8;\n" },
      { content: "export const value = 9;\n" },
    );
    editSource(harness, 7);
    const repeated = (await outputChecks(harness, 3))[2];
    assert.deepEqual(repeated, {
      check: "replay-audit",
      revision: 5,
      result: "differs",
      modules: ["inc.Stale"],
      code: "AUDIT_REPEATED",
    });
    await acceptedGeneration(harness, 5);
    editSource(harness, 9);
    await acceptedGeneration(harness, 6);
    const descriptors = harness.compiler.incrementalDescriptors.map((text) =>
      (JSON.parse(text!) as { readonly afterTyping: string }).afterTyping,
    );
    assert.deepEqual(
      descriptors.slice(-2),
      ["measure", "measure"],
      "after AUDIT_REPEATED the session asks Genes for measure only",
    );
    assert.equal(harness.compiler.coldInvocations.length, 0, "no cold build");
  },
  undefined,
  (options) => ({ ...options, generationReuse: { coldCheckEvery: 0 } }),
);

// The cold build of the output check: after every second accepted warm
// generation the session builds the accepted revision in a new process and
// compares the trees. An edit cancels it (the check stays due). A
// difference starts a new server, builds the revision again, and checks the
// generation of that rebuild at once.
await withHarness(
  "generation-reuse-cold-check",
  async (harness) => {
    harness.compiler.steps.push({ content: "export const value = 1;\n" });
    await harness.session.start();
    await acceptedGeneration(harness, 1);
    assert.equal(harness.compiler.coldInvocations.length, 0, "one generation is not due");

    harness.compiler.steps.push({ content: "export const value = 2;\n" });
    harness.compiler.coldSteps.push({ content: "export const value = 2;\n" });
    editSource(harness, 2);
    await acceptedGeneration(harness, 2);
    const [equal] = await outputChecks(harness, 1);
    assert.deepEqual(equal, {
      check: "cold-build",
      revision: 2,
      generation: 2,
      result: "equal",
      paths: [],
    });
    const cold = harness.compiler.coldInvocations[0]!;
    assert.equal(
      cold.arguments.some((argument) => argument.startsWith("genes.dev_incremental=")),
      false,
      "the cold build has no incremental define",
    );
    assert.equal(
      cold.arguments.some((argument) => argument.startsWith("dump-path=")),
      false,
      "the cold build has no dump-path for Haxe's dependency lists",
    );
    const warm = harness.compiler.invocations.find((invocation) =>
      invocation.arguments.some((argument) => argument.startsWith("genes.dev_incremental=")),
    )!;
    const descriptorArgument = warm.arguments.find((argument) =>
      argument.startsWith("genes.dev_incremental="),
    )!;
    assert.deepEqual(
      warm.arguments.filter((argument) => argument.startsWith("dump-path=")),
      [`dump-path=${path.join(path.dirname(descriptorArgument.slice("genes.dev_incremental=".length)), "haxe-dependencies")}`],
      "a build with the incremental define gives Haxe's dependency lists the session's own folder",
    );
    const candidates = path.join(harness.root, ".genes/dev/candidates");
    assert.deepEqual(
      path.relative(candidates, cold.candidateOutputFile).split(path.sep).slice(1),
      ["output", "index.ts"],
      "the cold tree is at the depth of a candidate folder",
    );
    assert.match(path.relative(candidates, cold.candidateOutputFile), /^cold-2-/u);
    assert.equal(
      existsSync(path.dirname(path.dirname(cold.candidateOutputFile))),
      false,
      "the private cold folder is removed",
    );

    harness.compiler.steps.push({ content: "export const value = 3;\n" });
    editSource(harness, 3);
    await acceptedGeneration(harness, 3);
    await new Promise((resolve) => setTimeout(resolve, 20));
    assert.equal(harness.compiler.coldInvocations.length, 1, "the count starts again");

    const started = deferred<void>();
    const hold = deferred<void>();
    harness.compiler.coldSteps.push(
      { started, hold },
      { content: "export const value = 'cold';\n" },
      { content: "export const value = 6;\n" },
    );
    harness.compiler.steps.push(
      { content: "export const value = 4;\n" },
      { content: "export const value = 5;\n" },
      { content: "export const value = 6;\n" },
    );
    editSource(harness, 4);
    await acceptedGeneration(harness, 4);
    await started.promise;
    const serversBefore = new Set(harness.compiler.compatibilityDigests).size;
    editSource(harness, 5);
    const cancelled = (await outputChecks(harness, 2))[1];
    assert.deepEqual(cancelled, {
      check: "cold-build",
      revision: 4,
      generation: 4,
      result: "cancelled",
      paths: [],
    });
    await acceptedGeneration(harness, 5);
    const differs = (await outputChecks(harness, 3))[2];
    assert.deepEqual(differs, {
      check: "cold-build",
      revision: 5,
      generation: 5,
      result: "differs",
      paths: ["src-gen/index.ts"],
    });
    const repaired = await acceptedGeneration(harness, 6);
    assert.equal(repaired.revision, 5, "the repair builds the same revision");
    assert.equal(
      new Set(harness.compiler.compatibilityDigests).size,
      serversBefore + 1,
      "a cold-build difference starts a new server",
    );
    const verified = (await outputChecks(harness, 4))[3];
    assert.deepEqual(verified, {
      check: "cold-build",
      revision: 5,
      generation: 6,
      result: "equal",
      paths: [],
    }, "the repaired generation is checked at once");
    assert.equal(harness.compiler.coldInvocations.length, 4);
  },
  undefined,
  (options) => ({
    ...options,
    generationReuse: { auditModules: 0, coldCheckEvery: 2, coldCheckIdleMs: 0 },
  }),
);

// A cold Haxe failure while the warm build passed is a divergence: it is
// reported with its output (private paths removed) and repaired like a
// difference. A difference that survives the repair with a new server is
// COLD_DIFFERS_AFTER_REPAIR, and the session repairs no cold difference
// again (review of genes-ts #259, should fix 5 and 6).
await withHarness(
  "generation-reuse-cold-failure-and-breaker",
  async (harness) => {
    harness.compiler.steps.push(
      { content: "export const value = 1;\n" },
      { content: "export const value = 1;\n" },
    );
    harness.compiler.coldSteps.push(
      { fail: `${harness.root}/src/Main.hx:1: characters 1-5 : Type not found : Missing` },
      { content: "export const value = 'cold-b';\n" },
    );
    await harness.session.start();
    const [failed] = await outputChecks(harness, 1);
    assert.deepEqual(failed, {
      check: "cold-build",
      revision: 1,
      generation: 1,
      result: "differs",
      paths: [],
      code: "COLD_BUILD_FAILED",
      message: "<project>/src/Main.hx:1: characters 1-5 : Type not found : Missing",
    });
    await acceptedGeneration(harness, 2);
    const survived = (await outputChecks(harness, 2))[1];
    assert.deepEqual(survived, {
      check: "cold-build",
      revision: 1,
      generation: 2,
      result: "differs",
      paths: ["src-gen/index.ts"],
      code: "COLD_DIFFERS_AFTER_REPAIR",
    });
    await new Promise((resolve) => setTimeout(resolve, 50));
    await harness.session.waitForIdle();
    assert.equal(harness.session.inspect().accepted?.generation, 2, "no second repair");
    const servers = new Set(harness.compiler.compatibilityDigests).size;
    assert.equal(servers, 2, "one repair with a new server");

    harness.compiler.steps.push({ content: "export const value = 3;\n" });
    harness.compiler.coldSteps.push({ content: "export const value = 'cold-c';\n" });
    editSource(harness, 3);
    await acceptedGeneration(harness, 3);
    const later = (await outputChecks(harness, 3))[2];
    assert.equal(later!.check === "cold-build" && later!.code, "COLD_DIFFERS_AFTER_REPAIR");
    await new Promise((resolve) => setTimeout(resolve, 50));
    await harness.session.waitForIdle();
    assert.equal(harness.session.inspect().accepted?.generation, 3, "still no repair");
    assert.equal(new Set(harness.compiler.compatibilityDigests).size, servers);
  },
  undefined,
  (options) => ({
    ...options,
    generationReuse: { auditModules: 0, coldCheckEvery: 1, coldCheckIdleMs: 0 },
  }),
);

// The idle delay: a due cold build waits until the session has been idle
// for coldCheckIdleMs. An edit in that time postpones it, without an event,
// to the next accepted generation (review of genes-ts #259, should fix 4).
await withHarness(
  "generation-reuse-cold-check-idle-delay",
  async (harness) => {
    harness.compiler.steps.push(
      { content: "export const value = 1;\n" },
      { content: "export const value = 2;\n" },
    );
    harness.compiler.coldSteps.push({ content: "export const value = 2;\n" });
    await harness.session.start();
    await acceptedGeneration(harness, 1);
    editSource(harness, 2);
    await acceptedGeneration(harness, 2);
    assert.equal(
      harness.compiler.coldInvocations.length,
      0,
      "the edit inside the idle time postponed the cold build of generation 1",
    );
    const [check] = await outputChecks(harness, 1);
    assert.deepEqual(check, {
      check: "cold-build",
      revision: 2,
      generation: 2,
      result: "equal",
      paths: [],
    });
    assert.equal(harness.compiler.coldInvocations.length, 1);
  },
  undefined,
  (options) => ({
    ...options,
    generationReuse: { auditModules: 0, coldCheckEvery: 1, coldCheckIdleMs: 300 },
  }),
);

// Review of genes-ts #259, must fix 2: an edit that the watcher has not
// reported yet when the cold build ends must cancel the check. The cold
// build read the edited source; comparing it with the older published tree
// would report a false difference and start a new server. The session
// reconciles the inputs under a read lease before it starts the cold build
// and again before the result counts.
await withHarness(
  "generation-reuse-cold-check-reconciles",
  async (harness) => {
    harness.compiler.steps.push({ content: "export const value = 1;\n" });
    const started = deferred<void>();
    const hold = deferred<void>();
    harness.compiler.coldSteps.push({
      started,
      hold,
      content: "export const value = 2;\n",
    });
    await harness.session.start();
    await acceptedGeneration(harness, 1);
    await started.promise;
    writeFileSync(harness.source, "class Main { static var v = 2; }\n", "utf8");
    currentWatch(harness).reconciliationChanges.push(harness.source);
    harness.compiler.steps.push({ content: "export const value = 2;\n" });
    // The cold build of generation 2, which the edit makes due, is equal.
    harness.compiler.coldSteps.push({ content: "export const value = 2;\n" });
    hold.resolve();
    const [check] = await outputChecks(harness, 1);
    assert.deepEqual(
      check,
      {
        check: "cold-build",
        revision: 1,
        generation: 1,
        result: "cancelled",
        paths: [],
      },
      `an unreported edit must cancel the cold build: ${JSON.stringify(check)}`,
    );
    await acceptedGeneration(harness, 2);
    const next = (await outputChecks(harness, 2))[1];
    assert.deepEqual(next, {
      check: "cold-build",
      revision: 2,
      generation: 2,
      result: "equal",
      paths: [],
    });
    assert.equal(
      new Set(harness.compiler.compatibilityDigests).size,
      1,
      "a cancelled cold build keeps the server",
    );
  },
  undefined,
  (options) => ({
    ...options,
    generationReuse: { auditModules: 0, coldCheckEvery: 1, coldCheckIdleMs: 0 },
  }),
);

console.log("genes tooling development session runtime: ok");
