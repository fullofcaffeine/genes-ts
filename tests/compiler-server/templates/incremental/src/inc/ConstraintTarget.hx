package inc;

/**
 * Class reached only through a type-parameter constraint (`genes-f8vc.20`).
 *
 * Haxe 4.3.7's dead-code elimination leaves `@:used` on the `KTypeParameter`
 * helper class across warm compilation-server requests; without clearing stale
 * `:used` marks before DCE runs, the second warm request drops `area()` and
 * changes the emitted module tree.
 */
class ConstraintTarget {
  public function area(): Int {
    return 42;
  }
}
