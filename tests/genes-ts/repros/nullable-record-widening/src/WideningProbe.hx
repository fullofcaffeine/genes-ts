#if macro
import genes.ts.TsBoundaryPlan;
import haxe.macro.Context;
import haxe.macro.Expr;
#end

/** Checks the type proof directly, including cases Haxe itself would reject. */
class WideningProbe {
  public static macro function validate(): Expr {
    final record = Context.typeof(macro(null : NullableRecordProbe.Review));
    final nullable = Context.typeof(macro(null : Null<NullableRecordProbe.Review>));
    if (!TsBoundaryPlan.acceptsTopLevelWidening(nullable, record))
      Context.error("A named record must widen to its nullable type",
        Context.currentPos());
    if (TsBoundaryPlan.acceptsTopLevelWidening(record, nullable))
      Context.error("Removing null must not count as widening",
        Context.currentPos());

    final expected = Context.typeof(macro(null : Null<NullableRecordProbe.Box<String>>));
    final unrelated = Context.typeof(macro(null : NullableRecordProbe.Box<Int>));
    final nested = Context.typeof(macro(null : NullableRecordProbe.Box<Null<String>>));
    if (TsBoundaryPlan.acceptsTopLevelWidening(expected, unrelated)
      || TsBoundaryPlan.acceptsTopLevelWidening(expected, nested))
      Context.error("An outer Null must not authorize a different generic argument",
        Context.currentPos());

    // Direct proof assertions for Undefinable, branded/@:enum abstracts, and
    // named record arms in @:genes.jsxUnion (genes-qnps).
    final str = Context.typeof(macro(null : String));
    final bool = Context.typeof(macro(null : Bool));
    final undefStr = Context.typeof(macro(null : genes.ts.Undefinable<String>));
    final unionUndef = Context.typeof(macro(null : genes.react.OneOf3<genes.ts.Undefinable<String>,
      Int, Float>));
    if (!TsBoundaryPlan.acceptsTopLevelWidening(undefStr, str)
      || !TsBoundaryPlan.acceptsTopLevelWidening(unionUndef, str))
      Context.error("String must widen into Undefinable<String> and OneOf3<Undefinable<String>, ...>",
        Context.currentPos());
    if (TsBoundaryPlan.acceptsTopLevelWidening(undefStr, bool)
      || TsBoundaryPlan.acceptsTopLevelWidening(unionUndef, bool))
      Context.error("Bool must not widen into Undefinable<String> or OneOf3<Undefinable<String>, ...>",
        Context.currentPos());

    final branded = Context.typeof(macro(null : NullableRecordProbe.BrandedString));
    final nullBranded = Context.typeof(macro(null : Null<NullableRecordProbe.BrandedString>));
    final unionBranded = Context.typeof(macro(null : genes.react.OneOf3<NullableRecordProbe.BrandedString,
      Int, Float>));
    final unionPlain = Context.typeof(macro(null : genes.react.OneOf3<String,
      Int, Float>));
    final nullUnionPlain = Context.typeof(macro(null : Null<genes.react.OneOf3<String,
      Int, Float>>));
    if (TsBoundaryPlan.acceptsTopLevelWidening(unionBranded, str))
      Context.error("String must not widen into OneOf3<BrandedString, ...>",
        Context.currentPos());
    if (!TsBoundaryPlan.acceptsTopLevelWidening(unionBranded, branded))
      Context.error("BrandedString must widen into OneOf3<BrandedString, ...>",
        Context.currentPos());
    if (TsBoundaryPlan.acceptsTopLevelWidening(unionPlain, branded)
      || TsBoundaryPlan.acceptsTopLevelWidening(unionPlain, nullBranded)
      || TsBoundaryPlan.acceptsTopLevelWidening(nullUnionPlain, nullBranded))
      Context.error("BrandedString or Null<BrandedString> must not peel to String in union widening",
        Context.currentPos());

    final modeEnum = Context.typeof(macro(null : NullableRecordProbe.ModeEnum));
    final nullStr = Context.typeof(macro(null : Null<String>));
    final unionEnum = Context.typeof(macro(null : genes.react.OneOf3<NullableRecordProbe.ModeEnum,
      Int, Float>));
    if (TsBoundaryPlan.acceptsTopLevelWidening(unionEnum, str))
      Context.error("String must not widen into OneOf3<ModeEnum, ...>",
        Context.currentPos());
    if (!TsBoundaryPlan.acceptsTopLevelWidening(unionEnum, modeEnum)
      || !TsBoundaryPlan.acceptsTopLevelWidening(nullStr, modeEnum))
      Context.error("ModeEnum must widen into OneOf3<ModeEnum, ...> and Null<String>",
        Context.currentPos());

    final unionRecord = Context.typeof(macro(null : genes.react.OneOf3<String,
      Int, NullableRecordProbe.Review>));
    final nullUnionRecord = Context.typeof(macro(null : Null<genes.react.OneOf3<String,
      Int, NullableRecordProbe.Review>>));
    if (!TsBoundaryPlan.acceptsTopLevelWidening(unionRecord, record)
      || !TsBoundaryPlan.acceptsTopLevelWidening(nullUnionRecord, nullable))
      Context.error("Named record typedef arm must widen without stripping its TType shell",
        Context.currentPos());
    if (TsBoundaryPlan.acceptsTopLevelWidening(unionRecord, nullable))
      Context.error("Null<Review> must not widen into non-null OneOf3<..., Review>",
        Context.currentPos());
    if (TsBoundaryPlan.acceptsTopLevelWidening(unionPlain, str, false))
      Context.error("Writable-lvalue widening (allowJsxUnion=false) must reject OneOf3",
        Context.currentPos());
    final anyType = Context.typeof(macro(null : Any));
    final unknownType = Context.typeof(macro(null : genes.ts.Unknown));
    if (TsBoundaryPlan.acceptsTopLevelWidening(unionPlain, anyType)
      || TsBoundaryPlan.acceptsTopLevelWidening(unionPlain, unknownType))
      Context.error("Any and Unknown must not count as OneOf3 widening",
        Context.currentPos());
    return macro null;
  }
}
