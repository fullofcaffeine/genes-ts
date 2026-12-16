/**
 * Stops one Haxe process when the host process that started it dies.
 *
 * Why: `launchHaxe` starts a trusted helper that replaces itself with Haxe
 * (`execve`), so the host's child process is Haxe itself. A host that ends
 * normally stops its Haxe processes. A host that gets SIGKILL alone runs no
 * cleanup code. Its Haxe processes then keep running as children of the
 * init process until their current request ends, which can take minutes.
 * A busy compiler server also keeps its lease, so the next session cannot
 * start its own server until the old one exits.
 *
 * What: the helper starts this watchdog just before it becomes Haxe. The
 * watchdog's standard input is the lifeline: one end of a socket pair
 * whose other end only the host holds. The system closes the host's end
 * when the host exits for any reason, SIGKILL included. The watchdog then
 * reads the end of its input, with no polling, stops Haxe with SIGKILL and
 * exits. The host releases its end when Haxe exits, so the watchdog never
 * outlives the Haxe process that it watches.
 *
 * Which process it stops: the watchdog is a child of the helper, so its
 * parent is Haxe after the replacement. It signals `target` only while
 * `process.ppid` still equals `target`. When Haxe exits, the system gives
 * the watchdog another parent at once, so the test fails after Haxe exited
 * and the watchdog does not signal a process that took the old number.
 * (Between the test and the signal, Haxe would have to exit, be collected
 * and have its number used again; that needs a full cycle of process
 * numbers within microseconds.)
 *
 * Arguments: the process ID of the helper, which becomes Haxe.
 *
 * See `launchHaxe` in `haxe-launch.ts` and the host-death test in
 * `session-host-death-test.ts`.
 */
const target = Number(process.argv[2]);
let stopped = false;

function hostGone(): void {
  if (stopped) return;
  stopped = true;
  if (Number.isSafeInteger(target) && target > 1 && process.ppid === target) {
    try {
      process.kill(target, "SIGKILL");
    } catch {
      // Haxe exited between the parent test and the signal.
    }
  }
  process.exit(0);
}

// The host never writes to the lifeline; drop any byte so input keeps flowing.
process.stdin.on("data", () => {});
process.stdin.once("end", hostGone);
process.stdin.once("close", hostGone);
process.stdin.once("error", hostGone);
