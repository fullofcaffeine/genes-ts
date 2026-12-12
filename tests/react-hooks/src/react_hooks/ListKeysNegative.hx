package react_hooks;

import genes.react.Element;
import genes.react.JSX.*;

using genes.js.ArrayCallbacks;

typedef UnkeyedRow = {
  final id: String;
  final label: String;
  final tags: Array<String>;
}

typedef UnkeyedRowProps = {
  final label: String;
}

/**
 * Lists whose items have no `key`, one way of building a list per function.
 *
 * Why: React needs a key on every element of an array that it renders, and
 * `GTS-REACT-KEY-001` reports a missing one when Haxe compiles. Each function
 * here is a mistake that the check must find.
 *
 * What: every line with a trailing `expect <tag>` comment holds one element or
 * fragment without a key. `scripts/test-react-hooks.ts` compiles this module
 * with the default severity, `warning`, and checks that the warnings name
 * exactly these lines and tags. With `-D genes.react.list_keys=error` the
 * first one stops the build. With `-D genes.react.list_keys=off` the module
 * compiles, and the test renders every function with React to show that
 * React warns for each of them too.
 *
 * `@:keep` keeps every function under `-dce full`, so the runtime test can
 * call each one by name from the classic JavaScript output.
 */
@:keep
class ListKeysNegative {
  static final rows: Array<UnkeyedRow> = [
    {id: "a", label: "Alpha", tags: ["x", "y"]},
    {id: "b", label: "Beta", tags: ["z"]}
  ];

  public static function Row(props: UnkeyedRowProps): Element {
    return <span>{props.label}</span>;
  }

  public static function mapCallback(): Element {
    return <ul>{rows.map(row -> <li>{row.label}</li>)}</ul>; // expect li
  }

  public static function mapBlockBody(): Element {
    return <ul>{
      rows.map(function(row) {
        final text = row.label.toUpperCase();
        return <li>{text}</li>; // expect li
      })
    }</ul>;
  }

  public static function arrayLiteral(): Element {
    return <ul>{[
      <li>first</li>, // expect li
      <li key="second">second</li>
    ]}</ul>;
  }

  public static function pushed(): Element {
    final items: Array<Element> = [];
    for (row in rows)
      items.push(<li>{row.label}</li>); // expect li
    return <ul>{items}</ul>;
  }

  public static function unshifted(): Element {
    final items: Array<Element> = [];
    items.push(<li key="second">second</li>);
    items.unshift(<li>first</li>); // expect li
    return <ul>{items}</ul>;
  }

  public static function indexedWrite(): Element {
    final items: Array<Element> = [];
    items[0] = <li>slot</li>; // expect li
    return <ul>{items}</ul>;
  }

  public static function comprehension(): Element {
    return <ul>{[for (row in rows) <li>{row.label}</li>]}</ul>; // expect li
  }

  public static function filteredComprehension(): Element {
    return <ul>{[
      for (row in rows)
        if (row.id != "") {
          final text = row.label.toLowerCase();
          <li>{text}</li>; // expect li
        }
    ]}</ul>;
  }

  public static function nestedInner(): Element {
    return <ul>{
      rows.map(row -> <li key={row.id}><ol>{
        row.tags.map(tag -> <li>{tag}</li>) // expect li
      }</ol></li>)
    }</ul>;
  }

  public static function nestedOuter(): Element {
    return <ul>{
      rows.map(row -> <li><ol>{ // expect li
        row.tags.map(tag -> <li key={tag}>{tag}</li>)
      }</ol></li>)
    }</ul>;
  }

  public static function fragmentShorthand(): Element {
    return <dl>{
      rows.map(row -> jsx('<><dt>{row.label}</dt><dd>{row.id}</dd></>')) // expect <>
    }</dl>;
  }

  public static function componentElement(): Element {
    return
      <div>{rows.map(row -> <Row label={row.label} />)}</div>; // expect Row
  }

  public static function conditionalBranch(): Element {
    return <ul>{
      rows.map(row -> row.id == "a" ? <li key={row.id}>first</li> : null)
    }{
      rows.map(row -> row.id == "a" ? null : <li>{row.label}</li>) // expect li
    }</ul>;
  }

  public static function switchBranch(): Element {
    return <ul>{
      rows.map(row -> switch row.id {
        case "a": <li key="a">first</li>;
        case _: <li>{row.label}</li>; // expect li
      })
    }</ul>;
  }

  public static function lambdaMap(): Element {
    return
      <ul>{Lambda.map(rows, row -> <li>{row.label}</li>)}</ul>; // expect li
  }

  public static function mapWithIndex(): Element {
    return
      <ul>{rows.mapWithIndex((row, index) -> <li>{index}</li>)}</ul>; // expect li
  }

  public static function spreadWithoutKey(): Element {
    return <div>{
      rows.map(row -> {
        final props: UnkeyedRowProps = {label: row.label};
        <Row {...props} />; // expect Row
      })
    }</div>;
  }

  static function main(): Void {}
}
