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

@:jsRequire("example-external-pkg", "Widget")
extern class CrossJsRequireWidget {
  public final id: String;
}

@:jsRequire("example-external-pkg", "OtherWidget")
extern class CrossJsRequireOtherWidget {
  public final id: String;
}

@:ts.type("import('example-external-pkg').Widget")
typedef CrossTsTypeWidgetTypedef = {
  final id: String;
}

@:keep
class UncheckedCastCrossModule {
  public static function consumeCross(target: CrossTarget): String {
    return js.Syntax.code("String({0})", target);
  }
}
