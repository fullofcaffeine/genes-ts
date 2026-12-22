# Owned Haxe wait-server conformance v1

This corpus defines the framework-neutral lifecycle for a project-local Haxe
`--wait` process. It covers compatible reuse, direct fallback, exact leases,
unexpected exits, and bounded owned-process shutdown.

Hosts supply project and compatibility identities, Haxe start/probe/compile
operations, process-liveness evidence, events, and diagnostic presentation.
The shared runtime does not own application services or framework policy.

Two transports share this lifecycle:

- `loopback` (the default): the runtime reserves a loopback port for
  `haxe --wait 127.0.0.1:PORT`, and the lease
  (`genes.tooling.haxe-wait-server-lease.v1`) records `host` and `port`.
- `stdio`: the host starts `haxe --wait stdio` and talks to it on the
  process's standard streams. The runtime reserves no port, passes the fixed
  endpoint `{"transport":"stdio","argument":"stdio"}` to `start`, `probe` and
  `compileConnected`, and writes a lease without an address
  (`genes.tooling.haxe-wait-server-lease.stdio.v1`). Stale and live leases of
  either schema are claimed or respected by the same rules. The development
  session uses this transport.

The vector `stdio-transport-addressless-lease` names that contract; the
executable checks are in `tooling/src/haxe-server-test.ts`.

For most vectors, `expected` names the result of the compile request:
`connected`, `direct` or `failure`. The value `stopped` names the state of the
processes instead.

The vector `host-death-stops-processes` covers a host that gets `SIGKILL` and
runs no cleanup code. Its expected result is `stopped`: the server and a cold
build both end within five seconds. The development session meets it, because
it starts Haxe with a lifeline to the host. The wait-server runtime alone does
not: there the host supplies `start`, so a host with its own `start` must tie
the process to its own lifetime. The vector applies to POSIX systems only; on
Windows a busy process can run until its request ends. The executable check is
`tooling/src/session-host-death-test.ts`.
