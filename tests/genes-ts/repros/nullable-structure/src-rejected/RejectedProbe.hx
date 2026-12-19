/** The TypeScript type allows only `1 | 2`. */
@:ts.type("import('../../host.js').Strict")
typedef Strict = {@:optional final width: Int;}

typedef Loose = {@:optional final width: Int;}
typedef Size = {final value: Float;}

typedef Props = {
  @:optional final loose: Loose;
  @:optional final name: String;
}

/** Haxe accepts these values, but more than their null does not fit. */
class RejectedProbe {
  static function strict(value: Strict): Int
    return value.width ?? 0;

  static function half(value: Float): Float
    return value / 2;

  static function width(size: Size): Float
    return size.value;

  static function main() {
    final props: Props = {loose: {width: 4}, name: "four"};
    trace(strict(props.loose));
    trace(half(cast props.name));
    trace(width({value: cast props.name}));
  }
}
