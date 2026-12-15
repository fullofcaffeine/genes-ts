package tests;

import tests.staticcallable.InferredStaticFactory.StaticCallableSignatureApi;
import tests.staticcallable.ConstrainedStaticFactory.ConstrainedStaticSignatureApi;
import tests.staticcallable.StaticConstraint;
import tests.staticcallable.StructureFieldConstraintOnly;
import tests.staticcallable.StructureFieldGenericApi;
import tests.staticcallable.StructureFieldGenericApi.FieldConstraintTone;
import tests.staticcallable.StructureFieldGenericApi.StructureFieldAction;

@:asserts
class TestStaticCallableSignature {
  public function new() {}

  public function testInferredStaticGeneric() {
    final value = StaticCallableSignatureApi.create("planned");
    asserts.assert(value.read() == "planned");
    asserts.assert(StaticCallableSignatureApi.ordinary(7) == 7);
    final constrained = ConstrainedStaticSignatureApi.create(new StringConstraint("closed"));
    asserts.assert(constrained.value.get() == "closed");
    return asserts.done();
  }

  public function testStructureFieldGenericParameters() {
    asserts.assert(StructureFieldGenericApi.call(new IdentitySelector(),
      7) == 7);
    asserts.assert(StructureFieldGenericApi.wide(new WidthSelector()) == 2);
    final constraint = new StringConstraint("field-bound");
    asserts.assert(StructureFieldGenericApi.importedConstraint(new StringConstraintSelector(),
      constraint) == "field-bound");
    asserts.assert(StructureFieldGenericApi.outerFromConstraint(new GenericConstraintSelector<String>(),
      constraint) == "field-bound");
    asserts.assert(StructureFieldConstraintOnly.check(new ConstraintLengthSelector(),
      true) == 1);
    asserts.assert(StructureFieldGenericApi.optionalField({}, 9) == 9);
    asserts.assert(StructureFieldGenericApi.optionalField(new IdentitySelector(),
      9) == 9);
    asserts.assert(StructureFieldGenericApi.tsOptionalField({}, 11) == 11);
    asserts.assert(StructureFieldGenericApi.tsOptionalField(new IdentitySelector(),
      11) == 11);
    final tagged = new TaggedReturningSelector<String>(3);
    asserts.assert(StructureFieldGenericApi.sameNameOuter(tagged,
      "field-bound") == "field-bound");
    asserts.assert(StructureFieldGenericApi.runAction(StructureFieldAction.Apply(tagged,
      "field-bound")) == "field-bound");
    asserts.assert(StructureFieldGenericApi.enumAbstractConstraint(new ToneConstraintSelector()) == FieldConstraintTone.Calm);
    asserts.assert(StructureFieldGenericApi.typedefEnumAbstractConstraint(new ToneConstraintSelector()) == FieldConstraintTone.Loud);
    return asserts.done();
  }
}

private class StringConstraint implements StaticConstraint<String> {
  final value: String;

  public function new(value: String) {
    this.value = value;
  }

  public function get(): String {
    return value;
  }
}

private class IdentitySelector {
  public function new() {}

  public function sel<U>(item: U): U {
    return item;
  }
}

private class WidthSelector {
  public function new() {}

  public function sel<W: {w: Int}>(item: W): Int {
    return item.w + 1;
  }
}

private class StringConstraintSelector {
  public function new() {}

  public function sel<W: StaticConstraint<String>>(item: W): String {
    return item.get();
  }
}

private class GenericConstraintSelector<Outer> {
  public function new() {}

  public function sel<W: StaticConstraint<Outer>>(item: W): Outer {
    return item.get();
  }
}

private class ConstraintLengthSelector {
  public function new() {}

  public function sel<W: StaticConstraint<String>>(item: W): Int {
    return item.get().length;
  }
}

private class TaggedReturningSelector<Outer> {
  public var tag: Int;

  public function new(tag: Int) {
    this.tag = tag;
  }

  public function sel<T>(item: T, fallback: Outer): Outer {
    return item == null ? fallback : fallback;
  }
}

private class ToneConstraintSelector {
  public function new() {}

  public function sel<W: {tone: FieldConstraintTone}>(item: W): FieldConstraintTone {
    return
      item.tone == FieldConstraintTone.Loud ? FieldConstraintTone.Loud : FieldConstraintTone.Calm;
  }
}
