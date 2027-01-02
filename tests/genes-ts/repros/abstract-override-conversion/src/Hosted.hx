import Types;

/** The host module has no JavaScript file, so no program runs this module. */
class Hosted {
  @:keep static function profile(): String
    return Host.profile(Hours);

  @:keep static function either(): String
    return Host.either(SameSite.Lax);

  @:keep static function required(): String
    return Host.required(SameSite.Lax);

  @:keep static function optional(): String
    return Host.optional("/x/1", SameSite.Lax);

  @:keep static function sameModule(): String
    return LocalHost.optional("/x/1", LocalMode.Page);

  @:keep static function client(value: String): Array<LocalClient>
    return [new LocalClient("/x/1",
      LocalMode.Page), new LocalClient("/x/2", cast value)];

  @:keep static function nullable(): Null<SameSite>
    return SameSite.Lax;

  @:keep static function nullableSameModule(): Null<LocalMode>
    return LocalMode.Page;

  @:keep static function nullableHref(): Null<Href>
    return Href.checked("/x/1");

  @:keep static function fields(): String
    return Host.send({
      name: "plain",
      href: new Href("/x/1"),
      mode: SameSite.Lax,
      optionalHref: Href.checked("/x/2"),
      headers: {
        "content-type": "text/plain"
      },
      sameSite: SameSite.Lax,
      nullableHref: Href.checked("/x/3")
    });

  @:keep static function localFields(): OptionFields
    return {
      name: "plain",
      href: Href.checked("/x/1"),
      mode: SameSite.Lax,
      optionalHref: Href.checked("/x/2"),
      headers: {
        "content-type": "text/plain"
      },
      sameSite: SameSite.Lax,
      nullableHref: Href.checked("/x/3")
    };

  @:keep static function castArgument(value: String): String
    return Host.optional("/x/1", cast value);

  /** The assertions of these casts must not add `null` to an optional field. */
  @:keep static function castFields(value: String): String
    return Host.send({
      name: "cast",
      href: cast value,
      mode: cast value,
      optionalHref: cast value,
      headers: cast value,
      sameSite: cast value,
      nullableHref: cast value
    });
}

@:ts.type("'layout' | 'page'")
enum abstract LocalMode(String) to String {
  final Layout = "layout";
  final Page = "page";
}

@:jsRequire("override-host")
extern class LocalHost {
  @:native("localMode")
  static function optional(path: String, ?mode: LocalMode): String;
}

@:jsRequire("override-host", "Client")
extern class LocalClient {
  function new(path: String, ?mode: LocalMode);
}
