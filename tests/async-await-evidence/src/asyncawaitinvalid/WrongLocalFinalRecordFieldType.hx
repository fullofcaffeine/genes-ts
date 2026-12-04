package asyncawaitinvalid;

import asyncawaitevidence.OverloadedHandle.OverloadedElementSnapshot;
import genes.js.Async.await;
import js.lib.Promise;

/** Proves awaited local final-record mismatches surface the exact field error. */
class WrongLocalFinalRecordFieldType {
  @:async
  static function invalid(): Promise<OverloadedElementSnapshot> {
    final snapshot: OverloadedElementSnapshot = await(Promise.resolve({
      text: 123,
      matched: true,
      active: true
    }));
    return snapshot;
  }

  static function main(): Void {
    trace(invalid);
  }
}
