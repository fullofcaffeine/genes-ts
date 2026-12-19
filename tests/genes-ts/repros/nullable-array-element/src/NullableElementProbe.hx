import haxe.ds.ReadOnlyArray;

class Label {
  public final text: String;

  public function new(text: String)
    this.text = text;
}

class Sizes {
  public final text: String;

  public function new(name: String, ...sizes: Int)
    text = name + sizes.toArray().join("/");
}

typedef Style = {@:optional final color: String;}

typedef Props = {
  @:optional final label: Label;
  @:optional final otherLabel: Label;
  @:optional final count: Int;
  @:optional final sizes: Array<Int>;
  @:optional final style: Style;
}

class NullableElementProbe {
  static function read(labels: Array<Label>): String
    return [for (label in labels) label == null ? "none" : label.text].join("+");

  static function sum(values: Array<Int>): Int {
    var result = 0;
    for (value in values)
      result += value;
    return result;
  }

  static function colors(styles: Array<Style>): String
    return [for (style in styles) style.color].join("+");

  static function returned(props: Props): Array<Label>
    return [props.label];

  static function argument(props: Props): Int
    return sum([1, props.count]);

  static function casted(props: Props): Int
    return sum([cast props.count, 1]);

  static function coalesced(props: Props): String
    return read([props.otherLabel ?? props.label]);

  static function condition(props: Props, use: Bool): Int
    return sum([use ? props.count : 1]);

  static function structure(props: Props): String
    return colors([props.style]);

  static function assigned(props: Props): String {
    var labels: Array<Label> = [];
    labels = [new Label("own"), props.label];
    return read(labels);
  }

  static function nested(props: Props): Int {
    final rows: Array<Array<Int>> = [[props.count], [2]];
    return sum(rows[0]) + sum(rows[1]);
  }

  /** The destination is not an array, so the literal's own type decides. */
  static function readOnly(props: Props): ReadOnlyArray<Int>
    return [props.count, 1];

  /** The cast gives the literal another type, so the destination decides. */
  static function castLiteral(props: Props): Array<Int>
    return (cast [props.count]:Array<Int>);

  static function generic<T>(value: Null<T>, other: T): Array<T>
    return [value, other];

  // A rest parameter takes elements too.

  static function count(name: String, ...values: Int): String
    return name + values.toArray().join("/");

  static function rest(props: Props): String
    return count("rest", props.count, 2, props.count);

  static function restConstructor(props: Props): String
    return new Sizes("sizes", props.count, 2).text;

  // These need no assertion.

  static function countNullable(...values: Null<Int>): Int
    return values.length;

  static function nullableRest(props: Props): Int
    return countNullable(props.count, null);

  static function spread(props: Props): String {
    final sizes = props.sizes;
    return sizes == null ? "nothing" : count("spread", ...sizes);
  }

  static function nullable(props: Props): Array<Null<Label>>
    return [props.label, null];

  static function inferred(props: Props): Int {
    final counts = [props.count, 1];
    return counts.length;
  }

  static function guarded(props: Props): String {
    final label = props.label;
    return label == null ? "nothing" : read([label]);
  }

  static function opaque(value: Dynamic): Int
    return sum([value, 1]);

  static function main() {
    final props: Props = {
      label: new Label("label"),
      count: 4,
      style: {color: "red"}
    };
    trace([
      read(returned(props)),
      read(returned({})),
      Std.string(argument(props)),
      Std.string(casted(props)),
      coalesced(props),
      Std.string(condition(props, true)),
      Std.string(condition(props, false)),
      structure(props),
      assigned(props),
      Std.string(nested(props)),
      Std.string(readOnly(props)[0]),
      Std.string(sum(castLiteral(props))),
      read(generic(props.label, new Label("generic"))),
      Std.string(nullable(props).length),
      Std.string(inferred(props)),
      guarded(props),
      rest(props),
      restConstructor(props),
      Std.string(nullableRest(props)),
      spread({
        sizes: [5, 6]
      }),
      Std.string(opaque(3))
    ].join(" "));
  }
}
