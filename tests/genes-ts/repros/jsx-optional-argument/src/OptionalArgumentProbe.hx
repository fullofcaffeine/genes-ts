import genes.react.Element;
import genes.react.JSX.*;
import genes.ts.Undefinable;

@:jsRequire("react-dom/server")
private extern class ReactDomServer {
  static function renderToStaticMarkup(element: Element): String;
}

class Holder {
  public final count: Null<Int>;
  public final next: Null<Holder>;

  public function new(count: Null<Int>, ?next: Holder) {
    this.count = count;
    this.next = next;
  }

  public function text(): String
    return OptionalArgumentProbe.text(count);
}

typedef Props = {
  @:optional final count: Int;
  @:optional final holder: Holder;
  @:ts.optional @:optional final exact: Int;
  @:optional final name: String;
  @:optional final items: Array<Null<Int>>;
  @:optional final theme: Theme;
}

/** A type of the host; a missing field is undefined there, and never null. */
@:ts.type("{readonly accent?: string}")
typedef Theme = {
  @:optional final accent: String;
}

typedef AppTheme = Theme;

typedef Css = {
  @:ts.optional @:optional final color: String;
}

typedef BadgeProps = {
  @:optional final size: Int;
  final label: String;
  @:optional final run: () -> String;
}

typedef Size = {
  final count: Null<Int>;
  @:ts.optional @:optional final width: Int;
}

typedef PartsProps = {
  final items: Array<Null<Int>>;
  final open: Array<Undefinable<Int>>;
  final size: Size;
}

class OptionalArgumentProbe {
  public static function text(count: Null<Int>): String
    return count == null ? "none" : 'count $count';

  static function Badge(props: BadgeProps): Element {
    final run = props.run;
    return
      jsx('<b title={props.label}>{run == null ? "no function" : run()}</b>');
  }

  static function Parts(props: PartsProps): Element {
    final width = props.size.width;
    return
      jsx('<u title={text(props.items[0])}>{text(props.size.count)}{text(width)}{props.open.length}</u>');
  }

  static function argument(props: Props): Element
    return jsx('<Badge label={text(props.count)} />');

  static function constructed(props: Props): Element
    return jsx('<Badge label={new Holder(props.count).text()} />');

  static function handler(props: Props): Element
    return jsx('<Badge label="function" run={() -> {
      final count = props.count;
      return text(count) + text(props.count);
    }} />');

  static function child(props: Props): Element
    return jsx('<i>{text(props.count)}</i>');

  static function Styled(props: {final css: Css;}): Element
    return jsx('<s style={{color: props.css.color}} />');

  static function host(theme: Theme): Element
    return jsx('<s style={{color: theme.accent}} />');

  static function hostAlias(theme: AppTheme): Element
    return jsx('<s style={{color: theme.accent}} />');

  static function nullableHost(props: Props): Element
    return jsx('<s style={{color: props.theme.accent}} />');

  static function typedLiteral(props: Props): Element
    return jsx('<Styled css={(cast {color: props.name} : Css)} />');

  /** A literal inside a value that Genes prints with `!` is outside too. */
  static function literalReceiver(props: Props, short: Bool): Null<Int>
    return (short ? [props.count, props.exact] : props.items)[0];

  /** Outside an attribute, each missing field is null. */
  static function outside(props: Props): Array<Null<Int>>
    return [props.count, props.exact];

  static function receiver(props: Props): String
    return new Holder(1, props.holder).next.text();

  /** A field that never holds null in TypeScript stays undefined. */
  static function parts(props: Props): Element
    return jsx('<Parts items={[props.count]} open={[props.exact]} size={{count: props.count, width: props.exact}} />');

  /** React can tell a missing attribute from null, so this value stays. */
  static function direct(props: Props): Element
    return jsx('<Badge label="direct" size={text(1) == "none" ? 0 : props.count} />');

  static function main() {
    final full: Props = {count: 2, exact: 4, holder: new Holder(3)};
    final results = [receiver(full), text(outside({})[1]), text(literalReceiver({},
      true))];
    for (element in [
      host({accent: "red"}),
      host({}),
      hostAlias({}),
      nullableHost({theme: {}}),
      typedLiteral({name: "red"}),
      typedLiteral({})
    ])
      results.push(ReactDomServer.renderToStaticMarkup(element));
    for (props in [full, {}])
      for (element in [
        argument(props),
        constructed(props),
        handler(props),
        child(props),
        parts(props),
        direct(props)
      ])
        results.push(ReactDomServer.renderToStaticMarkup(element));
    trace(results.join(" "));
  }
}
