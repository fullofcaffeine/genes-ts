# `haxe.ds.ReadOnlyArray<T>` as a read-only TypeScript array

Haxe has a list type that its users can read but not change:

```haxe
typedef Holder = {
  final items: ReadOnlyArray<String>;
  final nested: ReadOnlyArray<ReadOnlyArray<Int>>;
}

static function first(values: ReadOnlyArray<String>): String
  return values[0];
```

Genes printed this type as an ordinary, writable array:

```ts
export type Holder = {
  items: string[],
  nested: number[][]
}
static first(values: string[]): string
```

That was wrong in both directions. TypeScript code could write
`holder.items.push("x")`, which the Haxe author had ruled out. And it could not
pass a `readonly string[]` to `first`, although `first` only reads the list.

Now both the TypeScript output and the classic `.d.ts` files keep the promise:

```ts
export type Holder = {
  items: readonly string[],
  nested: readonly (readonly number[])[]
}
static first(values: readonly string[]): string
```

An ordinary `Array<T>` is still `T[]`. Classic JavaScript does not change.

## Assertions inside generated code

Haxe inlines loops and methods of `ReadOnlyArray` onto the plain `Array` that it
wraps. TypeScript does not convert `readonly T[]` to `T[]` by itself, so the
generated code states that step:

```ts
const _g1: number[] = (values as number[]);
```

The assertion has no effect at runtime: there is no copy and no helper call.
Genes prints it only for a cast that Haxe already has in its typed program. A
cast that the author writes, such as `(cast values : Array<String>).push("x")`,
keeps its assertion too. Reads that `readonly T[]` also offers, such as
`values.length` and `values.join(",")`, print without one.

TypeScript accepts a direct assertion from a list to the same list with fewer
read-only levels. It can reject one between two object types, function types or
maps, or from a type parameter such as `T:ReadOnlyArray<Int>`. The output then
goes through `unknown`, which TypeScript always accepts:

```ts
return (page as unknown as WritablePage);
```

Three kinds of conversion print no assertion, so TypeScript reports an error:

- `untyped values`, because Haxe leaves no cast there. Write `cast values`.
- A cast from a class instance to an object type, when the class has a read-only
  list and the object type has a writable one. Copy the list instead.
- A cast to a `Map` that is used at once, as in
  `(cast lists : Map<String, Array<String>>).get("a")` or in the head of a `for`
  loop. Store the result of the cast in a local variable first. genes-ia98 is the
  task for this one.

## What the fixture checks

`check.mjs` checks the exact types in both outputs, the assertions, and the
import of an element type that only an assertion names. Then it type-checks the
generated TypeScript on all three TypeScript lanes. `consumer.ts` is checked
twice, against the TypeScript output and against the classic declarations. It
proves that a read-only list is accepted as an argument, and that every write
to one is rejected. Last, the same runtime test runs both outputs, mostly with
frozen arrays.

Run `node tests/genes-ts/repros/read-only-arrays/check.mjs` with the repository
Haxe toolchain on `PATH`. `yarn test:genes-ts` also runs it.

Not covered: `genes.ts.Json` still does not accept a `ReadOnlyArray` as a JSON
array, as before.
