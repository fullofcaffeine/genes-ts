import { doesNotMatch, match, ok } from "node:assert";
import { execFileSync, type ExecFileSyncOptions } from "node:child_process";
import {
  copyFileSync,
  cpSync,
  mkdirSync,
  readFileSync,
  rmSync
} from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { SourceMapConsumer, type RawSourceMap } from "source-map";
import { assertExportedSurfacePolicy } from "./exported-surface-policy.js";
import { assertNoUnsafeTypes } from "./typing-policy.js";
import { runGeneratedTypeScriptMatrix } from "./toolchains.js";

/**
 * Builds the fullstack todoapp directly as modern classic Genes ESM.
 *
 * Why: the todoapp is the real-world proof that `genes.ts` enriches one Haxe
 * program rather than creating a TypeScript-only dialect. Its existing TS/TSX
 * profiles were strong, but they did not continuously prove the same React,
 * npm interop, server, and shared-domain source could erase to runnable JS.
 *
 * What: web and server compile into isolated classic trees, declarations are
 * consumed by every supported TypeScript lane, and the browser entry is bundled
 * with the same authored TSX dependencies as the TS profile.
 *
 * How: shared JSX intent lowers to `React.createElement`; `genes.ts.Imports`
 * becomes ordinary ESM imports; raw TS type metadata affects only `.d.ts` and
 * disappears from JavaScript. The classic interop tsconfig maps the shared
 * `@todoapp/generated` name to `classic-src-gen`, so authored TypeScript never
 * reads output left behind by the TypeScript compiler profile. The esbuild
 * metadata assertion below makes that independence executable evidence.
 * Runtime parity is owned by `qa-todoapp.ts`.
 */

const scriptDir = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(scriptDir, "../..");
const exampleRoot = path.join(repoRoot, "examples", "todoapp");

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

function clean(relativePath: string): void {
  rmSync(path.join(exampleRoot, relativePath), {
    recursive: true,
    force: true
  });
}

clean("web/classic-src-gen");
clean("web/classic-dist");
clean("server/classic-src-gen");

run("haxe", ["examples/todoapp/web/build.classic.hxml"]);
run("haxe", ["examples/todoapp/server/build.classic.hxml"]);

assertNoUnsafeTypes({
  repoRoot,
  generatedDir: "examples/todoapp/web/classic-src-gen/todo",
  fileExts: [".ts"]
});
assertNoUnsafeTypes({
  repoRoot,
  generatedDir: "examples/todoapp/server/classic-src-gen/todo",
  fileExts: [".ts"],
  // Express declares the transport value as unknown; the decoder declaration
  // accepts it. Every ordinary Todo declaration remains under the strict ban.
  allowUnsafeTypeFiles: [
    "extern/Express.d.ts",
    "server/ApiRequestDecoder.d.ts"
  ]
});

runGeneratedTypeScriptMatrix("examples/todoapp/tsconfig.classic.json", {
  emit: false
});
runGeneratedTypeScriptMatrix(
  "examples/todoapp/web/tsconfig.classic-interop.json",
  { emit: false }
);
assertExportedSurfacePolicy({
  repoRoot,
  tsconfigPath: "examples/todoapp/tsconfig.classic.json",
  ownershipInventories: [
    {
      outputRoot: "examples/todoapp/web/classic-src-gen",
      outputIdentity: "index.js",
      classifications: [
        ...[
          "genes/Register.d.ts",
          "haxe/Exception.d.ts",
          "haxe/ValueException.d.ts",
          "js/html/FontFaceSetIteratorResult.d.ts",
          "js/html/FormDataIterator.d.ts",
          "js/html/HeadersIterator.d.ts",
          "js/html/MediaKeyStatusMapIterator.d.ts",
          "js/html/NotificationOptions.d.ts",
          "js/html/RequestInit.d.ts",
          "js/html/ResponseInit.d.ts",
          "js/html/URLSearchParamsIterator.d.ts",
          "js/lib/Object.d.ts",
          "js/lib/Promise.d.ts"
        ].map(file => ({
          file,
          disposition: "runtime-boundary" as const,
          reason: "Haxe JavaScript runtime or browser-host declaration intentionally models a dynamic foreign boundary."
        })),
        {
          file: "todo/extern/Fetch.d.ts",
          disposition: "fixture-boundary" as const,
          reason: "The todoapp fixture keeps a direct fetch interop facade to exercise host-boundary declarations."
        },
        {
          file: "todo/web/ReactTypes.d.ts",
          disposition: "fixture-boundary" as const,
          reason: "The todoapp fixture deliberately exposes React's foreign element boundary."
        }
      ]
    },
    {
      outputRoot: "examples/todoapp/server/classic-src-gen",
      outputIdentity: "index.js",
      classifications: [
        ...[
          "genes/Register.d.ts",
          "genes/ts/UnknownNarrow.d.ts",
          "haxe/Exception.d.ts",
          "haxe/ValueException.d.ts",
          "js/lib/Object.d.ts",
          "js/lib/Promise.d.ts",
          "js/node/Util.d.ts",
          "js/node/stream/Writable.d.ts"
        ].map(file => ({
          file,
          disposition: "runtime-boundary" as const,
          reason: "Haxe JavaScript runtime or Node-host declaration intentionally models a dynamic foreign boundary."
        })),
        {
          file: "todo/extern/Express.d.ts",
          disposition: "fixture-boundary" as const,
          reason: "The todoapp fixture keeps a direct Express interop facade to exercise server-host declarations."
        },
        {
          file: "todo/server/ApiRequestDecoder.d.ts",
          disposition: "runtime-boundary" as const,
          reason: "The Todo API decoder deliberately accepts unknown Express JSON and publishes only checked domain values."
        }
      ]
    }
  ],
  scope: "todoapp-classic-public-surface"
});

const classicWeb = readFileSync(
  path.join(
    exampleRoot,
    "web/classic-src-gen/todo/web/pages/TodoListPage.js"
  ),
  "utf8"
);
const classicApp = readFileSync(
  path.join(exampleRoot, "web/classic-src-gen/todo/web/App.js"),
  "utf8"
);
const classicClient = readFileSync(
  path.join(exampleRoot, "web/classic-src-gen/todo/web/Client.js"),
  "utf8"
);
const classicServer = readFileSync(
  path.join(exampleRoot, "server/classic-src-gen/todo/server/Main.js"),
  "utf8"
);
const classicReactTypes = readFileSync(
  path.join(exampleRoot, "web/classic-src-gen/todo/web/ReactTypes.d.ts"),
  "utf8"
);
const classicComponentDeclaration = readFileSync(
  path.join(exampleRoot, "web/classic-src-gen/todo/web/App.d.ts"),
  "utf8"
);
const classicDomainDeclaration = readFileSync(
  path.join(exampleRoot, "web/classic-src-gen/todo/shared/Todo.d.ts"),
  "utf8"
);

match(classicWeb, /React__genes_jsx\.createElement\("h2"/);
match(classicWeb, /React__genes_jsx\.Fragment/);
match(classicWeb, /useRef\(null\)/);
match(classicWeb, /useMemo\(/);
match(classicWeb, /useCallback\(/);
const classicWorkspace = readFileSync(
  path.join(exampleRoot, "web/classic-src-gen/todo/web/WorkspaceContext.js"),
  "utf8"
);
match(classicWorkspace, /useReducer\(/);
match(classicWorkspace, /createContext\(/);
match(classicWorkspace, /useContext\(/);
match(classicWorkspace, /WorkspaceContext\.Provider/);
{
  const classicListLines = classicWeb.split("\n");
  const needle = "Your ledger is clear";
  const lineIndex = classicListLines.findIndex((line) => line.includes(needle));
  ok(lineIndex >= 0, `Expected ${needle} in classic TodoListPage.js`);
  const rawMap = JSON.parse(
    readFileSync(
      path.join(exampleRoot, "web/classic-src-gen/todo/web/pages/TodoListPage.js.map"),
      "utf8"
    )
  ) as RawSourceMap;
  const consumer = new SourceMapConsumer(rawMap);
  const pos = consumer.originalPositionFor({
    line: lineIndex + 1,
    column: classicListLines[lineIndex]!.indexOf(needle)
  });
  ok(
    pos.source !== null && pos.source.endsWith("TodoListPage.hx") && pos.line !== null && pos.line > 1,
    `Expected classic TodoListPage.js source map to point to TodoListPage.hx, got ${JSON.stringify(pos)}`
  );
}
match(`${classicApp}\n${classicWeb}`, /from "react-router"/);
doesNotMatch(`${classicApp}\n${classicWeb}`, /react-router-dom/);
doesNotMatch(classicClient, /\brequestJson\s*\(/);
match(classicWeb, /from "\.\.\/\.\.\/\.\.\/\.\.\/src-ts\/components\/PrettyButton"/);
match(classicWeb, /from "\.\.\/\.\.\/\.\.\/\.\.\/src-ts\/interop\/haxeInterop"/);
doesNotMatch(classicWeb, /genes\.react\.internal\.Jsx/);
doesNotMatch(classicWeb, /@:ts\.|satisfies\s/);
match(classicReactTypes, /^import type \{JSX\} from "react"\n/);
match(classicComponentDeclaration, /^import type \{JSX\} from "react"\n/);
doesNotMatch(classicDomainDeclaration, /^import type \{JSX\} from "react"\n/m);
const classicExpress = readFileSync(
  path.join(exampleRoot, "server/classic-src-gen/todo/extern/Express.js"),
  "utf8"
);
const classicStore = readFileSync(
  path.join(exampleRoot, "server/classic-src-gen/todo/server/Store.js"),
  "utf8"
);
const classicStoreDeclaration = readFileSync(
  path.join(exampleRoot, "server/classic-src-gen/todo/server/Store.d.ts"),
  "utf8"
);
match(classicServer, /import Express from "express"/);
match(classicServer, /TODOAPP_WEB_DIST/);
match(classicServer, /app\.use\(ApiRequestDecoder\.handleMalformedJson\)/);
match(classicServer, /app\.use\(ExpressAsync\.errorHandler\(Main\.handleServerError\)\)/);
match(classicServer, /"persistence_failed"/);
match(classicExpress, /\berrorHandler\s*\(/);
match(classicExpress, /\bheadersSent\b/);
match(classicStore, /from "fs\/promises"/);
match(classicStore, /\bwriteFile\s*\(/);
match(classicStore, /\bTODOAPP_TEST_FAIL_PERSISTENCE_TITLE\b/);
match(classicStore, /\bshouldFailBeforePublish\s*\(/);
match(classicStore, /\brename\s*\(/);
match(classicStore, /\bunlink\s*\(/);
doesNotMatch(classicStore, /\bconsole\.error\b/);
doesNotMatch(
  `${classicStore}\n${classicServer}`,
  /\b(?:readFileSync|writeFileSync|existsSync|renameSync|unlinkSync)\b/
);
ok(classicStoreDeclaration.includes("get(id: string): Todo | null"));
ok(classicStoreDeclaration.includes("load(): globalThis.Promise<void>"));
ok(classicStoreDeclaration.includes("create(title: string): globalThis.Promise<Todo>"));
ok(classicStoreDeclaration.includes("updateTitle(id: string, title: string): globalThis.Promise<Todo | null>"));
ok(classicStoreDeclaration.includes("updateCompleted(id: string, completed: boolean): globalThis.Promise<Todo | null>"));
ok(classicStoreDeclaration.includes("updateBoth(id: string, title: string, completed: boolean): globalThis.Promise<Todo | null>"));
ok(classicStoreDeclaration.includes("remove(id: string): globalThis.Promise<boolean>"));

run("npx", [
  "-y",
  "--package",
  "esbuild@0.20.2",
  "-c",
  [
    "esbuild",
    "examples/todoapp/web/classic-src-gen/index.js",
    "--bundle",
    "--sourcemap",
    "--format=esm",
    "--platform=browser",
    "--tsconfig=examples/todoapp/web/tsconfig.classic-interop.json",
    "--metafile=examples/todoapp/web/classic-dist/esbuild-meta.json",
    "--outfile=examples/todoapp/web/classic-dist/assets/app.js"
  ].join(" ")
]);

const classicBundleMetadata = readFileSync(
  path.join(exampleRoot, "web/classic-dist/esbuild-meta.json"),
  "utf8"
);
ok(
  classicBundleMetadata.includes(
    "examples/todoapp/web/classic-src-gen/todo/shared/TodoText.js"
  ),
  "The classic bundle must load TodoText from classic-src-gen"
);
ok(
  !classicBundleMetadata.includes("examples/todoapp/web/src-gen/"),
  "The classic bundle must not read the TypeScript profile's generated tree"
);
rmSync(path.join(exampleRoot, "web/classic-dist/esbuild-meta.json"));

mkdirSync(path.join(exampleRoot, "web/classic-dist/assets"), {recursive: true});
cpSync(
  path.join(exampleRoot, "web/assets"),
  path.join(exampleRoot, "web/classic-dist/assets"),
  {recursive: true}
);
copyFileSync(
  path.join(exampleRoot, "web/index.html"),
  path.join(exampleRoot, "web/classic-dist/index.html")
);

console.log("todoapp classic profile built (web + server + declarations).");
