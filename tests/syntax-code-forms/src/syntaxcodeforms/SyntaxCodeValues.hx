package syntaxcodeforms;

/**
 * `js.Syntax.code` calls with value arguments (operator precedence and brace
 * escaping) plus `js.Syntax.plainCode` calls.
 *
 * Why: Genes previously printed `js.Syntax.code` with value arguments using a
 * simpler parser that omitted Haxe's operator parentheses and `{{`/`}}`
 * unescaping, causing `(a + b) * 2` to evaluate as `a + b * 2` and `{{0}}` to
 * interpolate argument 0 instead of printing `{0}`. `js.Syntax.plainCode` was
 * also unsupported.
 *
 * Every runtime value here must match stock Haxe (`-D genes.disable`) in both
 * Classic JS and TypeScript profiles without falling back to Haxe's printer.
 */
class SyntaxCodeValues {
  static inline final PLAIN_TEMPLATE = "'inline-{{0}}-{0}'";

  static function nonZero(value: Int): Int
    return value;

  static function flag(value: Bool): Bool
    return value;

  public static function run(): Array<String> {
    final out: Array<String> = [];
    final a = nonZero(1);
    final b = nonZero(2);
    final c = nonZero(5);
    final truth = flag(true);
    final falsity = flag(false);

    // Operator-expression arguments must be parenthesized like stock Haxe.
    final scaled: Int = js.Syntax.code("{0} * 2", a + b);
    out.push(Std.string(scaled));
    final negatedOr: Bool = js.Syntax.code("!{0}", truth || falsity);
    out.push(Std.string(negatedOr));
    final ternaryScaled: Int = js.Syntax.code("{0} * 2", truth ? a + b : c);
    out.push(Std.string(ternaryScaled));
    final unaryMethod: String = js.Syntax.code("{0}.toString()", -c);
    out.push(unaryMethod);
    final castBinop: Int = js.Syntax.code("{0} * 2", (cast(a + b) : Int));
    out.push(Std.string(castBinop));

    // Escaped braces (`{{` / `}}`) and Haxe integer placeholder forms with values.
    final jsonWithBraces: String = js.Syntax.code("JSON.stringify([{{a: {0}}}, {{}}, '{{0}}'])",
      a
      + b);
    out.push(jsonWithBraces);
    final mixedBraces: String = js.Syntax.code("{0} + ':{{0}}'", "v");
    out.push(mixedBraces);
    final radixPlaceholders: String = js.Syntax.code("JSON.stringify({{x: {0x0}, y: {+1}}})",
      a
      + b, b * 3);
    out.push(radixPlaceholders);

    // `js.Syntax.plainCode` writes its string constant verbatim (no brace
    // unescaping and no placeholder substitution) in statement and value slots.
    js.Syntax.plainCode("Reflect.set(globalThis, '__syntaxPlainCode', '{{0}} {0}')");
    final plainStmt: String = js.Syntax.plainCode("Reflect.get(globalThis, '__syntaxPlainCode')");
    out.push(plainStmt);
    final plainValue: String = js.Syntax.plainCode("'{{0}} {0}'");
    out.push(plainValue);
    final plainInline: String = js.Syntax.plainCode(PLAIN_TEMPLATE);
    out.push(plainInline);
    return out;
  }

  public static function main(): Void {
    js.Syntax.code("console.log({0})", "syntax-values:" + run().join("|"));
  }
}
