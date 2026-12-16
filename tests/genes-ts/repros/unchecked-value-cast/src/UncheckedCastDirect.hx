import UncheckedCastCrossModule.CrossTarget;

/**
 * Direct ES-module constant whose initializer holds a planned unchecked cast
 * while the module omits its synthetic `_Fields_` owner class.
 */
@:keep
@:genes.moduleValue("directCastVal")
final directCastVal: CrossTarget = cast "hello";

/**
 * Direct ES-module function verifying unchecked cast projection in TypeScript
 * while keeping classic JavaScript as a plain return.
 */
@:keep
@:genes.moduleFunction("directCastToCrossTarget")
function directCastToCrossTarget(source: String): CrossTarget {
  return cast source;
}
