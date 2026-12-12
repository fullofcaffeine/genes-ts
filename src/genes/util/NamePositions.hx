package genes.util;

#if macro
import haxe.macro.Expr;
import haxe.macro.ExprTools;

/**
 * Keeps the source positions of declared names when a macro copies syntax.
 *
 * Why: Haxe records where each declared name is written, and editors use it:
 * go-to-definition answers with that range. Some of these positions live in
 * fields that the `haxe.macro.Expr` typedefs do not declare (`name_pos` of a
 * function argument, a catch variable, and an object-literal key, written by
 * `encode_fun` and `encode_expr` in Haxe's `macroApi.ml`), and Haxe 4.3's
 * `ExprTools.map` does not copy the declared `namePos` of a local variable
 * either. A macro
 * that rebuilds such an object therefore loses the position: definition on a
 * parameter, a catch variable, or an object-literal key answered `[null]`,
 * and definition on a local variable selected its whole declaration, in
 * every module that a global Genes build macro processed.
 *
 * What: `argWithType` and `argWithValue` copy a function argument with one
 * changed field. `map` is `ExprTools.map` that keeps the name position of the
 * local variables, catch variables, and object-literal keys it rebuilds. The
 * originals are not changed.
 *
 * How: `Reflect.copy` copies every field of an argument, catch, or
 * object-field object, declared or not. A local variable gets only its `namePos` back: `map`
 * still drops local-variable metadata, as Haxe 4.3's `map` does. Restoring
 * that metadata would change generated output, because Haxe's `@:this`
 * metadata lets the inliner place an abstract constructor's value without a
 * temporary; that change is tracked separately (Beads genes-dlru).
 */
class NamePositions {
  /** Returns a copy of `arg` with the type hint `type`. */
  public static function argWithType(arg: FunctionArg,
      type: Null<ComplexType>): FunctionArg {
    final copy = copyOf(arg);
    copy.type = type;
    return copy;
  }

  /** Returns a copy of `arg` with the default value `value`. */
  public static function argWithValue(arg: FunctionArg,
      value: Null<Expr>): FunctionArg {
    final copy = copyOf(arg);
    copy.value = value;
    return copy;
  }

  /**
   * Returns `ExprTools.map(expr, f)` with the name positions of the local
   * variables, catch variables, and object-literal keys that it rebuilt
   * restored.
   */
  public static function map(expr: Expr, f: Expr->Expr): Expr {
    final mapped = ExprTools.map(expr, f);
    switch [expr.expr, mapped.expr] {
      case [EVars(before), EVars(after)]:
        for (index in 0...before.length)
          after[index].namePos = before[index].namePos;
      case [ETry(_, before), ETry(body, after)]:
        mapped.expr = ETry(body, [
          for (index in 0...before.length)
            catchWithExpr(before[index], after[index].expr)
        ]);
      case [EObjectDecl(before), EObjectDecl(after)]:
        mapped.expr = EObjectDecl([
          for (index in 0...before.length)
            objectFieldWithExpr(before[index], after[index].expr)
        ]);
      default:
    }
    return mapped;
  }

  static function objectFieldWithExpr(field: ObjectField,
      expr: Expr): ObjectField {
    final copy = Reflect.copy(field);
    // `Reflect.copy` is typed for a nullable input; `field` is never null.
    if (copy == null)
      throw 'Genes could not copy the object field ${field.field}';
    copy.expr = expr;
    return copy;
  }

  static function catchWithExpr(clause: Catch, expr: Expr): Catch {
    final copy = Reflect.copy(clause);
    // `Reflect.copy` is typed for a nullable input; `clause` is never null.
    if (copy == null)
      throw 'Genes could not copy the catch clause ${clause.name}';
    copy.expr = expr;
    return copy;
  }

  static function copyOf(arg: FunctionArg): FunctionArg {
    final copy = Reflect.copy(arg);
    // `Reflect.copy` is typed for a nullable input; `arg` is never null.
    if (copy == null)
      throw 'Genes could not copy the macro function argument ${arg.name}';
    return copy;
  }
}
#end
