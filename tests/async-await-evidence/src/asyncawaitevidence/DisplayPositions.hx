package asyncawaitevidence;

import asyncawaitevidence.DisplayLib.find;

/**
 * Editor-request fixture for the fields that `genes.js.Async.build` changes.
 *
 * Why: the async build macro changes a field when the field is `@:async` or
 * holds a function. Haxe's warm compiler server answers hover and
 * go-to-definition inside such a field only when the macro keeps the position
 * of the field's name, and answers requests inside `return f(x)` only when
 * synthetic `NativeAsyncMarker.*` wrapper nodes carry an empty sentinel
 * position that never covers user tokens or keyword boundaries
 * (genes-562s.21).
 * `scripts/test-async-await-evidence.ts` builds this module on a warm server,
 * then asks about locals, returned calls, and keyword boundaries in each field.
 *
 * Each field takes a different path through the macro:
 * - `withNestedFunction`: a method that holds a nested function;
 * - `asyncMethod`: an `@:async` method returning a local;
 * - `asyncReturnCall`: an `@:async` method returning an imported call `return find(id);`;
 * - `asyncVoidReturn`: an `@:async` Void method with bare `return;` and fallthrough;
 * - `asyncFunctionValue`: a variable initialized with an `@:async function` expression;
 * - `functionValue`: a variable whose initializer is a function;
 * - `functionProperty`: a property whose initializer is a function.
 *
 * Keep this file ASCII: the test counts the request offsets in characters.
 */
class DisplayPositions {
  static function withNestedFunction(value: Int): Int {
    final nestedFound = value + 1;
    final twice = (input: Int) -> input * 2;
    return twice(nestedFound);
  }

  @:async static function asyncMethod(value: Int): Int {
    final asyncFound = value + 2;
    final doubled = asyncFound * 2;
    return doubled;
  }

  @:async static function asyncReturnCall(id: String): String {
    return find(id);
  }

  @:async static function asyncVoidReturn(flag: Bool): Void {
    if (flag)
      return;
  }

  static final asyncFunctionValue = @:async function(value: Int): Int {
    final anonAsyncFound = value + 5;
    return anonAsyncFound;
  };

  static final functionValue = (value: Int) -> {
    final valueFound = value + 3;
    return valueFound;
  };

  static var functionProperty(default, null) = (value: Int) -> {
    final propertyFound = value + 4;
    return propertyFound;
  };

  static function main(): Void {
    trace(withNestedFunction(1));
    asyncMethod(1);
    asyncReturnCall("ok");
    asyncVoidReturn(true);
    asyncFunctionValue(1);
    trace(functionValue(1));
    trace(functionProperty(1));
  }
}
