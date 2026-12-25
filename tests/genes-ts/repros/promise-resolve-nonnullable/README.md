# Preserve non-nullable values through `Promise.resolve`

Haxe's `js.lib.Promise.resolve` declares `@:overload(function<T>(?value:T):Promise<T>)`.
Because `?value` is optional, Haxe types the argument slot as `Null<T>` and wraps
non-null values in an erased cast to `Null<T>`.

Previously, emitting `Register.unsafeCast<T | null>(value)` caused strict
TypeScript to infer `Promise<T | null>` and reject non-null `Promise<T>`
destinations with `TS2322`. Likewise, widening a value into `Promise<Unknown>`
(for example `Promise.resolve(Unknown.fromBoundary(reply))`) emitted
`Register.unsafeCast<unknown>(reply)`; Genes now elides the cast and emits
`Promise.resolve<unknown>(reply)` (or plain `Promise.resolve(raw)` when `raw`
is already `unknown`), keeping the exact `Promise<unknown>` type even inside
uncontextualized generic call sites.

Run `node tests/genes-ts/repros/promise-resolve-nonnullable/check.mjs` with the
repository's pinned Node toolchain to verify strict `NodeNext` and
`ESNext`/`Bundler` TypeScript compilation, `-D genes.ts.dynamic_unknown`,
negative consumer checks, and both TypeScript and classic JS runtime semantics.
