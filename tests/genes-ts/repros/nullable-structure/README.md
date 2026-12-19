# A structure or a number that can be null

Haxe accepts a nullable value where a plain value is expected. Genes states the
difference for TypeScript. It did this only when both sides had the same named
type. It did not do it for a structure without a name, or for an `Int` where a
`Float` is expected:

```haxe
static function color(value: {@:optional final color: String;}): String ...

color(props.plain); // the field is optional, its type is a typedef
half(props.count);  // the field is an optional Int, half takes a Float
```

Strict TypeScript rejected the output:

```ts
color((props.plain ?? null));
// error TS2345: Argument of type 'Plain | null' is not assignable to '{ color?: string | null; }'
```

Genes now writes `!` after the value, which tells TypeScript that the value is
not null:

```ts
color(((props.plain ?? null))!);
```

The `!` changes nothing at runtime. It removes only the null, so TypeScript
still compares the two types and reports any other difference. The folder
`src-rejected` has such values: a structure whose TypeScript type allows fewer
numbers, and a string that a `cast` passes as a number.

A field of an object literal already had this `!`, but not when the field is a
`Float` and the value an optional `Int`.

A value gets no assertion when it cannot be null, when a condition has already
excluded `null`, when the destination accepts `null`, or when its type is
`Dynamic`.

A nullable value still fails for a type parameter with a constraint, such as
`T: Float`. Other types that differ also keep their error, for example
`Null<Int>` for `EitherType<Int, String>`. TypeScript can accept null for such a
type although the Haxe type does not say so, as it does for a React node.

Run `node tests/genes-ts/repros/nullable-structure/check.mjs` with the
repository Haxe toolchain on `PATH`. The main TypeScript acceptance harness
also runs this fixture. It checks the output with each supported TypeScript
version and compares the results of both runtimes.
