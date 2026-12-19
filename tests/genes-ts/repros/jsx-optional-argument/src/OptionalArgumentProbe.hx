import genes.react.Element;
import genes.react.JSX.*;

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
}

typedef BadgeProps = {
  @:optional final size: Int;
  final label: String;
  @:optional final run: () -> String;
}

class OptionalArgumentProbe {
  public static function text(count: Null<Int>): String
    return count == null ? "none" : 'count $count';

  static function Badge(props: BadgeProps): Element {
    final run = props.run;
    return
      jsx('<b title={props.label}>{run == null ? "no function" : run()}</b>');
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

  static function receiver(props: Props): String
    return new Holder(1, props.holder).next.text();

  /** React can tell a missing attribute from null, so this value stays. */
  static function direct(props: Props): Element
    return jsx('<Badge label="direct" size={props.count} />');

  static function main() {
    final full: Props = {count: 2, holder: new Holder(3)};
    final results = [receiver(full)];
    for (props in [full, {}])
      for (element in [argument(props), constructed(props), handler(props), child(props), direct(props)])
        results.push(ReactDomServer.renderToStaticMarkup(element));
    trace(results.join(" "));
  }
}
