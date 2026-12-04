package asyncawaitevidence;

import asyncawaitevidence.OverloadedHandle.OverloadedElementHandle;
import asyncawaitevidence.OverloadedHandle.OverloadedElementSnapshot;
import asyncawaitevidence.OverloadedHandle.OverloadedEvalArgs;
import asyncawaitevidence.OverloadedHandle.OverloadedHandleStub;
import genes.js.Async.await;
import js.html.Element;
import js.lib.Promise;

/** Proves the syntax-lowered anonymous async form remains ordinary Haxe JS. */
class AnonymousStandard {
  static function main() {
    final plusOne = @:async function(value: Int): Promise<Int> {
      final handle: OverloadedElementHandle = OverloadedHandleStub.create("ready",
        "ok", "primary");
      final read = @:async function(target: OverloadedElementHandle): Promise<Null<OverloadedElementSnapshot>> {
        return await(target.evaluate((element: Element,
            args: OverloadedEvalArgs) -> {
            if (element.id == "")
              return null;
            return {
              text: element.innerText,
              matched: element.getAttribute(args.attr) == args.expectedValue,
              active: element.id == "ready"
            };
          },
          {attr: "data-role", expectedValue: "primary"}));
      };
      final snapshot = await(read(handle));
      final base = await(Promise.resolve(value));
      return snapshot != null && snapshot.matched
        && snapshot.active ? base + 1 : 0;
    };
    plusOne(41).then(value -> AnonymousConsole.log(Std.string(value)));
  }
}

/** Narrow typed binding to the host console used by the runtime transcript. */
@:native("console")
private extern class AnonymousConsole {
  static function log(value: String): Void;
}
