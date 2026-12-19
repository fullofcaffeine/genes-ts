import Card;

/** Only the temporaries of `??` and the inferred locals need the name `Style` here. */
class CoalescedStructureProbe {
  public static function emptyObject(props: Props): String
    return Card.describe(props.style ?? {});

  public static function constant(props: Props): String
    return Card.describe(props.style ?? Card.DEFAULT);

  public static function chain(first: Props, second: Props): String
    return Card.describe(first.style ?? second.style ?? {color: "blue"});

  public static function nested(props: Props): String
    return Card.describe(props.wrapper?.style ?? Card.DEFAULT);

  public static function inferred(props: Props): String {
    final style = props.style ?? {width: 4};
    return Card.describe(style) + "/" + (style.width ?? 0);
  }

  public static function conditional(props: Props, use: Bool): String {
    final style = use ? props.style : null;
    final unused = use ? null : props.style;
    if (unused != null)
      return "unused " + Card.describe(unused);
    return style == null ? "nothing" : Card.describe(style);
  }

  /** A closure reads the local, so Haxe writes its value after the declaration. */
  public static function captured(props: Props): String {
    final style = props.style ?? {};
    final read = () -> Card.describe(style);
    return read();
  }

  public static function selected(props: Props, choice: Int): String {
    final style = switch choice {
      case 0: props.style ?? Card.DEFAULT;
      default: props.style ?? {color: "one"};
    }
    return Card.describe(style);
  }

  public static function reassigned(props: Props): String {
    var style = props.style ?? Card.DEFAULT;
    if (props.wrapper == null)
      style = {color: "green"};
    return Card.describe(style);
  }

  public static function kept(props: Props): String {
    var style = props.style ?? Card.DEFAULT;
    style = props.wrapper?.style ?? style;
    return Card.describe(style);
  }

  /** The later value has the same fields, but not the TypeScript name. */
  public static function reassignedPlain(props: Props): String {
    var style = props.style ?? Card.DEFAULT;
    if (props.wrapper == null)
      style = Card.PLAIN;
    return style.color ?? "no color";
  }

  public static function generic(props: Props): String {
    final box = props.box ?? {value: "empty"};
    final shown = props.shown ?? {value: Hidden};
    return Card.open(box) + "/" + Card.show(shown);
  }

  /** `color` can be null here, which the host type does not allow. */
  public static function nullableLiteral(props: Props,
      color: Null<String>): String {
    final style = props.style ?? {color: color};
    return style.color ?? "no color";
  }

  /** Haxe gives the inner condition the type `Style`, but one branch can hold null. */
  public static function nullableBranch(props: Props,
      color: Null<String>): String {
    final style = props.style ?? (props.wrapper == null ? {color: color} : Card.DEFAULT);
    return style.color ?? "no color";
  }

  /** Both types have the same fields, but only one has a TypeScript name. */
  public static function mixed(props: Props): String {
    final left = props.style ?? Card.PLAIN;
    final right = props.plain ?? Card.DEFAULT;
    return (left.color ?? "no color") + "/" + (right.color ?? "no color");
  }

  /** Both types have the same fields and a TypeScript name of their own. */
  public static function twoNames(props: Props): String {
    final style = props.style ?? Card.LABEL;
    return style.color ?? "no color";
  }

  /** A structure that the source writes out is printed as it is written. */
  public static function written(props: Props): String {
    final style: Null<{@:optional final color: String;}> = props.style;
    return style?.color ?? "no color";
  }

  /** The value that can be null is deeper in the literal here. */
  public static function nestedLiteral(props: Props,
      color: Null<String>): String {
    final theme = props.theme ?? {all: [{color: color}]};
    return [for (style in theme.all ?? []) style.color ?? "no color"].join("+");
  }

  public static function results(): Array<String> {
    final empty: Props = {};
    final full: Props = {
      style: {color: "black", width: 2, display: Block},
      wrapper: {style: {color: "white"}},
      plain: {color: "grey"},
      box: {value: "full"},
      shown: {value: Block},
      theme: {all: [{color: "gold"}, {}]}
    };
    return [
      for (props in [empty, full])
        for (read in [
          emptyObject,
          constant,
          props -> chain(empty, props),
          nested,
          inferred,
          props -> conditional(props, true),
          props -> conditional(props, false),
          captured,
          props -> selected(props, 0),
          props -> selected(props, 1),
          reassigned,
          kept,
          reassignedPlain,
          generic,
          props -> nullableLiteral(props, null),
          props -> nullableBranch(props, null),
          mixed,
          twoNames,
          written,
          props -> nestedLiteral(props, null)
        ])
          read(props)
    ];
  }

  static function main()
    trace(results().join(" "));
}
