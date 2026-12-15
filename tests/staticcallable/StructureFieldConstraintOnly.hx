package tests.staticcallable;

/**
 * Proves dependency planning retains a type referenced only inside an
 * anonymous structure field's type-parameter constraint.
 *
 * `StaticConstraint` is deliberately referenced nowhere else in this module.
 * Without `withConstraints = true` in `TypeReferenceCollector`'s anonymous-field
 * branch, generated TypeScript and classic `.d.ts` output would omit the import
 * and fail strict TypeScript checking.
 */
@:keep
class StructureFieldConstraintOnly {
  public static function check(api: {function sel<W: StaticConstraint<String>>(item: W): Int;},
      run: Bool): Int {
    return run ? 1 : 0;
  }
}
