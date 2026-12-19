# A branch that can be null in a condition that cannot

Haxe accepts a nullable value where a plain value is expected. Genes then
states the difference for TypeScript with `Register.unsafeCast<T>(value)`, which
returns the same value. It did not do this for one branch of a condition:

```haxe
twice(use ? props.count : 1);             // props.count is optional
describe(props.first ?? props.second);    // both styles are optional
```

Haxe gives the first condition the type `Int`, the type of its destination. In
the second one it drops `Null`, because both values are structures. So Genes
compared two equal types, and strict TypeScript rejected the output:

```ts
twice((use) ? (props.count ?? null) : 1);
// error TS2345: Argument of type 'number | null' is not assignable to 'number'
```

Genes now puts the assertion on the branch that can be null:

```ts
twice((use) ? Register.unsafeCast<number>((props.count ?? null)) : 1);
```

The assertion changes nothing at runtime: a branch that is null still gives
`null`, as in the JavaScript output of Haxe.

A branch gets no assertion when the destination accepts `null`, when the
condition has already excluded `null`, or when its type is `Dynamic`.

For `??` on two structures in a place without a written type, such as
`{style: props.first ?? props.second}`, the assertion is always there. It is
then not always necessary, but it does no harm.

These forms are still rejected by strict TypeScript. They are not about one
branch:

- a local without a written type that holds a structure or null, such as
  `final style = use ? props.first : {}`, as an argument for `Style`;
- an array element that can be null, such as `[props.label]` or
  `[props.label ?? props.otherLabel]` for `Array<Label>`;
- arithmetic on a nullable number, such as `1 + (use ? props.count : 2)`;
- `Null` inside a type argument, such as `Array<Null<Int>>` for `Array<Int>`.

Run `node tests/genes-ts/repros/nullable-condition-branch/check.mjs` with the
repository Haxe toolchain on `PATH`. The main TypeScript acceptance harness
also runs this fixture. It checks the output with each supported TypeScript
version and compares the results of both runtimes.
