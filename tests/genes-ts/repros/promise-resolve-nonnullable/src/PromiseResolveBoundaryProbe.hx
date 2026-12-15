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

    final hostReply = Context.typeof(macro(null : PromiseResolveCrossModule.HostReply));
    final plainStatusExpr = Context.typeExpr(macro(null : {final status: String;}));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(hostReply, plainStatusExpr))
      Context.error("@:ts.type field override mismatch must fail closed",
        Context.currentPos());

    final tsOptReply = Context.typeof(macro(null : PromiseResolveCrossModule.TsOptReply));
    final plainOptExpr = Context.typeExpr(macro(null : {final status: Int; final ?note: String;}));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(tsOptReply, plainOptExpr))
      Context.error("@:ts.optional vs plain @:optional mismatch must fail closed",
        Context.currentPos());

    final nativeRenamedReply = Context.typeof(macro(null : PromiseResolveCrossModule.NativeRenamedReply));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(nativeRenamedReply,
      inlineExpr))
      Context.error("@:native renamed field on non-literal must fail closed",
        Context.currentPos());

    final modeReply = Context.typeof(macro(null : PromiseResolveCrossModule.ModeReply));
    final modeLiteralExpr = Context.typeExpr(macro {
      mode: PromiseResolveCrossModule.Mode.Fast
    });
    if (TsBoundaryPlan.matchesNonNullPromiseValue(modeReply, modeLiteralExpr))
      Context.error("Object literal with closed @:enum abstract field must fail closed",
        Context.currentPos());

    final modeType = Context.typeof(macro(null : PromiseResolveCrossModule.Mode));
    final modeConstExpr = Context.typeExpr(macro PromiseResolveCrossModule.Mode.Fast);
    if (TsBoundaryPlan.matchesNonNullPromiseValue(modeType, modeConstExpr))
      Context.error("Constant closed @:enum abstract value must fail closed",
        Context.currentPos());

    final modeArrayType = Context.typeof(macro(null : Array<PromiseResolveCrossModule.Mode>));
    final stringArrayExpr = Context.typeExpr(macro(null : Array<String>));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(modeArrayType,
      stringArrayExpr))
      Context.error("Nested Array<Mode> vs Array<String> must fail closed",
        Context.currentPos());

    final hostShellAliasType = Context.typeof(macro(null : PromiseResolveCrossModule.HostShellReplyAlias));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(hostShellAliasType,
      plainStatusExpr))
      Context.error("Transparent typedef alias over @:ts.type typedef must fail closed",
        Context.currentPos());

    final hostShellExpr = Context.typeExpr(macro(null : PromiseResolveCrossModule.HostShellReply));
    if (!TsBoundaryPlan.matchesNonNullPromiseValue(hostShellAliasType,
      hostShellExpr))
      Context.error("Alias targeting same @:ts.type typedef must match without cast",
        Context.currentPos());

    final modeAliasType = Context.typeof(macro(null : PromiseResolveCrossModule.ModeAlias));
    final stringExpr = Context.typeExpr(macro(null : String));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(modeAliasType, stringExpr))
      Context.error("Transparent typedef alias over closed @:enum abstract must fail closed",
        Context.currentPos());

    final modeLocalExpr = Context.typeExpr(macro(null : PromiseResolveCrossModule.Mode));
    if (!TsBoundaryPlan.matchesNonNullPromiseValue(modeAliasType,
      modeLocalExpr))
      Context.error("Alias targeting same closed @:enum abstract must match without cast",
        Context.currentPos());

    final modeSlotType = Context.typeof(macro(null : PromiseResolveCrossModule.ModeSlot));
    final stringSlotExpr = Context.typeExpr(macro(null : PromiseResolveCrossModule.StringSlot));
    if (TsBoundaryPlan.matchesNonNullPromiseValue(modeSlotType, stringSlotExpr))
      Context.error("Extended typedef ModeSlot vs StringSlot must fail closed",
        Context.currentPos());

    // Keep local references used.
    if (inlineReply == null
      || wrongField == null
      || extraField == null
      || optionalMismatch == null)
      Context.error("Unreachable", Context.currentPos());
    return macro null;
  }
}
