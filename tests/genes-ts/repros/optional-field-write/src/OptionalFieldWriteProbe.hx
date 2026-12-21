typedef Options = {
  @:ts.optional @:optional var color: String;
  @:ts.optional @:optional var size: Null<Int>;
  @:ts.optional @:optional @:ts.type("'thin' | 'thick'") var line: String;
  @:optional var plain: String;
}

class Holder {
  @:ts.optional @:optional public var label: Null<String>;

  public function new() {}

  public function rename(name: Null<String>): Void
    label = name;
}

/** Writes values that can be null into fields whose TypeScript type has `undefined`. */
class OptionalFieldWriteProbe {
  static function nullable(options: Options, name: Null<String>): Void
    options.color = name;

  static function nothing(options: Options): Void
    options.color = null;

  static function ternary(options: Options, use: Bool): Void
    options.color = use ? "red" : null;

  static function fromMarked(options: Options, other: Options): Void
    options.color = other.color;

  static function fromPlain(options: Options, other: Options): Void
    options.color = other.plain;

  static function element(options: Options, names: Array<Null<String>>): Void
    options.color = names[0];

  static function number(options: Options, count: Null<Int>): Void
    options.size = count;

  static function named(options: Options, line: Null<String>): Void
    options.line = line;

  static function coalesced(options: Options, name: Null<String>): Void
    options.color ??= name;

  static function chained(options: Options, other: Options,
      name: Null<String>): Void
    options.color = other.color = name;

  /** The result of the assignment is used, so it keeps the null of `name`. */
  static function used(options: Options, name: Dynamic): Null<String> {
    final result: Null<String> = options.color = name;
    return result;
  }

  static function usedByPlain(options: Options, name: Dynamic): Void
    options.plain = options.color = name;

  static function inCallback(options: Options, names: Array<Null<String>>): Void
    for (name in names)
      options.color = name;

  /** These values cannot be null, so the output adds nothing. */
  static function literal(options: Options): Void
    options.color = "red";

  static function guarded(options: Options, name: Null<String>): Void
    if (name != null)
      options.color = name;

  static function guardedLine(options: Options, line: Null<String>): Void
    if (line != null)
      options.line = line;

  static function present(options: Options, name: String): Void
    options.color = name;

  /** The TypeScript type of this field has `null`. */
  static function plainField(options: Options, name: Null<String>): Void
    options.plain = name;

  /** `null` for a stored null, which a marked field must not have. */
  static function stored(options: Options): String
    return js.Syntax.code("Object.entries({0}).map(([name, value]) => name + '=' + value).join('&')",
      options);

  static function after(change: (options: Options) -> Void): String {
    final options: Options = {color: "old"};
    change(options);
    return stored(options);
  }

  static function main(): Void {
    final other: Options = {};
    final results = [
      after(options -> nullable(options, null)),
      after(options -> nullable(options, "new")),
      after(nothing),
      after(options -> ternary(options, false)),
      after(options -> ternary(options, true)),
      after(options -> fromMarked(options, {})),
      after(options -> fromPlain(options,
        {
          plain: "new"
        })),
      after(options -> fromPlain(options, {})),
      after(options -> element(options, [])),
      after(options -> number(options, null)),
      after(options -> number(options, 2)),
      after(options -> named(options, null)),
      after(options -> named(options, "thin")),
      after(options -> coalesced(options, null)),
      after(options -> {
        js.Syntax.code("delete {0}.color", options);
        coalesced(options, null);
      }),
      after(options -> chained(options, other, null)),
      stored(other),
      after(options -> inCallback(options, ["one", null])),
      after(literal),
      after(options -> guarded(options, null)),
      after(options -> guarded(options, "new")),
      after(options -> guardedLine(options, "thin")),
      after(options -> present(options, "new")),
      after(options -> plainField(options, null))
    ];
    final holder = new Holder();
    holder.rename(null);
    results.push(js.Syntax.code("String({0})", used({}, null)));
    results.push(after(options -> usedByPlain(options, null)));
    trace(results.join(", ")
      + ", "
      + js.Syntax.code("String({0}.label)", holder));
  }
}
