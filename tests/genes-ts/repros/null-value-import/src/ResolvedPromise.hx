import js.lib.Promise;

/** `Promise.resolve(null)` prints a plain null, so it needs no import. */
class ResolvedPromise {
  public static function run(): String {
    final promise: Promise<Dynamic> = Promise.resolve(null);
    return promise == null ? "nothing" : "a promise";
  }
}
