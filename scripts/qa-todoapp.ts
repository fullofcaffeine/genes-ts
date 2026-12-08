import { deepStrictEqual, rejects } from "node:assert";
import {
  execFileSync,
  spawn,
  type ChildProcess,
  type ExecFileSyncOptions,
  type SpawnOptions
} from "node:child_process";
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  writeFileSync
} from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import { isStableVersionAtLeast, toolchains } from "./toolchains.js";
import {
  assertVisualComparatorSensitivity,
  verifyVisualDirectory
} from "./todoapp-visual.js";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, "../..");
const exampleRoot = path.join(repoRoot, "examples", "todoapp");
const ownsPrivateProcessGroup = process.platform !== "win32"
  && process.env.GENES_ACCEPTANCE_PROCESS_OWNER !== "1";

function run(cmd: string, args: ReadonlyArray<string>, opts: ExecFileSyncOptions = {}): void {
  execFileSync(cmd, [...args], {
    cwd: repoRoot,
    stdio: "inherit",
    ...opts
  });
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

async function pickFreePort(): Promise<number> {
  return new Promise<number>((resolve, reject) => {
    const srv = net.createServer();
    srv.unref();
    srv.on("error", reject);
    srv.listen(0, "127.0.0.1", () => {
      const addr = srv.address();
      srv.close(() => {
        if (addr && typeof addr === "object") {
          resolve(addr.port);
        } else {
          reject(new Error("Unexpected address for ephemeral port server"));
        }
      });
    });
  });
}

async function waitForHealth(baseUrl: string, { timeoutMs }: { timeoutMs: number }): Promise<void> {
  const started = Date.now();
  while (Date.now() - started < timeoutMs) {
    try {
      const res = await fetch(`${baseUrl}/api/health`, { method: "GET" });
      if (res.ok) {
        const json: unknown = await res.json();
        if (isRecord(json) && json.ok === true) return;
      }
    } catch {
      // ignore until timeout
    }
    await sleep(200);
  }
  throw new Error(`Server did not become healthy within ${timeoutMs}ms`);
}

type JsonHttpResponse = {
  status: number;
  ok: boolean;
  json: unknown;
  headers: Headers;
};

async function requestJson(
  method: string,
  url: string,
  body?: unknown,
  extraHeaders?: Record<string, string>
): Promise<JsonHttpResponse> {
  const res = await fetch(url, {
    method,
    headers: {
      "content-type": "application/json",
      ...extraHeaders
    },
    body: body == null ? undefined : JSON.stringify(body)
  });
  let json: unknown = null;
  if (res.status !== 204) {
    const text = await res.text();
    if (text.length) {
      try {
        json = JSON.parse(text) as unknown;
      } catch {
        // Keep non-JSON error bodies observable so the assertion below reports
        // the real status and response instead of hiding it behind JSON.parse.
        json = text;
      }
    }
  }
  return { status: res.status, ok: res.ok, json, headers: res.headers };
}

async function requestMalformedJson(url: string): Promise<JsonHttpResponse> {
  const res = await fetch(url, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: "{"
  });
  const text = await res.text();
  let json: unknown = text;
  try {
    json = JSON.parse(text) as unknown;
  } catch {
    // Preserve an unexpected non-JSON response for the assertion diagnostic.
  }
  return { status: res.status, ok: res.ok, json, headers: res.headers };
}

async function waitForLoggedLines(
  readLog: () => string,
  offset: number,
  pattern: RegExp,
  waitMs = 1500
): Promise<string[]> {
  const deadline = Date.now() + waitMs;
  while (Date.now() < deadline) {
    const lines = readLog()
      .slice(offset)
      .split(/\r?\n/u)
      .filter((line) => pattern.test(line));
    if (lines.length > 0) {
      // Allow one brief tick to catch any accidental duplicate log emission.
      await sleep(30);
      return readLog()
        .slice(offset)
        .split(/\r?\n/u)
        .filter((line) => pattern.test(line));
    }
    await sleep(20);
  }
  return readLog()
    .slice(offset)
    .split(/\r?\n/u)
    .filter((line) => pattern.test(line));
}

function assertApiError(
  response: JsonHttpResponse,
  expectedStatus: number,
  expectedError: string,
  label: string
): void {
  if (!(response.status === expectedStatus
    && isRecord(response.json)
    && response.json.error === expectedError)) {
    throw new Error(
      `${label}: expected ${expectedStatus} ${expectedError}, got ${JSON.stringify(response)}`
    );
  }
}

function killProcessTree(child: ChildProcess | null): void {
  if (!child || child.exitCode != null) return;

  if (ownsPrivateProcessGroup && child.pid) {
    try {
      process.kill(-child.pid, "SIGTERM");
    } catch {
      // ignore
    }
  }
  try {
    child.kill("SIGTERM");
  } catch {
    // ignore
  }
}

function usage(): void {
  console.log(
    [
      "Usage: yarn test:todoapp [--profile ts|classic] [--skip-build] [--playwright]",
      "   or: node scripts/dist/qa-todoapp.js [--profile ts|classic] [--skip-build] [--api-only|--playwright]",
      "",
      "Env:",
      "  QA_TIMEOUT_MS=30000      Health timeout (default 30000)",
      "  QA_PLAYWRIGHT=1          Enable Playwright E2E",
      "  PLAYWRIGHT_VERSION=...   Override Playwright version (default pinned in script)",
      "  PLAYWRIGHT_BROWSERS_PATH=...  Browser cache path"
    ].join("\n")
  );
}

type TodoappProfile = "ts" | "classic";

const rawArgs = process.argv.slice(2);
const args = new Set(rawArgs);
if (args.has("--help") || args.has("-h")) {
  usage();
  process.exit(0);
}

const profileIndex = rawArgs.indexOf("--profile");
const profileValue = profileIndex >= 0 ? rawArgs[profileIndex + 1] : "ts";
if (profileValue !== "ts" && profileValue !== "classic") {
  throw new Error("--profile must be ts or classic");
}
const profile: TodoappProfile = profileValue;

if (!isStableVersionAtLeast(process.versions.node, toolchains.node.minimumRuntime)) {
  throw new Error(
    `Node ${toolchains.node.minimumRuntime}+ required by the React Router 8 Todo harness; `
      + `found ${process.versions.node}.`
  );
}
if (typeof fetch !== "function") {
  throw new Error("The supported Node runtime must provide global fetch.");
}

const skipBuild = args.has("--skip-build") || process.env.QA_SKIP_BUILD === "1";
const withPlaywright = args.has("--playwright") || process.env.QA_PLAYWRIGHT === "1";
const apiOnly = args.has("--api-only");
if (apiOnly && withPlaywright) {
  throw new Error("--api-only and --playwright observe different product surfaces");
}
const skipPlaywrightInstall = args.has("--skip-playwright-install");
const timeoutMs = Number.parseInt(process.env.QA_TIMEOUT_MS ?? "30000", 10);

const tmpRoot = mkdtempSync(path.join(os.tmpdir(), "genes-ts-todoapp-"));
const dataPath = path.join(tmpRoot, "data.json");
writeFileSync(dataPath, JSON.stringify({ todos: [] }, null, 2), "utf8");

const port = await pickFreePort();
const baseUrl = `http://localhost:${port}`;

let server: ChildProcess | null = null;
let faultServer: ChildProcess | null = null;
let serverLog = "";
let faultServerLog = "";

try {
  if (!skipBuild) {
    run("node", [
      profile === "ts"
        ? "scripts/dist/build-example-todoapp.js"
        : "scripts/dist/build-example-todoapp-classic.js"
    ]);
  }

  const webDist = path.join(
    exampleRoot,
    "web",
    profile === "ts" ? "dist" : "classic-dist"
  );
  const serverEntry = path.join(
    exampleRoot,
    "server",
    profile === "ts" ? "dist/index.js" : "classic-src-gen/index.js"
  );

  type SpawnServerConfig = {
    portNumber?: number;
    dataFile?: string;
    failPersistenceTitle?: string;
    onChunk?: (chunk: string) => void;
  };

  const spawnServer = (config: SpawnServerConfig = {}): ChildProcess => {
    const childEnv: NodeJS.ProcessEnv = {
      ...process.env,
      PORT: String(config.portNumber ?? port),
      TODOAPP_DATA_PATH: config.dataFile ?? dataPath,
      TODOAPP_WEB_DIST: webDist
    };
    if (config.failPersistenceTitle !== undefined) {
      childEnv.TODOAPP_TEST_FAIL_PERSISTENCE_TITLE = config.failPersistenceTitle;
    } else {
      delete childEnv.TODOAPP_TEST_FAIL_PERSISTENCE_TITLE;
    }
    const spawnOpts: SpawnOptions = {
      cwd: repoRoot,
      env: childEnv,
      stdio: ["ignore", "pipe", "pipe"],
      // The outer acceptance owner already provides one private process group.
      // Keep this server inside it so an abrupt gate stop cannot orphan a
      // nested process group.
      detached: ownsPrivateProcessGroup
    };

    const appendChunk = config.onChunk ?? ((chunk: string) => {
      serverLog += chunk;
      serverLog = serverLog.slice(-200_000);
    });
    const child = spawn("node", [serverEntry], spawnOpts);
    child.stdout?.on("data", (buf: Buffer) => {
      appendChunk(buf.toString("utf8"));
    });
    child.stderr?.on("data", (buf: Buffer) => {
      appendChunk(buf.toString("utf8"));
    });
    return child;
  };

  const stopServer = async (child: ChildProcess | null): Promise<void> => {
    if (!child) return;
    killProcessTree(child);
    await Promise.race([
      new Promise<void>((resolve) => child.once("exit", () => resolve())),
      sleep(2000)
    ]);
    if (child.exitCode == null) {
      try {
        if (ownsPrivateProcessGroup && child.pid) {
          process.kill(-child.pid, "SIGKILL");
        }
      } catch {
        // ignore
      }
      try {
        child.kill("SIGKILL");
      } catch {
        // ignore
      }
      await Promise.race([
        new Promise<void>((resolve) => child.once("exit", () => resolve())),
        sleep(1000)
      ]);
    }
  };

  server = spawnServer();

  await waitForHealth(baseUrl, { timeoutMs });

  const health = await requestJson("GET", `${baseUrl}/api/health`);
  if (!(health.ok && isRecord(health.json) && health.json.ok === true)) {
    throw new Error(`Unexpected /api/health response: ${JSON.stringify(health)}`);
  }

  assertApiError(
    await requestJson("POST", `${baseUrl}/api/todos`, []),
    400,
    "invalid_body",
    "array create body"
  );
  assertApiError(
    await requestJson("POST", `${baseUrl}/api/todos`, 42),
    400,
    "invalid_body",
    "primitive create body"
  );
  assertApiError(
    await requestMalformedJson(`${baseUrl}/api/todos`),
    400,
    "invalid_json",
    "malformed JSON body"
  );
  assertApiError(
    await requestJson("POST", `${baseUrl}/api/todos`, { title: 42 }),
    400,
    "invalid_title",
    "numeric create title"
  );
  assertApiError(
    await requestJson("POST", `${baseUrl}/api/todos`, {
      title: "Unexpected field",
      extra: true
    }),
    400,
    "invalid_body",
    "unknown create field"
  );

  const created = await requestJson("POST", `${baseUrl}/api/todos`, { title: "Write tests" });
  if (!(created.status === 201 && isRecord(created.json) && isRecord(created.json.todo))) {
    throw new Error(`Unexpected POST /api/todos response: ${JSON.stringify(created)}`);
  }
  const todoId = created.json.todo.id;
  if (!(typeof todoId === "string" || typeof todoId === "number")) {
    throw new Error(`Unexpected todo id in response: ${JSON.stringify(created)}`);
  }

  // Store is an importable generated class in both profiles. Verify its
  // mutation methods preserve the same non-blank title invariant even when a
  // target-language consumer calls them without the HTTP decoder.
  const storeModule = path.join(
    exampleRoot,
    "server",
    profile === "ts"
      ? "dist/todo/server/Store.js"
      : "classic-src-gen/todo/server/Store.js"
  );
  const importedStore: unknown = await import(pathToFileURL(storeModule).href);
  if (!isRecord(importedStore) || typeof importedStore.Store !== "function") {
    throw new Error(`Generated Store export is unavailable: ${storeModule}`);
  }
  type StoreTodo = {
    id: string;
    title: string;
    completed: boolean;
    createdAt: string;
    updatedAt: string;
  };
  type StoreConstructor = new (dataPath?: string) => {
    load(): Promise<void>;
    list(): StoreTodo[];
    create(title: string): Promise<StoreTodo>;
    get(id: string): StoreTodo | null;
    updateTitle(id: string, title: string): Promise<StoreTodo | null>;
    updateCompleted(id: string, completed: boolean): Promise<StoreTodo | null>;
    updateBoth(id: string, title: string, completed: boolean): Promise<StoreTodo | null>;
    remove(id: string): Promise<boolean>;
  };
  const Store = importedStore.Store as StoreConstructor;
  const directStorePath = path.join(tmpRoot, "direct-store.json");
  const directStore = new Store(directStorePath);
  await directStore.load();
  const directTodo = await directStore.create("Direct store invariant");
  if ((await directStore.updateTitle(directTodo.id, "   ")) !== null
    || (await directStore.updateBoth(directTodo.id, "\t", true)) !== null) {
    throw new Error("Generated Store accepted a blank title");
  }
  const unchangedDirectTodo = directStore.get(directTodo.id);
  if (unchangedDirectTodo == null
    || unchangedDirectTodo.title !== "Direct store invariant"
    || unchangedDirectTodo.completed !== false) {
    throw new Error(
      `Rejected direct Store update mutated the todo: ${JSON.stringify(unchangedDirectTodo)}`
    );
  }

  // Direct overlapping mutations must serialize strictly in FIFO call order
  // and publish cleanly through temp-file + atomic rename with no leaked files.
  const [
    directFirst,
    directSecond,
    directThird,
    directRename1,
    directRename2,
    directComplete,
    directBoth
  ] = await Promise.all([
    directStore.create("Direct FIFO 1"),
    directStore.create("Direct FIFO 2"),
    directStore.create("Direct FIFO 3"),
    directStore.updateTitle(directTodo.id, "FIFO step 1"),
    directStore.updateTitle(directTodo.id, "FIFO step 2"),
    directStore.updateCompleted(directTodo.id, true),
    directStore.updateBoth(directTodo.id, "FIFO final", false)
  ]);
  if (directRename1?.title !== "FIFO step 1"
    || directRename2?.title !== "FIFO step 2"
    || directComplete?.completed !== true
    || directBoth?.title !== "FIFO final"
    || directBoth?.completed !== false) {
    throw new Error("Direct overlapping Store mutations violated FIFO ordering");
  }
  const [directPreDeleteUpdate, directRemoved] = await Promise.all([
    directStore.updateTitle(directSecond.id, "Updated before delete"),
    directStore.remove(directSecond.id)
  ]);
  if (directPreDeleteUpdate?.title !== "Updated before delete" || directRemoved !== true) {
    throw new Error("Direct overlapping update + remove violated FIFO ordering");
  }
  const reloadedDirectStore = new Store(directStorePath);
  await reloadedDirectStore.load();
  deepStrictEqual(
    reloadedDirectStore.list().map((todo) => ({
      id: todo.id,
      title: todo.title,
      completed: todo.completed
    })),
    [
      { id: directTodo.id, title: "FIFO final", completed: false },
      { id: directFirst.id, title: "Direct FIFO 1", completed: false },
      { id: directThird.id, title: "Direct FIFO 3", completed: false }
    ]
  );
  const directLeftoverTemps = readdirSync(tmpRoot).filter((entry) => entry.endsWith(".tmp"));
  if (directLeftoverTemps.length > 0) {
    throw new Error(`Leaked temp files after direct Store writes: ${directLeftoverTemps.join(", ")}`);
  }

  // Direct Store persistence-failure sensitivity + Express error-boundary proof.
  const failSentinel = "__todoapp_fail_persistence_before_publish__";
  const expressModule = path.join(
    exampleRoot,
    "server",
    profile === "ts"
      ? "dist/todo/extern/Express.js"
      : "classic-src-gen/todo/extern/Express.js"
  );
  const importedExpress: unknown = await import(pathToFileURL(expressModule).href);
  const expressAsyncExport = isRecord(importedExpress) ? importedExpress.ExpressAsync : null;
  if (typeof expressAsyncExport !== "function"
    || !("errorHandler" in expressAsyncExport)
    || typeof expressAsyncExport.errorHandler !== "function") {
    throw new Error(`Generated ExpressAsync.errorHandler export is unavailable: ${expressModule}`);
  }
  type ErrorBoundaryFactory = (
    onError: (err: Error, req: unknown, res: unknown) => void
  ) => (err: unknown, req: unknown, res: unknown, next: (err: unknown) => void) => void;
  const createErrorBoundary = expressAsyncExport.errorHandler as ErrorBoundaryFactory;
  const boundaryCounts = { handled: 0, forwarded: 0, message: "" };
  const boundary = createErrorBoundary((err) => {
    boundaryCounts.handled++;
    boundaryCounts.message = err.message;
  });
  if (boundary.length !== 4) {
    throw new Error(`Express error boundary must have arity 4, got ${boundary.length}`);
  }
  boundary(
    new Error("probe_unhandled"),
    {},
    { headersSent: false },
    () => { boundaryCounts.forwarded++; }
  );
  deepStrictEqual(boundaryCounts, {
    handled: 1,
    forwarded: 0,
    message: "probe_unhandled"
  });
  boundary(
    new Error("probe_after_headers"),
    {},
    { headersSent: true },
    () => { boundaryCounts.forwarded++; }
  );
  deepStrictEqual(boundaryCounts, {
    handled: 1,
    forwarded: 1,
    message: "probe_unhandled"
  });

  // Ordinary default server control: the test-only sentinel must stay inert
  // when TODOAPP_TEST_FAIL_PERSISTENCE_TITLE is unset.
  const inertControlCreate = await requestJson("POST", `${baseUrl}/api/todos`, {
    title: failSentinel
  });
  if (!(inertControlCreate.status === 201 && isRecord(inertControlCreate.json)
    && isRecord(inertControlCreate.json.todo)
    && typeof inertControlCreate.json.todo.id === "string")) {
    throw new Error(
      `Test failure seam was not inert in the ordinary default run: ${JSON.stringify(inertControlCreate)}`
    );
  }
  const inertControlDelete = await requestJson(
    "DELETE",
    `${baseUrl}/api/todos/${inertControlCreate.json.todo.id}`
  );
  if (inertControlDelete.status !== 204) {
    throw new Error(`Failed to clean up inert-seam control todo: ${JSON.stringify(inertControlDelete)}`);
  }

  const directFaultDir = path.join(tmpRoot, "direct-fault");
  mkdirSync(directFaultDir, { recursive: true });
  const directFaultPath = path.join(directFaultDir, "data.json");
  const priorFailEnv = process.env.TODOAPP_TEST_FAIL_PERSISTENCE_TITLE;
  try {
    process.env.TODOAPP_TEST_FAIL_PERSISTENCE_TITLE = failSentinel;
    const faultStore = new Store(directFaultPath);
    await faultStore.load();
    const directGood = await faultStore.create("Last good direct todo");
    const directLastGoodRaw = readFileSync(directFaultPath, "utf8");
    await rejects(
      faultStore.create(failSentinel),
      /Injected persistence failure before atomic publish/
    );
    deepStrictEqual(
      faultStore.list().map((todo) => todo.title),
      ["Last good direct todo"]
    );
    if (readFileSync(directFaultPath, "utf8") !== directLastGoodRaw) {
      throw new Error("Injected direct Store create failure altered persisted JSON");
    }
    const directFaultTempsAfterCreate = readdirSync(directFaultDir).filter((entry) => entry.endsWith(".tmp"));
    if (directFaultTempsAfterCreate.length > 0) {
      throw new Error(`Leaked temp files after direct create failure: ${directFaultTempsAfterCreate.join(", ")}`);
    }
    await rejects(
      faultStore.updateTitle(directGood.id, failSentinel),
      /Injected persistence failure before atomic publish/
    );
    if (faultStore.get(directGood.id)?.title !== "Last good direct todo"
      || readFileSync(directFaultPath, "utf8") !== directLastGoodRaw) {
      throw new Error("Injected direct Store update failure corrupted last-good state");
    }
    const directRecovered = await faultStore.create("Recovered direct todo");
    const directUpdated = await faultStore.updateTitle(directGood.id, "Direct todo recovered");
    if (directRecovered.title !== "Recovered direct todo"
      || directUpdated?.title !== "Direct todo recovered") {
      throw new Error("Direct Store failed to recover after rejected persistence");
    }
    const directReloaded = new Store(directFaultPath);
    await directReloaded.load();
    deepStrictEqual(
      directReloaded.list().map((todo) => todo.title),
      ["Direct todo recovered", "Recovered direct todo"]
    );

    // Real OS rename failure sensitivity: renaming a temp file onto a directory
    // must reject, clean up its temporary file, and keep in-memory state empty.
    const osFaultDir = path.join(tmpRoot, "os-fault");
    const directoryTargetPath = path.join(osFaultDir, "target-is-dir.json");
    mkdirSync(directoryTargetPath, { recursive: true });
    const osFaultStore = new Store(directoryTargetPath);
    await rejects(osFaultStore.create("OS rename failure"), /Failed to persist todos/);
    deepStrictEqual(osFaultStore.list(), []);
    const osFaultTemps = readdirSync(osFaultDir).filter((entry) => entry.endsWith(".tmp"));
    if (osFaultTemps.length > 0) {
      throw new Error(`Leaked temp files after OS rename failure: ${osFaultTemps.join(", ")}`);
    }

    // Real OS mkdir failure sensitivity: creating a parent directory under a
    // regular file must also classify as PersistenceError and keep state empty.
    const blockingParentFile = path.join(osFaultDir, "parent-is-file");
    writeFileSync(blockingParentFile, "not a directory", "utf8");
    const mkdirFaultStore = new Store(path.join(blockingParentFile, "data.json"));
    await rejects(mkdirFaultStore.create("OS mkdir failure"), /Failed to persist todos/);
    deepStrictEqual(mkdirFaultStore.list(), []);
  } finally {
    if (priorFailEnv === undefined) {
      delete process.env.TODOAPP_TEST_FAIL_PERSISTENCE_TITLE;
    } else {
      process.env.TODOAPP_TEST_FAIL_PERSISTENCE_TITLE = priorFailEnv;
    }
  }

  const list1 = await requestJson("GET", `${baseUrl}/api/todos`);
  if (!(list1.ok && isRecord(list1.json) && Array.isArray(list1.json.todos) && list1.json.todos.length === 1)) {
    throw new Error(`Unexpected GET /api/todos response: ${JSON.stringify(list1)}`);
  }

  assertApiError(
    await requestJson("GET", `${baseUrl}/api/todos/%20`),
    400,
    "invalid_id",
    "blank todo identifier"
  );

  assertApiError(
    await requestJson("PATCH", `${baseUrl}/api/todos/${todoId}`, { completed: "yes" }),
    400,
    "invalid_patch",
    "non-boolean completed patch"
  );
  assertApiError(
    await requestJson("PATCH", `${baseUrl}/api/todos/${todoId}`, { completed: null }),
    400,
    "invalid_patch",
    "null completed patch"
  );
  assertApiError(
    await requestJson("PATCH", `${baseUrl}/api/todos/${todoId}`, 42),
    400,
    "invalid_patch",
    "primitive patch body"
  );
  assertApiError(
    await requestJson("PATCH", `${baseUrl}/api/todos/${todoId}`, {}),
    400,
    "invalid_patch",
    "empty patch"
  );

  const afterRejectedPatch = await requestJson("GET", `${baseUrl}/api/todos/${todoId}`);
  if (!(afterRejectedPatch.ok
    && isRecord(afterRejectedPatch.json)
    && isRecord(afterRejectedPatch.json.todo)
    && afterRejectedPatch.json.todo.title === "Write tests"
    && afterRejectedPatch.json.todo.completed === false)) {
    throw new Error(
      `Rejected PATCH mutated the todo: ${JSON.stringify(afterRejectedPatch)}`
    );
  }

  const updated = await requestJson("PATCH", `${baseUrl}/api/todos/${todoId}`, { completed: true });
  if (!(updated.ok
    && isRecord(updated.json)
    && isRecord(updated.json.todo)
    && updated.json.todo.title === "Write tests"
    && updated.json.todo.completed === true)) {
    throw new Error(`Unexpected PATCH /api/todos/:id response: ${JSON.stringify(updated)}`);
  }

  const titleOnly = await requestJson("PATCH", `${baseUrl}/api/todos/${todoId}`, {
    title: "Write better tests"
  });
  if (!(titleOnly.ok
    && isRecord(titleOnly.json)
    && isRecord(titleOnly.json.todo)
    && titleOnly.json.todo.title === "Write better tests"
    && titleOnly.json.todo.completed === true)) {
    throw new Error(
      `Title-only PATCH did not preserve completed: ${JSON.stringify(titleOnly)}`
    );
  }

  const del = await requestJson("DELETE", `${baseUrl}/api/todos/${todoId}`);
  if (del.status !== 204) {
    throw new Error(`Unexpected DELETE /api/todos/:id response: ${JSON.stringify(del)}`);
  }

  const after = await requestJson("GET", `${baseUrl}/api/todos/${todoId}`);
  if (after.status !== 404) {
    throw new Error(`Expected 404 after deletion, got: ${JSON.stringify(after)}`);
  }

  // Deterministic overlapping HTTP create/update/delete + server restart proof.
  const seedTitleRes = await requestJson("POST", `${baseUrl}/api/todos`, { title: "Seed title" });
  const seedDoneRes = await requestJson("POST", `${baseUrl}/api/todos`, { title: "Seed done" });
  const seedDeleteRes = await requestJson("POST", `${baseUrl}/api/todos`, { title: "Seed delete" });
  if (!(seedTitleRes.status === 201 && isRecord(seedTitleRes.json) && isRecord(seedTitleRes.json.todo)
    && typeof seedTitleRes.json.todo.id === "string"
    && seedDoneRes.status === 201 && isRecord(seedDoneRes.json) && isRecord(seedDoneRes.json.todo)
    && typeof seedDoneRes.json.todo.id === "string"
    && seedDeleteRes.status === 201 && isRecord(seedDeleteRes.json) && isRecord(seedDeleteRes.json.todo)
    && typeof seedDeleteRes.json.todo.id === "string")) {
    throw new Error("Failed to seed todos for overlapping persistence contract");
  }
  const seedTitleId = seedTitleRes.json.todo.id;
  const seedDoneId = seedDoneRes.json.todo.id;
  const seedDeleteId = seedDeleteRes.json.todo.id;

  const overlapStartMs = Date.now();
  const [
    overlapCreate1,
    overlapCreate2,
    overlapCreate3,
    overlapCreate4,
    overlapPatchTitle,
    overlapPatchDone,
    overlapDelete
  ] = await Promise.all([
    requestJson("POST", `${baseUrl}/api/todos`, { title: "Concurrent 1" }),
    requestJson("POST", `${baseUrl}/api/todos`, { title: "Concurrent 2" }),
    requestJson("POST", `${baseUrl}/api/todos`, { title: "Concurrent 3" }),
    requestJson("POST", `${baseUrl}/api/todos`, { title: "Concurrent 4" }),
    requestJson("PATCH", `${baseUrl}/api/todos/${seedTitleId}`, { title: "Seed title updated" }),
    requestJson("PATCH", `${baseUrl}/api/todos/${seedDoneId}`, { completed: true }),
    requestJson("DELETE", `${baseUrl}/api/todos/${seedDeleteId}`)
  ]);
  const overlapElapsedMs = Date.now() - overlapStartMs;

  const overlapCreates = [overlapCreate1, overlapCreate2, overlapCreate3, overlapCreate4];
  for (const res of overlapCreates) {
    if (!(res.status === 201 && isRecord(res.json) && isRecord(res.json.todo))) {
      throw new Error(`Unexpected overlapping POST response: ${JSON.stringify(res)}`);
    }
  }
  if (!(overlapPatchTitle.status === 200 && isRecord(overlapPatchTitle.json)
    && isRecord(overlapPatchTitle.json.todo)
    && overlapPatchTitle.json.todo.title === "Seed title updated"
    && overlapPatchTitle.json.todo.completed === false)) {
    throw new Error(`Unexpected overlapping title PATCH response: ${JSON.stringify(overlapPatchTitle)}`);
  }
  if (!(overlapPatchDone.status === 200 && isRecord(overlapPatchDone.json)
    && isRecord(overlapPatchDone.json.todo)
    && overlapPatchDone.json.todo.title === "Seed done"
    && overlapPatchDone.json.todo.completed === true)) {
    throw new Error(`Unexpected overlapping completed PATCH response: ${JSON.stringify(overlapPatchDone)}`);
  }
  if (overlapDelete.status !== 204) {
    throw new Error(`Unexpected overlapping DELETE response: ${JSON.stringify(overlapDelete)}`);
  }

  const beforeRestart = await requestJson("GET", `${baseUrl}/api/todos`);
  if (!(beforeRestart.ok && isRecord(beforeRestart.json) && Array.isArray(beforeRestart.json.todos))) {
    throw new Error(`Unexpected pre-restart GET /api/todos response: ${JSON.stringify(beforeRestart)}`);
  }
  const acknowledgedBeforeRestart = beforeRestart.json.todos as StoreTodo[];
  if (acknowledgedBeforeRestart.length !== 6) {
    throw new Error(
      `Expected 6 todos after overlapping batch, got ${acknowledgedBeforeRestart.length}: `
        + JSON.stringify(acknowledgedBeforeRestart)
    );
  }
  const persistedDiskRaw = readFileSync(dataPath, "utf8");
  const persistedDisk: unknown = JSON.parse(persistedDiskRaw);
  if (!isRecord(persistedDisk) || !Array.isArray(persistedDisk.todos)) {
    throw new Error(`Invalid persisted JSON after overlapping batch: ${persistedDiskRaw}`);
  }
  deepStrictEqual(persistedDisk.todos, acknowledgedBeforeRestart);
  const leftoverTemps = readdirSync(path.dirname(dataPath)).filter((entry) => entry.endsWith(".tmp"));
  if (leftoverTemps.length > 0) {
    throw new Error(`Leaked temp files after overlapping HTTP writes: ${leftoverTemps.join(", ")}`);
  }

  // Restart the server against the same dataPath and observe the exact state.
  await stopServer(server);
  server = spawnServer();
  await waitForHealth(baseUrl, { timeoutMs });

  const afterRestart = await requestJson("GET", `${baseUrl}/api/todos`);
  if (!(afterRestart.ok && isRecord(afterRestart.json) && Array.isArray(afterRestart.json.todos))) {
    throw new Error(`Unexpected post-restart GET /api/todos response: ${JSON.stringify(afterRestart)}`);
  }
  deepStrictEqual(afterRestart.json.todos, acknowledgedBeforeRestart);
  const deletedAfterRestart = await requestJson("GET", `${baseUrl}/api/todos/${seedDeleteId}`);
  if (deletedAfterRestart.status !== 404) {
    throw new Error(`Deleted todo reappeared after restart: ${JSON.stringify(deletedAfterRestart)}`);
  }

  // Clean up surviving todos so Playwright begins with the documented empty store.
  for (const todo of acknowledgedBeforeRestart) {
    const cleanupRes = await requestJson("DELETE", `${baseUrl}/api/todos/${todo.id}`);
    if (cleanupRes.status !== 204) {
      throw new Error(`Cleanup DELETE failed for ${todo.id}: ${JSON.stringify(cleanupRes)}`);
    }
  }
  const afterCleanup = await requestJson("GET", `${baseUrl}/api/todos`);
  if (!(afterCleanup.ok && isRecord(afterCleanup.json)
    && Array.isArray(afterCleanup.json.todos) && afterCleanup.json.todos.length === 0)) {
    throw new Error(`Store was not empty after cleanup: ${JSON.stringify(afterCleanup)}`);
  }
  console.log(`persistence-contract (${profile}, overlapBatchMs=${overlapElapsedMs}, surviving=6, restartVerified=true)`);

  // HTTP persistence-failure propagation and in-process recovery contract.
  const faultDir = path.join(tmpRoot, "http-fault");
  mkdirSync(faultDir, { recursive: true });
  const faultDataPath = path.join(faultDir, "data.json");
  writeFileSync(faultDataPath, JSON.stringify({ todos: [] }, null, 2), "utf8");
  const faultPort = await pickFreePort();
  const faultBaseUrl = `http://localhost:${faultPort}`;
  faultServer = spawnServer({
    portNumber: faultPort,
    dataFile: faultDataPath,
    failPersistenceTitle: failSentinel,
    onChunk: (chunk: string) => {
      faultServerLog += chunk;
      faultServerLog = faultServerLog.slice(-200_000);
    }
  });
  await waitForHealth(faultBaseUrl, { timeoutMs });
  const faultServerPid = faultServer.pid;
  const faultSeedRes = await requestJson("POST", `${faultBaseUrl}/api/todos`, {
    title: "Last good HTTP todo"
  });
  if (!(faultSeedRes.status === 201 && isRecord(faultSeedRes.json)
    && isRecord(faultSeedRes.json.todo) && typeof faultSeedRes.json.todo.id === "string")) {
    throw new Error(`Failed to seed fault-mode server: ${JSON.stringify(faultSeedRes)}`);
  }
  const faultSeedId = faultSeedRes.json.todo.id;
  const lastGoodHttpRaw = readFileSync(faultDataPath, "utf8");

  const postFailLogOffset = faultServerLog.length;
  const postCorrId = `corr-post-fail-${profile}`;
  const failedPost = await requestJson(
    "POST",
    `${faultBaseUrl}/api/todos`,
    { title: failSentinel },
    { "x-request-id": postCorrId }
  );
  assertApiError(failedPost, 500, "persistence_failed", "failing POST /api/todos");
  if (failedPost.headers.get("x-request-id") !== postCorrId) {
    throw new Error(
      `Expected x-request-id=${postCorrId} on failing POST, got ${String(failedPost.headers.get("x-request-id"))}`
    );
  }
  const postErrorLogs = await waitForLoggedLines(
    () => faultServerLog,
    postFailLogOffset,
    new RegExp(`\\[todoapp\\] request=${postCorrId} POST /api/todos -> 500 persistence_failed:`)
  );
  if (postErrorLogs.length !== 1) {
    throw new Error(
      `Expected exactly 1 correlated error log for ${postCorrId}, got ${postErrorLogs.length}: ${faultServerLog.slice(postFailLogOffset)}`
    );
  }
  const postSegment = faultServerLog.slice(postFailLogOffset);
  if (/UnhandledPromiseRejection|ERR_HTTP_HEADERS_SENT|Failed to save data/u.test(postSegment)) {
    throw new Error(`Unexpected extra or unhandled error output during POST failure: ${postSegment}`);
  }
  if (readFileSync(faultDataPath, "utf8") !== lastGoodHttpRaw) {
    throw new Error("Failing POST altered last-good persisted JSON");
  }
  JSON.parse(readFileSync(faultDataPath, "utf8"));
  const postFailTemps = readdirSync(faultDir).filter((entry) => entry.endsWith(".tmp"));
  if (postFailTemps.length > 0) {
    throw new Error(`Leaked temp files after failing POST: ${postFailTemps.join(", ")}`);
  }

  const patchFailLogOffset = faultServerLog.length;
  const patchCorrId = `corr-patch-fail-${profile}`;
  const failedPatch = await requestJson(
    "PATCH",
    `${faultBaseUrl}/api/todos/${faultSeedId}`,
    { title: failSentinel },
    { "x-request-id": patchCorrId }
  );
  assertApiError(failedPatch, 500, "persistence_failed", "failing PATCH /api/todos/:id");
  if (failedPatch.headers.get("x-request-id") !== patchCorrId) {
    throw new Error(
      `Expected x-request-id=${patchCorrId} on failing PATCH, got ${String(failedPatch.headers.get("x-request-id"))}`
    );
  }
  const patchErrorLogs = await waitForLoggedLines(
    () => faultServerLog,
    patchFailLogOffset,
    new RegExp(`\\[todoapp\\] request=${patchCorrId} PATCH /api/todos/${faultSeedId} -> 500 persistence_failed:`)
  );
  if (patchErrorLogs.length !== 1) {
    throw new Error(
      `Expected exactly 1 correlated error log for ${patchCorrId}, got ${patchErrorLogs.length}: ${faultServerLog.slice(patchFailLogOffset)}`
    );
  }
  if (readFileSync(faultDataPath, "utf8") !== lastGoodHttpRaw) {
    throw new Error("Failing PATCH altered last-good persisted JSON");
  }
  const patchFailTemps = readdirSync(faultDir).filter((entry) => entry.endsWith(".tmp"));
  if (patchFailTemps.length > 0) {
    throw new Error(`Leaked temp files after failing PATCH: ${patchFailTemps.join(", ")}`);
  }

  // Verify in-memory state stayed untouched and corrected mutations succeed
  // on the exact same running process without restarting.
  if (faultServer.pid !== faultServerPid || faultServer.exitCode !== null) {
    throw new Error("Fault-mode server exited instead of remaining healthy for recovery");
  }
  const beforeRecoveryList = await requestJson("GET", `${faultBaseUrl}/api/todos`);
  if (!(beforeRecoveryList.ok && isRecord(beforeRecoveryList.json)
    && Array.isArray(beforeRecoveryList.json.todos)
    && beforeRecoveryList.json.todos.length === 1)) {
    throw new Error(`Unexpected list after failed mutations: ${JSON.stringify(beforeRecoveryList)}`);
  }
  const recoveredCreate = await requestJson("POST", `${faultBaseUrl}/api/todos`, {
    title: "Recovered after persistence failure"
  });
  if (!(recoveredCreate.status === 201 && isRecord(recoveredCreate.json)
    && isRecord(recoveredCreate.json.todo)
    && recoveredCreate.json.todo.title === "Recovered after persistence failure")) {
    throw new Error(`Corrected POST failed without restart: ${JSON.stringify(recoveredCreate)}`);
  }
  const recoveredPatch = await requestJson("PATCH", `${faultBaseUrl}/api/todos/${faultSeedId}`, {
    title: "Last good HTTP todo updated",
    completed: true
  });
  if (!(recoveredPatch.status === 200 && isRecord(recoveredPatch.json)
    && isRecord(recoveredPatch.json.todo)
    && recoveredPatch.json.todo.title === "Last good HTTP todo updated"
    && recoveredPatch.json.todo.completed === true)) {
    throw new Error(`Corrected PATCH failed without restart: ${JSON.stringify(recoveredPatch)}`);
  }
  const afterRecoveryList = await requestJson("GET", `${faultBaseUrl}/api/todos`);
  if (!(afterRecoveryList.ok && isRecord(afterRecoveryList.json)
    && Array.isArray(afterRecoveryList.json.todos))) {
    throw new Error(`Unexpected post-recovery list: ${JSON.stringify(afterRecoveryList)}`);
  }
  const recoveredDisk: unknown = JSON.parse(readFileSync(faultDataPath, "utf8"));
  if (!isRecord(recoveredDisk) || !Array.isArray(recoveredDisk.todos)) {
    throw new Error("Invalid persisted JSON after recovery");
  }
  deepStrictEqual(recoveredDisk.todos, afterRecoveryList.json.todos);
  deepStrictEqual(
    (afterRecoveryList.json.todos as StoreTodo[]).map((todo) => ({
      title: todo.title,
      completed: todo.completed
    })),
    [
      { title: "Last good HTTP todo updated", completed: true },
      { title: "Recovered after persistence failure", completed: false }
    ]
  );
  const recoveryTemps = readdirSync(faultDir).filter((entry) => entry.endsWith(".tmp"));
  if (recoveryTemps.length > 0) {
    throw new Error(`Leaked temp files after recovery: ${recoveryTemps.join(", ")}`);
  }
  await stopServer(faultServer);
  faultServer = null;
  console.log(`failure-recovery-contract (${profile}, defaultInert=true, status=500, loggedErrors=1+1, recoveredWithoutRestart=true)`);

  if (!apiOnly) {
    const htmlRes = await fetch(`${baseUrl}/`, { method: "GET" });
    const html = await htmlRes.text();
    if (!htmlRes.ok || !html.includes('<div id="root"></div>')) {
      throw new Error(`Unexpected GET / HTML (status=${htmlRes.status})`);
    }
  }

  if (withPlaywright) {
    run("node", ["scripts/dist/build-todoapp-e2e.js"]);

    if (!skipPlaywrightInstall) {
      const pwInstallArgs = ["install"];
      if (process.env.CI) pwInstallArgs.push("--with-deps");
      pwInstallArgs.push("chromium");
      run("npx", ["playwright", ...pwInstallArgs]);
    }

    const screenshotDir = process.env.TODOAPP_SCREENSHOT_DIR
      ?? path.join(tmpRoot, "screenshots", profile);
    mkdirSync(screenshotDir, { recursive: true });

    run("npx", ["playwright", "test", "-c", "examples/todoapp/e2e/playwright.config.ts"], {
      env: {
        ...process.env,
        BASE_URL: baseUrl,
        TODOAPP_SCREENSHOT_DIR: screenshotDir
      }
    });

    assertVisualComparatorSensitivity();
    const baselineDir = path.join(exampleRoot, "e2e", "visual-baselines");
    const updateBaselines = process.env.UPDATE_VISUAL_BASELINES === "1"
      && profile === "ts";
    // Cross-OS font rasterization (macOS CoreText vs Linux FreeType) shifts
    // ~4.0% of antialiased glyph pixels on the dense 390x844 mobile viewport,
    // while same-runner TS vs classic parity stays strict (maxDiffRatio: 0).
    const baselineResults = verifyVisualDirectory(screenshotDir, baselineDir, {
      channelThreshold: 28,
      maxDiffRatio: 0.055,
      label: `${profile}-vs-baseline`,
      updateBaselines
    });
    const maxBaselineRatio = Math.max(...baselineResults.map((r) => r.diffRatio));
    console.log(
      `visual-baselines (${profile}, shots=${baselineResults.length}, maxDiffRatio=${(maxBaselineRatio * 100).toFixed(3)}%)`
    );

    const parityRoot = process.env.TODOAPP_VISUAL_PARITY_DIR;
    if (parityRoot !== undefined && parityRoot.length > 0) {
      const profileParityDir = path.join(parityRoot, profile);
      mkdirSync(profileParityDir, { recursive: true });
      cpSync(screenshotDir, profileParityDir, { recursive: true });
      const otherProfile: TodoappProfile = profile === "ts" ? "classic" : "ts";
      const otherParityDir = path.join(parityRoot, otherProfile);
      if (existsSync(otherParityDir)) {
        const parityResults = verifyVisualDirectory(
          profileParityDir,
          otherParityDir,
          {
            channelThreshold: 2,
            maxDiffRatio: 0,
            label: `${profile}-vs-${otherProfile}-parity`
          }
        );
        const totalDiffPixels = parityResults.reduce((acc, r) => acc + r.diffPixels, 0);
        console.log(
          `visual-parity (${profile}-vs-${otherProfile}, shots=${parityResults.length}, diffPixels=${totalDiffPixels})`
        );
      }
    }
  }

  console.log(`ok (${profile}, ${baseUrl})`);
} catch (err) {
  if (serverLog.length) {
    console.error("\n--- todoapp server log (tail) ---\n");
    console.error(serverLog.slice(-20_000));
  }
  if (faultServerLog.length) {
    console.error("\n--- todoapp fault server log (tail) ---\n");
    console.error(faultServerLog.slice(-20_000));
  }
  throw err;
} finally {
  for (const child of [faultServer, server]) {
    if (!child) continue;
    killProcessTree(child);
    await Promise.race([
      new Promise<void>((resolve) => child.once("exit", () => resolve())),
      sleep(2000)
    ]);
    if (child.exitCode == null) {
      try {
        if (ownsPrivateProcessGroup && child.pid) {
          process.kill(-child.pid, "SIGKILL");
        }
      } catch {
        // ignore
      }
      try {
        child.kill("SIGKILL");
      } catch {
        // ignore
      }
    }
  }

  rmSync(tmpRoot, { recursive: true, force: true });
}
