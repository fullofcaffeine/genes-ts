typedef Plain = {@:optional final color: String;}

/** The TypeScript type is narrower than the fields that Haxe sees. */
@:ts.type("import('../../host.js').Style")
typedef Style = {@:optional final color: String;}

/** TypeScript accepts null here, but the Haxe type does not say so. */
@:ts.type("string | number | null")
abstract Shown(Dynamic) from String from Int {}

class Named {
  public final color: String;

  public function new(color: String)
    this.color = color;
}

typedef Sizes = {final width: Float; final steps: Int;}
typedef Card = {final shown: Shown;}

typedef Props = {
  @:optional final named: Named;
  @:optional final plain: Plain;
  @:optional final style: Style;
  @:optional final count: Int;
}

class Holder {
  public final size: Float;
  public final plain: Plain;

  public function new(size: Float, plain: Plain) {
    this.size = size;
    this.plain = plain;
  }
}

class NullableStructureProbe {
  static function color(value: {@:optional final color: String;}): String
    return value == null ? "nothing" : value.color ?? "no color";

  static function plainColor(value: Plain): String
    return color(value);

  static function styleColor(value: Style): String
    return value.color ?? "no color";

  static function show(value: Shown): String
    return Std.string(value);

  static function half(value: Float): Float
    return value / 2;

  // The destination is a structure without a name.

  static function argument(props: Props): String
    return color(props.plain);

  static function returned(props: Props): {@:optional final color: String;}
    return props.plain;

  static function initial(props: Props): String {
    final value: {@:optional final color: String;} = props.plain;
    return color(value);
  }

  static function assigned(props: Props): String {
    var value: {@:optional final color: String;} = {};
    value = props.plain;
    return color(value);
  }

  static function element(props: Props): Array<{@:optional final color: String;}>
    return [props.plain];

  /** Haxe accepts an instance for a structure with the same fields. */
  static function instance(props: Props): String
    return color(props.named);

  // The local has no written type, so Haxe knows only its fields.

  static function localArgument(props: Props, use: Bool): String {
    final value = use ? props.plain : {};
    return plainColor(value);
  }

  static function localStyle(props: Props, use: Bool): String {
    final value = use ? props.style : {};
    return styleColor(value);
  }

  static function condition(props: Props, use: Bool): String
    return color(use ? props.plain : null);

  // TypeScript has one type for `Int` and `Float`.

  static function numberArgument(props: Props): Float
    return half(props.count);

  static function numberReturned(props: Props): Float
    return props.count;

  static function generic<T: Float>(value: Null<T>): Float
    return half(value);

  static function built(props: Props): Holder
    return new Holder(props.count, props.plain);

  static function fields(props: Props): Sizes
    return {width: props.count, steps: props.count};

  // Both sides have the same named type, so the assertion names it.

  static function sameReturned(props: Props): Named
    return props.named;

  static function sameInitial(props: Props): String {
    final value: Named = props.named;
    return value.color;
  }

  static function sameAssigned(props: Props): String {
    var value: Named = new Named("black");
    value = props.named;
    return value.color;
  }

  // These need no assertion.

  static function guarded(props: Props): String {
    final value = props.plain;
    return value == null ? "nothing" : color(value);
  }

  static function nullable(props: Props): Null<{@:optional final color: String;}>
    return props.plain;

  static function present(value: Plain): String
    return color(value);

  static function wider(value: Int): Float
    return half(value);

  static function presentField(value: Int): Sizes
    return {width: value, steps: value};

  static function shown(props: Props): String
    return show(props.count);

  static function shownField(props: Props): Card
    return {shown: props.count};

  static function opaqueField(value: Dynamic): Sizes
    return {width: value, steps: 1};

  static function opaque(value: Dynamic): String
    return color(value) + half(value.size);

  static function main() {
    final props: Props = {
      named: new Named("green"),
      plain: {color: "red"},
      style: {color: "blue"},
      count: 4
    };
    final holder = built(props);
    trace([
      argument(props),
      argument({}),
      color(returned(props)),
      initial(props),
      assigned(props),
      color(element(props)[0]),
      instance(props),
      localArgument(props, true),
      localArgument(props, false),
      localStyle(props, true),
      localStyle(props, false),
      condition(props, true),
      condition(props, false),
      Std.string(numberArgument(props)),
      Std.string(numberReturned(props)),
      Std.string(generic(props.count)),
      Std.string(holder.size),
      color(holder.plain),
      Std.string(fields(props).width),
      sameReturned(props).color,
      sameInitial(props),
      sameAssigned(props),
      guarded(props),
      color(nullable(props)),
      present({}),
      Std.string(wider(3)),
      Std.string(presentField(8).width),
      shown(props),
      show(shownField(props).shown),
      Std.string(opaqueField(7).width),
      opaque({
        color: "grey",
        size: 6
      })
    ].join(", "));
  }
}
