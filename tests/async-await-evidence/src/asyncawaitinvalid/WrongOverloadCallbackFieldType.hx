package asyncawaitinvalid;

import asyncawaitevidence.OverloadedHandle.OverloadedElementHandle;
import asyncawaitevidence.OverloadedHandle.OverloadedElementSnapshot;
import asyncawaitevidence.OverloadedHandle.OverloadedEvalArgs;
import genes.js.Async.await;
import js.html.Element;
import js.lib.Promise;

/** Proves awaited expected-type propagation still rejects wrong field types. */
class WrongOverloadCallbackFieldType {
  @:async
  static function invalid(handle: OverloadedElementHandle): Promise<Null<OverloadedElementSnapshot>> {
    return await(handle.evaluate((element: Element,
        args: OverloadedEvalArgs) -> {
        if (element.id == "")
          return null;
        return {
          text: 123,
          matched: element.getAttribute(args.attr) == args.expectedValue,
          active: true
        };
      },
      {attr: "data-role", expectedValue: "primary"}));
  }

  static function main(): Void {
    trace(invalid);
  }
}
