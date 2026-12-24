package genes;

#if macro
import haxe.macro.Type;
import genes.util.TypeUtil;
import genes.ModuleFunctionPlan.ModuleFunctionEntry;
import genes.BindingIdentity.HaxeDeclarationKey;
import genes.DynamicImportBindingPlan.DynamicImportBindingToken;

using haxe.macro.TypedExprTools;
using haxe.macro.TypeTools;

/**
 * One runtime dependency occurrence in the original expression order.
 *
 * Direct module functions and values replace the synthetic owner's
 * `TTypeExpr` with an exact named ESM binding. Keeping each occurrence
 * distinct lets dependency planning preserve expression order.
 */
enum RuntimeTypeOccurrence {
  RuntimeType(type: ModuleType);
  DirectModuleFunction(owner: Ref<ClassType>, field: Ref<ClassField>,
    request: ModuleFunctionEntry);
  DirectModuleValue(owner: Ref<ClassType>, field: Ref<ClassField>,
    requestedName: String);
}

/**
 * Collects runtime type tokens without losing their expression occurrence.
 *
 * Why: `TypeUtil.typesInExpr` returns only a flat list of module types. Direct
 * binding lowering replaces one exact synthetic-owner receiver with a named
 * ESM binding. Another receiver for that owner can still access an ordinary
 * field. Filtering only by owner identity can remove both required forms.
 *
 * What/How: this collector preserves the established runtime-type traversal,
 * including `Genes.ignore`, constructor types, and cast support. Its optional
 * classifiers replace only exact selected static-field occurrences. Unrelated
 * occurrences of the same synthetic owner remain ordinary runtime types.
 * `Genes.ignore` removes a record only for that exact lazy module.
 */
class RuntimeTypeOccurrenceCollector {
  /**
   * Classifies only the runtime authority stored on this exact expression.
   *
   * Lexical planning owns its own scope walk, while dependency planning owns
   * ordered recursive collection. Sharing this finite node classifier keeps
   * constructor and checked-cast authorities from drifting between them.
   */
  public static function collectExact(expression: TypedExpr,
      ?resolveDirectModuleFunction: (Ref<ClassType>,
      Ref<ClassField>) -> Null<ModuleFunctionEntry>,
      ?resolveDirectModuleValue: (Ref<ClassType>,
      Ref<ClassField>) -> Null<String>): Array<RuntimeTypeOccurrence> {
    return switch expression {
      case null:
        [];
      case {expr: TField(_, FStatic(owner, field))}:
        final directFunction = resolveDirectModuleFunction == null ? null : resolveDirectModuleFunction(owner,
          field);
        if (directFunction != null) [DirectModuleFunction(owner, field,
          directFunction)]; else {
          final directValue = resolveDirectModuleValue == null ? null : resolveDirectModuleValue(owner,
            field);
          directValue == null ? [] : [DirectModuleValue(owner, field,
            directValue)];
        }
      case {expr: TTypeExpr(type)}:
        [RuntimeType(type)];
      case {expr: TNew(owner, _, _)}:
        [RuntimeType(TClassDecl(owner))];
      case {expr: TCast(_, target)} if (target != null):
        [RuntimeType(target), RuntimeType(TypeUtil.bootType)];
      default:
        [];
    }
  }

  public static function collect(expression: TypedExpr,
      ?resolveDirectModuleFunction: (Ref<ClassType>,
      Ref<ClassField>) -> Null<ModuleFunctionEntry>,
      ?resolveDirectModuleValue: (Ref<ClassType>,
      Ref<ClassField>) -> Null<String>,
      ?resolveNativeAsyncValue: TypedExpr->
      Null<TypedExpr>): Array<RuntimeTypeOccurrence> {
    final out: Array<RuntimeTypeOccurrence> = [];
    collectInto(expression, out, resolveDirectModuleFunction,
      resolveDirectModuleValue, resolveNativeAsyncValue);
    return out;
  }

  static function collectInto(expression: TypedExpr,
      out: Array<RuntimeTypeOccurrence>,
      resolveDirectModuleFunction: Null<(Ref<ClassType>,
        Ref<ClassField>) -> Null<ModuleFunctionEntry>>,
      resolveDirectModuleValue: Null<(Ref<ClassType>,
        Ref<ClassField>) -> Null<String>>,
      resolveNativeAsyncValue: Null<TypedExpr->Null<TypedExpr>>): Void {
    if (expression == null)
      return;
    switch expression.expr {
      case TConst(_) | TLocal(_) | TIdent(_):
        return;
      case TTypeExpr(type):
        out.push(RuntimeType(type));
        return;
      case TCall(_, _):
        if (CompilerInternal.isNativeAsyncMarkerCall(expression)) {
          final planned = resolveNativeAsyncValue == null ? null : resolveNativeAsyncValue(expression);
          if (planned == null)
            CompilerDiagnostic.fail('GENES-NATIVE-ASYNC-PLAN-003: native async marker has no exact planned value',
              expression.pos);
          collectInto(planned, out, resolveDirectModuleFunction,
            resolveDirectModuleValue, resolveNativeAsyncValue);
          return;
        }
      default:
    }
    switch expression.expr {
      case TCall(call = {
        expr: TField(_, FStatic(ownerRef, fieldRef))
      },
        [{expr: TArrayDecl(typeExpressions)}, body])
        if (fieldRef.toString() == 'ignore'
          && ownerRef.toString() == 'genes.Genes'
          && ownerRef.get().module == 'genes.Genes'
          && fieldRef.get().name == 'ignore'):
        final names = [
          for (typeExpression in typeExpressions)
            switch typeExpression.expr {
              case TConst(TString(name)):
                name;
              default:
                continue;
            }
        ];
        collectInto(call, out, resolveDirectModuleFunction,
          resolveDirectModuleValue, resolveNativeAsyncValue);
        final bodyOccurrences: Array<RuntimeTypeOccurrence> = [];
        collectInto(body, bodyOccurrences, resolveDirectModuleFunction,
          resolveDirectModuleValue, resolveNativeAsyncValue);
        for (occurrence in bodyOccurrences) {
          var ignored = false;
          for (name in names) {
            final token = DynamicImportBindingPlan.decode(name);
            final matches = switch [token, occurrence] {
              case [Declaration(kind, module, declarationName, _,
                _), RuntimeType(type)]: final key = HaxeDeclarationKey.fromModuleType(type); Std.string(key.kind) == kind && key.module == module && key.name == declarationName;
              case [
                StaticField(ownerModule, ownerName, fieldName, _, _),
                DirectModuleFunction(_, _, request)
              ]: request.origin.ownerModule == ownerModule && request.origin.ownerName == ownerName && request.origin.fieldName == fieldName;
              case [
                StaticField(ownerModule, ownerName, fieldName, _, _),
                DirectModuleValue(owner, field, _)
              ]: owner.get()
                  .module == ownerModule && owner.get()
                  .name == ownerName && field.get().name == fieldName;
              default:
                false;
            };
            if (matches) {
              ignored = true;
              break;
            }
          }
          if (!ignored)
            out.push(occurrence);
        }
      case TField(_, FStatic(owner, field)):
        if (resolveDirectModuleFunction != null) {
          final directFn = resolveDirectModuleFunction(owner, field);
          if (directFn != null) {
            out.push(DirectModuleFunction(owner, field, directFn));
            return;
          }
        }
        if (resolveDirectModuleValue != null) {
          final directVal = resolveDirectModuleValue(owner, field);
          if (directVal != null) {
            out.push(DirectModuleValue(owner, field, directVal));
            return;
          }
        }
        genes.incremental.RequestMeasure.plannerNode();
        expression.iter(child -> collectInto(child, out,
          resolveDirectModuleFunction, resolveDirectModuleValue,
          resolveNativeAsyncValue));
      case TTypeExpr(type):
        out.push(RuntimeType(type));
      case TNew(owner, _, arguments):
        out.push(RuntimeType(TClassDecl(owner)));
        for (argument in arguments)
          collectInto(argument, out, resolveDirectModuleFunction,
            resolveDirectModuleValue, resolveNativeAsyncValue);
      case TCast(inner, null):
        collectInto(inner, out, resolveDirectModuleFunction,
          resolveDirectModuleValue, resolveNativeAsyncValue);
      case TCast(inner, target):
        collectInto(inner, out, resolveDirectModuleFunction,
          resolveDirectModuleValue, resolveNativeAsyncValue);
        out.push(RuntimeType(target));
        out.push(RuntimeType(TypeUtil.bootType));
      default:
        genes.incremental.RequestMeasure.plannerNode();
        expression.iter(child -> collectInto(child, out,
          resolveDirectModuleFunction, resolveDirectModuleValue,
          resolveNativeAsyncValue));
    }
  }
}
#end
