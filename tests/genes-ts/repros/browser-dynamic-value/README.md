# A browser value that Haxe types as `Dynamic`

Haxe's browser externs say `Dynamic` for some methods and fields, such as
`canvas.getContext` and `reader.result`. Haxe then accepts the value wherever a
type is expected:

```haxe
canvas.getContext2d().fillRect(0, 0, 1, 1);
final text: String = reader.result;
```

TypeScript has its own types for them: `RenderingContext | null` and
`string | ArrayBuffer | null`. So strict TypeScript rejected the output, and no
Haxe code for a canvas passed:

```ts
canvas.getContext("2d", null).fillRect(0, 0, 1, 1);
// error TS2531: Object is possibly 'null'.
// error TS2339: Property 'fillRect' does not exist on type 'RenderingContext'.
```

Genes now states the type that Haxe has given the value:

```ts
Register.unsafeCast<CanvasRenderingContext2D>(canvas.getContext("2d", null)).fillRect(0, 0, 1, 1);
const text: string = Register.unsafeCast<string>(reader.result);
```

`unsafeCast` returns the same value and checks nothing, as in Haxe. The type
comes from the cast around the value, or from the local, the parameter or the
result that receives it.

These forms stay as they are:

- A value that stays `Dynamic`. A member of it, as in
  `canvas.getContext("2d").fillRect(...)` without a type, is still rejected:
  give the value a type.
- A value that is only compared, as in `canvas.getContext("2d") == null`.
- A value in arithmetic, in `>` or `<`, as an array index, or spread into
  arguments, as in `reader.result * 2`. Strict TypeScript rejects these: store
  the value in a typed local first.
- `Dynamic` results outside `js.html`. TypeScript also knows most results of
  `js.lib` only as `any`.

A field with several Haxe types, such as `context.fillStyle`, is another case:
its type is `EitherType`, not `Dynamic`.

Run `node tests/genes-ts/repros/browser-dynamic-value/check.mjs` with the
repository Haxe toolchain on `PATH`. The main TypeScript acceptance harness
also runs this fixture. It checks the output with each supported TypeScript
version and compares the results of both runtimes.
