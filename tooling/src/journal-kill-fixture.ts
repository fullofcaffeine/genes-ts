/**
 * Publishes one plan and kills this process inside a journal write.
 *
 * The checkpoints of the publisher cannot name these moments, because a
 * checkpoint runs only after a durable step is complete.
 */
import fs from "node:fs";
import { syncBuiltinESMExports } from "node:module";

import type { PublicationPlan } from "./artifacts/types.js";

const [projectRoot, planPath, step, position] = process.argv.slice(2);
if (
  projectRoot === undefined ||
  planPath === undefined ||
  (step !== "open" && step !== "rename") ||
  position === undefined
) {
  throw new Error("journal kill fixture requires root, plan, step, and position");
}

let count = 0;
function killAtPosition(file: unknown): void {
  if (String(file).endsWith("journal.json.tmp") && (count += 1) === Number(position)) {
    process.kill(process.pid, "SIGKILL");
  }
}

const { openSync, renameSync } = fs;
if (step === "open") {
  fs.openSync = ((...args: Parameters<typeof openSync>) => {
    killAtPosition(args[0]);
    return openSync(...args);
  }) as typeof openSync;
} else {
  fs.renameSync = (from, to) => {
    killAtPosition(from);
    renameSync(from, to);
  };
}
syncBuiltinESMExports();

const { publishArtifacts } = await import("./artifacts/index.js");
await publishArtifacts({
  projectRoot,
  plan: JSON.parse(fs.readFileSync(planPath, "utf8")) as PublicationPlan,
});
throw new Error("the journal write to kill was not reached");
