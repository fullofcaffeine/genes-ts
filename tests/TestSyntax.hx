package tests;

import tink.unit.Assert.*;

@:native('React.Component')
extern class ComponentA {}

@:jsRequire('react', 'Component')
@:native('React.Component')
extern class ComponentB {}

abstract Foo(String) {
  public inline function new()
    this = '';

  public function foo() {
    return '100';
  }
}

@:asserts
class TestSyntax {
  public function new() {}

  static var precedenceSteps = 0;

  static function precedenceStep(): Int
    return ++precedenceSteps;

  static function nullablePickFirst(value: Null<Int>): Int
    return value == null ? 1 : value;

  static function nullablePickSecond(value: Null<Int>): Int
    return (value == null ? 0 : value) + 2;

  static function nonConstantFlag(value: Bool): Bool
    return value;

  static function nullableTagRecord(value: Null<{k: String}>): Null<{k: String}>
    return value;

  // benmerckx/genes#17
  public function testCode() {
    return assert(js.Syntax.code("parseFloat({0})", new Foo().foo()) == 100);
  }

  // benmerckx/genes#57
  public function testGlobal() {
    Reflect.setField(js.Lib.global, "a", 1);
    asserts.assert(js.Lib.global.a == 1);
    asserts.assert(js.Syntax.code('{0}', js.Lib.global.a) == 1);
    return asserts.done();
  }

  // benmerckx/genes#27
  public function testCodeTypeAccessor() {
    asserts.assert(js.Syntax.code('{0}', ComponentA) == ComponentA);
    asserts.assert(js.Syntax.code('{0}', ComponentB) == ComponentB);
    return asserts.done();
  }

  public function testUnmarkedSyntaxPrecedence() {
    final x: String = "x";
    final typeLen: Int = js.Syntax.typeof(x).length;
    final scaled: Int = 2 * (js.Syntax.code("3 + 4") : Int);
    final scaledLeft: Int = (js.Syntax.code("3 + 4") : Int) * 2;
    final plainScaled: Int = 2 * (js.Syntax.plainCode("3 + 4") : Int);
    final negated: Int = -(js.Syntax.code("3 + 4") : Int);
    final typedLen: Int = (js.Syntax.code("'a' + 'b'") : String).length;
    final useFloor: Bool = nonConstantFlag(false);
    final yes: Bool = nonConstantFlag(true);
    final callResult: Int = (js.Syntax.code("{0} ? Math.floor : Math.abs",
      useFloor) : Int->Int)(-6);
    final bridgedYes: Int = (js.Syntax.code("{0} ? {1} : {2}", yes,
      nullablePickFirst, nullablePickSecond) : Null<Int>->Int)(null);
    final bridgedNo: Int = (js.Syntax.code("{0} ? {1} : {2}", useFloor,
      nullablePickFirst, nullablePickSecond) : Null<Int>->Int)(null);
    final condBranch: String = (js.Syntax.code("{0} ? false : true",
      yes) : Bool) ? "wrong" : "right";
    precedenceSteps = 0;
    final commaBranch: Int = yes ? (js.Syntax.code("{0}(), 20",
      precedenceStep) : Int) : (js.Syntax.code("{0}(), 40",
        precedenceStep) : Int);
    final emptyRec = nullableTagRecord(null);
    final fallbackRec: {k: String} = {k: "found"};
    final fieldVal: String = js.Syntax.field(js.Syntax.code("{0} || {1}",
      emptyRec, fallbackRec), "k");
    final delBox: {?k: Int} = {k: 1};
    final delOk: Bool = js.Syntax.delete(js.Syntax.code("{0} || {1}",
      emptyRec, delBox), "k");
    final constructed: {tag: String} = js.Syntax.construct(js.Syntax.code("{0} ? {1} : {2}",
      useFloor, TestSyntaxBoxA, TestSyntaxBoxB),
      "ok");
    final nullCtor: Null<Class<TestSyntaxBoxB>> = useFloor ? TestSyntaxBoxB : null;
    final isBoxB: Bool = js.Syntax.instanceof(constructed,
      js.Syntax.code("{0} || {1}", nullCtor, TestSyntaxBoxB));
    asserts.assert(typeLen == 6);
    asserts.assert(scaled == 14);
    asserts.assert(scaledLeft == 14);
    asserts.assert(plainScaled == 14);
    asserts.assert(negated == -7);
    asserts.assert(typedLen == 2);
    asserts.assert(callResult == 6);
    asserts.assert(bridgedYes == 1);
    asserts.assert(bridgedNo == 2);
    asserts.assert(condBranch == "right");
    asserts.assert(commaBranch == 20 && precedenceSteps == 1);
    asserts.assert(fieldVal == "found");
    asserts.assert(delOk && !Reflect.hasField(delBox, "k"));
    asserts.assert(constructed.tag == "ok");
    asserts.assert(isBoxB);
    return asserts.done();
  }
}

@:keep
private class TestSyntaxBoxA {
  public final tag: String;

  public function new(tag: String) {
    this.tag = tag;
  }
}

@:keep
private class TestSyntaxBoxB {
  public final tag: String;

  public function new(tag: String) {
    this.tag = tag;
  }
}
