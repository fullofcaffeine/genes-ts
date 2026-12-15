/** Cross-module target class and consumer for unchecked value cast tests. */
@:keep
class CrossTarget {
  public final label: String;

  public function new(label: String) {
    this.label = label;
  }

  public function greet(): String {
    return "hi:" + label;
  }
}

@:keep
class UncheckedCastCrossModule {
  public static function consumeCross(target: CrossTarget): String {
    return js.Syntax.code("String({0})", target);
  }
}
