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

Genes now takes the name from the value of the local: `const tmp: Style | null`.
The same holds for a local without a written type, such as
`final style = props.style ?? {}`.

Some locals still print the fields, because the name would be wrong:

- a local that is written again, because Haxe checks the later values only
  against the fields;
- a local that can hold values of two different types;
- a local that can hold an object literal in which a value can be `null`;
- a local for which the source writes out a structure with other fields.

A typedef without `@:ts.type` is printed as before.

Run `node tests/genes-ts/repros/coalesced-named-structure/check.mjs` with the
repository Haxe toolchain on `PATH`. The main TypeScript acceptance harness
also runs this fixture. It checks the output with each supported TypeScript
version and compares the results of both runtimes.
