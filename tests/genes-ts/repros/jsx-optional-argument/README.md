# An optional field as an argument inside a JSX value

A field that is not in an object has the value `undefined` in JavaScript, but
Haxe expects `null`. So Genes prints `props.count ?? null` for an optional field.

A JSX attribute is an exception. React can tell `undefined` from `null`, so
`size={props.count}` keeps the value as it is. Genes also applied this exception
to everything inside the attribute:

```haxe
<Badge label={text(props.count)} />  // text takes a Null<Int>
```

```ts
<Badge label={text(props.count)} />
// error TS2345: Argument of type 'number | null | undefined' is not assignable to 'number | null'
```

Here the field is an argument of a Haxe function and not the value of the
attribute. The exception now ends at a call, a constructor and a function, so an
event handler follows the usual rules too:

```ts
<Badge label={text((props.count ?? null))} />
```

An array element and a field of an object are separate values too. The type that
the attribute expects is not known when Genes prints them, so the type of the
field decides. In TypeScript, an ordinary optional field is `number | null`, and
it gives `null`. A field with `@:ts.optional` is never `null`, and it stays
`undefined`, so `style={{color: props.color}}` still works with such a field. A
field of a type with its own TypeScript text, such as `@:ts.type("CSSProperties")`,
has the type of the host, and it stays `undefined` too:

```ts
<Parts items={[(props.count ?? null)]} size={{"width": props.exact}} />
```

The same exception is there for a value that Genes prints with `!` before a
field, as in `new Holder(props.holder).next.text()`. It now also ends at the
arguments, and at an array or object literal.

Run `node tests/genes-ts/repros/jsx-optional-argument/check.mjs` with the
repository Haxe toolchain on `PATH`. The main TypeScript acceptance harness also
runs this fixture. It checks the output with each supported TypeScript version
and compares what both outputs render.
