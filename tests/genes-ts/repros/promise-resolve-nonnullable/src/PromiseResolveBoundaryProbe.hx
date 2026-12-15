#if macro
import genes.ts.TsBoundaryPlan;
import haxe.macro.Context;
import haxe.macro.Expr;
#end

/** Checks the non-null Promise.resolve proof directly, including fail-closed negative cases. */
class PromiseResolveBoundaryProbe {
  public static macro function validate(): Expr {
    final reply = Context.typeof(macro(null : PromiseResolveProbe.Reply));
    final nullableReply = Context.typeof(macro(null : Null<PromiseResolveProbe.Reply>));
    final inlineReply = Context.typeof(macro(null : {final status: Int;}));
    final wrongField = Context.typeof(macro(null : {final status: String;}));
    final extraField = Context.typeof(macro(null : {final status: Int; final extra: Bool;}));
    final optionalMismatch = Context.typeof(macro(null : {final ?status: Int;}));

    if (!TsBoundaryPlan.acceptsTopLevelWidening(nullableReply, reply))
      Context.error("A named record must widen to Null<Record>",
        Context.currentPos());
    if (!TsBoundaryPlan.acceptsTopLevelWidening(nullableReply, nullableReply))
      Context.error("Null<Record> must accept Null<Record> widening",
        Context.currentPos());
    if (TsBoundaryPlan.acceptsTopLevelWidening(reply, nullableReply))
      Context.error("Removing Null must not count as widening",
        Context.currentPos());

    final inlineExpr = Context.typeExpr(macro(null : {final status: Int;}));
    if (!TsBoundaryPlan.matchesNonNullPromiseValue(reply, inlineExpr))
      Context.error("Identical inline record shape must match named record target",
        Context.currentPos());

    final literalExpr = Context.typeExpr(macro {status: 200});
    final withNote = Context.typeof(macro(null : PromiseResolveProbe.ReplyWithNote));
    if (!TsBoundaryPlan.matchesNonNullPromiseValue(withNote, literalExpr))
      Context.error("Object literal omitting @:optional field must match target",
        Context.currentPos());

    final wrongExpr = Context.typeExpr(macro(null : {final status: String;}));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(reply, wrongExpr))
      Context.error("Field type mismatch must fail closed",
        Context.currentPos());

    final extraExpr = Context.typeExpr(macro(null : {final status: Int; final extra: Bool;}));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(reply, extraExpr))
      Context.error("Excess field must fail closed", Context.currentPos());

    final optMismatchExpr = Context.typeExpr(macro(null : {final ?status: Int;}));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(reply, optMismatchExpr))
      Context.error("Optionality mismatch must fail closed",
        Context.currentPos());

    final nullableExpr = Context.typeExpr(macro(null : Null<PromiseResolveProbe.Reply>));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(reply, nullableExpr))
      Context.error("Nullable value must fail closed against non-null target",
        Context.currentPos());

    final dynExpr = Context.typeExpr(macro(null : Dynamic));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(reply, dynExpr))
      Context.error("Dynamic must fail closed", Context.currentPos());

    // Keep local references used.
    if (inlineReply == null
      || wrongField == null
      || extraField == null
      || optionalMismatch == null)
      Context.error("Unreachable", Context.currentPos());
    return macro null;
  }
}
