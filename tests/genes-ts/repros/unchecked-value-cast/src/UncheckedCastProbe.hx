import UncheckedCastCrossModule.CrossTarget;

class ParentTarget {
  public final kind: String;

  public function new(kind: String) {
    this.kind = kind;
  }
}

class ChildTarget extends ParentTarget {
  public final extra: Int;

  public function new(kind: String, extra: Int) {
    super(kind);
    this.extra = extra;
  }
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
 * assignments, collections, switch values, member accesses, and closures.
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

  static function main() {
    UncheckedCastBoundaryProbe.validate();
    final _ = castLocal("seed");
    final _ = invokeDirect("direct-seed");
  }
}
