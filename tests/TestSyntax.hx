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
    final useFloor: Bool = false;
    final callResult: Int = (js.Syntax.code("{0} ? Math.floor : Math.abs",
      useFloor) : Int->Int)(-6);
    asserts.assert(typeLen == 6);
    asserts.assert(scaled == 14);
    asserts.assert(scaledLeft == 14);
    asserts.assert(plainScaled == 14);
    asserts.assert(negated == -7);
    asserts.assert(typedLen == 2);
    asserts.assert(callResult == 6);
    return asserts.done();
  }
}
