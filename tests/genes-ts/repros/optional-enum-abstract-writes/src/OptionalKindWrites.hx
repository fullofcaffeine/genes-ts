/** A closed string domain. TypeScript sees `"auto" | "full"`. */
enum abstract Kind(String) to String {
  final Auto = "auto";
  final Full = "full";
}

/**
  A closed domain whose TypeScript spelling is pinned with `@:ts.type`, as
  bindings to a host library often do. The pinned union is printed exactly.
**/
@:ts.type("'shell' | 'page'")
enum abstract Stage(String) to String {
  final Shell = "shell";
  final Page = "page";
}

/**
  Options of a host API whose TypeScript type has optional properties.

  `@:ts.optional` makes `kind` and `stage` TypeScript optional properties:
  `kind?: "auto" | "full" | undefined`. Haxe still types them as
  `Null<Kind>` because they are optional fields. `plain` is an ordinary Haxe
  optional field and keeps Haxe's `"auto" | "full" | null` contract.
**/
typedef Options = {
  @:ts.optional @:optional var kind: Kind;
  @:ts.optional @:optional var stage: Stage;
  @:optional var plain: Kind;
}

typedef Envelope = {
  final options: Options;
}

/**
  Writes present enum-abstract values into `@:ts.optional` fields.

  Each public function is one way a value reaches such a field: an object
  literal, an argument, a nested literal, a direct assignment and a local
  that Haxe creates when it unrolls a loop. `fromNullable` and
  `ordinaryOptional` are controls for the paths that this fix must not
  change.
**/
@:keep
class OptionalKindWrites {
  public static function fromParameter(kind: Kind): Options
    return {kind: kind};

  public static function fromPinnedParameter(stage: Stage): Options
    return {stage: stage};

  public static function throughCall(kind: Kind): Kind
    return read({kind: kind});

  public static function nested(kind: Kind): Envelope
    return {options: {kind: kind}};

  public static function assigned(kind: Kind, stage: Stage): Options {
    final options: Options = {};
    options.kind = kind;
    options.stage = stage;
    return options;
  }

  /**
    A present value whose TypeScript type is broader than its Haxe type.

    `@:ts.type("string")` makes TypeScript see the parameter as `string`,
    while Haxe still checks it as `Kind`. The write therefore still needs an
    assertion, and it must be to the closed union without `null`.
  **/
  public static function fromBroadParameter(@:ts.type("string") kind: Kind): Options
    return {kind: kind};

  public static function fromLoop(): Array<Options> {
    final out: Array<Options> = [];
    for (kind in [Kind.Auto, Kind.Full])
      out.push({kind: kind});
    return out;
  }

  public static function fromNullable(kind: Null<Kind>): Options
    return {kind: kind};

  public static function ordinaryOptional(kind: Kind): Options
    return {plain: kind};

  static function read(options: Options): Kind
    return options.kind == null ? Auto : options.kind;

  static function check(condition: Bool, message: String): Void {
    if (!condition)
      throw message;
  }

  static function main() {
    check(fromParameter(Full).kind == Full, "object literal");
    check(fromPinnedParameter(Page).stage == Page, "pinned union");
    check(throughCall(Full) == Full, "argument");
    check(nested(Full).options.kind == Full, "nested literal");
    final options = assigned(Full, Shell);
    check(options.kind == Full && options.stage == Shell, "assignment");
    final looped = fromLoop();
    check(looped.length == 2 && looped[0].kind == Auto
      && looped[1].kind == Full,
      "loop locals");
    check(fromBroadParameter(Auto).kind == Auto, "broad parameter");
    check(fromNullable(Full).kind == Full, "present nullable value");
    check(fromNullable(null).kind == null, "missing nullable value");
    check(ordinaryOptional(Auto).plain == Auto, "ordinary optional field");
  }
}
