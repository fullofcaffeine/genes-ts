package lib;

class Label {
  public final text: String;

  public function new(text: String)
    this.text = text;
}

class Keep {
  public final label: Label;

  public function new(label: Label)
    this.label = label;
}

typedef Field = {final label: Label;}

class Use {
  public static var current: Label = new Label("first");

  public static function standard(): Label
    return new Label("text");

  public static function describe(label: Label): String
    return label == null ? "nothing" : label.text;

  public static function optional(?label: Label): String
    return describe(label);

  public static function field(value: Field): String
    return describe(value.label);

  public static function list(values: Array<Label>): String
    return [for (value in values) describe(value)].join("/");

  public static function result(find: Int->Label): String
    return describe(find(1));
}
