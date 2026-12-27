import Types;

/** Conversions without `cast`: TypeScript accepts each printed value. */
class Conversions {
  public static final metadata: Metadata = {title: "Title", robots: "noindex"};

  public static function constructed(): Href
    return new Href("/x/1");

  public static function choice(first: Bool): Href
    return new Href(first ? "/x/1" : "/x/2");

  public static function inlineMethod(): Href
    return Href.checked("/x/3");

  public static function converted(): Href
    return true;

  public static function generic(): Path<Href>
    return Path.of(new Href("/x/4"));

  public static function argument(): String
    return take(Href.checked("/x/5"));

  public static function level(): Level
    return new Level(2);

  static function take(value: Href): String
    return value;
}

/** Conversions with `cast`: the author asks for no check. é 😀 */
class Casts {
  static var reads = 0;

  public static function text(value: String): Href
    return cast value;

  public static function typed(value: String): Href
    return (cast value : Href);

  public static function commented(value: String): Href
    return (/* A comment can be before the cast. */ cast value : Href);

  /** Haxe gives the checked value the start position of `cast`. */
  public static function typeChecked(value: String): Href
    return cast(value : String);

  public static function typeCheckedText(value: String): Href
    return cast(value + "x" : String);

  public static function typeCheckedGeneric(value: String): Href
    return cast(firstOf(([value => 1] : Map<String, Int>)) : String);

  public static function typeCheckedTwice(value: String): Href
    return (cast(value : String) : Href);

  public static function doubleParentheses(value: String): Href
    return ((cast value : Href));

  public static function innerParentheses(value: String): Href
    return ((cast value) : Href);

  /** The text of a regular expression can hold a parenthesis or a quote. */
  public static function regexParenthesis(value: String): Href
    return (cast ~/\)/.replace(value, "") : Href);

  public static function regexQuote(value: String): Href
    return (cast ~/"/.replace(value, "") : Href);

  public static function regexComment(value: String): Href
    return (cast ~/\/\/[(]/g.replace(value, "") : Href);

  /** TypeScript sees `string | number`, which a `string` does not accept. */
  public static function stringOverride(value: HostText): Profile
    return cast value.text;

  public static function choice(first: Bool, value: String): Href
    return cast(first ? value : "other" : String);

  static function firstOf(values: Map<String, Int>): String
    return values.keys().next();

  /** A cast at the call is the remedy for a cast in an inline function. */
  public static function inlineCall(id: String): Href
    return (cast Routes.of(id) : Href);

  public static function fromMacro(value: String): Href
    return CastMacros.ownPosition(value);

  public static function call(value: String): Href
    return cast(value + "/end");

  public static function from(value: String): LooseHref
    return cast value;

  public static function argument(value: String): String
    return Href.unchecked(value);

  public static function unrelated(value: Other): Href
    return cast value;

  public static function once(): Href
    return cast next();

  public static function readCount(): Int
    return reads;

  static function next(): String {
    reads++;
    return "/x/" + reads;
  }
}
