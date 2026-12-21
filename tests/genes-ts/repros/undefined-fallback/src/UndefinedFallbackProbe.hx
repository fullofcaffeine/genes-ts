typedef Props = {
  @:optional final name: String;
  @:optional final count: Int;
  @:optional final names: Array<Null<String>>;
  @:optional final inner: {@:optional final name: String;};
}

/** In TypeScript, these fields are `undefined` when missing, and never null. */
typedef Css = {
  @:ts.optional @:optional final color: String;
  @:ts.optional @:optional final colors: Array<Null<String>>;
  @:ts.optional @:optional final width: Float;
  @:ts.optional @:optional final any: Any;
}

/** Writes values that can be missing to fields with `@:ts.optional`. */
class UndefinedFallbackProbe {
  static function nothing(): Css
    return {color: null};

  static function field(props: Props): Css
    return {color: props.name};

  static function innerField(props: Props): Css
    return {color: props.inner.name};

  static function element(props: Props): Css
    return {color: props.names[0]};

  static function ternary(props: Props, active: Bool): Css
    return {color: active ? props.name : null};

  static function nested(props: Props, active: Bool, strong: Bool): Css
    return {color: active ? props.name : strong ? "strong" : null};

  /** Haxe puts a ternary in the first branch into a block. */
  static function nestedFirst(props: Props, active: Bool, strong: Bool): Css
    return {color: active ? strong ? props.name : "weak" : null};

  static function cast_(props: Props, active: Bool): Css
    return {color: cast(active ? props.name : null)};

  static function parentheses(props: Props, active: Bool): Css
    return {color: (active ? props.name : null)};

  static function metadata(props: Props, active: Bool): Css
    return {color: @:privateAccess (active ? props.name : null)};

  static function metaNull(): Css
    return {color: @:nullSafety(Off) (null)};

  static function coalesced(props: Props, other: Null<String>): Css
    return {color: props.name ?? other};

  /** Haxe adds a cast from `Int` to `Float`. */
  static function number(props: Props): Css
    return {width: props.count};

  /** Haxe adds a cast to `Any` around the complete ternary. */
  static function any(props: Props, active: Bool): Css
    return {any: cast(active ? props.count : null)};

  static var last: Null<String> = "unset";

  /** The fallback is for the field and not for `last`. */
  static function assignment(name: Null<String>): Css
    return {color: last = name};

  static function raw(first: Null<String>, second: Null<String>): Css
    return {color: js.Syntax.code("{0} || {1}", first, second)};

  /** Elements of a Haxe array are null when they are missing. */
  static function array(props: Props, active: Bool): Css
    return {colors: active ? [props.name] : null};

  /** The condition is ordinary Haxe code, so a missing name is null there. */
  static function condition(props: Props): Css
    return {color: text(props.name) == "none" ? null : props.name};

  static function text(value: Null<String>): String
    return value == null ? "none" : value;

  static function show(css: Css): String
    return text(css.color)
      + (css.colors == null ? "" : "/" + text(css.colors[0]))
      + (css.width == null ? "" : "/" + css.width)
      + (css.any == null ? "" : "/" + css.any);

  static function main(): Void {
    final results: Array<Css> = [nothing(), metaNull()];
    final full: Props = {
      name: "red",
      count: 2,
      names: ["blue"],
      inner: {name: "green"}
    };
    final empty: Props = {names: [], inner: {}};
    for (props in [full, empty]) {
      for (css in [
        field(props),
        innerField(props),
        element(props),
        coalesced(props, "other"),
        coalesced(props, null),
        raw(props.name, "second"),
        condition(props),
        number(props),
        assignment(props.name)
      ])
        results.push(css);
      for (active in [true, false])
        for (css in [
          ternary(props, active),
          nested(props, active, true),
          nested(props, active, false),
          cast_(props, active),
          parentheses(props, active),
          metadata(props, active),
          array(props, active),
          any(props, active),
          nestedFirst(props, active, true)
        ])
          results.push(css);
    }
    trace([for (css in results) show(css)].join(" "));
    // A Haxe read gives null for a missing field, so look at the stored value.
    trace([
      for (css in results)
        if (js.Syntax.code("Object.values({0}).includes(null)", css)) 1
    ].length, js.Syntax.code("{0} === null", last));
  }
}
