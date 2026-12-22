/**
 * Proves that the Haxe processes of a session stop when only their host
 * process gets SIGKILL (POSIX: macOS and Linux).
 *
 * Why: a host that gets SIGKILL runs no cleanup code. Before the lifeline
 * (`launchHaxe`, `haxe-exec-watchdog.ts`), its busy Haxe processes kept
 * running until their request ended, here for a minute. Processes are
 * observed with `ps`, so a process that is gone or a zombie counts as
 * stopped.
 *
 * Cases:
 * 1. A host runs the session compiler with a busy `haxe --wait stdio`
 *    server and a busy cold build. After SIGKILL of the host alone, both
 *    Haxe processes and their watchdogs stop within the deadline.
 * 2. A Haxe process that exits normally releases its watchdog, and its
 *    `close` event still arrives.
 * 3. A watchdog whose lifeline ends does not signal a process that is not
 *    its parent.
 */
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { once } from "node:events";
import {
  existsSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  rmSync,
} from "node:fs";
import { homedir, tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { launchHaxe } from "./session/haxe-launch.js";

const STOP_DEADLINE_MS = 5_000;
const BUSY_DEADLINE_MS = 60_000;
const fixture = fileURLToPath(
  new URL("./session-host-death-fixture.js", import.meta.url),
);
const watchdogScript = fileURLToPath(
  new URL("./session/haxe-exec-watchdog.js", import.meta.url),
);
const repositoryRoot = realpathSync.native(
  path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../.."),
);

/** The native Haxe that the other session tests use (see the warm-server test). */
function haxeExecutable(): string {
  if (process.env.HAXE_STD_PATH !== undefined) {
    return path.join(path.dirname(process.env.HAXE_STD_PATH), "haxe");
  }
  const version = execFileSync("haxe", ["--version"], {
    cwd: repositoryRoot,
    encoding: "utf8",
  }).trim();
  return path.join(homedir(), "haxe", "versions", version, "haxe");
}

interface ProcessRow {
  readonly pid: number;
  readonly ppid: number;
  readonly stat: string;
  readonly command: string;
}

/** Every process, from `ps` (the same columns on macOS and Linux). */
function processes(): ProcessRow[] {
  const text = execFileSync("ps", ["-A", "-ww", "-o", "pid=,ppid=,stat=,command="], {
    encoding: "utf8",
  });
  const rows: ProcessRow[] = [];
  for (const line of text.split("\n")) {
    const match = /^\s*(\d+)\s+(\d+)\s+(\S+)\s+(.*)$/u.exec(line);
    if (match !== null) {
      rows.push({
        pid: Number(match[1]),
        ppid: Number(match[2]),
        stat: match[3]!,
        command: match[4]!,
      });
    }
  }
  return rows;
}

/** Processes that still run: zombies have stopped and only wait for collection. */
function running(rows: readonly ProcessRow[]): ProcessRow[] {
  return rows.filter((row) => !row.stat.startsWith("Z"));
}

function watchdogsOf(rows: readonly ProcessRow[], targets: readonly number[]): ProcessRow[] {
  return running(rows).filter((row) =>
    targets.some((target) =>
      row.command.endsWith(`haxe-exec-watchdog.js ${target}`),
    ),
  );
}

async function waitFor(
  label: string,
  deadlineMs: number,
  check: () => boolean,
): Promise<void> {
  const deadline = Date.now() + deadlineMs;
  while (!check()) {
    if (Date.now() > deadline) assert.fail(`${label} within ${deadlineMs} ms`);
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
}

function killQuietly(pid: number): void {
  try {
    process.kill(pid, "SIGKILL");
  } catch {
    // Already gone.
  }
}

/** Case 1 is the runtime check of this published vector. */
function requireHostDeathVector(): void {
  const corpus = JSON.parse(
    readFileSync(
      new URL("../haxe-wait-server/v1/vectors.json", import.meta.url),
      "utf8",
    ),
  ) as { readonly vectors: readonly { id: string; expected: string }[] };
  const vector = corpus.vectors.find(
    ({ id }) => id === "host-death-stops-processes",
  );
  assert.equal(vector?.expected, "stopped", "the host-death vector is published");
}

async function hostSigkillStopsHaxe(haxe: string): Promise<void> {
  const root = realpathSync.native(
    mkdtempSync(path.join(tmpdir(), "genes-host-death-")),
  );
  const host = spawn(process.execPath, [fixture], {
    env: {
      ...process.env,
      GENES_HOST_DEATH_ROOT: root,
      GENES_HOST_DEATH_HAXE: haxe,
    },
    stdio: ["ignore", "inherit", "inherit"],
  });
  let haxePids: number[] = [];
  try {
    await waitFor("both Haxe requests did not start", BUSY_DEADLINE_MS, () =>
      existsSync(path.join(root, "server.busy")) &&
      existsSync(path.join(root, "cold.busy")),
    );
    const children = running(processes()).filter(
      (row) => row.ppid === host.pid && row.command.startsWith(haxe),
    );
    haxePids = children.map((row) => row.pid);
    assert.equal(
      children.length,
      2,
      `the host must run a server and a cold build: ${JSON.stringify(children)}`,
    );
    assert.ok(
      children.some((row) => row.command.includes("--wait stdio")),
      "one Haxe process is the session's stdio server",
    );
    assert.equal(
      watchdogsOf(processes(), haxePids).length,
      2,
      "each Haxe process has one watchdog",
    );

    const exited = once(host, "exit");
    host.kill("SIGKILL");
    await exited;
    await waitFor(
      "Haxe processes still ran after SIGKILL of their host",
      STOP_DEADLINE_MS,
      () => {
        const live = new Set(running(processes()).map((row) => row.pid));
        return haxePids.every((pid) => !live.has(pid));
      },
    );
    await waitFor("watchdogs still ran after their Haxe stopped", STOP_DEADLINE_MS, () =>
      watchdogsOf(processes(), haxePids).length === 0,
    );
  } finally {
    killQuietly(host.pid!);
    for (const pid of haxePids) killQuietly(pid);
    rmSync(root, { recursive: true, force: true });
  }
}

async function normalExitReleasesWatchdog(): Promise<void> {
  const launch = launchHaxe("/bin/sleep", ["0.2"], {
    cwd: tmpdir(),
    environment: {},
    stdout: "ignore",
    stderr: "ignore",
  });
  const closed = once(launch.child, "close");
  await launch.handoff;
  const [code] = await closed;
  assert.equal(code, 0, "the launched process exits normally");
  await waitFor("the watchdog outlived its process", STOP_DEADLINE_MS, () =>
    watchdogsOf(processes(), [launch.child.pid!]).length === 0,
  );
}

async function watchdogSparesOtherProcesses(): Promise<void> {
  const other = spawn("/bin/sleep", ["30"], { stdio: "ignore" });
  try {
    const watchdog = spawn(process.execPath, [watchdogScript, String(other.pid)], {
      stdio: ["pipe", "ignore", "ignore"],
    });
    const exited = once(watchdog, "exit");
    watchdog.stdin!.end();
    const [code] = await exited;
    assert.equal(code, 0, "the watchdog exits when its lifeline ends");
    await new Promise((resolve) => setTimeout(resolve, 100));
    assert.equal(
      other.exitCode === null && other.signalCode === null,
      true,
      "a watchdog must not signal a process that is not its parent",
    );
  } finally {
    other.kill("SIGKILL");
  }
}

requireHostDeathVector();
if (process.platform === "win32") {
  console.log("session-host-death: skipped (the lifeline is POSIX only)");
} else {
  await hostSigkillStopsHaxe(haxeExecutable());
  await normalExitReleasesWatchdog();
  await watchdogSparesOtherProcesses();
  console.log(
    "session-host-death: busy server and cold build stop after host SIGKILL; watchdogs end with their process",
  );
}
