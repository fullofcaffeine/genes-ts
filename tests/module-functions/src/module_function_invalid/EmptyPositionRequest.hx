package module_function_invalid;

#if macro
import haxe.macro.Context;
import haxe.macro.Expr;

/**
 * Adds direct-binding requests that have no source position.
 *
 * Why: a macro library may add `@:genes.moduleFunction` or
 * `@:genes.moduleValue` at Haxe's empty position (file `?`, offset -1), for
 * example so that the added metadata answers no editor request inside the
 * field. A Genes diagnostic about such a request must still name a file and a
 * line.
 *
 * What: `scripts/test-module-functions.ts` installs `build` on every type of
 * this package with `addGlobalMetadata`; a `@:build` annotation cannot reach
 * module-level fields. The metadata entry and its value both get the empty
 * position:
 * - `-D module_function_empty_position_import_collision` adds
 *   `@:genes.moduleFunction("ImportedBinding")` to `Invalid.selected`. With
 *   `-D empty_position_field`, that field gets the empty position too.
 * - `-D module_value_empty_position_public_name` adds
 *   `@:genes.moduleValue("renamedValue")` to the module-level `value` of
 *   `ModuleValueInvalid`.
 */
class EmptyPositionRequest {
  public static function build(): Null<Array<Field>> {
    final localClass = Context.getLocalClass();
    if (localClass == null)
      return null;
    final owner = localClass.get();
    if (owner.name == 'Invalid'
      && Context.defined('module_function_empty_position_import_collision'))
      return addRequest('selected', ':genes.moduleFunction', 'ImportedBinding');
    if (owner.module == 'module_function_invalid.ModuleValueInvalid'
      && Context.defined('module_value_empty_position_public_name'))
      return addRequest('value', ':genes.moduleValue', 'renamedValue');
    return null;
  }

  static function addRequest(fieldName: String, metadata: String,
      binding: String): Array<Field> {
    final empty = Context.makePosition({min: -1, max: -1, file: '?'});
    final fields = Context.getBuildFields();
    for (field in fields) {
      if (field.name != fieldName)
        continue;
      field.meta.push({
        name: metadata,
        params: [{expr: EConst(CString(binding)), pos: empty}],
        pos: empty
      });
      if (Context.defined('empty_position_field'))
        field.pos = empty;
    }
    return fields;
  }
}
#end
