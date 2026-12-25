# Native async/await from Haxe

genes-ts provides a typed Haxe authoring layer that emits native JavaScript or
TypeScript `async`/`await`. It is shared by both Genes implementation profiles:

| Profile | Status |
| --- | --- |
| Classic Genes ESM JavaScript | Supported |
| genes-ts TypeScript (`-D genes.ts`) | Supported |
| Stock Haxe JS, anonymous async function | Supported through explicit syntax lowering |
| Stock Haxe JS, named async method | Explicit compile-time capability error |

This distinction follows the generated mechanism. With Genes active, an exact
compiler-owned typed call carries each anonymous function to a request-local
plan. The plan authorizes native `async` only for that function occurrence.
Stock Haxe cannot consume this plan, so the macro uses its established explicit
`async function` syntax fallback there. A named method uses a private semantic
fact consumed by the Genes printers. Haxe 4 does not understand that fact, so
accepting the named form under stock Haxe would produce invalid JavaScript.
The helper reports `GENES-ASYNC-TARGET-001` before it replaces existing output.

When a build uses `-lib genes-ts`, `extraParams.hxml` installs the build macro
and Genes generator. No additional setup is normally required.

## Basic use

Mark the function `@:async`, import the typed `await` macro, and give the
function an explicit return type:

```haxe
import genes.js.Async.await;
import js.lib.Promise;

class Example {
  @:async
  public function plusOne(value:Int):Promise<Int> {
    final resolved = await(Promise.resolve(value));
    return resolved + 1;
  }
}
```

Both Genes profiles emit the same native control flow:

```ts
async plusOne(value: number): Promise<number> {
  const resolved = await Promise.resolve(value);
  return resolved + 1;
}
```

`@:await expression` is optional syntax over the same typed lowering:

```haxe
final resolved = @:await Promise.resolve(value);
```

Use `@:await expr`, `@:await (expr)` with a space, or `await(expr)`. Do not
write `@:await(expr)`: Haxe parses that spelling as metadata arguments rather
than as the expression being awaited.

## Functions and return types

Named methods and anonymous functions are supported, including nested async
functions:

```haxe
final increment = @:async function(value:Int):Promise<Int> {
  return await(Promise.resolve(value)) + 1;
};
```

Every `@:async` function must declare its return type. An existing
`Promise<T>` remains `Promise<T>`; a declared `T` is lifted to `Promise<T>` by
the build macro. Declaring the Promise explicitly is recommended because it
makes the calling contract clear in Haxe as well as in generated TypeScript.

Haxe types an async body as returning `Promise<T>`, but native JavaScript
returns `T` from that body. With Genes active, the macro puts one exact hidden
call around each source return. A module-local plan accepts that call only in
its owning native async function. Nested synchronous functions do not inherit
that permission. The printers erase the hidden call and keep the source value,
evaluation count, and authored casts unchanged. Copied method names, raw
`async {0}` strings, and source positions do not create this authority.

When `await(...)` or `@:await` sits inside a typed return, local, or call
argument, the macro preserves that surrounding expected type across the awaited
`Promise<T>` when unconstrained typing diverges (such as an overloaded extern
callback or `Promise.resolve(...)` returning an object literal for a
`final`-field record typedef, or an empty array literal). Unrelated field types
and missing fields are still rejected during Haxe typing.

For `Promise<Void>`, an awaited expression should be used for its side effect.
The macro adds the compile-only fallthrough bridge needed by Haxe, while both
Genes printers emit ordinary native async completion. The implementation uses
one narrow `js.Syntax` typing boundary because Haxe cannot check a dynamic
syntax expression to `Void`; that boundary is contained in the macro and does
not emit `any` or `unknown` into user modules.

If a library exposes another Promise abstraction, convert it to
`js.lib.Promise<T>` before awaiting it. For example, use `toJsPromise()` for a
`tink.core.Promise<T>` when that adapter is available.

## An awaited value as an operand

In JavaScript, a member read (`.name`), an index read (`[index]`), and a call
bind more tightly than `await`. Both Genes profiles put parentheses around
the awaited value before these operations. In this example, `Decision`
declares `Allowed` first and `Denied` second.

```haxe
switch await(loadDecision()) {
  case Allowed: grant();
  case Denied: return deny();
}
final size = await(loadNames()).length;
final result = await(loadHandler())(41);
```

```ts
switch ((await Main.loadDecision())._hx_index) {
  case 0:
    Main.grant();
    break;
  case 1:
    return Main.deny();
}
const size = (await Main.loadNames()).length;
const result = (await Main.loadHandler())(41);
```

A `switch` on an enum whose cases have no arguments reads `_hx_index`
directly from the switched value, and `value.match(Constructor)` does the
same. Without the parentheses, the index would come from the Promise, no case
would match, and the code after the `switch` would run as if no case applied.
The same grouping applies when calling an extern `@:selfCall` method on an
awaited or nullable receiver: both profiles emit `(await loadHandler())(41)`
(and TypeScript emits `(handler!)(41)` or `((await loadNullable())!)(41)`
without printing the erased method name).
Binary and conditional operators bind less tightly than `await`, so
`await(a) + 1` keeps its meaning without them.

## Lexical and target validation

An await belongs to the innermost function that contains it. A normal nested
function does not inherit permission from an async parent:

```haxe
@:async
function outer():Promise<Int> {
  final synchronous = function():Int {
    return await(Promise.resolve(1)); // GENES-ASYNC-CONTEXT-001
  };
  return synchronous();
}
```

The build macro records immutable, compiler-only source ranges for named and
anonymous functions. When the `await(...)` macro is typed later, it selects the
smallest containing range. This preserves nested-function ownership without a
process-global registry that could leak across compile-server runs. Parameter
default expressions are also outside the async body contract.

Stable diagnostics cover the first supported boundary:

- `GENES-ASYNC-TARGET-001`: a named async method lacks the active Genes JS
  generator, or the target is not JS;
- `GENES-ASYNC-CONTEXT-001`: `await(...)` or `@:await` is outside its enclosing
  async function, including inside a normal nested function;
- `GENES-ASYNC-CONSTRUCTOR-001`: a constructor is marked async;
- `GENES-ASYNC-RETURN-001`: an async function omits its return type;
- `GENES-ASYNC-AUTHORING-001`: `@:async` is attached to a non-function
  expression.

These errors happen during typing. Compiler output is therefore not opened or
replaced for an invalid async program.

## Editor requests

The build macro changes each field in place; it never replaces a field with a
new one. So each field keeps the position of its name. A warm Haxe compiler
server (`haxe --wait`, which editors use) needs that position to answer a
request in a module that it has already typed. Hover and go-to-definition
therefore work on a warm server inside `@:async` methods and inside fields
that hold a function, the same as in a cold compile.

## Evidence boundary

`yarn test:async-await:evidence` generates classic JavaScript, TypeScript,
and TSX from one Haxe source. It checks TypeScript and TSX with TypeScript
5, 6, and 7. It runs the classic JavaScript and the JavaScript compiled from
TypeScript and compares each JSON report with the expected values. The fixture covers
static and instance methods, anonymous and nested functions, parameter
defaults, authored casts, copied-name and raw-string controls, value and
`Void` promises, exception propagation, and evaluation order. Awaited values
are read through a property, an index, a method call, and a call of the value.
They are also matched by a `switch` and a `match` on an enum without
arguments, and by a `switch` on an enum with arguments. It also checks
declarations, source maps, DCE containment, cold/warm compiler-server equality,
warm hover and go-to-definition inside each kind of field that the macro
changes, failed-request rollback, recovery, and source-positioned negative
builds. Its
stock-Haxe lanes execute the anonymous syntax fallback and prove the named
method capability guard. The ts2hx async snapshot independently runs its
generated anonymous carrier through stock Haxe.
