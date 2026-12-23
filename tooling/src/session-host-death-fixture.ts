/**
 * Host process of `session-host-death-test.ts`.
 *
 * It starts the two kinds of Haxe process that a development session runs,
 * through the session's own compiler (`HaxeSessionCompiler`): the owned
 * `haxe --wait stdio` server with a program request, and a cold build in a
 * process of its own. Each request first writes a marker file, then sleeps
 * in a macro. So both Haxe processes are busy when the test sends SIGKILL to
 * this process alone, which lets no cleanup code run.
 *
 * Environment: `GENES_HOST_DEATH_ROOT`, an empty project folder, and
 * `GENES_HOST_DEATH_HAXE`, the absolute path of a native Haxe 4.3.7.
 */
import { mkdirSync } from "node:fs";
import path from "node:path";

import { HaxeSessionCompiler } from "./session/haxe-driver.js";
import {
  HAXE_4_3_7_DEVELOPMENT_JS_POLICY,
  type BoundHaxeInvocation,
} from "./session/effective-invocation.js";
import { resolveSessionLayout } from "./session/layout.js";

const rootOption = process.env.GENES_HOST_DEATH_ROOT;
const haxeOption = process.env.GENES_HOST_DEATH_HAXE;
if (rootOption === undefined || haxeOption === undefined) {
  throw new Error("host-death fixture requires a root and a Haxe executable");
}
const root: string = rootOption;
const haxe: string = haxeOption;

/** A request that writes `marker`, then keeps Haxe busy for a minute. */
function sleepingInvocation(marker: string): BoundHaxeInvocation {
  const args = Object.freeze([
    "--macro",
    `sys.io.File.saveContent(${JSON.stringify(marker)}, "busy")`,
    "--macro",
    "Sys.sleep(60)",
  ]);
  return Object.freeze({
    sourceInvocation: Object.freeze({
      executable: haxe,
      cwd: root,
      args,
      ioPolicy: HAXE_4_3_7_DEVELOPMENT_JS_POLICY,
      env: Object.freeze({}),
      compatibilityFacts: Object.freeze({}),
    }),
    executable: haxe,
    cwd: root,
    environment: Object.freeze({}),
    arguments: args,
    privateArgumentFiles: Object.freeze([]),
    requestFiles: Object.freeze([]),
    candidateRoot: path.join(root, "candidate"),
    candidateOutputFile: path.join(root, "candidate", "app.js"),
  });
}

const layout = resolveSessionLayout(
  root,
  "session-host-death",
  "dist/app.js",
  ".genes/state",
);
mkdirSync(path.join(root, path.dirname(layout.serverLeaseRelative)), {
  recursive: true,
});
const compiler = new HaxeSessionCompiler(layout, () => {}, 1_000, {
  idleCollection: false,
});
const signal = new AbortController().signal;
// Neither request ends before the test kills this process.
void compiler
  .compile(sleepingInvocation(path.join(root, "server.busy")), "host-death", signal)
  .catch(() => {});
void compiler
  .compileCold(sleepingInvocation(path.join(root, "cold.busy")), signal)
  .catch(() => {});
setInterval(() => {}, 60_000);
