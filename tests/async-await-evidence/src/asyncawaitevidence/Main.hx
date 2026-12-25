package asyncawaitevidence;

import asyncawaitevidence.OverloadedHandle.JsRequireSelfCall;
import asyncawaitevidence.OverloadedHandle.OptionalSelfCallHolder;
import asyncawaitevidence.OverloadedHandle.OverloadedElementHandle;
import asyncawaitevidence.OverloadedHandle.OverloadedElementSnapshot;
import asyncawaitevidence.OverloadedHandle.OverloadedEvalArgs;
import asyncawaitevidence.OverloadedHandle.OverloadedHandleStub;
import asyncawaitevidence.OverloadedHandle.SelfCallIncrement;
import asyncawaitevidence.OverloadedHandle.SelfCallInvoker;
import asyncawaitevidence.OverloadedHandle.selfCallDirect;
import genes.js.Async.await;
import js.html.Element;
import js.lib.Error;
import js.lib.Promise;
import js.lib.Promise.Thenable;

private typedef PrivateElementSnapshot = {
  final text: String;
  final matched: Bool;
  final active: Bool;
}

typedef AsyncEvidenceReport = {
  final staticValue: Int;
  final instanceValue: Int;
  final anonymousValue: Int;
  final nestedValue: Int;
  final promisedValue: Int;
  final anonymousPromisedValue: Int;
  final widenedValue: Float;
  final widenedLocalPromiseValue: Float;
  final thenableValue: Int;
  final anonymousThenableValue: Int;
  final overloadedCallbackValue: String;
  final overloadedCallbackNull: Bool;
  final overloadedMetaAwaitValue: String;
  final overloadedAnonymousValue: String;
  final expectedLiteralValue: String;
  final nestedPromiseOverloadValue: String;
  final outerMonoPromiseValue: String;
  final privateCrossModuleValue: String;
  final authoredCastValue: String;
  final nestedSyncValue: String;
  final defaultValue: Int;
  final copiedNameValue: Int;
  final copiedRawValue: Int;
  final propertyAndIndex: String;
  final awaitedEnumStatement: String;
  final awaitedEnumExpression: String;
  final awaitedEnumMatch: String;
  final awaitedEnumPayload: String;
  final awaitedCallee: Int;
  final selfCallNullableAndAwaited: String;
  final awaitedOperands: String;
  final recoveredError: String;
  final voidCompleted: Bool;
  final evaluations: Int;
  final events: Array<String>;
}

typedef AsyncPayload = {
  final label: String;
  final values: Array<Int>;
}

/** An enum without arguments: Haxe switches directly on its index. */
enum AwaitedDecision {
  Allowed;
  Denied;
}

/** An enum with arguments: Haxe first stores the switch subject in a local. */
enum AwaitedLookup {
  Found(value: Int);
  Missing;
}

/**
 * Runs one observable async/await contract through every supported JS profile.
 *
 * Why: native-looking generated source is not proof that awaited expressions,
 * nested callbacks, exceptions, and side effects retain JavaScript ordering.
 *
 * What: the final JSON report records method results, nested anonymous
 * functions, property/index access after await, rejection propagation,
 * Promise<Void> completion, and exact evaluation order.
 *
 * How: the same typed Haxe source is compiled by classic Genes and genes-ts.
 * The owning TypeScript harness compares both transcripts and separately
 * checks native source and source-map positions. Standard Haxe is a guarded
 * negative lane because it cannot emit native async methods from this API.
 */
class Main {
  static var events: Array<String> = [];
  static var evaluations = 0;

  final offset: Int;

  public function new(offset: Int) {
    this.offset = offset;
  }

  static function tracked(label: String, value: Int): Promise<AsyncPayload> {
    evaluations++;
    events.push('evaluate:$label');
    return Promise.resolve({label: label, values: [value, value + 1]});
  }

  @:async
  static function staticAsync(value: Int): Promise<Int> {
    events.push("static:before");
    final resolved = await(Promise.resolve(value));
    events.push("static:after");
    return resolved + 2;
  }

  @:async
  function instanceAsync(value: Int): Promise<Int> {
    final resolved = @:await Promise.resolve(value);
    return resolved + offset;
  }

  @:async
  static function anonymousAsync(): Promise<Int> {
    final increment = @:async function(value: Int): Promise<Int> {
      return (@:await Promise.resolve(value)) + 1;
    };
    return @:await increment(41);
  }

  @:async
  static function nestedAnonymousAsync(): Promise<Int> {
    final outer = @:async function(base: Int): Promise<Int> {
      final inner = @:async function(increment: Int): Promise<Int> {
        return await(Promise.resolve(base)) + increment;
      };
      return @:await inner(2);
    };
    return @:await outer(40);
  }

  /** Proves native async adopts an already promised return value. */
  @:async
  static function promisedAsync(value: Int): Promise<Int> {
    return Promise.resolve(value);
  }

  /** Proves the same promise pass-through contract for anonymous async. */
  @:async
  static function anonymousPromisedAsync(): Promise<Int> {
    final promised = @:async function(value: Int): Promise<Int> {
      return Promise.resolve(value);
    };
    return @:await promised(42);
  }

  /** Proves the carrier preserves Haxe's valid scalar return widening. */
  @:async
  static function widenedAsync(): Promise<Float> {
    return 42;
  }

  /** Proves awaited expected-type propagation preserves covariant Promise<Int> widening. */
  @:async
  static function widenedLocalPromiseAsync(): Promise<Float> {
    final pending: Promise<Int> = Promise.resolve(42);
    final widened: Float = await(pending);
    return widened;
  }

  /**
   * Proves awaited overloaded extern callbacks preserve final-field record
   * typedefs through the async return carrier without weakening types.
   */
  @:async
  static function overloadedCallbackSnapshot(handle: OverloadedElementHandle): Promise<Null<PrivateElementSnapshot>> {
    return await(handle.evaluate((element: Element,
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
  }

  /** Proves metadata-style `@:await` preserves the same overloaded callback contract. */
  @:async
  static function overloadedMetaAwaitSnapshot(handle: OverloadedElementHandle): Promise<Null<OverloadedElementSnapshot>> {
    return @:await handle.evaluate((element: Element,
        args: OverloadedEvalArgs) -> {
        if (element.id == "")
          return null;
        return {
          text: element.innerText,
          matched: element.getAttribute(args.attr) == args.expectedValue,
          active: element.id == "ready"
        };
      },
      {attr: "data-role", expectedValue: "primary"});
  }

  /** Proves anonymous `@:async` functions preserve awaited overloaded callbacks. */
  @:async
  static function overloadedAnonymousAsync(handle: OverloadedElementHandle): Promise<Null<OverloadedElementSnapshot>> {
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
    return @:await read(handle);
  }

  static function formatSnapshot(snapshot: Null<OverloadedElementSnapshot>): String {
    return
      snapshot == null ? "null" : '${snapshot.text}:${snapshot.matched}:${snapshot.active}';
  }

  /** Proves awaited expected types guide typed locals, call arguments, and empty arrays. */
  @:async
  static function expectedLiteralAsync(handle: OverloadedElementHandle): Promise<String> {
    final snapshot: OverloadedElementSnapshot = await(Promise.resolve({
      text: "guided",
      matched: true,
      active: true
    }));
    final fromArg = formatSnapshot(await(handle.evaluate((element: Element,
        args: OverloadedEvalArgs) -> {
        if (element.id == "")
          return null;
        return {
          text: element.innerText,
          matched: element.getAttribute(args.attr) == args.expectedValue,
          active: element.id == "ready"
        };
      },
      {attr: "data-role", expectedValue: "primary"})));
    final empty: Array<OverloadedElementSnapshot> = await(Promise.resolve([]));
    return '${snapshot.text}:${fromArg}:${empty.length}';
  }

  /** Proves nested Promise<Promise<T>> preserves awaited expected-type depth. */
  @:async
  static function nestedPromiseOverloadAsync(handle: OverloadedElementHandle): Promise<Null<OverloadedElementSnapshot>> {
    return await(Promise.resolve(handle.evaluate((element: Element,
        args: OverloadedEvalArgs) -> {
        if (element.id == "")
          return null;
        return {
          text: element.innerText,
          matched: element.getAttribute(args.attr) == args.expectedValue,
          active: element.id == "ready"
        };
      },
      {attr: "data-role", expectedValue: "primary"})));
  }

  /** Proves expected-first typing keeps outer unbound Promise monomorphs strongly typed. */
  @:async
  static function outerMonoPromiseAsync(useHolder: Bool): Promise<String> {
    final holder = {pending: null};
    final res: OverloadedElementSnapshot = await(useHolder
      && holder.pending != null ? holder.pending : Promise.resolve({
        text: "mono",
        matched: true,
        active: true
      }));
    holder.pending = Promise.resolve(res);
    return '${res.text}:${res.matched}:${res.active}';
  }

  /** Proves awaited cross-module private typedefs expand safely without Dynamic fallback. */
  @:async
  static function privateCrossModuleAsync(): Promise<String> {
    final consumed = OverloadedHandleStub.consumeHidden(await(Promise.resolve({
      text: "hidden",
      active: true
    })));
    final produced = await(OverloadedHandleStub.produceHidden());
    return '${consumed}|${produced.text}:${produced.active}';
  }

  static function promisedAsThenable(value: Int): Thenable<Int> {
    return Promise.resolve(value);
  }

  /** Proves native async adopts a Promise-compatible thenable. */
  @:async
  static function thenableAsync(value: Int): Promise<Int> {
    return promisedAsThenable(value);
  }

  /** Proves the same thenable contract for anonymous async. */
  @:async
  static function anonymousThenableAsync(): Promise<Int> {
    final promised = @:async function(value: Int): Promise<Int> {
      return promisedAsThenable(value);
    };
    return @:await promised(42);
  }

  /** Proves the macro erases only its outer return bridge. */
  @:async
  static function authoredCastAsync(value: String): Promise<String> {
    return cast value;
  }

  /** Proves a nested synchronous function does not inherit async authority. */
  @:async
  static function nestedSyncAsync(): Promise<String> {
    final identity = function(value: String): String {
      return value;
    };
    return identity(@:await Promise.resolve("42"));
  }

  /** Proves defaults do not inherit the anonymous function's async context. */
  @:async
  static function defaultAnonymousAsync(): Promise<Int> {
    final withDefault = @:async function(value: Int = 40): Promise<Int> {
      return value + 2;
    };
    return @:await withDefault();
  }

  /** A copied member name is an ordinary user call, not compiler evidence. */
  static function copiedMarkerName(value: Int): Int {
    return NativeAsyncMarker.functionValue(value);
  }

  /** A copied raw template remains authored target code, not plan authority. */
  static function copiedRawAsync(): Promise<Int> {
    final raw: () -> Promise<Int> = js.Syntax.code("async {0}",
      function(): Promise<Int> {
        return Promise.resolve(42);
      });
    return raw();
  }

  @:async
  static function propertyAndIndexAsync(): Promise<String> {
    final property = (@:await tracked("property", 10)).label;
    events.push("between:property:index");
    final indexed = (await(tracked("index", 20))).values[1];
    return '$property:$indexed';
  }

  static function loadDecision(decision: AwaitedDecision): Promise<AwaitedDecision> {
    return Promise.resolve(decision);
  }

  static function loadIncrement(): Promise<Int->Int> {
    return Promise.resolve((value: Int) -> value + 1);
  }

  /**
   * Proves that a statement `switch` reads the index of the resolved value.
   *
   * Why: a member read binds more tightly than `await`. For an enum without
   * arguments, Haxe switches on the index of the awaited value itself. The
   * ungrouped output `switch (await load()._hx_index)` would read `_hx_index`
   * from the Promise, match no case, and return "allowed" for `Denied`: the
   * check would fail open.
   *
   * The harness checks `(await ...)._hx_index` in all three source outputs.
   * The classic JS and compiled TypeScript runs must report "allowed|denied".
   */
  @:async
  static function awaitedEnumStatementAsync(decision: AwaitedDecision): Promise<String> {
    switch await(loadDecision(decision)) {
      case Allowed:
      case Denied:
        return "denied";
    }
    return "allowed";
  }

  /** Proves the same boundary for a `switch` expression. */
  @:async
  static function awaitedEnumExpressionAsync(decision: AwaitedDecision): Promise<String> {
    return switch @:await loadDecision(decision) {
      case Allowed: "allowed";
      case Denied: "denied";
    }
  }

  /** `EnumValue.match` reads the same index and needs the same boundary. */
  @:async
  static function awaitedEnumMatchAsync(decision: AwaitedDecision): Promise<Bool> {
    return await(loadDecision(decision)).match(Denied);
  }

  /** Control: Haxe stores a subject with arguments in a local first. */
  @:async
  static function awaitedEnumPayloadAsync(lookup: AwaitedLookup): Promise<Int> {
    return switch await(Promise.resolve(lookup)) {
      case Found(value): value;
      case Missing: -1;
    }
  }

  /** A call also binds more tightly than `await`: call the resolved function. */
  @:async
  static function awaitedCalleeAsync(): Promise<Int> {
    return await(loadIncrement())(41);
  }

  static function loadSelfCall(): Promise<SelfCallIncrement> {
    return Promise.resolve(cast((value: Int) -> value + 1));
  }

  static function loadNullableSelfCall(): Promise<Null<SelfCallInvoker>> {
    return Promise.resolve(cast((value: Int) -> value + 1));
  }

  static function callOptionalSelfCall(holder: OptionalSelfCallHolder): Int {
    return holder.optCall.call(41);
  }

  static inline function identitySelfCall(value: SelfCallIncrement): SelfCallIncrement {
    return value;
  }

  static inline function identityNullableSelfCall(value: Null<SelfCallInvoker>): Null<SelfCallInvoker> {
    return value;
  }

  /**
   * Proves `@:selfCall` emits direct invocation for nullable, narrowed,
   * optional-field, awaited, awaited-nullable, `inline`-wrapped (`TBlock([e])`),
   * field-level `@:jsRequire`, and module-level direct-binding receivers
   * (genes-o0hf).
   */
  @:async
  static function selfCallNullableAndAwaitedAsync(): Promise<String> {
    final nullableCall: Null<SelfCallIncrement> = cast((value: Int) -> value
      + 1);
    final nullableInvoke: Null<SelfCallInvoker> = cast((value: Int) -> value
      + 1);
    final unnarrowedCall = nullableCall.call(41);
    final unnarrowedInvoke = nullableInvoke.invoke(41);
    final narrowedCall = nullableCall != null ? nullableCall.call(41) : -1;
    final optionalFieldCall = callOptionalSelfCall({optCall: nullableCall});
    final awaitedCall = await(loadSelfCall()).call(41);
    final awaitedNullableInvoke = await(loadNullableSelfCall()).invoke(41);
    final inlinedAwaitedCall = identitySelfCall(await(loadSelfCall())).call(41);
    final inlinedAwaitedNullableInvoke = identityNullableSelfCall(await(loadNullableSelfCall()))
      .invoke(41);
    final jsRequireStaticCall = JsRequireSelfCall.call(41);
    final directModuleCall = selfCallDirect(41);
    return
      '$unnarrowedCall:$unnarrowedInvoke:$narrowedCall:$optionalFieldCall:$awaitedCall:$awaitedNullableInvoke:$inlinedAwaitedCall:$inlinedAwaitedNullableInvoke:$jsRequireStaticCall:$directModuleCall';
  }

  /** Controls: a method receiver, `.length`, and a condition. */
  @:async
  static function awaitedOperandsAsync(): Promise<String> {
    final joined = await(Promise.resolve([1, 2, 3])).join(",");
    final length = await(Promise.resolve("four")).length;
    final condition = await(Promise.resolve(false)) ? "yes" : "no";
    return '$joined:$length:$condition';
  }

  @:async
  static function throwAfterAwait(): Promise<Int> {
    @:await Promise.resolve(null);
    throw new Error("async-error");
  }

  @:async
  static function recoverAsyncError(): Promise<String> {
    try {
      @:await throwAfterAwait();
      return "missing-error";
    } catch (error:Error) {
      return error.message;
    }
  }

  @:async
  static function voidAsync(state: Array<Bool>): Promise<Void> {
    @:await Promise.resolve(null);
    events.push("void:effect");
    state[0] = true;
  }

  @:async
  static function run(): Promise<AsyncEvidenceReport> {
    events = [];
    evaluations = 0;
    final voidState = [false];
    final staticValue = @:await staticAsync(40);
    final instanceValue = @:await new Main(2).instanceAsync(40);
    final anonymousValue = @:await anonymousAsync();
    final nestedValue = @:await nestedAnonymousAsync();
    final promisedValue = @:await promisedAsync(42);
    final anonymousPromisedValue = @:await anonymousPromisedAsync();
    final widenedValue = @:await widenedAsync();
    final widenedLocalPromiseValue = @:await widenedLocalPromiseAsync();
    final thenableValue = @:await thenableAsync(42);
    final anonymousThenableValue = @:await anonymousThenableAsync();
    final readyHandle = OverloadedHandleStub.create("ready", "model",
      "primary");
    final emptyHandle = OverloadedHandleStub.create("", "ignored", "secondary");
    final overloadedSnapshot = await(overloadedCallbackSnapshot(readyHandle));
    final overloadedCallbackValue = overloadedSnapshot == null ? "null" : '${overloadedSnapshot.text}:${overloadedSnapshot.matched}:${overloadedSnapshot.active}';
    final overloadedCallbackNull = await(overloadedCallbackSnapshot(emptyHandle)) == null;
    final overloadedMetaSnapshot = @:await overloadedMetaAwaitSnapshot(readyHandle);
    final overloadedMetaAwaitValue = overloadedMetaSnapshot == null ? "null" : '${overloadedMetaSnapshot.text}:${overloadedMetaSnapshot.matched}:${overloadedMetaSnapshot.active}';
    final overloadedAnonSnapshot = @:await overloadedAnonymousAsync(readyHandle);
    final overloadedAnonymousValue = overloadedAnonSnapshot == null ? "null" : '${overloadedAnonSnapshot.text}:${overloadedAnonSnapshot.matched}:${overloadedAnonSnapshot.active}';
    final expectedLiteralValue = @:await expectedLiteralAsync(readyHandle);
    final nestedOverloadSnapshot = @:await nestedPromiseOverloadAsync(readyHandle);
    final nestedPromiseOverloadValue = nestedOverloadSnapshot == null ? "null" : '${nestedOverloadSnapshot.text}:${nestedOverloadSnapshot.matched}:${nestedOverloadSnapshot.active}';
    final outerMonoPromiseValue = @:await outerMonoPromiseAsync(false);
    final privateCrossModuleValue = @:await privateCrossModuleAsync();
    final authoredCastValue = @:await authoredCastAsync("42");
    final nestedSyncValue = @:await nestedSyncAsync();
    final defaultValue = @:await defaultAnonymousAsync();
    final copiedNameValue = copiedMarkerName(42);
    final copiedRawValue = @:await copiedRawAsync();
    final propertyAndIndex = @:await propertyAndIndexAsync();
    final statementAllowed = @:await awaitedEnumStatementAsync(Allowed);
    final statementDenied = @:await awaitedEnumStatementAsync(Denied);
    final expressionAllowed = @:await awaitedEnumExpressionAsync(Allowed);
    final expressionDenied = @:await awaitedEnumExpressionAsync(Denied);
    final matchAllowed = @:await awaitedEnumMatchAsync(Allowed);
    final matchDenied = @:await awaitedEnumMatchAsync(Denied);
    final payloadFound = @:await awaitedEnumPayloadAsync(Found(7));
    final payloadMissing = @:await awaitedEnumPayloadAsync(Missing);
    final awaitedCallee = @:await awaitedCalleeAsync();
    final selfCallNullableAndAwaited = @:await selfCallNullableAndAwaitedAsync();
    final awaitedOperands = @:await awaitedOperandsAsync();
    final recoveredError = @:await recoverAsyncError();
    @:await voidAsync(voidState);
    return {
      staticValue: staticValue,
      instanceValue: instanceValue,
      anonymousValue: anonymousValue,
      nestedValue: nestedValue,
      promisedValue: promisedValue,
      anonymousPromisedValue: anonymousPromisedValue,
      widenedValue: widenedValue,
      widenedLocalPromiseValue: widenedLocalPromiseValue,
      thenableValue: thenableValue,
      anonymousThenableValue: anonymousThenableValue,
      overloadedCallbackValue: overloadedCallbackValue,
      overloadedCallbackNull: overloadedCallbackNull,
      overloadedMetaAwaitValue: overloadedMetaAwaitValue,
      overloadedAnonymousValue: overloadedAnonymousValue,
      expectedLiteralValue: expectedLiteralValue,
      nestedPromiseOverloadValue: nestedPromiseOverloadValue,
      outerMonoPromiseValue: outerMonoPromiseValue,
      privateCrossModuleValue: privateCrossModuleValue,
      authoredCastValue: authoredCastValue,
      nestedSyncValue: nestedSyncValue,
      defaultValue: defaultValue,
      copiedNameValue: copiedNameValue,
      copiedRawValue: copiedRawValue,
      propertyAndIndex: propertyAndIndex,
      awaitedEnumStatement: '$statementAllowed|$statementDenied',
      awaitedEnumExpression: '$expressionAllowed|$expressionDenied',
      awaitedEnumMatch: '$matchAllowed|$matchDenied',
      awaitedEnumPayload: '$payloadFound|$payloadMissing',
      awaitedCallee: awaitedCallee,
      selfCallNullableAndAwaited: selfCallNullableAndAwaited,
      awaitedOperands: awaitedOperands,
      recoveredError: recoveredError,
      voidCompleted: voidState[0],
      evaluations: evaluations,
      events: events.copy()
    };
  }

  static function main() {
    run().then(report -> Console.log(haxe.Json.stringify(report)));
  }
}

/** Same spelling, different typed owner: this is ordinary application code. */
private class NativeAsyncMarker {
  public static function functionValue<T>(value: T): T {
    return value;
  }
}

/** Narrow typed binding to the host console used by the runtime transcript. */
@:native("console")
private extern class Console {
  static function log(value: String): Void;
}
