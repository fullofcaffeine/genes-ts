import genes.react.ComponentType;
import genes.react.DomElement;
import genes.react.Element;
import genes.react.Node;
import genes.react.ReactRef;
import genes.react.Suspense;
import genes.ts.Imports;
import genes.ts.Undefinable;

typedef PlainProps = {
  final label: String;
}

/** Every field is optional, which TypeScript calls a weak type. */
typedef OptionalProps = {
  @:optional final tone: String;
}

/**
 * Declares two hyphenated names. The component reads them through the Haxe
 * names, while markup and generated code use the native names.
 */
typedef DeclaredProps = {
  @:native("aria-label") final ariaLabel: String;
  @:optional @:native("data-count") final dataCount: Int;
}

typedef GenericProps<T> = {
  final value: T;
  final render: T->String;
}

typedef GenericDeclaredProps<T> = {
  @:native("data-value") final dataValue: T;
  final render: T->String;
}

typedef ElementChildProps = {
  final children: Element;
}

typedef NodeChildProps = {
  final label: String;
  @:optional final children: Node;
}

interface InheritedBase {
  var label: String;
}

/**
 * An inherited property contract, as extern component libraries use it.
 *
 * The component does not read the last two fields, so `-dce full` removes them.
 * HXX must still see them, also in the props type of typed `createElement`.
 */
interface InheritedProps extends InheritedBase {
  var level: Int;
  var unread: Bool;
  @:native("data-unread") var dataUnread: Int;
}

/** Attributes that a caller keeps in one object and spreads on a tag. */
typedef SpreadAttributes = {
  final label: String;
  @:native("data-id") final dataId: Int;
  @:native("aria-hidden") final ariaHidden: Bool;
}

typedef RequiredAriaSpread = {
  @:native("aria-label") final ariaLabel: String;
  @:native("data-extra") final dataExtra: String;
}

/** No name in common with `OptionalProps`, whose fields are all optional. */
typedef OnlyDataSpread = {
  @:native("data-only") final dataOnly: String;
  @:native("aria-label") final ariaLabel: String;
}

/** The component takes a ref, and `forwardRef` keeps it out of the props. */
typedef ForwardedProps = {
  final label: String;
  @:optional final ref: ReactRef<DomElement>;
}

/** The test's JavaScript runtime. `describe` reports the props it receives. */
@:jsRequire("./observed-components.js")
extern class Observed {
  static function describe<T: {}>(props: T): String;
}

/** A React class component, which `createElement` types in another way. */
@:jsRequire("./observed-components.js", "ClassCard")
@:genes.jsxComponentProps("HyphenatedPropsMain.PlainProps")
extern class ClassCard {}

/**
 * Passes `aria-*` and `data-*` names that a component does not declare.
 *
 * Why: TypeScript accepts a hyphenated attribute on a component tag without a
 * declaration. HXX rejected it, so each component had to declare a field with
 * a native name for every such attribute.
 *
 * What: each tag below renders the names, values, and value types that the
 * component received. The harness compiles this source to TSX, typed
 * `createElement`, JSX, and classic JavaScript, checks the first two with
 * strict TypeScript, runs all four, and expects the same text.
 */
// The Haxe formatter does not yet understand component HXX reliably.
// @formatter:off
class HyphenatedPropsMain {
  static final order: Array<String> = [];

  static function main() {
    final render: Element->String = Imports.namedImport("react-dom/server",
      "renderToStaticMarkup");
    final Wrapped: ComponentType<PlainProps> = Imports.namedImport(
      "./observed-components.js", "Wrapped");
    final Memoized: ComponentType<PlainProps> = Imports.namedImport(
      "./observed-components.js", "Memoized");
    final Forwarded: ComponentType<ForwardedProps> = Imports.namedImport(
      "./observed-components.js", "Forwarded");
    final onMount = (_: Null<DomElement>) -> {};
    final Concrete: GenericProps<Int>->Element = Generic;
    final attributes: SpreadAttributes = {
      label: "S", dataId: 7, ariaHidden: true
    };
    final required: RequiredAriaSpread = {ariaLabel: "R", dataExtra: "e"};
    final onlyData: OnlyDataSpread = {dataOnly: "d", ariaLabel: "O"};
    final absent: Undefinable<String> = Undefinable.absent();

    trace(haxe.Json.stringify({
      text: render(<Plain label="L" aria-label="Close" data-test-id="t" />),
      values: render(<Plain label="L" data-int={1} data-float={1.5}
        data-bool={false} aria-busy />),
      noProps: render(<NoProps data-only="x" />),
      optional: render(<Optional aria-label="A" />),
      declared: render(<Declared aria-label="D" data-count={3}
        aria-describedby="other" />),
      generic: render(<Generic value={4} render={value -> 'n:$value'}
        data-kind="open" />),
      concrete: render(<Concrete value={5} render={value -> 'n:$value'}
        aria-label="C" />),
      genericDeclared: render(<GenericDeclared data-value={6}
        render={value -> 'n:$value'} data-kind="declared" />),
      elementChild: render(<ElementChild data-slot="one"><b>x</b></ElementChild>),
      nodeChild: render(<NodeChild label="N" aria-live="polite">text<i>y</i></NodeChild>),
      inherited: render(<Inherited label="I" level={2} unread={true}
        data-unread={3} data-level="2" />),
      wrapped: render(<Wrapped label="W" key="k" aria-label="wrapped" />),
      memoized: render(<Memoized label="M" aria-label="memo" />),
      forwarded: render(<Forwarded label="F" ref={onMount} data-forward="f" />),
      classComponent: render(<ClassCard label="K" data-card="c" />),
      suspense: render(<Suspense name="s" data-boundary="b"><b>ready</b></Suspense>),
      spread: render(<Plain {...attributes} aria-label="after" />),
      weakSpread: render(<Optional {...onlyData} />),
      declaredBySpread: render(<Declared {...required} data-count={8} />),
      absent: render(<Plain label="L" aria-label={absent} />),
      ordered: render(<Plain data-first={step("first")} label={step("label")}
        aria-label={step("last")} />),
      order: order.join(">")
    }));
  }

  static function step(name: String): String {
    order.push(name);
    return name;
  }

  static function Plain(props: PlainProps): Element {
    return <p>{Observed.describe(props)}</p>;
  }

  static function NoProps(): Element {
    return <hr />;
  }

  static function Optional(props: OptionalProps): Element {
    return <p>{Observed.describe(props)}</p>;
  }

  static function Declared(props: DeclaredProps): Element {
    return <p title={props.ariaLabel}>{Observed.describe(props)}</p>;
  }

  static function Generic<T>(props: GenericProps<T>): Element {
    return <p title={props.render(props.value)}>{Observed.describe(props)}</p>;
  }

  static function GenericDeclared<T>(props: GenericDeclaredProps<T>): Element {
    return <p title={props.render(props.dataValue)}>{Observed.describe(props)}</p>;
  }

  static function ElementChild(props: ElementChildProps): Element {
    return <div title={Observed.describe(props)}>{props.children}</div>;
  }

  static function NodeChild(props: NodeChildProps): Element {
    return <div title={Observed.describe(props)}>{props.children}</div>;
  }

  static function Inherited(props: InheritedProps): Element {
    return <p title={props.label + props.level}>{Observed.describe(props)}</p>;
  }
}
