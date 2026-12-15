package syntaxcodeforms;

/**
 * Precedence preservation for unmarked `js.Syntax` receivers and literal
 * operands in both Classic JS and strict TypeScript profiles.
 *
 * Why: `#312` (`LeadingComment.value`) grouped raw syntax placed inside a
 * leading comment marker, while unmarked `js.Syntax.typeof(x).length` still
 * emitted `typeof(x).length` (returning `"number"` and failing strict TS with
 * TS2322) and `2 * js.Syntax.code("3 + 4")` emitted `2 * 3 + 4` (10 instead
 * of 14). Direct statement syntax and atomic templates (`Object.toString`,
 * `Array.isArray({0})`, `'four'`) must stay unwrapped.
 */
class SyntaxPrecedence {
  static function nonConstantString(value: String): String
    return value;

  static function nonConstantInt(value: Int): Int
    return value;

  static function nullableInt(value: Null<Int>): Null<Int>
    return value;

  static function nonConstantBool(value: Bool): Bool
    return value;

  public static function run(): Array<String> {
    final out: Array<String> = [];
    final x: String = nonConstantString("x");
    final a: Int = nonConstantInt(3);
    final b: Int = nonConstantInt(4);
    final yes: Bool = nonConstantBool(true);
    final no: Bool = nonConstantBool(false);

    // Direct statement syntax must remain unwrapped.
    js.Syntax.code("Reflect.set(globalThis, '__syntaxPrecedenceStmt', 1 + 2)");
    js.Syntax.plainCode("Reflect.set(globalThis, '__syntaxPrecedencePlain', 3 + 4)");
    final stmtVal: Int = js.Syntax.code("Reflect.get(globalThis, '__syntaxPrecedenceStmt')");
    final plainStmtVal: Int = js.Syntax.plainCode("Reflect.get(globalThis, '__syntaxPrecedencePlain')");
    out.push(Std.string(stmtVal));
    out.push(Std.string(plainStmtVal));

    // Unmarked `js.Syntax.typeof` receivers.
    final typeLen: Int = js.Syntax.typeof(x).length;
    out.push(Std.string(typeLen));
    final typeHead: String = js.Syntax.typeof(x).charAt(0);
    out.push(typeHead);
    final nullableType: Null<String> = js.Syntax.typeof(x);
    final nullableTypeLen: Int = (js.Syntax.typeof(x) : Null<String>).length;
    out.push(Std.string(nullableType != null && nullableTypeLen == 6));

    // Unmarked `js.Syntax.code` and `js.Syntax.plainCode` arithmetic/unary operands.
    final rightMul: Int = 2 * (js.Syntax.code("3 + 4") : Int);
    out.push(Std.string(rightMul));
    final leftMul: Int = (js.Syntax.code("3 + 4") : Int) * 2;
    out.push(Std.string(leftMul));
    final argMul: Int = 2 * (js.Syntax.code("{0} + {1}", a, b) : Int);
    out.push(Std.string(argMul));
    final plainMul: Int = 2 * (js.Syntax.plainCode("3 + 4") : Int);
    out.push(Std.string(plainMul));
    final negated: Int = -(js.Syntax.code("3 + 4") : Int);
    out.push(Std.string(negated));
    final logicalNot: Bool = !(js.Syntax.code("{0} && {1}", yes, no) : Bool);
    out.push(Std.string(logicalNot));

    // Non-atomic zero-arg raw receivers and typed raw callees.
    final typedReceiverLen: Int = (js.Syntax.code("'a' + 'b'") : String).length;
    out.push(Std.string(typedReceiverLen));
    final plainReceiverLen: Int = (js.Syntax.plainCode("'a' + 'b'") : String)
      .length;
    out.push(Std.string(plainReceiverLen));
    final typedCallee: Int = (js.Syntax.code("{0} ? Math.floor : Math.abs",
      no) : Int->Int)(-6);
    out.push(Std.string(typedCallee));

    // Null comparison, nullable relational comparison, and nested raw placeholders.
    final nonNullRaw: Bool = (js.Syntax.code("{0} || 'ok'",
      no) : Null<String>) != null;
    out.push(Std.string(nonNullRaw));
    final maybeFive = nullableInt(5);
    final relCheck: Bool = maybeFive < (js.Syntax.code("3 + 4"):Int);
    out.push(Std.string(relCheck));
    final nestedMul: Int = js.Syntax.code("{0} * 2",
      (js.Syntax.code("3 + 4") : Int));
    out.push(Std.string(nestedMul));
    final nestedTypeLen: Int = js.Syntax.code("{0}.length",
      js.Syntax.typeof(x));
    out.push(Std.string(nestedTypeLen));
    final identityTypeLen: Int = (js.Syntax.code("{0}",
      js.Syntax.typeof(x)) : String).length;
    out.push(Std.string(identityTypeLen));

    // `js.Syntax.delete` as a receiver.
    final box: Dynamic = {k: 1};
    final deletedText: String = (cast js.Syntax.delete(box,
      "k") : Dynamic).toString();
    out.push(deletedText);

    // Atomic templates stay unwrapped in operators.
    final notArray: Bool = !(js.Syntax.code("Array.isArray({0})", x) : Bool);
    out.push(Std.string(notArray));
    final fnVal: () -> String = () -> x;
    final notObjectToString: Bool = fnVal != js.Syntax.code("Object.toString");
    out.push(Std.string(notObjectToString));

    return out;
  }
}
