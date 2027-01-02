import Types;

/** Each method gives a wrong value without `cast`. TypeScript must reject it. */
class WrongValues {
  static function main() {}

  @:keep static function constructed(): Href
    return new Href("/y/1");

  @:keep static function choice(first: Bool): Href
    return new Href(first ? "/x/1" : "/y/2");

  @:keep static function inlineMethod(): Href
    return Href.checked("/y/3");

  @:keep static function unproved(value: String): Href
    return new Href(value);

  /** The local for the value must keep its type, or it would be `any`. */
  @:keep static function dynamicValue(value: Dynamic): Href
    return new Href(value);

  @:keep static function generic(): Path<Href>
    return Path.of("/y/4");

  @:keep static function argument(): String
    return take(Href.checked("/y/5"));

  @:keep static function level(): Level
    return new Level(3);

  @:keep static function metadata(): Metadata
    return {title: "Title", robots: "none"};

  @:keep static function host(): String
    return Host.profile(Weeks);

  @:keep static function either(): String
    return Host.either(SameSite.Wrong);

  @:keep static function field(): String
    return Host.send({name: "wrong", href: Href.checked("/y/6"), mode: true});

  @:keep static function optionalField(): String
    return Host.send({
      name: "wrong",
      href: Href.checked("/x/6"),
      mode: true,
      optionalHref: Href.checked("/y/7")
    });

  @:keep static function eitherField(): String
    return Host.send({
      name: "wrong",
      href: Href.checked("/x/6"),
      mode: true,
      sameSite: SameSite.Wrong
    });

  static function take(value: Href): String
    return value;
}
