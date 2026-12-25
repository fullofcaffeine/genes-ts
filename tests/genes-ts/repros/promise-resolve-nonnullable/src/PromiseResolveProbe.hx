import genes.ts.Unknown;
import js.lib.Promise;
import js.lib.Promise.Thenable;

typedef Reply = {
  final status: Int;
}

typedef ReplyAlias = Reply;

typedef ReplyWithNote = {
  final status: Int;
  final ?note: String;
}

/**
 * Verifies non-nullable values, nullable values, explicit `null`, thenables,
 * cross-module assertions, field overrides, and chained enum-abstract literals
 * flowing through `Promise.resolve`.
 */
@:keep
class PromiseResolveProbe {
  public static function completed(result: Reply): Promise<Reply> {
    return Promise.resolve(result);
  }

  public static function completedInline(result: {final status: Int;}): Promise<{final status: Int;}> {
    return Promise.resolve(result);
  }

  public static function completedLiteral(): Promise<Reply> {
    return Promise.resolve({status: 200});
  }

  public static function completedOptionalLiteral(): Promise<ReplyWithNote> {
    return Promise.resolve(({status: 201} : ReplyWithNote));
  }

  public static function completedAlias(result: ReplyAlias): Promise<Reply> {
    return Promise.resolve(result);
  }

  public static function completedArray(items: Array<{final status: Int;}>): Promise<Array<{final status: Int;}>> {
    return Promise.resolve(items);
  }

  public static function completedNarrowed(result: Null<Reply>): Promise<Reply> {
    if (result != null)
      return Promise.resolve(result);
    return Promise.resolve({status: 0});
  }

  public static function completedDynamic(raw: Dynamic): Promise<Reply> {
    return Promise.resolve(raw);
  }

  public static function completedNullable(result: Null<Reply>): Promise<Null<Reply>> {
    return Promise.resolve(result);
  }

  public static function completedExplicitNull(): Promise<Null<Reply>> {
    return Promise.resolve(null);
  }

  public static function completedThenable(thenable: Thenable<Reply>): Promise<Reply> {
    return Promise.resolve(thenable);
  }

  public static function completedPromise(pending: Promise<Reply>): Promise<Reply> {
    return Promise.resolve(pending);
  }

  public static function completedCrossModuleSubtype(): Promise<Int> {
    final sub = {status: 202, extra: true};
    return PromiseResolveCrossModule.consumeToStatus(Promise.resolve(cast sub));
  }

  public static function completedCrossModuleUnnarrowed(raw: Null<{
    final code: Int;
    final extra: Bool;
  }>): Promise<Int> {
    return PromiseResolveCrossModule.consumeToCode(Promise.resolve(cast raw));
  }

  public static function completedHostReply(raw: {final status: String;}): Promise<PromiseResolveCrossModule.HostReply> {
    return Promise.resolve(raw);
  }

  public static function completedTsOptFromPlain(plain: {
    final status: Int;
    final ?note: String;
  }): Promise<PromiseResolveCrossModule.TsOptReply> {
    return Promise.resolve(plain);
  }

  public static function completedTsOptLiteralNullable(maybeNote: Null<String>): Promise<PromiseResolveCrossModule.TsOptReply> {
    return Promise.resolve(({
      status: 204,
      note: maybeNote
    } : PromiseResolveCrossModule.TsOptReply));
  }

  public static function completedNativeRenamedLiteral(): Promise<PromiseResolveCrossModule.NativeRenamedReply> {
    return
      Promise.resolve(({status: 205} : PromiseResolveCrossModule.NativeRenamedReply));
  }

  public static function completedChainedEnumLiteral(): Promise<PromiseResolveCrossModule.ModeReply> {
    return Promise.resolve(({mode: Fast} : PromiseResolveCrossModule.ModeReply))
      .finally(() -> {});
  }

  public static function completedChainedDirectMode(): Promise<PromiseResolveCrossModule.Mode> {
    return Promise.resolve((Fast : PromiseResolveCrossModule.Mode))
      .then(mode -> mode);
  }

  public static function completedModeArray(items: Array<String>): Promise<Array<PromiseResolveCrossModule.Mode>> {
    return Promise.resolve(cast items);
  }

  public static function completedHostShellAlias(raw: {final status: String;}): Promise<PromiseResolveCrossModule.HostShellReplyAlias> {
    return Promise.resolve(raw);
  }

  public static function completedHostShellIdentity(value: PromiseResolveCrossModule.HostShellReply): Promise<PromiseResolveCrossModule.HostShellReplyAlias> {
    return Promise.resolve(value);
  }

  public static function completedModeSlotFromStringSlot(raw: PromiseResolveCrossModule.StringSlot): Promise<PromiseResolveCrossModule.ModeSlot> {
    return Promise.resolve(cast raw);
  }

  public static function completedDualNestedSlotFromString(raw: PromiseResolveCrossModule.DualNestedStringSlot): Promise<PromiseResolveCrossModule.DualNestedSlot> {
    return Promise.resolve(cast raw);
  }

  public static function castDualNestedSlotFromString(raw: PromiseResolveCrossModule.DualNestedStringSlot): PromiseResolveCrossModule.DualNestedSlot {
    final slot: PromiseResolveCrossModule.DualNestedSlot = cast raw;
    return slot;
  }

  public static function castNullableModeSlotAlias(raw: Null<PromiseResolveCrossModule.StringSlot>): PromiseResolveCrossModule.NullableModeSlotAlias {
    final slot: PromiseResolveCrossModule.NullableModeSlotAlias = cast raw;
    return slot;
  }

  public static function castChainedDualNestedModeToTone(slot: PromiseResolveCrossModule.DualNestedSlot): PromiseResolveCrossModule.Tone {
    final tone: PromiseResolveCrossModule.Tone = cast slot.a.mode;
    return tone;
  }

  public static function completedDualNestedLiteral(): Promise<PromiseResolveCrossModule.DualNestedSlot> {
    return Promise.resolve(({
      a: {mode: Fast, ok: true},
      b: {mode: Warm, ok: true}
    } : PromiseResolveCrossModule.DualNestedSlot));
  }

  static function pairPromise<T>(pending: Promise<T>, fallback: T): Promise<T> {
    return pending.then(value -> value == null ? fallback : value);
  }

  public static function completedUnknownFromBoundary(reply: Reply): Promise<Unknown> {
    return Promise.resolve(Unknown.fromBoundary(reply));
  }

  public static function completedUnknownFromBoundaryLocal(reply: String): Promise<Unknown> {
    var pending: Promise<Unknown> = Promise.resolve(Unknown.fromBoundary(reply));
    return pending;
  }

  public static function completedUnknownFromBoundaryNullable(reply: Null<Reply>): Promise<Unknown> {
    return Promise.resolve(Unknown.fromBoundary(reply));
  }

  public static function completedUnknownFromBoundaryLiteral(): Promise<Unknown> {
    return Promise.resolve(Unknown.fromBoundary({status: 206}));
  }

  public static function completedUnknownFromBoundaryExistingPromise(pending: Promise<Reply>): Promise<Unknown> {
    return Promise.resolve(Unknown.fromBoundary(pending));
  }

  public static function completedAlreadyUnknown(raw: Unknown): Promise<Unknown> {
    return Promise.resolve(raw);
  }

  public static function completedUnknownGenericPair(): Promise<Unknown> {
    return pairPromise(Promise.resolve(Unknown.fromBoundary("hi")),
      Unknown.fromBoundary(42));
  }

  public static function completedUnknownGenericParam<T>(reply: T): Promise<Unknown> {
    return Promise.resolve(Unknown.fromBoundary(reply));
  }

  public static function completedUnknownFromBoundaryDynamic(raw: Dynamic): Promise<Unknown> {
    return Promise.resolve(Unknown.fromBoundary(raw));
  }

  public static function completedUnknownFromBoundaryNull(): Promise<Unknown> {
    return pairPromise(Promise.resolve(Unknown.fromBoundary(null)),
      Unknown.fromBoundary(42));
  }

  public static function completedUnknownFromTypedNullUnknown(): Promise<Unknown> {
    return
      pairPromise(Promise.resolve(Unknown.fromBoundary((null : Null<Unknown>))),
      Unknown.fromBoundary(42));
  }

  public static function completedUnknownFromRawSyntax(): Promise<Unknown> {
    return
      pairPromise(Promise.resolve(Unknown.fromBoundary(js.Syntax.code("123"))),
      Unknown.fromBoundary("ok"));
  }

  public static function completedIdenticalTsTypeCast(widget: PromiseResolveCrossModule.ExternalWidgetA): Promise<PromiseResolveCrossModule.ExternalWidgetB> {
    return Promise.resolve(cast widget);
  }

  public static function completedDistinctTsTypeCast(widget: PromiseResolveCrossModule.ExternalWidgetA): Promise<PromiseResolveCrossModule.ExternalOtherWidget> {
    return Promise.resolve(cast widget);
  }

  @:ts.type("() => number")
  public static var makeNumericUnknown: Void->Unknown = () ->
    Unknown.fromBoundary(7);

  public static function completedUnknownFromNullNarrowedBranch(raw: Unknown): Promise<Unknown> {
    if (raw == null) {
      return pairPromise(Promise.resolve(raw), Unknown.fromBoundary(42));
    }
    return Promise.resolve(Unknown.fromBoundary(raw));
  }

  public static function completedUnknownAfterEarlyReturn(raw: Unknown): Promise<Unknown> {
    if (raw != null) {
      return Promise.resolve(Unknown.fromBoundary("non-null"));
    }
    return pairPromise(Promise.resolve(raw), Unknown.fromBoundary(42));
  }

  public static function completedUnknownFromTypeofNarrowed(raw: Unknown): Promise<Unknown> {
    if (js.Syntax.typeof(raw) == "string") {
      return pairPromise(Promise.resolve(raw), Unknown.fromBoundary(42));
    }
    return Promise.resolve(Unknown.fromBoundary(raw));
  }

  public static function completedUnknownFromOptionalField(holder: {
    ?opt: Unknown
  }): Promise<Unknown> {
    return pairPromise(Promise.resolve(holder.opt),
      Unknown.fromBoundary(js.Lib.undefined));
  }

  public static function completedUnknownFromOverriddenCallableVar(): Promise<Unknown> {
    return pairPromise(Promise.resolve(makeNumericUnknown()),
      Unknown.fromBoundary("fallback"));
  }

  public static function completedUnknownFromLocalVar(raw: Unknown): Promise<Unknown> {
    final copy: Unknown = raw;
    return pairPromise(Promise.resolve(copy), Unknown.fromBoundary(42));
  }

  public static function completedIdenticalConsumerCast(consumer: PromiseResolveCrossModule.ConsumerA<PromiseResolveCrossModule.BaseItem>): Promise<PromiseResolveCrossModule.ConsumerB<PromiseResolveCrossModule.BaseItem>> {
    return Promise.resolve(cast consumer);
  }

  public static function completedContravariantConsumerCast(consumer: PromiseResolveCrossModule.ConsumerA<PromiseResolveCrossModule.SubItem>): Promise<PromiseResolveCrossModule.ConsumerB<PromiseResolveCrossModule.BaseItem>> {
    return Promise.resolve(cast consumer);
  }

  static function main() {
    PromiseResolveBoundaryProbe.validate();
    final reply: Reply = {status: 200};
    final _ = completed(reply);
  }
}
