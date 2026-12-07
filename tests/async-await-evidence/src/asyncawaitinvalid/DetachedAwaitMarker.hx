package asyncawaitinvalid;

import genes.internal.NativeAsyncMarker;
import js.lib.Promise;

/** Proves an awaited marker cannot appear inside a synchronous function. */
class DetachedAwaitMarker {
  static function invalid(): Int {
    return (NativeAsyncMarker.awaitValue(Promise.resolve(1)) : Int);
  }

  static function main() {
    invalid();
  }
}
