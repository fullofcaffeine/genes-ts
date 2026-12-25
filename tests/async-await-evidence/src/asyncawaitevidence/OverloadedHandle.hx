package asyncawaitevidence;

import haxe.Constraints.Function;
import js.html.Element;
import js.lib.Promise;

/** Named anonymous argument structure passed through an overloaded extern callback. */
typedef OverloadedEvalArgs = {
  final attr: String;
  final expectedValue: String;
}

/** Public final-field record returned from awaited overloaded callback helpers. */
typedef OverloadedElementSnapshot = {
  final text: String;
  final matched: Bool;
  final active: Bool;
}

/** Private final-field record used to test cross-module awaited expected types. */
private typedef HiddenElementSnapshot = {
  final text: String;
  final active: Bool;
}

/**
 * Framework-neutral overloaded extern handle matching DOM-callback APIs whose
 * second overload accepts an element plus a named anonymous argument structure.
 */
@:ts.type("{ evaluate<R>(callback: (element: HTMLElement) => R): globalThis.Promise<R>; evaluate<R, A>(callback: (element: HTMLElement, arg: A) => R, arg: A): globalThis.Promise<R>; }")
typedef OverloadedElementHandle = {
  @:overload(function<R, A>(callback: (Element, A) -> R,
    argument: A): Promise<R> {})
  function evaluate<R>(callback: Element->R): Promise<R>;
}

/** Minimal Node-runnable host stub backing `OverloadedElementHandle` tests. */
class OverloadedHandleStub {
  public static function create(id: String, text: String,
      roleValue: String): OverloadedElementHandle {
    final getAttribute = function(name: String): Null<String> {
      return name == "data-role" ? roleValue : null;
    };
    final element = {
      id: id,
      innerText: text,
      getAttribute: getAttribute
    };
    final evaluate = function(callback: Function,
        ?argument: Dynamic): Promise<Dynamic> {
      return
        Promise.resolve(js.Syntax.code('arguments.length > 1 ? {0}({1}, {2}) : {0}({1})',
          callback, element,
        argument));
    };
    return cast {evaluate: evaluate};
  }

  public static function consumeHidden(snapshot: HiddenElementSnapshot): String {
    return '${snapshot.text}:${snapshot.active}';
  }

  public static function produceHidden(): Promise<HiddenElementSnapshot> {
    return Promise.resolve({text: "produced", active: true});
  }
}

/** Extern callable using `@:selfCall` named `call` (genes-o0hf). */
@:ts.type("((value: number) => number)")
extern class SelfCallIncrement {
  @:selfCall
  public function call(value: Int): Int;
}

/** Extern callable using `@:selfCall` with a non-Function.prototype name (genes-o0hf). */
@:ts.type("((value: number) => number)")
extern class SelfCallInvoker {
  @:selfCall
  public function invoke(value: Int): Int;
}

/** Record with an optional `@:selfCall` callable field (genes-o0hf). */
typedef OptionalSelfCallHolder = {
  final ?optCall: SelfCallIncrement;
}

/**
 * Module-level direct binding carrying `@:selfCall` (genes-o0hf P2-1), also
 * referenced through field-level `@:jsRequire` + `@:selfCall` below.
 */
@:keep
@:genes.moduleFunction("selfCallDirect")
@:selfCall
function selfCallDirect(value: Int): Int {
  return value + 1;
}

/** Field-level `@:jsRequire` combined with `@:selfCall` on a static method (genes-o0hf P2-1). */
extern class JsRequireSelfCall {
  @:jsRequire("./OverloadedHandle.js", "selfCallDirect")
  @:selfCall
  public static function call(value: Int): Int;
}
