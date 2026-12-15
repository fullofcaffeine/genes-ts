package tests;

import genes.ts.Undefinable;
import genes.ts.Unknown;
import genes.ts.UnknownNarrow;
import tink.unit.Assert.*;

enum OptionalStyleAlign {
  Left;
  Center;
  Custom(px: Int);
}

typedef OptionalStyleRecord = {
  @:ts.optional final ?size: Float;
  @:ts.optional final ?align: OptionalStyleAlign;
}

@:asserts
class TestUnknownNarrowing {
  public function new() {}

  static inline function inlineFallback(value: Null<Int>): Int {
    return value ?? 0;
  }

  static function renderValuePrefix(value: Undefinable<Int>): String {
    return "value:" + value.orNull();
  }

  static function renderValueSuffix(value: Undefinable<Int>): String {
    return value.orNull() + ":tail";
  }

  static function eitherNotTrue(a: Undefinable<Bool>,
      b: Undefinable<Bool>): Bool {
    return a.orNull() != true || b.orNull() != true;
  }

  static function allThreeTrue(a: Undefinable<Bool>, b: Undefinable<Bool>,
      c: Undefinable<Bool>): Bool {
    return a.orNull() == true && b.orNull() == true && c.orNull() == true;
  }

  static function buildNonNullStyle(title: Bool, heading: Bool,
      centered: Bool, custom: Bool): OptionalStyleRecord {
    return {
      size: title ? 28.0 : heading ? 22.0 : 17.0,
      align: centered ? OptionalStyleAlign.Center : custom ? OptionalStyleAlign.Custom(4) : OptionalStyleAlign.Left
    };
  }

  static function buildNullThenStyle(useNull: Bool): OptionalStyleRecord {
    return {
      size: useNull ? null : 17.0
    };
  }

  static function buildNullableConditionalStyle(useMaybe: Bool,
      maybeSize: Null<Float>): OptionalStyleRecord {
    return {
      size: useMaybe ? maybeSize : 17.0
    };
  }

  static function buildAssignedNullableStyle(maybeSize: Null<Float>): OptionalStyleRecord {
    var cached: Null<Float> = 1.0;
    final record: OptionalStyleRecord = {
      size: cached = maybeSize
    };
    return record;
  }

  #if genes.ts
  static function rawSizeIsUndefined(record: OptionalStyleRecord): Bool {
    // Reading `record.size` through Haxe normalizes optional TS properties back
    // to `null`; observe the raw own property value directly at the boundary.
    return js.Syntax.code('({0}).size === undefined', record);
  }
  #end

  public function testPrimitiveNarrowing() {
    asserts.assert(UnknownNarrow.string(Unknown.fromBoundary("Ada")) == "Ada");
    asserts.assert(UnknownNarrow.string(Unknown.fromBoundary(42)) == null);
    asserts.assert(UnknownNarrow.bool(Unknown.fromBoundary(true)) == true);
    asserts.assert(UnknownNarrow.number(Unknown.fromBoundary(Math.POSITIVE_INFINITY)) == Math.POSITIVE_INFINITY);
    asserts.assert(UnknownNarrow.finiteNumber(Unknown.fromBoundary(Math.POSITIVE_INFINITY)) == null);
    asserts.assert(UnknownNarrow.safeInteger(Unknown.fromBoundary(9007199254740991.0)) == 9007199254740991.0);
    asserts.assert(UnknownNarrow.int32(Unknown.fromBoundary(2147483647)) == 2147483647);
    asserts.assert(UnknownNarrow.int32(Unknown.fromBoundary(2147483648.0)) == null);
    return asserts.done();
  }

  public function testArrayAndRecordNarrowing() {
    final array = UnknownNarrow.array(Unknown.fromBoundary(["first", "second"]));
    if (array == null) {
      asserts.assert(false);
      return asserts.done();
    }
    asserts.assert(array.length == 2);
    asserts.assert(UnknownNarrow.string(array.get(0)) == "first");

    final record = UnknownNarrow.record(Unknown.fromBoundary({
      name: "Grace",
      age: 37
    }));
    if (record == null) {
      asserts.assert(false);
      return asserts.done();
    }
    asserts.assert(record.hasOwn("name"));
    asserts.assert(!record.hasOwn("missing"));
    asserts.assert(UnknownNarrow.string(record.get("name")) == "Grace");
    asserts.assert(UnknownNarrow.isUndefined(record.get("missing")));
    asserts.assert(record.keys().join(",") == "name,age");

    asserts.assert(UnknownNarrow.record(Unknown.fromBoundary(["not", "record"])) == null);
    return asserts.done();
  }

  public function testNullAndUndefinedChecks() {
    asserts.assert(UnknownNarrow.isNull(Unknown.fromBoundary(null)));
    asserts.assert(!UnknownNarrow.isUndefined(Unknown.fromBoundary(null)));
    asserts.assert(UnknownNarrow.isUndefined(Unknown.fromBoundary(Undefinable.absent())));
    return asserts.done();
  }

  /**
   * Protects nullish normalization when it is immediately compared with null.
   *
   * `orNull()` emits `{0} ?? null`; both targets must group that hidden operator
   * before `!= null`, otherwise a present object becomes the comparison result
   * instead of the boolean promised by Haxe's typed expression.
   */
  public function testOrNullComparisonPrecedence() {
    final present: Undefinable<{project: String}> = {project: "genes"};
    final absent: Undefinable<{project: String}> = Undefinable.absent();
    final hasPresent: Bool = present.orNull() != null;
    final hasAbsent: Bool = absent.orNull() != null;
    asserts.assert(hasPresent == true);
    asserts.assert(hasAbsent == false);
    return asserts.done();
  }

  /**
   * Protects nullish helper and inlined `??` grouping inside concatenation and
   * arithmetic operators across both TypeScript and classic JavaScript output.
   */
  public function testOrNullConcatenationPrecedence() {
    final present: Undefinable<Int> = 42;
    final absent: Undefinable<Int> = Undefinable.absent();
    asserts.assert(renderValuePrefix(present) == "value:42");
    asserts.assert(renderValuePrefix(absent) == "value:null");
    asserts.assert(renderValueSuffix(present) == "42:tail");
    asserts.assert(renderValueSuffix(absent) == "null:tail");
    asserts.assert((present.orNull()) + ":grouped" == "42:grouped");

    final maybeCount: Null<Int> = null;
    final presentCount: Null<Int> = 3;
    asserts.assert("sum:" + inlineFallback(maybeCount) == "sum:0");
    asserts.assert("sum:" + inlineFallback(presentCount) == "sum:3");
    asserts.assert(2 * inlineFallback(presentCount) == 6);
    asserts.assert(2 * inlineFallback(maybeCount) == 0);
    return asserts.done();
  }

  /**
   * Protects non-null equality, logical combinations, relational comparisons,
   * and unary negation on `Undefinable.orNull()` values.
   */
  public function testOrNullBooleanAndLogicalPrecedence() {
    final absentBool: Undefinable<Bool> = Undefinable.absent();
    asserts.assert(eitherNotTrue(true, true) == false);
    asserts.assert(eitherNotTrue(true, false) == true);
    asserts.assert(eitherNotTrue(false, true) == true);
    asserts.assert(eitherNotTrue(absentBool, true) == true);
    asserts.assert(eitherNotTrue(true, absentBool) == true);
    asserts.assert(eitherNotTrue(absentBool, absentBool) == true);

    asserts.assert(allThreeTrue(true, true, true) == true);
    asserts.assert(allThreeTrue(true, false, true) == false);
    asserts.assert(allThreeTrue(true, absentBool, true) == false);

    final trueBool: Undefinable<Bool> = true;
    final falseBool: Undefinable<Bool> = false;
    asserts.assert((!absentBool.orNull()) == true);
    asserts.assert((!trueBool.orNull()) == false);
    asserts.assert((!falseBool.orNull()) == true);

    final big: Undefinable<Int> = 42;
    final missingInt: Undefinable<Int> = Undefinable.absent();
    asserts.assert((big.orNull() > 10) == true);
    asserts.assert((missingInt.orNull() > 10) == false);
    return asserts.done();
  }

  /**
   * Protects `@:ts.optional` property initializers built from conditionals.
   *
   * Non-null conditional branches (numbers, nested conditionals, enum values)
   * must not receive unreachable `?? undefined` suffixes (`TS2869`), while
   * nullable conditionals must group the whole conditional before `?? undefined`
   * so a `null` branch normalizes to `undefined` instead of binding `??` onto
   * only the last branch.
   */
  public function testTsOptionalConditionalPrecedence() {
    final titleStyle = buildNonNullStyle(true, false, true, false);
    final headingStyle = buildNonNullStyle(false, true, false, true);
    final bodyStyle = buildNonNullStyle(false, false, false, false);
    asserts.assert(titleStyle.size == 28.0);
    asserts.assert(headingStyle.size == 22.0);
    asserts.assert(bodyStyle.size == 17.0);
    asserts.assert(switch titleStyle.align {
      case Center: true;
      default: false;
    });
    asserts.assert(switch headingStyle.align {
      case Custom(4): true;
      default: false;
    });
    asserts.assert(switch bodyStyle.align {
      case Left: true;
      default: false;
    });

    final nullThen = buildNullThenStyle(true);
    final presentElse = buildNullThenStyle(false);
    asserts.assert(nullThen.size == null);
    asserts.assert(presentElse.size == 17.0);
    #if genes.ts
    asserts.assert(rawSizeIsUndefined(nullThen) == true);
    #end

    final nullableMissing = buildNullableConditionalStyle(true, null);
    final nullablePresent = buildNullableConditionalStyle(true, 28.0);
    final nullableFallback = buildNullableConditionalStyle(false, null);
    asserts.assert(nullableMissing.size == null);
    asserts.assert(nullablePresent.size == 28.0);
    asserts.assert(nullableFallback.size == 17.0);
    #if genes.ts
    asserts.assert(rawSizeIsUndefined(nullableMissing) == true);
    #end

    final assignedMissing = buildAssignedNullableStyle(null);
    final assignedPresent = buildAssignedNullableStyle(19.5);
    asserts.assert(assignedMissing.size == null);
    asserts.assert(assignedPresent.size == 19.5);
    #if genes.ts
    asserts.assert(rawSizeIsUndefined(assignedMissing) == true);
    #end
    return asserts.done();
  }
}
