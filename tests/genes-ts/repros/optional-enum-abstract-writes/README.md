# Present enum-abstract values written into `@:ts.optional` fields

`@:ts.optional` makes an optional Haxe field a TypeScript optional property.
The property accepts the value or `undefined`, but not `null`:

```haxe
enum abstract Kind(String) to String {
  final Auto = "auto";
  final Full = "full";
}

typedef Options = {
  @:ts.optional @:optional var kind: Kind;
}

static function fromParameter(kind: Kind): Options
  return {kind: kind};
```

```ts
export type Options = {
  kind?: ("auto" | "full") | undefined
}
```

Haxe types the optional field as `Null<Kind>`. Genes used that type for the
small assertion it adds when it writes an enum-abstract value. So it emitted
`return {"kind": (kind as "auto" | "full" | null)};`, and strict TypeScript
rejected the write:

```text
error TS2322: Type '"auto" | "full" | null' is not assignable to type '"auto" | "full" | undefined'.
```

Now a present value written into a `@:ts.optional` field uses the field's
TypeScript value type, without Haxe's `null`. The value above is written as
`return {"kind": kind};`. A value whose TypeScript type is broader still gets
an assertion, to `"auto" | "full"`. The fix changes only types; the runtime
values are the same.

The fixture covers an object literal, an object literal passed as an
argument, a nested object literal, a direct assignment, a local that Haxe
creates when it unrolls a loop, an enum abstract whose union is pinned with
`@:ts.type`, and a parameter that TypeScript sees as `string`. Two controls
must not change: a nullable value is still written as `(kind ?? undefined)`,
and an ordinary Haxe optional field keeps its `"auto" | "full" | null`
contract.

`check.mjs` checks the exact generated writes. It type-checks the output and
an independent consumer (`consumer.ts`) with `strict` and
`exactOptionalPropertyTypes` on all three TypeScript lanes. The consumer also
proves that the generated type still rejects `null` and text outside the
domain. Then it runs both the TypeScript and the classic JavaScript output.

Run `node tests/genes-ts/repros/optional-enum-abstract-writes/check.mjs` with
the repository Haxe toolchain on `PATH`. `yarn test:genes-ts` also runs it.

Not covered: a nullable value written with `=` to a `@:ts.optional` field
(`options.kind = maybeKind`) is not converted to `undefined`. Object literals
convert it; assignments do not. That is a separate gap and applies to every
value type, not only enum abstracts.
