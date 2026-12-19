# A nullable value for a type parameter with a constraint

Haxe accepts a nullable value for a type parameter that has a constraint:

```haxe
static function keep<T: Named>(value: T): T
  return value;

keep(props.named); // the field is optional
```

Haxe gives `T` the type `Null<Named>` in this call. Genes compared the value
with that type, found no difference and wrote nothing. TypeScript compares the
value with the constraint, so strict TypeScript rejected the output:

```ts
static keep<T extends Named>(value: T): T

keep((props.named ?? null));
// error TS2345: Argument of type 'Named | null' is not assignable to parameter of type 'Named'
```

Genes now also looks at the parameter as it is written. When its constraint does
not accept `null`, the argument gets the same assertion as for a parameter of
the type `Named`:

```ts
keep(Register.unsafeCast<Named>((props.named ?? null)));
```

The assertion changes nothing at runtime. It is also there for `...values: T`
and for a constructor. For a generic type that contains `T`, such as `Array<T>`,
the complete value gets one assertion, and a null inside it stays.

There is no assertion for a type parameter without a constraint, for a constraint
such as `T: Null<Named>`, and for a value that a condition has already checked.

Strict TypeScript still rejects a nullable value for a generic function that is
declared inside another function, because Haxe does not keep its written type.

Run `node tests/genes-ts/repros/nullable-type-parameter/check.mjs` with the
repository Haxe toolchain on `PATH`. The main TypeScript acceptance harness
also runs this fixture. It checks the output with each supported TypeScript
version and compares the results of both runtimes.
