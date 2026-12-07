package asyncawaitinvalid;

import js.lib.Promise;

/** Proves null safety still rejects `return null` in non-nullable `@:async`. */
class NullSafetyNonNullReturn {
  @:async
  static function invalid(): Promise<String> {
    return null;
  }

  static function main() {
    invalid();
  }
}
