# An array element or a rest argument that can be null

Haxe accepts a nullable value in an array for plain values. Genes states such a
difference for TypeScript with `Register.unsafeCast<T>(value)`, which returns
the same value. It did this for an argument, a return value, an initializer and
an assignment, but not for an array element:

```haxe
static function labels(props: Props): Array<Label>
  return [props.label]; // the field is optional
```

Strict TypeScript rejected the output:

```ts
return [(props.label ?? null)];
// error TS2322: Type 'Label | null' is not assignable to type 'Label'
```

A value for a rest parameter (`...values: Int`) had the same problem, because
Genes compared it with the type of the complete list.

Genes now puts the assertion on the element or the argument:

```ts
return [Register.unsafeCast<Label>((props.label ?? null))];
```

The assertion changes nothing at runtime: the array holds `null` when the value
is null, as in the JavaScript output of Haxe. This also holds for a written
`null`, as in `[label, null]` for `Array<Label>`: Haxe accepts it, so TypeScript
does not report it any more.

An element gets no assertion when the array is for nullable values, when a
condition has already excluded `null`, or when its type is `Dynamic`. When the
element is a condition, only one of them gets the assertion: the element or the
branch that can be null.

Two forms are still rejected by strict TypeScript. A nullable value for an array
of `EitherType` fails as it does outside an array. A list that can be null in
`count(...props.list)` fails at runtime too, so Genes does not hide it.

Run `node tests/genes-ts/repros/nullable-array-element/check.mjs` with the
repository Haxe toolchain on `PATH`. The main TypeScript acceptance harness
also runs this fixture. It checks the output with each supported TypeScript
version and compares the results of both runtimes.
