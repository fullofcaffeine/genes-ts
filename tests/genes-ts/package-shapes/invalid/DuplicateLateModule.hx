/**
 * Separate module for the late-reachability duplicate emitted-name fixture:
 * `LateFirst` is retained at runtime while `LateSecond` is only referenced in
 * a type signature and reaches `Module.addDeclaration` through `DependencyPlan`.
 */
@:keep
@:native("LateTwin")
class LateFirst {
  public static function id(): Int
    return 1;
}

@:native("LateTwin")
class LateSecond {
  public final tag: String;

  public function new(tag: String) {
    this.tag = tag;
  }
}
