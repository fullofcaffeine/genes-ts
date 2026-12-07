package asyncawaitinvalid;

import genes.js.Async.await;
import js.lib.Promise;

/** Proves `await(...)` still runs Haxe null safety on its operand expression. */
class NullSafetyAwaitArg {
  static function takeNonNull(value: String): Promise<String> {
    return Promise.resolve(value);
  }

  @:async
  static function invalid(): Promise<String> {
    return await(takeNonNull(null));
  }

  static function main() {
    invalid();
  }
}
