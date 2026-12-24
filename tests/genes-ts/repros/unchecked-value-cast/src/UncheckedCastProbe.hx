import UncheckedCastCrossModule.CrossTarget;
import genes.react.DependencyList;
import genes.react.OneOf2;
import genes.ts.Undefinable;
import haxe.DynamicAccess;
import haxe.ds.ReadOnlyArray;
import haxe.extern.EitherType;

typedef DeepEither5<T> = EitherType<T,
  EitherType<Int, EitherType<String, EitherType<Bool, Float>>>>;

typedef DeepEither10<T> = EitherType<T,
  EitherType<Int,
    EitherType<String, EitherType<Bool, EitherType<Float, DeepEither5<T>>>>>>;

typedef DeepEither20<T> = EitherType<T,
  EitherType<Int,
    EitherType<String,
      EitherType<Bool,
        EitherType<Float,
          EitherType<Null<String>,
            EitherType<Null<Int>,
              EitherType<Null<Bool>,
                EitherType<Null<Float>, EitherType<Array<Int>,
                  DeepEither10<T>>>>>>>>>>>;

enum abstract CastMode(String) {
  var Fast = "fast";
  var Safe = "safe";
}

@:ts.type("any")
extern class AnyTypedHost {}

@:ts.type("unknown")
abstract OpaqueString(String) from String {}

@:keep
class ParentTarget {
  public final kind: String;

  public function new(kind: String) {
    this.kind = kind;
  }
}

@:keep
class ChildTarget extends ParentTarget {
  public final extra: Int;

  public function new(kind: String, extra: Int) {
    super(kind);
    this.extra = extra;
  }
}

@:keep
class ContravariantHandler<T> {
  public var accept: T->Void;

  public function new(accept: T->Void) {
    this.accept = accept;
  }
}

@:keep
class BaseSender {
  public function new() {}

  public function send(msg: String): Void {}
}

extern class RichSenderExtern extends BaseSender {
  public var lastCount: Int;
  override public function send(msg: String, ?count: Int): Void;
}

interface IReadableHolder {
  var item(default, null): ParentTarget;
}

@:keep
class MutableHolder implements IReadableHolder {
  public var item: ParentTarget;

  public function new(item: ParentTarget) {
    this.item = item;
  }
}

typedef TsOptionalTargetHolder = {
  @:optional @:ts.optional var item: UncheckedCastTarget;
}

@:keep
class UncheckedCastTarget {
  public final label: String;

  public function new(label: String) {
    this.label = label;
  }

  public function greet(): String {
    return "hello:" + label;
  }
}

/**
 * Verifies unchecked Haxe value casts (`cast expr`) from non-`Dynamic` sources
 * to unrelated targets across variable initializers, returns, call arguments,
 * assignments, collections, switch values, member accesses, closures, closed
 * `@:enum abstract` values under `-dce full`, `Dynamic<T>` / `EitherType`,
 * invariant generics, subclass optional-parameter methods, and statement casts.
 */
@:keep
class UncheckedCastProbe {
  public static var evaluations: Int = 0;

  static function nextSource(): String {
    evaluations++;
    return "eval-" + evaluations;
  }

  public static function castLocal(source: String): UncheckedCastTarget {
    final result: UncheckedCastTarget = cast source;
    return result;
  }

  public static function castReturn(source: String): UncheckedCastTarget {
    return cast source;
  }

  public static function castSingleEval(): UncheckedCastTarget {
    final result: UncheckedCastTarget = cast nextSource();
    return result;
  }

  public static function castCrossModuleArgument(source: String): String {
    return UncheckedCastCrossModule.consumeCross(cast source);
  }

  public static function castAssignment(source: String): UncheckedCastTarget {
    var slot: UncheckedCastTarget = new UncheckedCastTarget("init");
    slot = cast source;
    return slot;
  }

  public static function castArrayAndRecord(source: String): {
    final items: Array<UncheckedCastTarget>;
    final item: UncheckedCastTarget;
  } {
    final items: Array<UncheckedCastTarget> = [cast source];
    final rec: {final item: UncheckedCastTarget;} = {item: cast source};
    return {items: items, item: rec.item};
  }

  public static function castSwitchValue(flag: Int,
      source: String): UncheckedCastTarget {
    final result: UncheckedCastTarget = switch flag {
      case 1: cast source;
      case 2: new UncheckedCastTarget("two");
      default: new UncheckedCastTarget("default");
    };
    return result;
  }

  public static function castMemberRead(rawObj: {final label: String;}): String {
    return (cast rawObj : UncheckedCastTarget).label;
  }

  public static function castNullableMemberRead(rawObj: Null<{final label: String;}>): String {
    return (cast rawObj : Null<UncheckedCastTarget>).label;
  }

  public static function castBoundMethod(rawTarget: {
    final label: String;
    function greet(): String;
  }): Void->String {
    return (cast rawTarget : UncheckedCastTarget).greet;
  }

  public static function castDowncast(parent: ParentTarget): ChildTarget {
    final child: ChildTarget = cast parent;
    return child;
  }

  public static function castUnrelatedPrimitive(source: String): Int {
    final numberValue: Int = cast source;
    return numberValue;
  }

  public static function castModeFromInt(raw: Int): CastMode {
    final mode: CastMode = cast raw;
    return mode;
  }

  public static function castModesLocal(raw: Array<String>): Array<CastMode> {
    final modes: Array<CastMode> = cast raw;
    return modes;
  }

  public static function castModesReturn(raw: Array<String>): Array<CastMode> {
    return cast raw;
  }

  static function currentMode(): CastMode {
    return Fast;
  }

  static var savedMode: CastMode = Safe;

  public static function castFromModeSource(): {
    final fromCall: UncheckedCastTarget;
    final fromField: UncheckedCastTarget;
  } {
    final fromCall: UncheckedCastTarget = cast currentMode();
    final fromField: UncheckedCastTarget = cast savedMode;
    return {fromCall: fromCall, fromField: fromField};
  }

  public static function castDirectModeLocalAndReassign(rawA: String,
      rawB: String): CastMode {
    final directInit: CastMode = cast rawA;
    var reassigned: CastMode = Fast;
    reassigned = cast rawB;
    return rawA.length > 0 ? directInit : reassigned;
  }

  public static function takeTagged<T>(entry: {
    final item: T;
    final mode: CastMode;
  }): T {
    return entry.item;
  }

  public static function castGenericTaggedArg(raw: String): Int {
    return takeTagged(cast raw);
  }

  public static function castTsOptionalRecordLiteral(rawOptional: String): TsOptionalTargetHolder {
    return {item: cast rawOptional};
  }

  public static function castTsOptionalFieldAssign(holder: TsOptionalTargetHolder,
      rawOptional: String): TsOptionalTargetHolder {
    holder.item = cast rawOptional;
    return holder;
  }

  public static function takeUndefinableTarget(?item: Undefinable<UncheckedCastTarget>): Undefinable<UncheckedCastTarget> {
    return item;
  }

  public static function takeUndefinableMode(?mode: Undefinable<CastMode>): Undefinable<CastMode> {
    return mode;
  }

  public static function castUndefinableOptionalArgs(rawTarget: String,
      rawMode: String): {
    final target: Undefinable<UncheckedCastTarget>;
    final mode: Undefinable<CastMode>;
  } {
    return {
      target: takeUndefinableTarget(cast rawTarget),
      mode: takeUndefinableMode(cast rawMode)
    };
  }

  public static function castDynamicAccessToTarget(dict: DynamicAccess<String>): UncheckedCastTarget {
    final target: UncheckedCastTarget = cast dict;
    return target;
  }

  public static function castTargetToDynamicInt(target: UncheckedCastTarget): Dynamic<Int> {
    final dict: Dynamic<Int> = cast target;
    return dict;
  }

  public static function castEitherToTarget(either: EitherType<String,
    Int>): UncheckedCastTarget {
    final target: UncheckedCastTarget = cast either;
    return target;
  }

  public static function castTargetToEither(target: UncheckedCastTarget): EitherType<String,
    Int> {
    final either: EitherType<String, Int> = cast target;
    return either;
  }

  public static function castAnyTypedHost(source: String): AnyTypedHost {
    final host: AnyTypedHost = cast source;
    return host;
  }

  public static function castHandlerToParent(handler: ContravariantHandler<ChildTarget>): ContravariantHandler<ParentTarget> {
    final parentHandler: ContravariantHandler<ParentTarget> = cast handler;
    return parentHandler;
  }

  public static function castHandlerToNullable(handler: ContravariantHandler<String>): ContravariantHandler<Null<String>> {
    final nullableHandler: ContravariantHandler<Null<String>> = cast handler;
    return nullableHandler;
  }

  public static function castRichSenderCall(sender: BaseSender): Int {
    (cast sender : RichSenderExtern).send("hi", 2);
    return (cast sender : RichSenderExtern).lastCount;
  }

  public static function castWritableFieldAssign(holder: IReadableHolder,
      next: ParentTarget): ParentTarget {
    (cast holder : MutableHolder).item = next;
    return holder.item;
  }

  public static function castRequiredToOptionalFn(fn: (ParentTarget,
    Int) -> Void): (ChildTarget, ?Int) -> Void {
    final optionalFn: (ChildTarget, ?Int) -> Void = cast fn;
    return optionalFn;
  }

  static inline function runDynamicLoop(items: Array<Int>,
      out: Array<Int>): Dynamic {
    var index = 0;
    while (index < items.length) {
      final current = items[index++];
      if (current == 0)
        continue;
      if (current < 0)
        break;
      out.push(current);
    }
    return null;
  }

  public static function castStatementLoop(items: Array<Int>): Array<Int> {
    final out: Array<Int> = [];
    cast runDynamicLoop(items, out);
    return out;
  }

  public static function castMutableArrayUpcast(children: Array<ChildTarget>): Array<ParentTarget> {
    final parents: Array<ParentTarget> = cast children;
    return parents;
  }

  public static function castMutableArrayNullable(items: Array<String>): Array<Null<String>> {
    final nullableItems: Array<Null<String>> = cast items;
    return nullableItems;
  }

  public static function castReadOnlyToMutableArray(items: ReadOnlyArray<ChildTarget>): Array<ParentTarget> {
    final parents: Array<ParentTarget> = cast items;
    return parents;
  }

  public static function castOneOf2Downcast(value: OneOf2<ParentTarget,
    String>): OneOf2<ChildTarget, String> {
    final narrowed: OneOf2<ChildTarget, String> = cast value;
    return narrowed;
  }

  public static function keepAssignableDependencyList(children: Array<ChildTarget>): DependencyList<ParentTarget> {
    final list: DependencyList<ParentTarget> = cast children;
    return list;
  }

  public static function keepAssignableOneOf2(value: OneOf2<ChildTarget,
    String>): OneOf2<ParentTarget, String> {
    final widened: OneOf2<ParentTarget, String> = cast value;
    return widened;
  }

  public static function keepAssignableReorderedEither(value: EitherType<Int,
    String>): EitherType<String, Int> {
    final reordered: EitherType<String, Int> = cast value;
    return reordered;
  }

  public static function castNarrowedNullOpaqueString(raw: Null<OpaqueString>): String {
    if (raw != null) {
      final narrowed: String = cast raw;
      return narrowed;
    }
    return "fallback";
  }

  public static function keepAssignableUpcast(child: ChildTarget): ParentTarget {
    final parent: ParentTarget = cast child;
    return parent;
  }

  public static function keepAssignableNumeric(count: Int): Float {
    final total: Float = cast count;
    return total;
  }

  public static function keepDynamicSource(raw: Dynamic): UncheckedCastTarget {
    final result: UncheckedCastTarget = cast raw;
    return result;
  }

  public static function invokeDirect(source: String): CrossTarget {
    return UncheckedCastDirect.directCastToCrossTarget(source);
  }

  public static function readDirectValue(): CrossTarget {
    return UncheckedCastDirect.directCastVal;
  }

  public static function readDirectOnlyValue(): CrossTarget {
    return UncheckedCastDirectValue.directOnlyCastVal;
  }

  public static function readDirectOnlyList(): Array<CrossTarget> {
    return UncheckedCastDirectValue.directOnlyCastList;
  }

  static function main() {
    UncheckedCastBoundaryProbe.validate();
    final _ = castLocal("seed");
    final _ = invokeDirect("direct-seed");
    final _ = readDirectValue();
    final _ = readDirectOnlyValue();
    final _ = readDirectOnlyList();
  }
}
