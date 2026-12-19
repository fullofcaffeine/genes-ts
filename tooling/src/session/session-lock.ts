import {
  closeSync,
  existsSync,
  lstatSync,
  openSync,
  readFileSync,
  unlinkSync,
  writeFileSync,
} from "node:fs";
import { randomBytes } from "node:crypto";
import os from "node:os";
import path from "node:path";

import {
  canonicalJson,
  sha256Bytes,
  type CanonicalJson,
} from "../artifacts/index.js";
import {
  lstatPresent,
  renameDurable,
  unlinkDurable,
  writeDurableFile,
} from "../artifacts/filesystem.js";
import {
  processStartTime,
  recordedProcessIsLive,
} from "../artifacts/process-identity.js";
import {
  materializeSessionAuthorityLayout,
  materializeSessionLockLayout,
  samePhysicalSessionPath,
  type SessionLayout,
} from "./layout.js";

const LOCK_PROTOCOL_V1 = "genes.tooling.development-session-lock.v1";
const LOCK_PROTOCOL = "genes.tooling.development-session-lock.v2";
const PROJECT_LOCK_RELATIVE = ".genes/tooling/session-locks/project.json";
const ROOT_OWNER_PROTOCOL =
  "genes.tooling.development-session-root-owner.v1" as const;

interface LockRecord {
  /** Version 1 has no `processStartTime`. It is read, never written. */
  readonly protocol: typeof LOCK_PROTOCOL | typeof LOCK_PROTOCOL_V1;
  readonly projectIdentity: string;
  readonly outputIdentity: string;
  readonly hostIdentity: string;
  readonly pid: number;
  readonly processStartTime?: string | null;
  readonly nonce: string;
}

interface RootOwnerRecord {
  readonly protocol: typeof ROOT_OWNER_PROTOCOL;
  readonly projectIdentity: string;
  readonly publicOutputRootAuthority: string;
  readonly publicOutputRootPath: string;
  readonly publicEntryAuthority: string;
  readonly publicEntryPath: string;
}

function claimRootOwner(layout: SessionLayout): void {
  const absolute = path.join(
    layout.projectRoot,
    ...layout.rootOwnerRelative.split("/"),
  );
  const record: RootOwnerRecord = {
    protocol: ROOT_OWNER_PROTOCOL,
    projectIdentity: layout.projectIdentity,
    publicOutputRootAuthority: layout.publicOutputRootAuthority,
    publicOutputRootPath: layout.publicOutputRootRelative ?? ".",
    publicEntryAuthority: layout.publicEntryAuthority,
    publicEntryPath: layout.publicOutputRelative,
  };
  const bytes = sessionRootOwnerBytes(layout);
  const temporary = `${absolute}.next`;
  const staleTemporary = lstatPresent(temporary);
  if (staleTemporary !== null) {
    if (staleTemporary.isSymbolicLink() || !staleTemporary.isFile()) {
      throw new Error("development session root-owner temporary file is invalid");
    }
    // The private file never became authority. Both lifetime locks are held,
    // so discarding it cannot remove another supported writer's record.
    unlinkDurable(temporary);
  }
  const publishNewOwner = (): void => {
    writeDurableFile(temporary, bytes, 0o600, true);
    if (lstatPresent(absolute) !== null) {
      unlinkDurable(temporary);
      throw new Error("development session root owner changed while claiming it");
    }
    renameDurable(temporary, absolute);
  };

  const ownerStats = lstatPresent(absolute);
  if (ownerStats === null) {
    publishNewOwner();
    return;
  }
  if (ownerStats.isSymbolicLink()) {
    throw new Error("development session root owner is a symbolic link");
  }
  if (!ownerStats.isFile()) {
    throw new Error("development session root owner is invalid");
  }
  const existing = readFileSync(absolute, "utf8");
  let decoded: unknown;
  try {
    decoded = JSON.parse(existing);
  } catch {
    throw new Error("development session root owner is invalid");
  }
  if (typeof decoded !== "object" || decoded === null || Array.isArray(decoded)) {
    throw new Error("development session root owner is invalid");
  }
  const fields = decoded as Record<string, unknown>;
  if (
    Object.keys(fields).sort().join(",") !==
      "projectIdentity,protocol,publicEntryAuthority,publicEntryPath,publicOutputRootAuthority,publicOutputRootPath" ||
    fields.protocol !== ROOT_OWNER_PROTOCOL ||
    typeof fields.projectIdentity !== "string" ||
    typeof fields.publicOutputRootAuthority !== "string" ||
    typeof fields.publicOutputRootPath !== "string" ||
    typeof fields.publicEntryAuthority !== "string" ||
    typeof fields.publicEntryPath !== "string"
  ) {
    throw new Error("development session root owner is invalid");
  }
  const previous: RootOwnerRecord = Object.freeze({
    protocol: ROOT_OWNER_PROTOCOL,
    projectIdentity: fields.projectIdentity,
    publicOutputRootAuthority: fields.publicOutputRootAuthority,
    publicOutputRootPath: fields.publicOutputRootPath,
    publicEntryAuthority: fields.publicEntryAuthority,
    publicEntryPath: fields.publicEntryPath,
  });
  const canonical =
    `${canonicalJson({
      protocol: previous.protocol,
      projectIdentity: previous.projectIdentity,
      publicOutputRootAuthority: previous.publicOutputRootAuthority,
      publicOutputRootPath: previous.publicOutputRootPath,
      publicEntryAuthority: previous.publicEntryAuthority,
      publicEntryPath: previous.publicEntryPath,
    })}\n` === existing;
  const samePhysicalRoot = samePhysicalSessionPath(
    path.join(layout.projectRoot, ...previous.publicOutputRootPath.split("/")),
    path.join(layout.projectRoot, ...record.publicOutputRootPath.split("/")),
    "directory",
  );
  const samePhysicalEntry = samePhysicalSessionPath(
    path.join(layout.projectRoot, ...previous.publicEntryPath.split("/")),
    path.join(layout.projectRoot, ...record.publicEntryPath.split("/")),
    "file",
  );
  if (
    !canonical ||
    previous.projectIdentity !== record.projectIdentity ||
    previous.publicOutputRootAuthority !== record.publicOutputRootAuthority ||
    previous.publicEntryAuthority !== record.publicEntryAuthority ||
    (previous.publicOutputRootPath !== record.publicOutputRootPath &&
      !samePhysicalRoot) ||
    (previous.publicEntryPath !== record.publicEntryPath &&
      !samePhysicalEntry)
  ) {
    throw new Error(
      "public output root is already bound to a different development-session entry",
    );
  }
}

/** Canonical bytes used by migration and ordinary root-owner publication. */
export function sessionRootOwnerBytes(layout: SessionLayout): string {
  return `${canonicalJson({
    protocol: ROOT_OWNER_PROTOCOL,
    projectIdentity: layout.projectIdentity,
    publicOutputRootAuthority: layout.publicOutputRootAuthority,
    publicOutputRootPath: layout.publicOutputRootRelative ?? ".",
    publicEntryAuthority: layout.publicEntryAuthority,
    publicEntryPath: layout.publicOutputRelative,
  })}\n`;
}

/** Establishes or validates the durable owner after startup migration. */
export function claimSessionRootOwner(layout: SessionLayout): void {
  materializeSessionAuthorityLayout(layout);
  claimRootOwner(layout);
}

function decode(bytes: string): LockRecord | null {
  let value: unknown;
  try {
    value = JSON.parse(bytes);
  } catch {
    return null;
  }
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return null;
  }
  const record = value as Record<string, unknown>;
  const started = record.processStartTime;
  const validVersion =
    record.protocol === LOCK_PROTOCOL
      ? started === null || (typeof started === "string" && started !== "")
      : record.protocol === LOCK_PROTOCOL_V1 && !("processStartTime" in record);
  if (
    !validVersion ||
    Object.keys(record)
      .filter((key) => key !== "processStartTime")
      .sort()
      .join(",") !==
      "hostIdentity,nonce,outputIdentity,pid,projectIdentity,protocol" ||
    typeof record.projectIdentity !== "string" ||
    typeof record.outputIdentity !== "string" ||
    typeof record.hostIdentity !== "string" ||
    typeof record.nonce !== "string" ||
    !Number.isInteger(record.pid) ||
    (record.pid as number) <= 0
  ) {
    return null;
  }
  const decoded = record as unknown as LockRecord;
  return `${canonicalJson(decoded as unknown as CanonicalJson)}\n` === bytes
    ? decoded
    : null;
}

export interface SessionLock {
  release(): void;
}

function claimLifetimeLock(
  layout: SessionLayout,
  relativePath: string,
  outputIdentity: string,
  subject: "output" | "project",
): SessionLock {
  const absolute = path.join(layout.projectRoot, ...relativePath.split("/"));
  const record: LockRecord = {
    protocol: LOCK_PROTOCOL,
    projectIdentity: layout.projectIdentity,
    outputIdentity,
    hostIdentity: sha256Bytes(`genes.tooling.host\0${os.hostname()}`),
    pid: process.pid,
    processStartTime: processStartTime(process.pid),
    nonce: randomBytes(32).toString("hex"),
  };
  const bytes = `${canonicalJson(record as unknown as CanonicalJson)}\n`;

  const claim = (): void => {
    let descriptor: number | null = null;
    try {
      descriptor = openSync(absolute, "wx", 0o600);
      writeFileSync(descriptor, bytes);
      closeSync(descriptor);
      descriptor = null;
    } catch (error) {
      if (descriptor !== null) closeSync(descriptor);
      const code =
        typeof error === "object" && error !== null && "code" in error
          ? (error as { readonly code?: string }).code
          : undefined;
      if (code !== "EEXIST") throw error;
      if (lstatSync(absolute).isSymbolicLink()) {
        throw new Error("development session lock is a symbolic link");
      }
      const previousBytes = readFileSync(absolute, "utf8");
      const previous = decode(previousBytes);
      if (
        previous === null ||
        previous.hostIdentity !== record.hostIdentity ||
        previous.projectIdentity !== record.projectIdentity ||
        previous.outputIdentity !== record.outputIdentity
      ) {
        throw new Error("development session lock is not trusted");
      }
      if (recordedProcessIsLive(previous)) {
        throw new Error(
          `another development session already owns this ${subject} (pid ${previous.pid})`,
        );
      }
      if (readFileSync(absolute, "utf8") !== previousBytes) {
        throw new Error("development session lock changed while reclaiming it");
      }
      unlinkSync(absolute);
      claim();
    }
  };

  claim();
  let released = false;
  return Object.freeze({
    release(): void {
      if (released) return;
      released = true;
      try {
        if (existsSync(absolute) && readFileSync(absolute, "utf8") === bytes) {
          unlinkSync(absolute);
        }
      } catch {
        // Exact bytes are the release authority; never remove a replacement.
      }
    },
  });
}

/**
 * Claims one project lock plus the current root and older entry locks.
 *
 * The project lock keeps two output roots from changing the same supplemental
 * file. The narrower locks also keep older Genes processes from publishing
 * while a newer process reads and upgrades entry-scoped recovery files.
 */
export function acquireSessionLock(layout: SessionLayout): SessionLock {
  materializeSessionLockLayout(layout);
  const projectLock = claimLifetimeLock(
    layout,
    PROJECT_LOCK_RELATIVE,
    "project",
    "project",
  );
  let rootLock: SessionLock;
  try {
    rootLock = claimLifetimeLock(
      layout,
      layout.sessionLockRelative,
      layout.publicOutputRootAuthority,
      "output",
    );
  } catch (error) {
    projectLock.release();
    throw error;
  }
  let legacyLock: SessionLock;
  try {
    legacyLock = claimLifetimeLock(
      layout,
      layout.legacySessionLockRelative,
      layout.publicEntryAuthority,
      "output",
    );
  } catch (error) {
    rootLock.release();
    projectLock.release();
    throw error;
  }
  let released = false;
  return Object.freeze({
    release(): void {
      if (released) return;
      released = true;
      legacyLock.release();
      rootLock.release();
      projectLock.release();
    },
  });
}
