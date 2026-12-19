enum abstract Display(String) to String {
  final Block = "block";
  final Hidden = "none";
}

/** A Haxe view of a TypeScript type that has its own name. */
@:ts.type("import('../../host.js').Style")
typedef Style = {
  @:optional final color: String;
  @:optional final width: Int;
  @:optional final display: Display;
}

/** The same fields as `Style`, but another TypeScript type. */
@:ts.type("import('../../host.js').LabelStyle")
typedef LabelStyle = {
  @:optional final color: String;
  @:optional final width: Int;
  @:optional final display: Display;
}

/** Another name for the same type. */
typedef CardStyle = Style;

/** Has the fields of `Style`, but is a Haxe type only. */
typedef PlainStyle = {
  @:optional final color: String;
  @:optional final width: Int;
  @:optional final display: Display;
}

@:ts.type("import('../../host.js').Box<T>")
typedef Box<T> = {
  @:optional final value: T;
}

@:ts.type("import('../../host.js').Theme")
typedef Theme = {
  @:optional final all: Array<PlainStyle>;
}
