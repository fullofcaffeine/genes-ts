import { spawnSync } from "node:child_process";
import { readFileSync, statSync } from "node:fs";

/** The process that a lock on this host names. */
export interface RecordedProcess {
  readonly pid: number;
  /**
   * `processStartTime(pid)` when the lock was written. It is null when the
   * platform did not report a start time, and absent in a version 1 lock.
   */
  readonly processStartTime?: string | null;
}

let ownStartTime: string | null | undefined;

function linuxStartTime(pid: number): string | null {
  let bootId: string;
  let stat: string;
  try {
    bootId = readFileSync("/proc/sys/kernel/random/boot_id", "utf8").trim();
    stat = readFileSync(`/proc/${pid}/stat`, "utf8");
  } catch {
    return null;
  }
  // Field 2 is the command name, which can contain spaces and parentheses.
  // Count from its closing parenthesis. Field 22 is the start time in clock
  // ticks since boot, so it needs the boot ID to be unique.
  const ticks = stat.slice(stat.lastIndexOf(")") + 2).split(" ")[19];
  return bootId !== "" && ticks !== undefined && /^[0-9]+$/u.test(ticks)
    ? `linux:${bootId}:${ticks}`
    : null;
}

function systemPs(): string | null {
  // Never search PATH: a project can put another `ps` there, and its output
  // would make a live writer look like an earlier process.
  for (const file of ["/bin/ps", "/usr/bin/ps"]) {
    try {
      if (statSync(file).isFile()) return file;
    } catch {
      // Try the next folder.
    }
  }
  return null;
}

function unixStartTime(pid: number): string | null {
  const ps = systemPs();
  if (ps === null) return null;
  const result = spawnSync(ps, ["-o", "lstart=", "-p", String(pid)], {
    encoding: "utf8",
    // A fixed language and time zone give every process the same text.
    env: { LC_ALL: "C", TZ: "UTC0" },
    stdio: ["ignore", "pipe", "ignore"],
    timeout: 5_000,
  });
  if (result.error !== undefined || result.status !== 0) return null;
  const started = result.stdout.trim().replace(/\s+/gu, " ");
  return started === "" ? null : `ps:${started}`;
}

/**
 * When the process started, as text to compare for equality, or null when
 * this platform does not report it.
 *
 * A process ID alone does not identify a process: the system gives the ID to
 * a new process after the first one ends, and a restarted container starts
 * again at ID 1. Linux reports the start time in `/proc` and other Unix
 * systems report it through `ps`, to the second.
 */
export function processStartTime(pid: number): string | null {
  if (pid === process.pid && ownStartTime !== undefined) return ownStartTime;
  const started =
    process.platform === "linux"
      ? linuxStartTime(pid)
      : process.platform === "win32"
        ? null
        : unixStartTime(pid);
  if (pid === process.pid) ownStartTime = started;
  return started;
}

function pidIsLive(pid: number): boolean {
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    // EPERM: the process exists but belongs to another user.
    return (
      typeof error === "object" &&
      error !== null &&
      "code" in error &&
      (error as { readonly code?: string }).code === "EPERM"
    );
  }
}

/**
 * Whether the process that wrote a lock on this host still runs.
 *
 * The answer is false when no process has the ID, or when the process with the
 * ID started at another time. When one of the two start times is unknown, a
 * running process with the ID counts as the writer.
 *
 * Limit: this process sees only the processes of its own container. A host is
 * known by its hostname, so the caller cannot tell a second live container
 * with the same hostname from a container that was started again. Containers
 * that share a project folder need different hostnames.
 */
export function recordedProcessIsLive(recorded: RecordedProcess): boolean {
  if (!pidIsLive(recorded.pid)) return false;
  const before = recorded.processStartTime ?? null;
  if (before === null) return true;
  const now = processStartTime(recorded.pid);
  // The process can also end between the two checks.
  return now === null ? pidIsLive(recorded.pid) : now === before;
}
