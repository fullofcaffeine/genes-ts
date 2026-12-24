package syntaxcodeforms;

@:keep
private class BoxA {
  public final tag: String;

  public function new(tag: String) {
    this.tag = tag;
  }
}

@:keep
private class BoxB {
  public final tag: String;

  public function new(tag: String) {
    this.tag = tag;
  }
}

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
  static var steps = 0;

  static function step(): Int
    return ++steps;

  static function pickFirst(value: Null<Int>): Int
    return value == null ? 1 : value;

  static function pickSecond(value: Null<Int>): Int
    return (value == null ? 0 : value) + 2;

  static function nullableRecord(value: Null<{k: String}>): Null<{k: String}>
    return value;

  static function nullableBoxClass(value: Null<Class<BoxB>>): Null<Class<BoxB>>
    return value;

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
    // TS-cast/bridged call path (`TsModuleEmitter.emitCallCallee`) passing `null`
    // to a nullable parameter on a raw-syntax ternary callee.
    final bridgedCallYes: Int = (js.Syntax.code("{0} ? {1} : {2}", yes,
      pickFirst, pickSecond) : Null<Int>->Int)(null);
    final bridgedCallNo: Int = (js.Syntax.code("{0} ? {1} : {2}", no,
      pickFirst, pickSecond) : Null<Int>->Int)(null);
    out.push(Std.string(bridgedCallYes));
    out.push(Std.string(bridgedCallNo));

    // Value-position `TIf` with non-atomic raw-syntax condition and branches.
    final condResult: String = (js.Syntax.code("{0} ? false : true",
      yes) : Bool) ? "wrong" : "right";
    out.push(condResult);
    steps = 0;
    final branchResult: Int = yes ? (js.Syntax.code("{0}(), 20",
      step) : Int) : (js.Syntax.code("{0}(), 40", step) : Int);
    out.push(Std.string(branchResult) + ":" + Std.string(steps));

    // `js.Syntax.field`, `js.Syntax.delete`, `js.Syntax.construct`, and
    // `js.Syntax.instanceof` with non-atomic raw-syntax receivers/RHS operands.
    final emptyRec = nullableRecord(null);
    final fallbackRec: {k: String} = {k: "found"};
    final rawFieldVal: String = js.Syntax.field(js.Syntax.code("{0} || {1}",
      emptyRec, fallbackRec), "k");
    out.push(rawFieldVal);
    final delTarget: Dynamic = {k: 1};
    final delRawOk: Bool = js.Syntax.delete(js.Syntax.code("{0} || {1}",
      emptyRec, delTarget), "k");
    out.push(Std.string(delRawOk && !Reflect.hasField(delTarget, "k")));
    final built: {tag: String} = js.Syntax.construct(js.Syntax.code("{0} ? {1} : {2}",
      no, BoxA, BoxB), "ok");
    out.push(built.tag);
    final nullCtor = nullableBoxClass(null);
    final isBoxB: Bool = js.Syntax.instanceof(built,
      js.Syntax.code("{0} || {1}", nullCtor, BoxB));
    out.push(Std.string(isBoxB));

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

    // Already-parenthesized templates stay single-wrapped, while compound
    // templates whose first `(` closes before the end still group cleanly.
    final singleParenOperand: String = "v:"
      + (js.Syntax.code("({0})", x) : String);
    out.push(singleParenOperand);
    final singleParenReceiver: Int = (js.Syntax.code("({0})",
      x) : String).length;
    out.push(Std.string(singleParenReceiver));
    final splitParenMul: Int = 2 * (js.Syntax.code("({0}) + ({1})", a,
      b) : Int);
    out.push(Std.string(splitParenMul));

    // Simple unary `typeof <atomic>` templates stay unwrapped in binary/unary
    // operators, while receiver position and compound `typeof` templates still
    // group cleanly.
    final rawTypeofEq: Bool = (js.Syntax.code("typeof globalThis") : String) == "object";
    out.push(Std.string(rawTypeofEq));
    final rawTypeofReceiver: Int = (js.Syntax.code("typeof globalThis") : String)
      .length;
    out.push(Std.string(rawTypeofReceiver));
    final rawTypeofNested: Int = js.Syntax.code("{0}.length",
      js.Syntax.code("typeof globalThis"));
    out.push(Std.string(rawTypeofNested));
    final rawTypeofCompound: Bool = (js.Syntax.code("typeof globalThis + '!'") : String) == "object!";
    out.push(Std.string(rawTypeofCompound));

    return out;
  }
}
