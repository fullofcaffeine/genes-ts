package asyncawaitevidence;

/**
 * Editor-request fixture for the fields that `genes.js.Async.build` changes.
 *
 * Why: the async build macro changes a field when the field is `@:async` or
 * holds a function. Haxe's warm compiler server answers hover and
 * go-to-definition inside such a field only when the macro keeps the position
 * of the field's name. `scripts/test-async-await-evidence.ts` builds this
 * module on a warm server, then asks about the last use of one local in each
 * field.
 *
 * Each field takes a different path through the macro:
 * - `withNestedFunction`: a method that holds a nested function;
 * - `asyncMethod`: an `@:async` method;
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
    // The request avoids a returned value: the macro wraps each `return` of
    // an `@:async` method, and that wrapper answers a hover there.
    final doubled = asyncFound * 2;
    return doubled;
  }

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
    trace(functionValue(1));
    trace(functionProperty(1));
  }
}
