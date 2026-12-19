typedef Style = {@:optional final color: String;}

class Label {
  public final text: String;

  public function new(text: String)
    this.text = text;
}

typedef Props = {
  @:optional final first: Style;
  @:optional final second: Style;
  @:optional final third: Style;
  @:optional final count: Int;
  @:optional final label: Label;
  @:optional final otherLabel: Label;
}

class NullableBranchProbe {
  static var reads = 0;

  static function describe(style: Style): String
    return style.color ?? "no color";

  static function twice(count: Int): Int
    return count * 2;

  static function read(label: Label): String
    return label.text;

  static function next(props: Props): Null<Style> {
    reads++;
    return props.second;
  }

  static function count(props: Props): Null<Int>
    return props.count;

  // Haxe drops `Null` from `a ?? b` when both values are structures.

  static function coalesced(props: Props): String
    return describe(props.first ?? props.second);

  static function coalescedLocal(props: Props): String {
    final style = props.first ?? props.second;
    return style == null ? "nothing" : describe(style);
  }

  static function coalescedChain(props: Props): String
    return describe(props.first ?? props.second ?? props.third);

  static function coalescedMember(props: Props): String
    return (props.first ?? props.second).color ?? "no color";

  static function coalescedCall(props: Props): String
    return describe(props.first ?? next(props));

  // Here Haxe gives the condition the type of its destination.

  static function argument(props: Props, use: Bool): String
    return describe(use ? props.second : {});

  static function numberArgument(props: Props, use: Bool): Int
    return twice(use ? props.count : 1);

  static function castArgument(props: Props, use: Bool): Int
    return twice(use ? cast props.count : 1);

  static function classArgument(props: Props, use: Bool): String
    return read(use ? new Label("own") : props.label);

  static function nested(props: Props, use: Bool): Int {
    final result: Int = use ? (props.label == null ? 1 : count(props)) : 2;
    return result;
  }

  static function assigned(props: Props, use: Bool): Int {
    var result = 1;
    result = use ? count(props) : 2;
    return result;
  }

  static function literals(props: Props, use: Bool): Int {
    final values: Array<Int> = [use ? props.count : 1];
    final pair: {value: Int} = {value: use ? props.count : 1};
    return values[0] + pair.value;
  }

  static function generic<T>(value: Null<T>, other: T, use: Bool): T {
    final result: T = use ? value : other;
    return result;
  }

  /** The complete condition can be null, so it gets the only assertion. */
  static function wholeCondition(props: Props): String
    return read(props.otherLabel ?? props.label);

  // These need no assertion.

  static function nullable(props: Props): String {
    final style: Null<Style> = props.first ?? props.second;
    return style == null ? "nothing" : "a style";
  }

  static function guarded(props: Props): String {
    final label = props.label;
    return read(label != null ? label : new Label("other"));
  }

  static function opaque(value: Dynamic, use: Bool): Int
    return twice(use ? value : 1);

  /** Haxe makes a condition of the catch, and its other branch throws. */
  @:analyzer(ignore)
  static function thrown(fail: Bool): String {
    final text = try {
      fail?throw "failed":"passed";
    } catch (error:String) {
      "caught " + error;
    };
    return text;
  }

  static function main() {
    final props: Props = {
      second: {color: "red"},
      third: {color: "blue"},
      count: 4,
      label: new Label("label")
    };
    final results: Array<String> = [
      for (read in [
        coalesced,
        coalescedLocal,
        coalescedChain,
        coalescedMember,
        coalescedCall,
        wholeCondition,
        nullable,
        guarded
      ])
        read(props)
    ];
    results.push(coalescedLocal({}));
    results.push(nullable({}));
    results.push(guarded({}));
    for (use in [true, false]) {
      results.push(argument(props, use));
      results.push(classArgument(props, use));
      results.push(generic(props.label, new Label("generic"), use).text);
      results.push([
        numberArgument(props, use),
        castArgument(props, use),
        nested(props, use),
        assigned(props, use),
        literals(props, use),
        opaque(4, use)
      ].join("/"));
      results.push(thrown(use));
    }
    trace(results.concat(['reads: $reads']).join(" "));
  }
}
