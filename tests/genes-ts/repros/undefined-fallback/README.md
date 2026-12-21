# A nullable value in a field with `@:ts.optional`

In TypeScript, a field with `@:ts.optional` is `undefined` when it is missing,
and never `null`. So Genes writes `?? undefined` when an object literal gives it
a value that can be null:

```haxe
final css: Css = {color: active ? props.name : null};
```

Genes wrote it once, at the end:

```ts
{"color": ((active) ? (props.name ?? null) : null ?? undefined)}
```

`??` binds tighter than `?:`, so this covers only the last branch. A missing name
was stored as `null`. Also, TypeScript 6 and later rejects `null ?? undefined`
and `(props.name ?? null) ?? undefined` with TS2871, because the left side is
always nullish. `{color: null}` and `{color: props.name}` failed for this reason.

Now each branch gets its own fallback, and a missing field or array element gives
`undefined` at once:

```ts
{"color": ((active) ? (props.name ?? undefined) : undefined)}
```

One form is still rejected: `{color: last = props.name}`, where `last` is an
ordinary variable. TypeScript looks through the assignment and reports TS2871.
The stored values are right.

A template such as `js.Syntax.code("{0} || {1}", a, b)` now gets parentheses.
Without them, `a || b ?? undefined` is a syntax error in JavaScript.

Run `node tests/genes-ts/repros/undefined-fallback/check.mjs` with the repository
Haxe toolchain on `PATH`. The main TypeScript acceptance harness also runs this
fixture. It checks the output with each supported TypeScript version and compares
the values in both outputs.
