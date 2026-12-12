package react_hooks;

import genes.react.Element;
import genes.react.JSX.*;
import genes.react.Node;

using genes.js.ArrayCallbacks;

typedef KeyedRow = {
  final id: String;
  final label: String;
  final tags: Array<String>;
}

typedef KeyedRowProps = {
  final label: String;
}

/**
 * A props object whose type declares `key`.
 *
 * React reads a `key` that arrives through a spread, so the list check accepts
 * it. React 19's automatic JSX runtime still prints a separate warning for a
 * key inside a spread, so a direct `key={...}` attribute remains the better
 * spelling.
 */
typedef KeyedSpreadProps = {
  final key: String;
  final label: String;
}

typedef KeyedSlotProps = {
  final content: Element;
}

typedef KeyedFragmentProps = {
  final children: Node;
}

/**
 * React's `Fragment`, so that a group of several elements can carry a key.
 *
 * Why: the `<>...</>` shorthand cannot take attributes, so a list item that
 * is a group of elements needs the named form, `<Fragment key={...}>`.
 *
 * What: `@:jsRequire` imports `Fragment` from the `react` package in every
 * output profile. `@:genes.jsxComponentProps` gives HXX the props type to
 * check: one `children` property that accepts any renderable value. HXX
 * accepts `key` on every element, so the props type does not declare it.
 */
@:jsRequire("react", "Fragment")
@:genes.jsxComponentProps("react_hooks.ListKeys.KeyedFragmentProps")
extern class KeyedFragment {}

/**
 * Lists that give every item a `key`, and children that are not list items.
 *
 * Why: `GTS-REACT-KEY-001` must accept every correct list, and it must not
 * report an element that React renders as one fixed child. The react-hooks
 * profile builds compile this module with `-D genes.react.list_keys=error`,
 * so a false report would fail them.
 *
 * What: the first group builds keyed lists in every way that the check knows.
 * The second group renders elements that are not list items: a single child,
 * fixed children, a conditional child, a child kept in a local, an element in
 * a property, and arrays of strings. `tests/react-hooks/list-keys-runtime.mjs`
 * renders every function with React and checks that React prints no key
 * warning.
 *
 * `@:keep` keeps every function under `-dce full`, so the runtime test can
 * call each one by name from the classic JavaScript output.
 */
@:keep
class ListKeys {
  static final rows: Array<KeyedRow> = [
    {id: "a", label: "Alpha", tags: ["x", "y"]},
    {id: "b", label: "Beta", tags: ["z"]}
  ];

  public static function Row(props: KeyedRowProps): Element {
    return <span>{props.label}</span>;
  }

  public static function Slot(props: KeyedSlotProps): Element {
    return <section>{props.content}</section>;
  }

  public static function keyedMap(): Element {
    return <ul>{rows.map(row -> <li key={row.id}>{row.label}</li>)}</ul>;
  }

  public static function keyedMapBlockBody(): Element {
    return <ul>{
      rows.map(function(row) {
        final text = row.label.toUpperCase();
        return <li key={row.id}>{text}</li>;
      })
    }</ul>;
  }

  public static function keyedArrayLiteral(): Element {
    return
      <ul>{[<li key="first">first</li>, <li key="second">second</li>]}</ul>;
  }

  public static function keyedPush(): Element {
    final items: Array<Element> = [];
    for (row in rows)
      items.push(<li key={row.id}>{row.label}</li>);
    items.unshift(<li key="start">start</li>);
    items.insert(1, <li key="next">next</li>);
    return <ul>{items}</ul>;
  }

  public static function keyedComprehension(): Element {
    return <ul>{[for (row in rows) <li key={row.id}>{row.label}</li>]}</ul>;
  }

  public static function keyedFilteredComprehension(): Element {
    return <ul>{[
      for (row in rows)
        if (row.id != "") {
          final text = row.label.toLowerCase();
          <li key={row.id}>{text}</li>;
        }
    ]}</ul>;
  }

  public static function keyedNested(): Element {
    return <ul>{
      rows.map(row -> <li key={row.id}><ol>{
        row.tags.map(tag -> <li key={tag}>{tag}</li>)
      }</ol></li>)
    }</ul>;
  }

  public static function keyedFragment(): Element {
    return <dl>{
      rows.map(row -> <KeyedFragment key={row.id}>
        <dt>{row.label}</dt>
        <dd>{row.id}</dd>
      </KeyedFragment>)
    }</dl>;
  }

  public static function keyedComponent(): Element {
    return <div>{rows.map(row -> <Row key={row.id} label={row.label} />)}</div>;
  }

  public static function keyedSpread(): Element {
    return <div>{
      rows.map(row -> {
        final props: KeyedSpreadProps = {key: row.id, label: row.label};
        <Row {...props} />;
      })
    }</div>;
  }

  public static function keyedConditional(): Element {
    return <ul>{
      rows.map(row -> row.id == "a" ? <li key={row.id}>first</li> : null)
    }{
      rows.map(row -> switch row.id {
        case "a": <li key="a">first</li>;
        case _: <li key={row.id}>{row.label}</li>;
      })
    }</ul>;
  }

  public static function keyedLambdaMap(): Element {
    return
      <ul>{Lambda.map(rows, row -> <li key={row.id}>{row.label}</li>)}</ul>;
  }

  public static function keyedMapWithIndex(): Element {
    return
      <ul>{rows.mapWithIndex((row, index) -> <li key={row.id}>{index}</li>)}</ul>;
  }

  public static function singleChild(): Element {
    return <div>{<span>only</span>}</div>;
  }

  public static function fixedChildren(): Element {
    return <ul>
      <li>one</li>
      <li>two</li>
    </ul>;
  }

  public static function conditionalChild(): Element {
    final flag = rows.length > 1;
    return <div>{flag ? <b>yes</b> : <i>no</i>}</div>;
  }

  public static function localChild(): Element {
    final child = <em>local</em>;
    return <p>{child}</p>;
  }

  public static function propertyElement(): Element {
    final content = <b>slot</b>;
    return <Slot content={content} />;
  }

  public static function stringArrays(): Element {
    final labels = [for (row in rows) row.label];
    return <p className={["first", "second"].join(" ")}>{labels.join(", ")}</p>;
  }
}
