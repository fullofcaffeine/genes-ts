package other;

/** Has the same name as the class in `lib.Types`. */
class Label {
  public final size: Int;

  public function new(size: Int)
    this.size = size;
}

class Measure {
  public static function standard(): Label
    return new Label(2);

  public static function size(label: Label): Int
    return label == null ? 0 : label.size;
}
