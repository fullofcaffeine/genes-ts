class Named {
  public final color: String;

  public function new(color: String)
    this.color = color;
}

interface Shape {
  function area(): Float;
}

class Square implements Shape {
  final side: Float;

  public function new(side: Float)
    this.side = side;

  public function area(): Float
    return side * side;
}

typedef Plain = {@:optional final color: String;}

typedef Props = {
  @:optional final named: Named;
  @:optional final plain: Plain;
  @:optional final shape: Shape;
  @:optional final count: Int;
}

class Box<T:Named> {
  public final value: T;

  public function new(value: T)
    this.value = value;

  public function swap<U: Named>(other: U): U
    return other;
}

typedef Many<T> = Array<T>;

/** The type of the field is a type parameter, so its arguments are unknown. */
class Holder<F:Null<Named> -> String> {
  public final call: F;

  public function new(call: F)
    this.call = call;
}

class TypeParameterProbe {
  static function keep<T: Named>(value: T): T
    return value;

  static function keepNumber<T: Float>(value: T): T
    return value;

  static function keepPlain<T: {@:optional final color: String;}>(value: T): T
    return value;

  static function keepShape<T: Shape>(value: T): T
    return value;

  static function size<T: Named>(values: Array<T>): Int
    return values.length;

  static function sizeMany<T: Named>(values: Many<T>): Int
    return values.length;

  static function colorOf(value: Null<Named>): String
    return value == null ? "nothing" : value.color;

  static function count<T: Named>(...values: T): Int
    return values.length;

  static function keepAny<T>(value: T): T
    return value;

  static function keepNullable<T: Null<Named>>(value: T): T
    return value;

  static function present<T: Named>(?value: T): Bool
    return value != null;

  // TypeScript does not accept null for a parameter with a constraint.

  static function named(props: Props): Named
    return keep(props.named);

  static function nullableResult(props: Props): Null<Named>
    return keep(props.named);

  static function number(props: Props): Int
    return keepNumber(props.count);

  static function plain(props: Props): Plain
    return keepPlain(props.plain);

  static function shape(props: Props): Shape
    return keepShape(props.shape);

  static function list(props: Props): Int
    return size([props.named]);

  static function rest(props: Props): Int
    return count(props.named, new Named("second"), props.named);

  static function constructed(props: Props): Named
    return new Box(props.named).value;

  static function method(props: Props, box: Box<Named>): Named
    return box.swap(props.named);

  static function many(props: Props): Int {
    final values: Many<Null<Named>> = [props.named, null];
    return sizeMany(values);
  }

  static function condition(props: Props, use: Bool): Named
    return keep(use ? props.named : new Named("other"));

  static function outer<T: Named>(value: Null<T>): T
    return keep(value);

  // These need no assertion for the argument.

  static function free(props: Props): Null<Named>
    return keepAny(props.named);

  static function nullableConstraint(props: Props): Null<Named>
    return keepNullable(props.named);

  static function optional(props: Props): Bool
    return present(props.named);

  static function held(props: Props): String {
    final holder = new Holder(colorOf);
    return holder.call(props.named);
  }

  static function guarded(props: Props): String {
    final value = props.named;
    return value == null ? "nothing" : keep(value).color;
  }

  static function main() {
    final props: Props = {
      named: new Named("red"),
      plain: {color: "blue"},
      shape: new Square(3),
      count: 4
    };
    trace([
      named(props).color,
      nullableResult(props).color,
      Std.string(nullableResult({}) == null),
      Std.string(number(props)),
      plain(props).color,
      Std.string(shape(props).area()),
      Std.string(list(props)),
      Std.string(list({})),
      Std.string(rest(props)),
      constructed(props).color,
      condition(props, true).color,
      condition(props, false).color,
      outer(props.named).color,
      free(props).color,
      nullableConstraint(props).color,
      Std.string(optional(props)),
      Std.string(optional({})),
      guarded(props),
      method(props, new Box(new Named("box"))).color,
      Std.string(many(props)),
      held(props),
      held({})
    ].join(", "));
  }
}
