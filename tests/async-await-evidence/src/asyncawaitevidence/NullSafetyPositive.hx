package asyncawaitevidence;

import genes.js.Async.await;
import js.lib.Promise;

/**
 * Proves `@:async` and `await(...)` work cleanly under recursive Loose null
 * safety for `Promise<Null<T>>`, `Promise<Void>`, and non-null `Promise<T>`.
 */
class NullSafetyPositive {
  @:async
  static function maybeTitle(present: Bool): Promise<Null<String>> {
    if (!present)
      return null;
    return await(Promise.resolve("ok"));
  }

  @:async
  static function touch(): Promise<Void> {
    await(Promise.resolve());
  }

  @:async
  static function run(): Promise<String> {
    await(touch());
    final missing = await(maybeTitle(false));
    final present = await(maybeTitle(true));
    return (missing == null ? "none" : missing)
      + ":"
      + (present == null ? "none" : present);
  }

  static function main() {
    run().then(result -> js.Syntax.code("console.log({0})", result));
  }
}
