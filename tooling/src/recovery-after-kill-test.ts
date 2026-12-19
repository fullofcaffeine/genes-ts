import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import { syncBuiltinESMExports } from "node:module";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { canonicalDigest, sha256Bytes, type CanonicalJson } from "./artifacts/canonical-json.js";
import { processStartTime } from "./artifacts/process-identity.js";
import { createPublicationLock, encodeRecord } from "./artifacts/records.js";
import {
  ArtifactTransactionError,
  CommittedPublicationError,
  publishArtifacts,
  recoverArtifacts,
  type ArtifactFailureKind,
  type ArtifactTransition,
  type FileState,
  type PublicationLock,
  type PublicationPlan,
  type RecoveryOutcome,
} from "./artifacts/index.js";

const CONTROL = ".genes-tooling/transactions";
const STAGE = ".genes-tooling/stage";
const FILES = ["generated/a.js", "generated/b.js", "generated/owner.json"];

function state(bytes: string): FileState {
  return {
    kind: "file",
    sha256: sha256Bytes(bytes),
    sizeBytes: Buffer.byteLength(bytes),
    mode: 0o644,
  };
}

function text(version: "old" | "new", file: string): string {
  return `${version} ${file}\n`;
}

function transition(file: string): ArtifactTransition {
  return {
    path: file,
    prior: state(text("old", file)),
    next: state(text("new", file)),
    stagedPath: `${STAGE}/${file}`,
  };
}

const plan: PublicationPlan = {
  protocol: "genes.tooling.artifact-transition",
  version: 1,
  projectIdentity: sha256Bytes("recovery after kill"),
  authorizationDigest: sha256Bytes("the three files of this test"),
  transactionRoot: CONTROL,
  stageRoot: STAGE,
  artifacts: [transition(FILES[0]!), transition(FILES[1]!)],
  commitMarker: transition(FILES[2]!),
};

function write(root: string, relative: string, bytes: string, mode = 0o644): void {
  const absolute = path.join(root, ...relative.split("/"));
  fs.mkdirSync(path.dirname(absolute), { recursive: true });
  fs.writeFileSync(absolute, bytes);
  fs.chmodSync(absolute, mode);
}

function assertLive(root: string, version: "old" | "new", message: string): void {
  for (const file of FILES) {
    assert.equal(
      fs.readFileSync(path.join(root, file), "utf8"),
      text(version, file),
      `${message}: ${file}`,
    );
  }
}

function controlEntries(root: string): string[] {
  const control = path.join(root, CONTROL);
  return fs.existsSync(control)
    ? fs.readdirSync(control, { recursive: true }).map(String).sort()
    : [];
}

async function inProject(body: (root: string) => Promise<void>): Promise<void> {
  const root = fs.mkdtempSync(
    path.join(fs.realpathSync.native(tmpdir()), "genes-tooling-kill-"),
  );
  try {
    for (const file of FILES) {
      write(root, file, text("old", file));
      write(root, `${STAGE}/${file}`, text("new", file));
    }
    await body(root);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

async function recover(root: string): Promise<RecoveryOutcome["action"]> {
  const outcome = await recoverArtifacts({
    projectRoot: root,
    transactionRoot: CONTROL,
    projectIdentity: plan.projectIdentity,
    admitIntended: () => true,
  });
  return outcome.action;
}

async function expectFailure(
  action: Promise<unknown>,
  kind: ArtifactFailureKind,
  message: string,
  committed = false,
): Promise<void> {
  await assert.rejects(
    action,
    (error: unknown) =>
      error instanceof ArtifactTransactionError &&
      error.failure.kind === kind &&
      error instanceof CommittedPublicationError === committed,
    message,
  );
}

function killDuringPublish(
  root: string,
  step: "open" | "rename",
  position: number,
): void {
  const planPath = path.join(root, "plan.json");
  fs.writeFileSync(planPath, JSON.stringify(plan));
  const result = spawnSync(
    process.execPath,
    [
      path.join(path.dirname(fileURLToPath(import.meta.url)), "journal-kill-fixture.js"),
      root,
      planPath,
      step,
      String(position),
    ],
    { encoding: "utf8" },
  );
  assert.equal(result.signal, "SIGKILL", `${result.stdout}\n${result.stderr}`);
}

// A kill at any moment of a journal write is recoverable.
const kills = [
  { step: "open", position: 1, action: "none", live: "old" },
  { step: "rename", position: 1, action: "none", live: "old" },
  { step: "rename", position: 2, action: "rolled-back", live: "old" },
  { step: "rename", position: 3, action: "committed", live: "new" },
  { step: "rename", position: 4, action: "committed", live: "new" },
] as const;
for (const { step, position, action, live } of kills) {
  const name = `kill at ${step} of journal write ${position}`;
  await inProject(async (root) => {
    killDuringPublish(root, step, position);
    assert(controlEntries(root).includes("lock"), name);
    assert.equal(await recover(root), action, name);
    assertLive(root, live, name);
    assert.deepEqual(controlEntries(root), [], name);
    assert.equal(await recover(root), "none", `${name}, second recovery`);
  });
}

// A host can also publish again without a recovery when no journal exists.
for (const step of ["open", "rename"] as const) {
  await inProject(async (root) => {
    killDuringPublish(root, step, 1);
    const outcome = await publishArtifacts({ projectRoot: root, plan });
    assert.equal(outcome.action, "published", step);
    assertLive(root, "new", `publish after a kill at ${step}`);
    assert.deepEqual(controlEntries(root), [], step);
  });
}

// A lock without a journal is cleared only when its writer has ended here.
function writeLock(root: string, change: Partial<PublicationLock>): void {
  const { lockDigest: _digest, ...fields } = {
    ...createPublicationLock(plan, sha256Bytes("transaction")),
    ...change,
  };
  const lockDigest = canonicalDigest(fields as unknown as CanonicalJson);
  write(root, `${CONTROL}/lock`, encodeRecord({ ...fields, lockDigest }), 0o600);
}
const ended = { pid: 2_147_483_647 };
const refusals: readonly {
  readonly name: string;
  readonly kind: ArtifactFailureKind;
  readonly prepare: (root: string) => void;
}[] = [
  {
    name: "a live writer",
    kind: "active-writer",
    prepare: (root) =>
      writeLock(root, {
        pid: process.ppid,
        processStartTime: processStartTime(process.ppid),
      }),
  },
  {
    name: "another host",
    kind: "untrusted-lock",
    prepare: (root) => writeLock(root, { ...ended, hostIdentity: sha256Bytes("elsewhere") }),
  },
  {
    name: "another project",
    kind: "untrusted-lock",
    prepare: (root) => writeLock(root, { ...ended, projectIdentity: sha256Bytes("other") }),
  },
  {
    name: "backups without a journal",
    kind: "orphan-control-state",
    prepare: (root) => {
      writeLock(root, ended);
      write(root, `${CONTROL}/work/backup/generated/a.js`, "a backup\n");
      write(root, `${CONTROL}/journal.json.tmp`, "unfinished");
    },
  },
  {
    name: "a folder in place of the unfinished journal",
    kind: "control-path-collision",
    prepare: (root) => {
      writeLock(root, ended);
      fs.mkdirSync(path.join(root, CONTROL, "journal.json.tmp"));
    },
  },
  {
    name: "a symbolic link in place of the unfinished journal",
    kind: "control-path-collision",
    prepare: (root) => {
      writeLock(root, ended);
      fs.symlinkSync("../../generated/a.js", path.join(root, CONTROL, "journal.json.tmp"));
    },
  },
];
for (const { name, kind, prepare } of refusals) {
  await inProject(async (root) => {
    prepare(root);
    const before = controlEntries(root);
    await expectFailure(recover(root), kind, name);
    assert.deepEqual(controlEntries(root), before, `${name}: nothing is removed`);
    assertLive(root, "old", name);
  });
}

// A publisher can take over the same stale lock while a recovery clears it.
// The recovery must never delete the backup of that publisher.
await inProject(async (root) => {
  writeLock(root, ended);
  fs.mkdirSync(path.join(root, CONTROL, "work"));
  const backup = path.join(root, CONTROL, "work/backup/generated/a.js");
  const { rmdirSync, rmSync } = fs;
  const takeOver = (file: unknown): void => {
    if (path.basename(String(file)) === "work" && !fs.existsSync(backup)) {
      write(root, `${CONTROL}/work/backup/generated/a.js`, "a backup\n");
    }
  };
  fs.rmdirSync = (folder) => {
    takeOver(folder);
    rmdirSync(folder);
  };
  fs.rmSync = (file, options) => {
    takeOver(file);
    rmSync(file, options);
  };
  syncBuiltinESMExports();
  try {
    await expectFailure(recover(root), "orphan-control-state", "a lock taken over");
  } finally {
    fs.rmdirSync = rmdirSync;
    fs.rmSync = rmSync;
    syncBuiltinESMExports();
  }
  assert.equal(fs.readFileSync(backup, "utf8"), "a backup\n");
});

// After the commit, a failed clean-up never brings an old file back.
type Operation = "renameSync" | "unlinkSync" | "rmSync";
const cleanups: readonly {
  readonly operation: Operation;
  readonly target: string;
}[] = [
  // The commit itself is in place, but the call that wrote it still fails.
  { operation: "renameSync", target: "journal.json" },
  { operation: "unlinkSync", target: "journal.json.tmp" },
  { operation: "rmSync", target: "work" },
  { operation: "unlinkSync", target: "lock" },
  { operation: "unlinkSync", target: "journal.json" },
];
for (const { operation, target } of cleanups) {
  await inProject(async (root) => {
    const { renameSync, unlinkSync, rmSync } = fs;
    let failed = false;
    const failOnce = (file: unknown): void => {
      if (failed || path.basename(String(file)) !== target) return;
      failed = true;
      if (target === "work") {
        // A folder removal can stop half way.
        unlinkSync(path.join(String(file), "backup", FILES[0]!));
      }
      throw Object.assign(new Error("simulated"), { code: "EPERM" });
    };
    fs.renameSync = (from, to) => {
      renameSync(from, to);
      if (
        operation === "renameSync" &&
        fs.readFileSync(to, "utf8").includes('"phase":"committed"')
      ) {
        failOnce(to);
      }
    };
    fs.unlinkSync = (file) => {
      if (operation === "unlinkSync") failOnce(file);
      unlinkSync(file);
    };
    fs.rmSync = (file, options) => {
      if (operation === "rmSync") failOnce(file);
      rmSync(file, options);
    };
    syncBuiltinESMExports();
    try {
      await expectFailure(
        publishArtifacts({ projectRoot: root, plan }),
        "filesystem-permission",
        `${operation} of ${target}`,
        true,
      );
    } finally {
      fs.renameSync = renameSync;
      fs.unlinkSync = unlinkSync;
      fs.rmSync = rmSync;
      syncBuiltinESMExports();
    }
    assert(failed, `${operation} of ${target} was reached`);
    assertLive(root, "new", `${operation} of ${target}`);
    assert.equal(await recover(root), "committed", `${operation} of ${target}`);
    assertLive(root, "new", `recovery after ${operation} of ${target}`);
    assert.deepEqual(controlEntries(root), [], target);
  });
}

console.log("recovery after a kill or a failed clean-up passed");
