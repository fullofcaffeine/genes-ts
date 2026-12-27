import haxe.DynamicAccess;
import haxe.extern.EitherType;

/** A path whose TypeScript type only accepts strings that start with `/x/`. */
@:ts.type("`/x/${string}`")
abstract Href(String) to String {
  public inline function new(value: String)
    this = value;

  /** The cast is in the inline method, not at the place of the call. */
  public static inline function checked(value: String): Href
    return cast value;

  /** The cast is printed in this method, so its assertion stays. */
  public static function unchecked(value: String): Href
    return cast value;

  public static function home(): Href
    return new Href("/x/home");

  @:from public static inline function fromId(id: Bool): Href
    return new Href(id ? "/x/yes" : "/x/no");
}

/** The same rule with a type parameter in the TypeScript type. */
@:ts.type("Extract<$0, string>")
abstract Path<Pattern>(String) to String {
  public static inline function of<Pattern>(value: String): Path<Pattern>
    return cast value;
}

@:ts.type("`/x/${string}`")
abstract LooseHref(String) from String to String {}

@:ts.type("import('override-host').Metadata")
abstract Metadata(Dynamic) from {title: String, ?robots: String} {}

@:ts.type("string")
enum abstract Profile(String) to String {
  final Hours = "hours";
  final Weeks = "weeks";
}

@:ts.type("1 | 2")
abstract Level(Int) to Int {
  public inline function new(value: Int)
    this = value;
}

@:ts.type("'lax' | 'strict'")
enum abstract SameSite(String) to String {
  final Lax = "lax";
  final Wrong = "wrong";
}

/** An alias with its own TypeScript type, as for the `headers` of a request. */
@:ts.type("[string, string][] | Record<string, string>")
typedef Headers = EitherType<Array<Array<String>>, DynamicAccess<String>>;

typedef OptionFields = {
  final name: String;
  final href: Href;
  final mode: EitherType<Bool, SameSite>;
  @:ts.optional
  @:optional var optionalHref: Href;
  @:ts.optional
  @:optional var headers: Headers;
  @:ts.optional
  @:optional var sameSite: EitherType<Bool, SameSite>;
  @:optional var nullableHref: Href;
}

@:ts.type("import('override-host').Options")
abstract Options(OptionFields) from OptionFields {}

/** A host value that Haxe only sees as a `String`. */
typedef HostText = {
  @:ts.type("string | number")
  final text: String;
}

/** Any type that `Href` does not accept without a cast. */
class Other {
  public final name: String;

  public function new(name: String)
    this.name = name;
}

@:jsRequire("override-host")
extern class Host {
  @:overload(function(options: {stale: Int}): String {})
  static function profile(name: Profile): String;
  static function send(options: Options): String;
  static function either(value: EitherType<Bool, SameSite>): String;
  static function required(mode: SameSite): String;
  static function optional(path: String, ?mode: SameSite): String;
}
