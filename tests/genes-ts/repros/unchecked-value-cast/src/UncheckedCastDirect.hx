import UncheckedCastCrossModule.CrossTarget;

/**
 * Direct module function verifying unchecked cast projection in TypeScript
 * while keeping classic JavaScript as a plain return.
 */
@:keep
function directCastToCrossTarget(source: String): CrossTarget {
  return cast source;
}
