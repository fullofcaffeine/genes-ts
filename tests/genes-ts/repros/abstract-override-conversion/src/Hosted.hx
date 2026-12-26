import Types;

/** The host module has no JavaScript file, so no program runs this module. */
class Hosted {
  @:keep static function profile(): String
    return Host.profile(Hours);

  @:keep static function either(): String
    return Host.either(SameSite.Lax);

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
