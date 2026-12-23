/**
 * Session-level gate: the real `DevelopmentSession` keeps one warm Haxe
 * compiler-server cache across builds.
 *
 * Why: Haxe 4.3.7 selects its compiler-server cache by the values of all
 * defines. When the session named each new private candidate folder in a
 * define, every build got a new cache: Haxe typed the whole program again,
 * Genes lost its kept records, and server memory grew. The compiler-server
 * fixture gates did not see this, because they drive Haxe directly with
 * stable arguments; only the session code path added the changing define.
 * This test drives the session code path itself.
 *
 * What: the compiler-server fixture `project-a` is built by a real session
 * with the full Genes generator. After the first build the test edits source
 * files several times and checks, after each build:
 *
 * - the server holds the same cache signatures as after the first build (from the
 *   server's own `server/contexts` answer);
 * - the Genes incremental report keeps records (kept > 0);
 * - the owned server was started once;
 * - two saves with the same whole-second file time are both built (the
 *   second one through `server/invalidate`). An init macro given before
 *   `genes.Generator.use()` (`servercase.EarlyType`) types the edited module
 *   by name, so Haxe types it before Genes reads any file: only the
 *   session's `server/invalidate`, sent before the request starts, makes
 *   Haxe read the second save there (genes-v54c);
 * - the public tree equals a cold build in a new Haxe process, byte for byte;
 * - the server memory stays roughly flat;
 * - a structure change (a new module, a new `import.hx`, a new module that
 *   shadows a top-level name, a removed module) starts a new server, a
 *   content edit between them does not, and each tree equals cold;
 * - a change to a file that a macro reads (`data/snippet.hx`, `data/note.txt`)
 *   starts a new server and publishes the new text, while a change to an
 *   input declared with `keepCache` keeps the server;
 * - a `.hx` file created in a keepCache tree below the working directory
 *   (always a Haxe class path) still starts a new server.
 *
 * Timings are printed, not judged: a timing claim needs a quiet machine.
 */
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { execFileSync, spawnSync } from "node:child_process";
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  realpathSync,
  rmSync,
  statSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import os, { homedir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  createGenesDevelopmentSession,
  type DevelopmentEvent,
  type JsonValue,
} from "./session/index.js";
import type { CompilerServerQueryMethod } from "./session/index.js";

type Diagnostic = {
  readonly [key: string]: JsonValue;
  readonly code: string;
  readonly message: string;
};

const repositoryRoot = realpathSync.native(
  path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../.."),
);
const haxeVersion = execFileSync("haxe", ["--version"], {
  cwd: repositoryRoot,
  encoding: "utf8",
}).trim();
const haxeExecutable =
  process.env.HAXE_STD_PATH === undefined
    ? path.join(
        homedir(),
        "haxe",
        "versions",
        haxeVersion,
        process.platform === "win32" ? "haxe.exe" : "haxe",
      )
    : path.join(
        path.dirname(process.env.HAXE_STD_PATH),
        process.platform === "win32" ? "haxe.exe" : "haxe",
      );
const helderSourceRoot = realpathSync.native(
  execFileSync("haxelib", ["path", "helder.set"], {
    cwd: repositoryRoot,
    encoding: "utf8",
  })
    .split(/\r?\n/u)
    .find((line) => line.length > 0 && !line.startsWith("-"))!,
);
const genesVersion = (
  JSON.parse(readFileSync(path.join(repositoryRoot, "haxelib.json"), "utf8")) as {
    readonly version: string;
  }
).version;
const genesSourceRoot = path.join(repositoryRoot, "src");
const projectRoot = realpathSync.native(
  mkdtempSync(path.join(os.tmpdir(), "genes-session-warm-")),
);
const buildTimeoutMs = 240_000;
/**
 * While this file exists, the fixture macro `servercase.Noise` writes to
 * Haxe's standard error directly once and removes it. It lies outside the
 * project, so writing or removing it is no watched input change.
 */
const noiseFlag = `${projectRoot}.noise-once`;

/** The program arguments of `yarn test:compiler-server` for project A, without a target. */
const programArguments = [
  `-cp ${genesSourceRoot}`,
  `-cp ${helderSourceRoot}`,
  "-D helder.set=0.3.1",
  `-D genes-ts=${genesVersion}`,
  '--macro haxe.macro.Compiler.nullSafety("genes", Loose, true)',
  // Types the module of the same-second saves before Genes runs.
  "--macro servercase.EarlyType.install()",
  "--macro genes.Generator.use()",
  "--macro genes.js.Async.enable()",
  "--macro genes.react.InlineMarkup.enable()",
  "--macro genes.react.ReactDiagnosticsMacro.install()",
  // Writes to standard error directly while `noiseFlag` exists.
  "--macro servercase.Noise.run()",
  "--macro addMetadata('@:genes.disableNativeAccessors', 'haxe.Exception')",
  "-cp src",
  "--main servercase.Main",
  "servercase.UnimportedLeaf",
  "-D js-es=6",
  "-D no-deprecation-warnings",
  "-D genes.ts",
  "-dce full",
  "-debug",
];

/** One Haxe compiler-server cache, as `server/contexts` reports it. */
type ServerContext = {
  readonly signature: string;
  readonly platform: string;
  readonly desc: string;
};

/** Returns the sorted relative paths and SHA-256 digests of a tree. */
function treeDigest(root: string): string[] {
  const entries: string[] = [];
  const walk = (relative: string): void => {
    const directory = path.join(root, relative);
    for (const name of readdirSync(directory).sort()) {
      const child = relative.length === 0 ? name : `${relative}/${name}`;
      const absolute = path.join(root, child);
      if (statSync(absolute).isDirectory()) {
        walk(child);
      } else {
        entries.push(
          `${child} ${createHash("sha256").update(readFileSync(absolute)).digest("hex")}`,
        );
      }
    }
  };
  walk("");
  return entries;
}

/**
 * Builds the current sources in a new Haxe process, outside the session.
 *
 * Published source maps hold source paths relative to the public output
 * folder (`src-gen/`, one level below the project), even though the session
 * compiles into a deeper private candidate folder and publishes those bytes
 * unchanged (genes-f8vc.16). Writing the cold tree at the same depth as
 * `src-gen/` proves every byte, source maps included, matches a direct build
 * into the public location.
 */
function coldTree(label: string): string[] {
  const coldRoot = path.join(projectRoot, "cold");
  rmSync(coldRoot, { recursive: true, force: true });
  const result = spawnSync(
    haxeExecutable,
    [
      "build.hxml",
      "--js",
      path.join(projectRoot, "cold-haxe-target", "compiler.js"),
      "-D",
      `genes.output=${path.join(coldRoot, "index.ts")}`,
    ],
    { cwd: projectRoot, encoding: "utf8", timeout: buildTimeoutMs },
  );
  assert.equal(
    result.status,
    0,
    `${label}: cold build failed\n${result.stdout}${result.stderr}`,
  );
  return treeDigest(coldRoot);
}

/**
 * Verifies every published `.map` file under `outputRoot` resolves its
 * relative `sources` entries to existing files strictly inside `projectRoot`,
 * with no private candidate path segments (genes-f8vc.16).
 */
function assertPublishedSourceMapsResolveInsideProject(
  outputRoot: string,
  label: string,
): void {
  let mapCount = 0;
  let relativeSourceCount = 0;
  const walk = (directory: string): void => {
    for (const name of readdirSync(directory).sort()) {
      const absolute = path.join(directory, name);
      if (statSync(absolute).isDirectory()) {
        walk(absolute);
        continue;
      }
      if (!name.endsWith(".map")) continue;
      mapCount += 1;
      const parsed = JSON.parse(readFileSync(absolute, "utf8")) as {
        readonly version: unknown;
        readonly sources: unknown;
      };
      assert.equal(parsed.version, 3, `${label}: ${absolute} is not a v3 source map`);
      assert.equal(Array.isArray(parsed.sources), true, `${label}: ${absolute} has no sources array`);
      for (const source of parsed.sources as readonly unknown[]) {
        if (source === null) continue;
        assert.equal(typeof source, "string", `${label}: ${absolute} has non-string source`);
        const entry = source as string;
        if (entry.startsWith("haxe://classpath/")) continue;
        assert.equal(path.isAbsolute(entry), false, `${label}: ${absolute} leaked absolute source ${entry}`);
        assert.equal(
          entry.includes(".genes") || entry.includes("candidates"),
          false,
          `${label}: ${absolute} leaked private candidate path ${entry}`,
        );
        const resolved = path.resolve(path.dirname(absolute), entry);
        const fromProject = path.relative(projectRoot, resolved);
        assert.equal(
          fromProject.length > 0 &&
            fromProject !== ".." &&
            !fromProject.startsWith(`..${path.sep}`) &&
            !path.isAbsolute(fromProject),
          true,
          `${label}: ${absolute} source ${entry} resolved outside projectRoot to ${resolved}`,
        );
        assert.equal(
          existsSync(resolved) && statSync(resolved).isFile(),
          true,
          `${label}: ${absolute} source ${entry} resolved to missing file ${resolved}`,
        );
        relativeSourceCount += 1;
      }
    }
  };
  walk(outputRoot);
  assert.equal(mapCount > 0, true, `${label}: expected published .map files under ${outputRoot}`);
  assert.equal(
    relativeSourceCount > 0,
    true,
    `${label}: expected project-relative source entries under ${outputRoot}`,
  );
}

/** Moves a file time to an exact whole second. */
function setWholeSecond(file: string, seconds: number): void {
  utimesSync(file, seconds, seconds);
}

/** Replaces one marker in a fixture source file and returns the file. */
function edit(relative: string, from: string, to: string): string {
  const file = path.join(projectRoot, "src", relative);
  const text = readFileSync(file, "utf8");
  assert.equal(text.includes(from), true, `${relative} has no ${from}`);
  writeFileSync(file, text.replace(from, to), "utf8");
  return file;
}

function residentKilobytes(pid: number): number {
  const output = execFileSync("ps", ["-o", "rss=", "-p", String(pid)], {
    encoding: "utf8",
  }).trim();
  const value = Number.parseInt(output, 10);
  assert.equal(Number.isSafeInteger(value) && value > 0, true, `no RSS for ${pid}`);
  return value;
}

try {
  cpSync(
    path.join(repositoryRoot, "tests/compiler-server/templates/project-a"),
    projectRoot,
    { recursive: true },
  );
  // An init macro that types `servercase.UnimportedLeaf` by name. It is
  // given before `genes.Generator.use()`, so it runs before Genes reads any
  // file.
  writeFileSync(
    path.join(projectRoot, "src", "servercase", "EarlyType.hx"),
    "package servercase;\n\n#if macro\nclass EarlyType {\n  public static function install(): Void {\n" +
      "    haxe.macro.Context.getType('servercase.UnimportedLeaf');\n  }\n}\n#end\n",
    "utf8",
  );
  writeFileSync(
    path.join(projectRoot, "src", "servercase", "Noise.hx"),
    "package servercase;\n\n#if macro\nclass Noise {\n  public static function run(): Void {\n" +
      `    final flag = ${JSON.stringify(noiseFlag)};\n` +
      "    if (sys.FileSystem.exists(flag)) {\n      sys.FileSystem.deleteFile(flag);\n" +
      '      Sys.stderr().writeString("noise from a macro\\n");\n    }\n  }\n}\n#end\n',
    "utf8",
  );
  mkdirSync(path.join(projectRoot, "data"));
  writeFileSync(path.join(projectRoot, "data", "snippet.hx"), "snippet-v1", "utf8");
  writeFileSync(path.join(projectRoot, "data", "note.txt"), "note-v1", "utf8");
  mkdirSync(path.join(projectRoot, "notes"));
  writeFileSync(path.join(projectRoot, "notes", "readme.txt"), "readme-v1", "utf8");
  // A folder in the project root, which is Haxe's working directory and so
  // always a class path, though no `-cp` names it.
  mkdirSync(path.join(projectRoot, "servercase"));
  writeFileSync(path.join(projectRoot, "servercase", "readme.txt"), "cwd-v1", "utf8");
  writeFileSync(
    path.join(projectRoot, "build.hxml"),
    [...programArguments, ""].join("\n"),
    "utf8",
  );

  const events: DevelopmentEvent<Diagnostic>[] = [];
  const session = createGenesDevelopmentSession<Diagnostic>({
    projectRoot,
    projectIdentity: "warm-server-session-fixture",
    hxml: { allowedRoots: [projectRoot, genesSourceRoot, helderSourceRoot] },
    publicOutputFile: "src-gen/index.ts",
    stateDirectory: ".genes/dev",
    extraInputs: [
      // A declared input that is not on a class path. A macro reads a `.hx`
      // file and a `.txt` file in it as text, so its change must not keep
      // the warm cache.
      { kind: "tree", path: "data", impact: { rebuild: true } },
      // An input that Haxe never reads; the host says so with `keepCache`.
      { kind: "tree", path: "notes", impact: { rebuild: true, keepCache: true } },
      { kind: "tree", path: "servercase", impact: { rebuild: true, keepCache: true } },
    ],
    resolveInvocation: () => ({
      executable: haxeExecutable,
      cwd: projectRoot,
      args: ["build.hxml"],
      ioPolicy: "haxe-4.3.7-development-js-v1",
      compatibilityFacts: { fixture: "warm-server-session", haxe: haxeVersion },
    }),
    validate: async () => ({ ok: true }),
    validatorPolicyFacts: { fixture: "accept-every-candidate" },
    debounceMs: 0,
    pollIntervalMs: 20,
    shutdownTimeoutMs: 5_000,
  });
  session.subscribe((event) => events.push(event));

  const waitForGeneration = async (generation: number, label: string): Promise<number> => {
    const started = Date.now();
    while ((session.inspect().accepted?.generation ?? 0) < generation) {
      assert.equal(
        session.state.kind === "degraded" || session.state.kind === "blocked",
        false,
        `${label}: the session failed: ${JSON.stringify(session.inspect())}`,
      );
      assert.equal(
        Date.now() - started < buildTimeoutMs,
        true,
        `${label}: no generation ${generation}: ${JSON.stringify(session.inspect())}`,
      );
      await new Promise((resolve) => setTimeout(resolve, 20));
      await session.waitForIdle();
    }
    return Date.now() - started;
  };

  const lease = (): { readonly schema: string; readonly serverPid: number } =>
    JSON.parse(
      readFileSync(path.join(projectRoot, ".genes/dev/haxe-server.json"), "utf8"),
    ) as { readonly schema: string; readonly serverPid: number };

  /**
   * Sends one display-protocol request to the session's server, through the
   * session's own pipe, and returns its result value. Haxe 4.3.7 wraps the
   * value as `{result, timestamp}`.
   */
  const serverResult = async (method: CompilerServerQueryMethod): Promise<unknown> => {
    assert.equal(lease().schema, "genes.tooling.haxe-wait-server-lease.stdio.v1");
    const answer = await session.queryCompilerServer(method);
    assert.notEqual(answer, null, `${method}: the session has no server`);
    if (answer === null) throw new Error("unreachable");
    const start = answer.indexOf("{");
    assert.notEqual(start, -1, `${method} gave no JSON: ${answer}`);
    // BOUNDARY_DYNAMIC: the Haxe display protocol answer is foreign JSON;
    // the callers read only the fields that they name.
    const parsed = JSON.parse(answer.slice(start)) as {
      readonly result: { readonly result: unknown };
    };
    return parsed.result.result;
  };

  const serverCaches = async (): Promise<readonly string[]> =>
    ((await serverResult("server/contexts")) as readonly ServerContext[])
      .map((context) => `${context.platform} ${context.desc} ${context.signature}`)
      .sort();

  const keptRecords = (label: string): number => {
    const report = JSON.parse(
      readFileSync(
        path.join(projectRoot, ".genes/dev/haxe-request/incremental.json.after-typing.json"),
        "utf8",
      ),
    ) as {
      readonly mode: string;
      readonly reason: string | null;
      readonly passes: readonly { readonly pass: string; readonly kept: number }[];
    };
    assert.equal(report.mode, "measure", `${label}: ${report.reason ?? "wrong incremental mode"}`);
    return report.passes.reduce((total, pass) => total + pass.kept, 0);
  };

  const publicTree = (): string[] => treeDigest(path.join(projectRoot, "src-gen"));
  const published = (relative: string): string =>
    readFileSync(path.join(projectRoot, "src-gen", relative), "utf8");

  // The caches after the first build: the JavaScript program cache (one
  // signature before and one after the init macros) and the macro cache.
  // Every later build must reuse exactly these.
  let firstCaches: readonly string[] | null = null;
  const memory: number[] = [];
  const observe = async (
    generation: number,
    label: string,
    ms: number,
    freshServer = false,
  ): Promise<void> => {
    const current = await serverCaches();
    assert.equal(
      current.some((cache) => cache.startsWith("js ")),
      true,
      `${label}: the server reports no JavaScript cache: ${JSON.stringify(current)}`,
    );
    firstCaches ??= current;
    assert.deepEqual(
      current,
      firstCaches,
      `${label}: a new Haxe cache signature appeared; a define changes between session builds`,
    );
    const kept = keptRecords(label);
    if (generation > 1 && !freshServer) {
      assert.equal(kept > 0, true, `${label}: Genes kept no record across requests`);
    }
    memory.push(residentKilobytes(lease().serverPid));
    console.log(
      `warm session ${label}: generation ${generation}, ${ms} ms, ${current.length} caches, kept ${kept}, server RSS ${memory.at(-1)} KiB`,
    );
  };

  try {
    await session.start();
    let generation = 1;
    await observe(generation, "first build", await waitForGeneration(generation, "first build"));
    assert.deepEqual(publicTree(), coldTree("first build"), "first build: tree differs from cold");
    assertPublishedSourceMapsResolveInsideProject(
      path.join(projectRoot, "src-gen"),
      "first build",
    );

    const leaf = "servercase/UnimportedLeaf.ts";
    const steps: readonly {
      readonly label: string;
      readonly apply: () => void;
      readonly expect: () => void;
    }[] = [
      {
        label: "leaf edit 1",
        apply: () => {
          const file = edit("servercase/UnimportedLeaf.hx", "leaf-v1", "leaf-v2");
          setWholeSecond(file, Math.floor(statSync(file).mtimeMs / 1000) + 2);
        },
        expect: () => assert.equal(published(leaf).includes("leaf-v2"), true),
      },
      {
        label: "main edit",
        apply: () => {
          const file = edit("servercase/Main.hx", "server-project-a-v1", "server-project-a-v2");
          setWholeSecond(file, Math.floor(statSync(file).mtimeMs / 1000) + 2);
        },
        expect: () =>
          assert.equal(published("servercase/Main.ts").includes("server-project-a-v2"), true),
      },
      {
        label: "leaf edit 2",
        apply: () => {
          const file = edit("servercase/UnimportedLeaf.hx", "leaf-v2", "leaf-v3");
          setWholeSecond(file, Math.floor(statSync(file).mtimeMs / 1000) + 2);
        },
        expect: () => assert.equal(published(leaf).includes("leaf-v3"), true),
      },
    ];
    for (const step of steps) {
      step.apply();
      generation += 1;
      await observe(generation, step.label, await waitForGeneration(generation, step.label));
      step.expect();
    }

    // Two saves in one second: the second save keeps the whole-second file
    // time of the first one. Haxe alone compares only that time and would
    // keep the module of the first save; `server/invalidate` must make it
    // read the second.
    const leafSource = path.join(projectRoot, "src", "servercase/UnimportedLeaf.hx");
    const sameSecond = Math.floor(statSync(leafSource).mtimeMs / 1000) + 2;
    edit("servercase/UnimportedLeaf.hx", "leaf-v3", "leaf-v4");
    setWholeSecond(leafSource, sameSecond);
    generation += 1;
    await observe(generation, "first save in one second", await waitForGeneration(generation, "first save"));
    assert.equal(published(leaf).includes("leaf-v4"), true);
    edit("servercase/UnimportedLeaf.hx", "leaf-v4", "leaf-v5-same-second");
    setWholeSecond(leafSource, sameSecond);
    generation += 1;
    await observe(generation, "second save in the same second", await waitForGeneration(generation, "second save"));
    assert.equal(
      published(leaf).includes("leaf-v5-same-second"),
      true,
      "the second save within one second was not built",
    );

    assert.deepEqual(publicTree(), coldTree("after the edits"), "after the edits: tree differs from cold");
    assertPublishedSourceMapsResolveInsideProject(
      path.join(projectRoot, "src-gen"),
      "after the edits",
    );
    const serverStarts = (): number =>
      events.filter(
        (event) =>
          event.event.kind === "compiler-lifecycle" &&
          event.event.event.kind === "started",
      ).length;
    assert.equal(serverStarts(), 1, "the session must reuse one owned Haxe server");
    // Roughly flat. With a new cache per build the process grew from about
    // 250 MB to 675 MB over these five warm builds of the fixture (2.7x);
    // with one cache it stays near its size after the first two builds. The
    // process size moves by tens of megabytes with garbage collection (the
    // minor heap alone is 32 MB), so the base is the larger of the first two
    // sizes and the limit is 2x.
    const base = Math.max(memory[0]!, memory[1]!);
    const peak = Math.max(...memory.slice(2));
    assert.equal(
      peak <= base * 2,
      true,
      `server memory grew from ${base} KiB to ${peak} KiB over ${memory.length - 2} warm builds`,
    );

    // Structure changes. Haxe 4.3.7 remembers a failed name lookup without a
    // dependency edge, so a created or removed `.hx` file can change the
    // meaning of a module that did not change. Each such change must start a
    // new server, and the tree must equal cold.
    const writeSource = (relative: string, text: string): void => {
      writeFileSync(path.join(projectRoot, "src", relative), text, "utf8");
    };
    const structureSteps: readonly {
      readonly label: string;
      readonly apply: () => void;
      readonly expect?: () => void;
      /** The owned server stays; by default only for a content edit. */
      readonly keepsServer?: boolean;
    }[] = [
      {
        label: "new unused module other.Extra",
        apply: () => {
          mkdirSync(path.join(projectRoot, "src", "other"));
          writeSource(
            "other/Extra.hx",
            'package other;\n\nclass Extra {\n  public static function value(): String {\n    return "extra-other";\n  }\n}\n',
          );
        },
      },
      {
        label: "new import.hx that imports other.Extra",
        apply: () => writeSource("servercase/import.hx", "import other.Extra;\n"),
        expect: () =>
          assert.equal(/other\/Extra/u.test(published("servercase/Main.ts")), true),
      },
      {
        label: "new top-level TopThing",
        apply: () =>
          writeSource(
            "TopThing.hx",
            'class TopThing {\n  public static function value(): String {\n    return "top-level";\n  }\n}\n',
          ),
      },
      {
        label: "leaf uses TopThing (content edit)",
        apply: () => {
          edit("servercase/UnimportedLeaf.hx", '"leaf-v5-same-second"', '"leaf-" + TopThing.value()');
        },
      },
      {
        label: "new servercase.TopThing shadows the top-level one",
        apply: () =>
          writeSource(
            "servercase/TopThing.hx",
            'package servercase;\n\nclass TopThing {\n  public static function value(): String {\n    return "same-package";\n  }\n}\n',
          ),
      },
      {
        label: "servercase.TopThing removed",
        apply: () => rmSync(path.join(projectRoot, "src", "servercase/TopThing.hx")),
      },
      {
        label: "new macro module Snip that reads data/snippet.hx and data/note.txt",
        apply: () =>
          writeSource(
            "servercase/Snip.hx",
            'package servercase;\n\nclass Snip {\n  public static macro function text() {\n    return macro $v{sys.io.File.getContent("data/snippet.hx")};\n  }\n\n  public static macro function note() {\n    return macro $v{sys.io.File.getContent("data/note.txt")};\n  }\n}\n',
          ),
      },
      {
        label: "leaf uses Snip (content edit)",
        apply: () => {
          edit("servercase/UnimportedLeaf.hx", '"leaf-" + TopThing.value()', '"leaf-" + TopThing.value() + Snip.text() + Snip.note()');
        },
        expect: () => {
          assert.equal(published(leaf).includes("snippet-v1"), true);
          assert.equal(published(leaf).includes("note-v1"), true);
        },
      },
      {
        label: "data/snippet.hx edited (a .hx file that is not on a class path)",
        apply: () =>
          writeFileSync(path.join(projectRoot, "data", "snippet.hx"), "snippet-v2", "utf8"),
        expect: () => assert.equal(published(leaf).includes("snippet-v2"), true),
      },
      {
        label: "data/note.txt edited (a macro reads it; not a .hx file)",
        apply: () =>
          writeFileSync(path.join(projectRoot, "data", "note.txt"), "note-v2", "utf8"),
        expect: () => assert.equal(published(leaf).includes("note-v2"), true),
      },
      {
        label: "notes/readme.txt edited (keepCache input)",
        apply: () =>
          writeFileSync(path.join(projectRoot, "notes", "readme.txt"), "readme-v2", "utf8"),
        keepsServer: true,
      },
      {
        label: "new servercase/TopThing.hx in a keepCache tree below the working directory",
        apply: () =>
          writeFileSync(
            path.join(projectRoot, "servercase", "TopThing.hx"),
            'package servercase;\n\nclass TopThing {\n  public static function value(): String {\n    return "cwd-package";\n  }\n}\n',
            "utf8",
          ),
        expect: () =>
          assert.equal(/from "\.\/TopThing\.js"/u.test(published(leaf)), true),
      },
    ];
    for (const step of structureSteps) {
      const startsBefore = serverStarts();
      step.apply();
      generation += 1;
      const ms = await waitForGeneration(generation, step.label);
      const keepsServer = step.keepsServer ?? step.label.includes("content edit");
      await observe(generation, step.label, ms, !keepsServer);
      assert.equal(
        serverStarts(),
        startsBefore + (keepsServer ? 0 : 1),
        `${step.label}: ${keepsServer ? "this change must keep" : "this change must replace"} the server`,
      );
      step.expect?.();
      assert.deepEqual(publicTree(), coldTree(step.label), `${step.label}: tree differs from cold`);
    }
    // Every server that these steps replaced was stopped on purpose (new
    // modules, a macro input, a fresh cache): none of them is a pipe failure.
    const pipeFailures = events.filter((event) =>
      event.event.kind === "compiler-lifecycle" && event.event.event.kind === "transport-failed");
    assert.deepEqual(pipeFailures, [], "a planned server replacement must not report transport-failed");
  } finally {
    await session.close();
  }

  // Generation reuse (genes-f8vc.9.23): a second session on the same
  // project asks Genes to replay unchanged modules, with the rolling replay
  // audit on every replayed module and a cold build after every accepted
  // generation. With real Haxe and real Genes output, the audit must find no
  // difference, and the cold tree must equal the published one.
  const reuseEvents: DevelopmentEvent<Diagnostic>[] = [];
  const reuseSession = createGenesDevelopmentSession<Diagnostic>({
    projectRoot,
    projectIdentity: "warm-server-session-reuse-fixture",
    hxml: { allowedRoots: [projectRoot, genesSourceRoot, helderSourceRoot] },
    publicOutputFile: "src-gen-reuse/index.ts",
    stateDirectory: ".genes/reuse",
    generationReuse: { auditModules: 1_000, coldCheckEvery: 1, coldCheckIdleMs: 0 },
    resolveInvocation: () => ({
      executable: haxeExecutable,
      cwd: projectRoot,
      args: ["build.hxml"],
      ioPolicy: "haxe-4.3.7-development-js-v1",
      compatibilityFacts: { fixture: "warm-server-session-reuse", haxe: haxeVersion },
    }),
    validate: async () => ({ ok: true }),
    validatorPolicyFacts: { fixture: "accept-every-candidate" },
    debounceMs: 0,
    pollIntervalMs: 20,
    shutdownTimeoutMs: 5_000,
  });
  reuseSession.subscribe((event) => reuseEvents.push(event));
  const coldChecks = async (count: number, label: string) => {
    const started = Date.now();
    for (;;) {
      const checks = reuseEvents.flatMap((event) =>
        event.event.kind === "output-check" ? [event.event.outputCheck] : [],
      );
      if (checks.length >= count) return checks;
      assert.equal(
        Date.now() - started < buildTimeoutMs,
        true,
        `${label}: no output check ${count}: ${JSON.stringify(checks)}`,
      );
      await new Promise((resolve) => setTimeout(resolve, 20));
    }
  };
  const reuseReport = (): {
    readonly mode: string;
    readonly replayed: number;
    readonly audit: {
      readonly audited: readonly string[];
      readonly mismatches: readonly unknown[];
      readonly ms: number;
    };
  } =>
    JSON.parse(
      readFileSync(
        path.join(projectRoot, ".genes/reuse/haxe-request/incremental.json.report.json"),
        "utf8",
      ),
    );
  try {
    await reuseSession.start();
    await reuseSession.firstAccepted;
    assert.deepEqual((await coldChecks(1, "reuse first build"))[0], {
      check: "cold-build",
      revision: 1,
      generation: 1,
      result: "equal",
      paths: [],
    });
    const file = edit("servercase/UnimportedLeaf.hx", "leaf-", "leaf-reuse-");
    setWholeSecond(file, Math.floor(statSync(file).mtimeMs / 1000) + 2);
    const second = await coldChecks(2, "reuse leaf edit");
    assert.deepEqual(second[1], {
      check: "cold-build",
      revision: 2,
      generation: 2,
      result: "equal",
      paths: [],
    });
    const report = reuseReport();
    assert.equal(report.mode, "reuse");
    assert.equal(report.replayed > 0, true, "the reuse build replayed no module");
    assert.equal(report.audit.audited.length, report.replayed,
      "the audit must print every replayed module again");
    assert.deepEqual(report.audit.mismatches, [], "the audit found a difference");
    assert.equal(
      readFileSync(path.join(projectRoot, "src-gen-reuse/servercase/UnimportedLeaf.ts"), "utf8")
        .includes("leaf-reuse-"),
      true,
    );
    assertPublishedSourceMapsResolveInsideProject(
      path.join(projectRoot, "src-gen-reuse"),
      "reuse leaf edit",
    );
    console.log(
      `warm session reuse: ${report.replayed} replayed modules, audit ${report.audit.audited.length} modules in ${report.audit.ms} ms, cold build equal twice`,
    );

    // Parity stage 0 (genes-0emi): requests that compile nothing, between
    // builds, must not change what the next build replays. Twenty queries
    // here, plus the `-version` requests that the compiler sends while the
    // server is idle, run Haxe's periodic collection at least twice.
    for (let index = 0; index < 20; index += 1) {
      assert.notEqual(await reuseSession.queryCompilerServer("server/contexts"), null);
    }
    await new Promise((resolve) => setTimeout(resolve, 1_000));
    const idleFile = edit("servercase/UnimportedLeaf.hx", "leaf-reuse-", "leaf-idle-");
    setWholeSecond(idleFile, Math.floor(statSync(idleFile).mtimeMs / 1000) + 2);
    const third = await coldChecks(3, "reuse edit after idle requests");
    assert.deepEqual(third[2], {
      check: "cold-build",
      revision: 3,
      generation: 3,
      result: "equal",
      paths: [],
    });
    const afterIdle = reuseReport();
    assert.equal(afterIdle.mode, "reuse");
    assert.equal(afterIdle.replayed, report.replayed,
      "after idle requests the build must replay as many modules as before");
    assert.deepEqual(afterIdle.audit.mismatches, [], "the audit found a difference");
    console.log(
      `warm session reuse after 20 idle requests: ${afterIdle.replayed} replayed modules, cold build equal`,
    );

    // Parity stage 0 (genes-19wt): a macro writes to the server's standard
    // error directly, so bytes arrive outside a frame. The session reports
    // it, builds the same revision on a new server, and the result is
    // published and equals cold.
    const startsBefore = reuseEvents.filter((event) =>
      event.event.kind === "compiler-lifecycle" && event.event.event.kind === "started").length;
    writeFileSync(noiseFlag, "", "utf8");
    const noiseFile = edit("servercase/UnimportedLeaf.hx", "leaf-idle-", "leaf-noise-");
    setWholeSecond(noiseFile, Math.floor(statSync(noiseFile).mtimeMs / 1000) + 2);
    const fourth = await coldChecks(4, "reuse edit while a macro writes to standard error");
    assert.deepEqual(fourth[3], {
      check: "cold-build",
      revision: 4,
      generation: 4,
      result: "equal",
      paths: [],
    });
    assert.equal(existsSync(noiseFlag), false, "the macro must have run on the warm server");
    const lifecycle = reuseEvents.flatMap((event) =>
      event.event.kind === "compiler-lifecycle" ? [event.event.event] : []);
    const failed = lifecycle.filter((event) => event.kind === "transport-failed");
    assert.equal(failed.length, 1, JSON.stringify(lifecycle));
    assert.match(failed[0]!.kind === "transport-failed" ? failed[0]!.firstBytes : "",
      /^noise from a macro\n/u);
    assert.equal(
      lifecycle.filter((event) => event.kind === "started").length,
      startsBefore + 1,
      "the session must build on one new server",
    );
    assert.equal(reuseSession.inspect().accepted?.compilerMode, "connected");
    assert.equal(
      readFileSync(path.join(projectRoot, "src-gen-reuse/servercase/UnimportedLeaf.ts"), "utf8")
        .includes("leaf-noise-"),
      true,
    );
    assertPublishedSourceMapsResolveInsideProject(
      path.join(projectRoot, "src-gen-reuse"),
      "reuse edit after broken pipe",
    );
    console.log("warm session broken pipe: reported, rebuilt on a new server, cold build equal");
  } finally {
    await reuseSession.close();
  }

  // Real-Haxe prepareRevision + -debug + coldCheckEvery: 1 (genes-f8vc.16):
  // both published (`publishPath`) and private-only `.hx` companions must
  // never leak `.genes/dev/candidates/...` into published `.map` files and
  // must agree byte-for-byte with cold builds.
  let preparedVersion = 1;
  writeFileSync(
    path.join(projectRoot, "src", "servercase", "PreparedConsumer.hx"),
    [
      "package servercase;",
      "",
      "@:keep",
      "class PreparedConsumer {",
      "  public static function summary(): String {",
      '    return servercase.PublishedCompanion.label() + ":" + servercase.PrivateCompanion.tag();',
      "  }",
      "}",
      "",
    ].join("\n"),
    "utf8",
  );
  writeFileSync(
    path.join(projectRoot, "build-prepared.hxml"),
    [...programArguments, "servercase.PreparedConsumer", ""].join("\n"),
    "utf8",
  );
  const preparedEvents: DevelopmentEvent<Diagnostic>[] = [];
  const preparedSession = createGenesDevelopmentSession<Diagnostic>({
    projectRoot,
    projectIdentity: "warm-server-prepared-fixture",
    hxml: { allowedRoots: [projectRoot, genesSourceRoot, helderSourceRoot] },
    publicOutputFile: "src-gen-prepared/index.ts",
    stateDirectory: ".genes/prepared",
    resolveInvocation: () => ({
      executable: haxeExecutable,
      cwd: projectRoot,
      args: ["build-prepared.hxml"],
      ioPolicy: "haxe-4.3.7-development-js-v1",
      compatibilityFacts: { fixture: "warm-server-prepared", haxe: haxeVersion },
    }),
    prepareRevision: async () => ({
      ok: true,
      prepared: {
        classPaths: ["generated-haxe"],
        files: [
          {
            relativePath: "generated-haxe/servercase/PublishedCompanion.hx",
            publishPath: "generated-haxe/servercase/PublishedCompanion.hx",
            content:
              `package servercase;\nclass PublishedCompanion {\n  public static function label(): String return "pub-v${preparedVersion}";\n}\n`,
          },
          {
            relativePath: "generated-haxe/servercase/PrivateCompanion.hx",
            content:
              `package servercase;\nclass PrivateCompanion {\n  public static function tag(): String return "priv-v${preparedVersion}";\n}\n`,
          },
        ],
      },
    }),
    validate: async () => ({ ok: true }),
    validatorPolicyFacts: { fixture: "accept-every-candidate" },
    generationReuse: { coldCheckEvery: 1, auditModules: 100 },
    debounceMs: 0,
    pollIntervalMs: 20,
    shutdownTimeoutMs: 5_000,
  });
  preparedSession.subscribe((event) => preparedEvents.push(event));
  const preparedColdChecks = async (count: number, label: string) => {
    const started = Date.now();
    for (;;) {
      const checks = preparedEvents.flatMap((event) =>
        event.event.kind === "output-check" ? [event.event.outputCheck] : [],
      );
      if (checks.length >= count) return checks;
      assert.equal(
        preparedSession.state.kind === "degraded" || preparedSession.state.kind === "blocked",
        false,
        `${label}: prepared session failed: ${JSON.stringify(preparedSession.inspect())}`,
      );
      assert.equal(
        Date.now() - started < buildTimeoutMs,
        true,
        `${label}: no output check ${count}: ${JSON.stringify(checks)}`,
      );
      await new Promise((resolve) => setTimeout(resolve, 20));
    }
  };
  const assertPreparedCompanionMaps = (label: string): void => {
    const outDir = path.join(projectRoot, "src-gen-prepared");
    assertPublishedSourceMapsResolveInsideProject(outDir, label);
    const pubMap = JSON.parse(
      readFileSync(path.join(outDir, "servercase/PublishedCompanion.ts.map"), "utf8"),
    ) as { readonly sources: readonly (string | null)[] };
    assert.equal(
      pubMap.sources.includes("../../generated-haxe/servercase/PublishedCompanion.hx"),
      true,
      `${label}: published companion map must resolve to published path, got ${JSON.stringify(pubMap.sources)}`,
    );
    const privMap = JSON.parse(
      readFileSync(path.join(outDir, "servercase/PrivateCompanion.ts.map"), "utf8"),
    ) as { readonly sources: readonly (string | null)[] };
    assert.equal(
      privMap.sources.includes("haxe://classpath/servercase/PrivateCompanion.hx"),
      true,
      `${label}: private companion map must use portable classpath URI, got ${JSON.stringify(privMap.sources)}`,
    );
  };
  try {
    await preparedSession.start();
    await preparedSession.firstAccepted;
    assert.deepEqual((await preparedColdChecks(1, "prepared first build"))[0], {
      check: "cold-build",
      revision: 1,
      generation: 1,
      result: "equal",
      paths: [],
    });
    assertPreparedCompanionMaps("prepared first build");
    preparedVersion = 2;
    const consumerFile = edit(
      "servercase/PreparedConsumer.hx",
      '":"',
      '"/"',
    );
    setWholeSecond(consumerFile, Math.floor(statSync(consumerFile).mtimeMs / 1000) + 2);
    assert.deepEqual((await preparedColdChecks(2, "prepared warm edit"))[1], {
      check: "cold-build",
      revision: 2,
      generation: 2,
      result: "equal",
      paths: [],
    });
    assertPreparedCompanionMaps("prepared warm edit");
    console.log("warm session prepareRevision: published and private companion maps verified, cold build equal twice");
  } finally {
    await preparedSession.close();
  }
} finally {
  rmSync(projectRoot, { recursive: true, force: true });
  rmSync(noiseFlag, { force: true });
}

console.log("genes tooling warm-server session gate: passed");
