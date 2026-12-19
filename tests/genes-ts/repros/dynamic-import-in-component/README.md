# A dynamic import in a React component or hook

`Genes.dynamicImport` loads a Haxe module only when the code needs it:

```haxe
@:genes.reactComponent
public static function Shouter(props: {text: String}): Element {
  final result = useState(props.text);
  function load(): Void {
    Genes.dynamicImport(Words -> {
      result.set(Words.shout(props.text));
    });
  }
  return <button onClick={_ -> load()}>{result.value}</button>;
}
```

Genes prints a component, a hook and a function with `@:genes.moduleFunction` as
a function of the module and not as a class method. Such a function must not
depend on its class, so Genes refuses JavaScript text (`js.Syntax`) that it
cannot check.

`Genes.dynamicImport` writes one such line itself, to read the class from the
loaded module. Genes refused its own line, so the component above did not
compile:

```
GENES-MODULE-FUNCTION-LEXICAL-010: Shouter cannot move to module scope because
its body contains opaque js.Syntax target code
```

Now Genes accepts exactly that line. It reads only the argument of the callback
that Genes made:

```ts
import("./lazy/Words.js").then(function (module: unknown) {
  var Words = (module as typeof import("./lazy/Words.js")).Words;
  result[1](Words.shout(props.text));
});
```

`js.Syntax` that you write yourself in the callback is still refused. The test
`yarn test:module-functions` checks that.

Run `node tests/genes-ts/repros/dynamic-import-in-component/check.mjs` with the
repository Haxe toolchain on `PATH`. The main TypeScript acceptance harness also
runs this fixture. It checks the output with each supported TypeScript version,
the source positions, and that both outputs load the modules.
