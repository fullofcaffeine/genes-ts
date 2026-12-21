# Writing a value that can be null into a marked optional field

`@:ts.optional` on an optional field says that the field can be left out, and
that its TypeScript type has `undefined` and not `null`:

```haxe
typedef Options = {
  @:ts.optional @:optional var color: String;   // color?: string | undefined
}
```

In an object literal Genes already printed `undefined` in place of `null`. An
assignment did not do this, so strict TypeScript rejected it, and the field held
a real `null`:

```haxe
options.color = name;      // name: Null<String>
```

```ts
options.color = name;
// error TS2322: Type 'string | null' is not assignable to type 'string | undefined'.
```

An assignment now follows the rule of an object literal:

```ts
options.color = (name ?? undefined);
```

A value that cannot be null stays as it is, also after a check such as
`if (name != null) options.color = name`. So does a field without
`@:ts.optional`, because its TypeScript type has `null`.

An assignment whose result is used, such as `return options.color = name`, does
not change. In TypeScript the result is the assigned value, so `undefined` would
reach Haxe code that expects `null`. TypeScript still rejects the null for the
field. When `name` is `Dynamic`, TypeScript cannot see the null, and the field
stores it. Write the field first and then use `name`. TypeScript 6 also rejects
`(options.color = (name ?? undefined)) ?? null`.
A chain such as `options.color = other.color = name` works when both fields are
marked.

Run `node tests/genes-ts/repros/optional-field-write/check.mjs` with the
repository Haxe toolchain on `PATH`. The main TypeScript acceptance harness
also runs this fixture. It checks the output with each supported TypeScript
version and reads the stored values at runtime.
