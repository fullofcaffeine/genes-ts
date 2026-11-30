package inc;

/**
 * Names `inc.ExclAlone` and `inc.ExclAloneLate` only in typedef fields, so its
 * plan has type-only edges to both lone enums (genes-rhz0). When `exclude()`
 * makes either enum extern, its `import type` leaves this module's output.
 */
typedef ExclHintAloneShape = {
  final ?early: inc.ExclAlone;
  final ?late: inc.ExclAloneLate;
}

@:keep
class ExclHintAlone {
  public static function run(): String {
    final hint: Null<ExclHintAloneShape> = null;
    return hint == null ? "alone" : "hint";
  }
}
