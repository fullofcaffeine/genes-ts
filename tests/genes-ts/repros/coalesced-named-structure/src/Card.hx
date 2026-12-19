import Style;

typedef Props = {
  @:optional final style: Style;
  @:optional final wrapper: {@:optional final style: CardStyle;};
  @:optional final plain: PlainStyle;
  @:optional final box: Box<String>;
  @:optional final shown: Box<Display>;
  @:optional final theme: Theme;
}

class Card {
  public static final DEFAULT: Style = {color: "red", display: Block};

  public static final PLAIN: PlainStyle = {color: "silver"};
  public static final LABEL: LabelStyle = {color: "pink"};

  public static function open(box: Box<String>): String
    return box.value ?? "nothing";

  public static function show(box: Box<Display>): String
    return box.value ?? Hidden;

  public static function describe(style: Style): String
    return (style.color ?? "no color") + "/" + (style.display ?? Hidden);
}
