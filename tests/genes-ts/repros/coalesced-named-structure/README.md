# A type name that survives `??`

A Haxe typedef can stand for a TypeScript type with its own name:

```haxe
@:ts.type("import('react').CSSProperties")
typedef Style = {@:optional final color:String; /* ... */}

static function card(props:Props)
  return describe(props.style ?? {});
```

For `??` Haxe makes a temporary local. It gives that local the fields of
`Style`, but not its name. Genes printed the fields, so strict TypeScript
rejected the output:

```ts
const tmp: {color?: string | null, /* ... */} | null = (props.style ?? null);
// error TS2322: Type 'Style | null' is not assignable to type '{ color?: ... }'
```

Genes now looks at every value that is written to a local. When all of them
have the name, the local gets it: `const tmp: Style | null`. This also holds for
a local without a written type, such as `final style = props.style ?? {}`, and
when a closure reads that local. `null` and an object literal fit any name.

A local still prints the fields when the name could be wrong:

- one of its values has another type, or has the same fields without the name;
- one of its values is an object literal in which a value can be `null`;
- the source writes out a structure with other field names;
- two locals get their values from each other.

With the name, TypeScript checks the local against the real type. It can
therefore report a value that Haxe accepts, as it does for a local with a
written type. Examples are `style.color = null` when the host type does not
allow `null`, and a literal `{width: 4}` when the host type allows only `1 | 2`.
The same holds for a value that raw code writes, such as
`js.Syntax.code("{0} = {1}", style, other)`: Genes does not read raw code.

A typedef without `@:ts.type` is printed as before.

Run `node tests/genes-ts/repros/coalesced-named-structure/check.mjs` with the
repository Haxe toolchain on `PATH`. The main TypeScript acceptance harness
also runs this fixture. It checks the output with each supported TypeScript
version and compares the results of both runtimes.
