import { spawn } from "node:child_process";
import { closeSync, fstatSync, readSync, writeSync } from "node:fs";
import net, { type Socket } from "node:net";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  HAXE_ENVIRONMENT_PAYLOAD_LIMIT,
  HAXE_HOST_LIFELINE_ARGUMENT,
  HAXE_HOST_LIFELINE_FD,
} from "./haxe-exec-contract.js";
import { inspectNativeExecutable } from "./haxe-launch.js";

const WATCHDOG = fileURLToPath(
  new URL("./haxe-exec-watchdog.js", import.meta.url),
);

class SafeRunnerError extends Error {}

let failureStarted = false;

function errorText(error: unknown): string {
  if (error instanceof SafeRunnerError) return error.message;
  if (
    error instanceof Error
    && "code" in error
    && typeof error.code === "string"
    && "syscall" in error
    && error.syscall === "execve"
  ) {
    return `execve failed with ${error.code}`;
  }
  return "Haxe raw-exec failed without a safe diagnostic";
}

function finishFailure(error: unknown, control?: Socket): void {
  if (failureStarted) return;
  failureStarted = true;
  const detail = errorText(error);
  try {
    writeSync(2, `Genes could not raw-exec Haxe: ${detail}\n`);
  } catch {
    // The fixed control diagnostic remains available when stderr is closed.
  }
  if (control === undefined || control.destroyed) process.exit(126);

  const exit = (): void => process.exit(126);
  control.once("error", exit);
  control.end(`ERROR ${detail}\n`, exit);
  setTimeout(exit, 100).unref();
}

function environmentPayloadLength(value: string | undefined): number {
  if (value === undefined || !/^(?:0|[1-9][0-9]*)$/u.test(value)) {
    throw new SafeRunnerError(
      "Haxe launch environment byte length is invalid",
    );
  }
  const length = Number(value);
  if (!Number.isSafeInteger(length) || length > HAXE_ENVIRONMENT_PAYLOAD_LIMIT) {
    throw new SafeRunnerError(
      "Haxe launch environment exceeds its byte limit",
    );
  }
  return length;
}

function environmentPayloadFromStdin(length: number): string {
  const payload = Buffer.allocUnsafe(length);
  let offset = 0;
  while (offset < length) {
    const bytesRead = readSync(0, payload, offset, length - offset, null);
    if (bytesRead === 0) {
      throw new SafeRunnerError(
        "Haxe launch environment ended before its declared byte length",
      );
    }
    offset += bytesRead;
  }
  return payload.toString("utf8");
}

function environmentFromStdin(length: number): Record<string, string> {
  const payload = environmentPayloadFromStdin(length);
  let decoded: unknown;
  try {
    decoded = JSON.parse(payload);
  } catch {
    throw new SafeRunnerError("Haxe launch environment must be valid JSON");
  }
  if (decoded === null || Array.isArray(decoded) || typeof decoded !== "object") {
    throw new SafeRunnerError("Haxe launch environment must be a JSON object");
  }
  const entries: Array<[string, string]> = [];
  for (const [key, value] of Object.entries(decoded)) {
    if (typeof value !== "string") {
      throw new SafeRunnerError(
        "Haxe launch environment values must be strings",
      );
    }
    if (key.includes("\0") || value.includes("\0")) {
      throw new SafeRunnerError(
        "Haxe launch environment must not contain NUL bytes",
      );
    }
    entries.push([key, value]);
  }
  // Object.fromEntries defines __proto__ as an ordinary own property. Direct
  // assignment to a plain object would invoke its legacy prototype setter and
  // silently omit that valid POSIX environment name.
  return Object.fromEntries(entries);
}

function recoverableExecve(): NonNullable<typeof process.execve> {
  const execve = process.execve;
  if (typeof execve !== "function") {
    throw new SafeRunnerError("This Node release does not provide process.execve");
  }
  try {
    // The helper starts with an empty process environment. Prove this exact
    // runtime returns from a failed system exec before target credentials are
    // read from stdin. /dev/null cannot become a program on supported POSIX
    // hosts; absence in a restricted root is also a normal execve failure.
    execve("/dev/null", ["/dev/null"], {});
  } catch (error) {
    if (
      error instanceof Error
      && "code" in error
      && typeof error.code === "string"
      && "syscall" in error
      && error.syscall === "execve"
    ) {
      return execve;
    }
    throw new SafeRunnerError(
      "Node raw exec did not return an errno-shaped failure",
    );
  }
  throw new SafeRunnerError(
    "Node raw exec failure probe unexpectedly replaced the helper",
  );
}

/**
 * Starts the watchdog that stops Haxe when the host dies, then closes this
 * helper's copy of the lifeline, so that Haxe does not inherit it.
 *
 * The watchdog is a child of this process, which becomes Haxe; see
 * `haxe-exec-watchdog.ts` for why that makes its signal safe. It runs with
 * an empty environment and the root folder as its working folder, so it
 * reads no host configuration and holds no project folder open. When it
 * cannot start, the launch fails instead of starting a Haxe process that
 * could outlive its host.
 */
function startHostWatchdog(): void {
  try {
    fstatSync(HAXE_HOST_LIFELINE_FD);
  } catch {
    throw new SafeRunnerError("Haxe host lifeline is unavailable");
  }
  const watchdog = spawn(process.execPath, [WATCHDOG, String(process.pid)], {
    cwd: "/",
    env: {},
    shell: false,
    stdio: [HAXE_HOST_LIFELINE_FD, "ignore", "ignore"],
    windowsHide: true,
  });
  // A failed spawn also reports an asynchronous error event; the launch
  // has already failed by then, so that event must not end the helper.
  watchdog.on("error", () => {});
  if (watchdog.pid === undefined) {
    throw new SafeRunnerError("Haxe host watchdog could not start");
  }
  closeSync(HAXE_HOST_LIFELINE_FD);
}

function execute(
  execve: NonNullable<typeof process.execve>,
  executable: string,
  args: readonly string[],
  environment: Record<string, string>,
  control?: Socket,
  hostLifeline = false,
): void {
  const replace = (): void => {
    if (inspectNativeExecutable(executable, process.platform) === "not-native") {
      throw new SafeRunnerError(
        "Haxe executable must be a native current-platform image",
      );
    }
    if (hostLifeline) startHostWatchdog();
    execve(executable, [executable, ...args], environment);
  };
  if (control === undefined) {
    try {
      replace();
    } catch (error) {
      finishFailure(error);
    }
    return;
  }
  control.write("READY\n", (error?: Error | null) => {
    if (error !== undefined && error !== null) {
      finishFailure(
        new SafeRunnerError("Haxe raw-exec control is unavailable"),
        control,
      );
      return;
    }
    try {
      replace();
    } catch (execError) {
      finishFailure(execError, control);
    }
  });
}

try {
  const helperArgs = process.argv.slice(2);
  // `launchHaxe` passes a lifeline; `runHaxeSync` does not (see there).
  const hostLifeline = helperArgs[0] === HAXE_HOST_LIFELINE_ARGUMENT;
  const [controlPath, payloadLengthText, executable, ...args] = hostLifeline
    ? helperArgs.slice(1)
    : helperArgs;
  const payloadLength = environmentPayloadLength(payloadLengthText);
  if (executable === undefined || !path.isAbsolute(executable)) {
    throw new SafeRunnerError("Haxe executable must be an absolute path");
  }
  const execve = recoverableExecve();
  if (controlPath === "-") {
    execute(
      execve,
      executable,
      args,
      environmentFromStdin(payloadLength),
      undefined,
      hostLifeline,
    );
  } else {
    if (controlPath === undefined || !path.isAbsolute(controlPath)) {
      throw new SafeRunnerError("Haxe raw-exec control path is invalid");
    }
    const control = net.createConnection(controlPath);
    control.once("error", () => {
      finishFailure(new SafeRunnerError("Haxe raw-exec control is unavailable"));
    });
    control.once("connect", () => {
      try {
        const environment = environmentFromStdin(payloadLength);
        // READY means the bounded launch input is validated. The write callback
        // rechecks native process shape immediately before execve. The socket
        // closes on replacement; a failed check or exec appends fixed ERROR.
        execute(execve, executable, args, environment, control, hostLifeline);
      } catch (error) {
        finishFailure(error, control);
      }
    });
  }
} catch (error) {
  finishFailure(error);
}
