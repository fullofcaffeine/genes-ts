# Null for a class that the module uses in no other place

Haxe accepts `null` for a parameter of a class type:

```haxe
Use.describe(null); // describe takes a Label
```

Genes prints the type, so that strict TypeScript accepts the value:

```ts
Use.describe(Register.unsafeCast<Label>(null));
```

This needs an import of `Label`. Genes did not plan one, so the build stopped
when the module used `Label` in no other place:

```
GENES-IMPORT-BINDING-MISSING-001: no projected import exists for class:lib.Types.Label while emitting Argument
```

Genes now plans the import for each `null` that prints a type. A comparison such
as `label == null`, `Promise.resolve(null)` and a parameter that accepts `null`
print a plain `null`, so they add no import. The new imports are planned last, so
the names of the imports that a module already had do not change.

Run `node tests/genes-ts/repros/null-value-import/check.mjs` with the repository
Haxe toolchain on `PATH`. The main TypeScript acceptance harness also runs this
fixture. It checks the output with each supported TypeScript version and
compares the results of both runtimes.
