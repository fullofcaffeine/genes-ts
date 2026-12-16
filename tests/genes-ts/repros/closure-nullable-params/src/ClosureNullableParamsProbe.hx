class ClosureNullableParamsProbe {
  static function main(): Void {
    final results = runAll();
    for (entry in results) {
      if (!entry.ok)
        throw 'Failed assertion: ${entry.name} (expected ${entry.expected}, actual ${entry.actual})';
    }
  }

  public static function unguardedLeading(): (?Int, String) -> Int {
    return (?a: Int, b: String) -> a + b.length;
  }

  public static function unguardedLeadingFn(): (?Int, String) -> Int {
    return function(?a: Int, b: String) return a + b.length;
  }

  public static function unguardedTrailing(): (Int, ?Int) -> Int {
    return (a: Int, ?b: Int) -> a + b;
  }

  public static function unguardedTrailingFn(): (Int, ?Int) -> Int {
    return function(a: Int, ?b: Int) return a + b;
  }

  public static function defaultedLeading(): (?Int, String) -> Int {
    return (?a: Int = 1, b: String) -> a + b.length;
  }

  public static function defaultedIdentity(): (?Int) -> Int {
    return (?a: Int = 1) -> a;
  }

  public static function guardedReassign(): (?Int, String) -> Int {
    return (?a: Int, b: String) -> {
      if (a == null)
        a = 1;
      return a + b.length;
    };
  }

  public static function guardedEarlyReturn(): (?Int, String) -> Int {
    return (?a: Int, b: String) -> {
      if (a == null)
        return b.length;
      return a + b.length;
    };
  }

  public static function invalidatedDefault(reset: Bool): (?Int) -> Int {
    return (?a: Int = 5) -> {
      if (reset)
        a = null;
      return a + 2;
    };
  }

  public static function nestedClosureCapture(): (?Int) -> (() -> Int) {
    return (?a: Int = 3) -> (() -> a + 4);
  }

  public static function reassignedLocalFromDefaultedParam(reset: Bool): (?Int) ->
    Null<Int> {
    return (?a: Int = 1) -> {
      var current: Null<Int> = a;
      if (reset)
        current = null;
      return current;
    };
  }

  @:ts.returnType("number | null")
  static function hostNullableInt(): Int {
    return 1;
  }

  public static function compoundRhsWithNullableOverride(flag: Bool): (?Int) ->
    Int {
    return (?a: Int) -> {
      if (a == null)
        a = flag ? hostNullableInt() : 1;
      return a + 2;
    };
  }

  public static function blockRhsWithNullableOverride(): (?Int) -> Int {
    return (?a: Int) -> {
      if (a == null)
        a = {
          final tmp = 0;
          tmp == 0 ? hostNullableInt() : 1;
        };
      return a + 2;
    };
  }

  public static function wrappedCalleeOverride(): (?Int) -> Int {
    return (?a: Int) -> {
      if (a == null)
        a = (hostNullableInt)();
      return a + 2;
    };
  }

  public static function defaultedParamAssignOp(): (?Int) -> Int {
    return (?a: Int = 5) -> {
      a += 2;
      return a;
    };
  }

  public static function wrappedAndRawAssignOp(?a: Int, ?b: Int): Int {
    var x: Null<Int> = a;
    x += 2;
    var y: Null<Int> = b;
    y *= (js.Syntax.code("1 + 2") : Int);
    return x + y;
  }

  public static function nullableIncrementPrefixValue(): (?Int) -> Int {
    return (?a: Int) -> ++a * 2;
  }

  public static function nullableIncrementPostfixValue(): (?Int) -> Int {
    return (?a: Int) -> a++ + 10;
  }

  public static function nullableIncrementStatement(): (?Int) -> Int {
    return (?a: Int) -> {
      a++;
      return a > 0 ? a : 0;
    };
  }

  public static function nullableDecrementPostfixValue(): (?Int) -> Int {
    return (?a: Int) -> a-- + 10;
  }

  public static function nullableIncrementShadowSafe(): (?Int) -> Int {
    return (?_v: Int) -> _v++ + 5;
  }

  public static function arithmeticAndUnary(?a: Int, ?b: Int, c: Int): Int {
    final sum = (a + b) - (-a) + (~b) + ((a * 2) | (b & 3));
    var total = c;
    total += a;
    var local = b;
    local += 2;
    local *= c + 1;
    return sum + total + local;
  }

  public static function stringConcat(?a: Int): String {
    return "" + a + ":" + (a + "");
  }

  public static function narrowedRelational(?a: Int): Bool {
    if (a == null)
      return false;
    return a > 0;
  }

  public static function runAll(): Array<{
    name: String,
    expected: String,
    actual: String,
    ok: Bool
  }> {
    final checks = new Array<{
      name: String,
      expected: String,
      actual: String,
      ok: Bool
    }>();
    inline function check(name: String, actual: String,
        expected: String): Void {
      checks.push({
        name: name,
        expected: expected,
        actual: actual,
        ok: actual == expected
      });
    }

    final leadArrow = unguardedLeading();
    final leadFn = unguardedLeadingFn();
    final trailArrow = unguardedTrailing();
    final trailFn = unguardedTrailingFn();
    check("leading-arrow-value", Std.string(leadArrow(4, "hi")), "6");
    check("leading-arrow-null", Std.string(leadArrow(null, "hi")), "2");
    check("leading-fn-null", Std.string(leadFn(null, "abc")), "3");
    check("trailing-arrow-value", Std.string(trailArrow(4, 5)), "9");
    check("trailing-arrow-null", Std.string(trailArrow(4, null)), "4");
    check("trailing-fn-null", Std.string(trailFn(7, null)), "7");

    final defLead = defaultedLeading();
    final defId = defaultedIdentity();
    check("defaulted-leading-null", Std.string(defLead(null, "--")), "3");
    check("defaulted-leading-value", Std.string(defLead(5, "--")), "7");
    check("defaulted-identity-omitted", Std.string(defId()), "1");
    check("defaulted-identity-value", Std.string(defId(9)), "9");

    final reassign = guardedReassign();
    final early = guardedEarlyReturn();
    check("guarded-reassign-null", Std.string(reassign(null, "--")), "3");
    check("guarded-reassign-value", Std.string(reassign(4, "--")), "6");
    check("guarded-early-null", Std.string(early(null, "--")), "2");
    check("guarded-early-value", Std.string(early(4, "--")), "6");

    final invReset = invalidatedDefault(true);
    final invKeep = invalidatedDefault(false);
    check("invalidated-default-reset", Std.string(invReset()), "2");
    check("invalidated-default-keep", Std.string(invKeep()), "7");

    final nested = nestedClosureCapture();
    check("nested-capture-default", Std.string(nested()()), "7");
    check("nested-capture-value", Std.string(nested(10)()), "14");

    final mutReset = reassignedLocalFromDefaultedParam(true);
    final mutKeep = reassignedLocalFromDefaultedParam(false);
    check("reassigned-local-reset", Std.string(mutReset(4)), "null");
    check("reassigned-local-keep", Std.string(mutKeep()), "1");

    final compTrue = compoundRhsWithNullableOverride(true);
    final compFalse = compoundRhsWithNullableOverride(false);
    check("compound-rhs-true", Std.string(compTrue(null)), "3");
    check("compound-rhs-false", Std.string(compFalse(null)), "3");
    check("block-rhs-null", Std.string(blockRhsWithNullableOverride()(null)),
      "3");
    check("wrapped-callee-null", Std.string(wrappedCalleeOverride()(null)),
      "3");

    final defAssignOp = defaultedParamAssignOp();
    check("defaulted-assign-op-default", Std.string(defAssignOp()), "7");
    check("defaulted-assign-op-value", Std.string(defAssignOp(10)), "12");
    check("wrapped-raw-assign-op-null",
      Std.string(wrappedAndRawAssignOp(null, 2)), "8");
    check("wrapped-raw-assign-op-values",
      Std.string(wrappedAndRawAssignOp(3, 4)), "17");

    check("inc-prefix-null", Std.string(nullableIncrementPrefixValue()(null)),
      "2");
    check("inc-prefix-value", Std.string(nullableIncrementPrefixValue()(4)),
      "10");
    check("inc-postfix-null",
      Std.string(nullableIncrementPostfixValue()(null)), "10");
    check("inc-postfix-value", Std.string(nullableIncrementPostfixValue()(4)),
      "14");
    check("inc-stmt-null", Std.string(nullableIncrementStatement()(null)), "1");
    check("inc-stmt-value", Std.string(nullableIncrementStatement()(4)), "5");
    check("dec-postfix-null",
      Std.string(nullableDecrementPostfixValue()(null)), "10");
    check("dec-postfix-value", Std.string(nullableDecrementPostfixValue()(4)),
      "14");
    check("inc-shadow-safe-null",
      Std.string(nullableIncrementShadowSafe()(null)), "5");
    check("inc-shadow-safe-value",
      Std.string(nullableIncrementShadowSafe()(3)), "8");

    check("arithmetic-unary-nulls",
      Std.string(arithmeticAndUnary(null, null, 2)), "7");
    check("arithmetic-unary-values", Std.string(arithmeticAndUnary(3, 1, 2)),
      "26");
    check("string-concat-null", stringConcat(null), "null:null");
    check("string-concat-value", stringConcat(8), "8:8");
    check("narrowed-relational-null", Std.string(narrowedRelational(null)),
      "false");
    check("narrowed-relational-pos", Std.string(narrowedRelational(3)), "true");
    check("direct-module-value-null",
      Std.string(DirectNullableAdder.moduleAddNullable(null, 5)), "5");
    check("direct-module-value-num",
      Std.string(DirectNullableAdder.moduleAddNullable(3, 5)), "8");

    return checks;
  }
}
