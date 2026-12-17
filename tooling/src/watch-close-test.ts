/**
 * Closing a watch over many source folders must not stall its host.
 *
 * A development session watches every class-path tree and closes that watch
 * when it stops or re-reads its HXML. On macOS, Node gives every `fs.watch`
 * handle on a folder to one shared FSEvents stream. Closing one handle makes
 * libuv stop and recreate that stream while the main thread waits, which costs
 * about 30-200 ms per handle. With one handle per folder, closing a session
 * over 95 folders blocked the event loop for 7-10 s.
 *
 * This test watches one tree of 50 nested folders and checks that:
 *
 * - native events alone (the poll interval is far longer than the test)
 *   report a nested edit, a new folder and a file in it, a deleted folder,
 *   and a renamed file;
 * - only macOS uses recursive handles, so there the tree holds a single
 *   native handle, and on other platforms still one handle per folder;
 * - `close()` returns within 2 s and releases every native handle;
 * - a nested tree root or an exact input inside a watched root adds no
 *   handle of its own;
 * - an event below an ignored folder does not start a reconciliation, as a
 *   handle per folder never reported it.
 *
 * See also `watch-test.ts` for the polling and registration contract.
 */
import assert from "node:assert/strict";
import {
  mkdirSync,
  mkdtempSync,
  realpathSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import os from "node:os";
import path from "node:path";

import {
  watchReconciledInputs,
  type ReconciledWatchChange,
  type WatchInput,
} from "./watch/index.js";
import { isRelevant, usesRecursiveWatch } from "./watch/reconciled-watch.js";

const PACKAGES = 25;
/** Each package has a folder and a nested `deep` folder. */
const FOLDERS = PACKAGES * 2;
/**
 * The handle count is the main signal; this bound only catches a large
 * regression. Before the fix, closing 51 handles took 4.7-9.6 s on macOS;
 * after it, about 1 ms. 2 s leaves room for a busy shared runner.
 */
const CLOSE_BOUND_MS = 2_000;
/**
 * FSEvents can deliver an event a second or more after the write on a busy
 * macOS host. The deadline only bounds a failure; a passing check returns as
 * soon as its event arrives.
 */
const EVENT_DEADLINE_MS = 20_000;

type Change = ReconciledWatchChange<string>;

/** Number of `fs.watch` handles that are open in this process. */
function nativeHandles(): number {
  return process
    .getActiveResourcesInfo()
    .filter((resource) => resource === "FSEventWrap").length;
}

function pause(milliseconds: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, milliseconds));
}

async function waitForChange(
  changes: readonly Change[],
  expected: Pick<Change, "path" | "existence">,
  label: string,
): Promise<void> {
  const deadline = Date.now() + EVENT_DEADLINE_MS;
  while (
    !changes.some(
      (change) =>
        change.path === expected.path &&
        change.existence === expected.existence,
    )
  ) {
    if (Date.now() >= deadline) {
      assert.fail(`${label}: no ${expected.existence} change arrived`);
    }
    await pause(10);
  }
  const change = changes.find(
    (candidate) =>
      candidate.path === expected.path &&
      candidate.existence === expected.existence,
  );
  assert.equal(change?.origin, "native", `${label} comes from a native event`);
}

async function main(): Promise<void> {
  // The slow close was measured only on macOS, and no lane runs on Windows,
  // so only macOS uses recursive handles.
  assert.equal(usesRecursiveWatch("darwin"), true);
  for (const platform of ["win32", "linux", "freebsd", "aix"] as const) {
    assert.equal(usesRecursiveWatch(platform), false, platform);
  }

  const root = realpathSync.native(
    mkdtempSync(path.join(os.tmpdir(), "genes-watch-close-")),
  );
  try {
    const source = path.join(root, "src");
    const moduleFile = (index: number): string =>
      path.join(source, `pkg${String(index).padStart(2, "0")}`, "Module.hx");
    const nestedFile = (index: number): string =>
      path.join(
        source,
        `pkg${String(index).padStart(2, "0")}`,
        "deep",
        "Nested.hx",
      );
    for (let index = 0; index < PACKAGES; index += 1) {
      mkdirSync(path.dirname(nestedFile(index)), { recursive: true });
      writeFileSync(moduleFile(index), "class Module {}\n", "utf8");
      writeFileSync(nestedFile(index), "class Nested {}\n", "utf8");
    }

    const handlesBefore = nativeHandles();
    const changes: Change[] = [];
    const errors: string[] = [];
    const session = watchReconciledInputs<string>({
      inputs: [
        {
          kind: "tree",
          path: source,
          cause: "source",
          // Accept folders too, so that on Linux the event for a new folder
          // adds that folder's own handle before the test writes into it.
          include: () => true,
        },
      ],
      merge: (left) => left,
      onChange: (change) => changes.push(change),
      onError: (error) => errors.push(error.message),
      pollIntervalMs: 600_000,
    });
    const handlesWhileWatching = nativeHandles() - handlesBefore;

    // A real readiness barrier instead of a sleep: FSEvents starts its stream
    // on another thread, so a write made too early can be lost. Edit one file
    // until a native event for it arrives.
    const probe = moduleFile(0);
    const readyDeadline = Date.now() + EVENT_DEADLINE_MS;
    let revision = 0;
    while (
      !changes.some(
        (change) => change.path === probe && change.origin === "native",
      )
    ) {
      if (Date.now() >= readyDeadline) {
        assert.fail("the native watch never reported the probe edit");
      }
      revision += 1;
      writeFileSync(probe, `class Module { /* ${revision} */ }\n`, "utf8");
      await pause(100);
    }

    const edited = nestedFile(7);
    writeFileSync(
      edited,
      "class Nested { static final edited = true; }\n",
      "utf8",
    );
    await waitForChange(
      changes,
      { path: edited, existence: "modified" },
      "an edit in a nested folder",
    );

    const fresh = path.join(source, "fresh");
    mkdirSync(fresh);
    await waitForChange(
      changes,
      { path: fresh, existence: "created" },
      "a new folder",
    );
    const freshFile = path.join(fresh, "Fresh.hx");
    writeFileSync(freshFile, "class Fresh {}\n", "utf8");
    await waitForChange(
      changes,
      { path: freshFile, existence: "created" },
      "a file in the new folder",
    );

    const removed = path.dirname(moduleFile(3));
    rmSync(removed, { recursive: true });
    await waitForChange(
      changes,
      { path: nestedFile(3), existence: "deleted" },
      "a file in a deleted folder",
    );
    await waitForChange(
      changes,
      { path: removed, existence: "deleted" },
      "a deleted folder",
    );

    const renamedFrom = nestedFile(5);
    const renamedTo = path.join(path.dirname(renamedFrom), "Renamed.hx");
    renameSync(renamedFrom, renamedTo);
    await waitForChange(
      changes,
      { path: renamedFrom, existence: "deleted" },
      "the old name of a renamed file",
    );
    await waitForChange(
      changes,
      { path: renamedTo, existence: "created" },
      "the new name of a renamed file",
    );

    const closeStarted = performance.now();
    session.close();
    const closeMs = performance.now() - closeStarted;
    console.log(
      `watch-close:metrics platform=${process.platform} folders=${FOLDERS} ` +
        `nativeHandles=${handlesWhileWatching} closeMs=${closeMs.toFixed(1)}`,
    );
    const nativeRecursive = process.platform === "darwin";
    assert.equal(
      handlesWhileWatching,
      nativeRecursive ? 1 : FOLDERS + 1,
      nativeRecursive
        ? "one recursive handle covers the whole tree"
        : "one handle per folder, including the tree root",
    );
    assert.ok(
      closeMs < CLOSE_BOUND_MS,
      `closing a watch over ${FOLDERS} folders took ${closeMs.toFixed(0)} ms ` +
        `with ${handlesWhileWatching} native handles`,
    );
    // A closed handle leaves the active list after its close callback, which
    // libuv runs later in the same loop turn.
    const releaseDeadline = Date.now() + 1_000;
    while (nativeHandles() !== handlesBefore && Date.now() < releaseDeadline) {
      await pause(1);
    }
    assert.equal(nativeHandles(), handlesBefore, "close releases every handle");

    // Inputs that a recursive root already covers share its handle.
    const covered = watchReconciledInputs<string>({
      inputs: [
        { kind: "tree", path: source, cause: "source", include: () => true },
        {
          kind: "tree",
          path: path.dirname(nestedFile(1)),
          cause: "nested",
          include: () => true,
        },
        { kind: "exact", path: moduleFile(2), cause: "exact" },
      ],
      merge: (left) => left,
      onChange: () => {},
      onError: (error) => errors.push(error.message),
      pollIntervalMs: 600_000,
    });
    const coveredHandles = nativeHandles() - handlesBefore;
    covered.close();
    // Without recursive handles: the root and its folders. The test removed
    // one package (two folders) and added `fresh` since the first watch.
    assert.equal(
      coveredHandles,
      nativeRecursive ? 1 : FOLDERS,
      "covered inputs add no native handle",
    );

    // Only a recursive handle reports events below an ignored folder; they
    // must not cost a reconciliation.
    const ignoring: WatchInput<string> = {
      kind: "tree",
      path: source,
      cause: "source",
      include: () => true,
      ignore: (relative) => relative === "out",
    };
    const output = path.join(source, "out");
    assert.equal(isRelevant([ignoring], output), false);
    assert.equal(
      isRelevant([ignoring], path.join(output, "deep", "Gen.hx")),
      false,
      "a file below an ignored folder is not relevant",
    );
    assert.equal(isRelevant([ignoring], path.join(source, "outer", "A.hx")), true);
    assert.equal(isRelevant([ignoring], nestedFile(9)), true);
    const kept = path.join(output, "keep.json");
    assert.equal(
      isRelevant([ignoring, { kind: "exact", path: kept, cause: "" }], kept),
      true,
      "an exact input inside an ignored folder stays relevant",
    );
    assert.deepEqual(errors, []);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
  console.log("genes tooling watch close: ok");
}

await main();
