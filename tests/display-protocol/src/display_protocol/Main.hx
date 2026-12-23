package display_protocol;

import genes.js.Async.await;
import genes.react.Element;
import genes.react.Node;
import js.lib.Promise;

/** The props of `Main.Badge`. */
typedef BadgeProps = {
  /** The text that the badge shows. */
  final label: String;
}

/** The props of `Main.Pick`, a generic component. */
typedef PickProps<T> = {
  /** The values to choose from. */
  final options: Array<T>;
}

/** The props of `Group`. */
typedef GroupProps = {
  /** The content that the group holds. */
  final children: Node;
}

/**
 * React's `Fragment`, used as a component class.
 *
 * `@:genes.jsxComponentProps` names the props type of `<Group>`, as for any
 * extern component, so editor requests on its prop names read `GroupProps`.
 * HXX accepts `key` on every element, so `GroupProps` does not declare it,
 * and a request on `key` must answer nothing.
 */
@:jsRequire("react", "Fragment")
@:genes.jsxComponentProps("display_protocol.Main.GroupProps")
extern class Group {}

/**
 * A module-level function whose body holds a nested function. Build macros
 * that rebuild such a field used to lose its name position.
 */
function findName(names: Array<String>): Null<String> {
  return Lambda.find(names, name -> name.length > 3);
}

/**
 * Source for `yarn test:display-protocol`.
 *
 * The harness asks the Haxe display protocol (hover, go-to-definition,
 * completion) about names in this file. Each question names a source marker
 * in `scripts/test-display-protocol.ts`, so keep the spelling of the marked
 * text when editing this file. The program also compiles and runs normally,
 * which proves the editor-only code paths leave normal builds alone.
 */
class Main {
  static function Badge(props: BadgeProps): Element {
    return <span className="badge">{props.label}</span>;
  }

  static function Pick<T>(props: PickProps<T>): Element {
    return <b>{props.options.length}</b>;
  }

  static function view(name: String, items: Array<String>): Element {
    final greeting = "Hello " + name;
    return <div className="card">
      <Badge label={greeting} />
      <Meter level={1} />
      <Pick options={items} />
      <Group key="greeting" children={greeting} />
      <button onClick={event -> event.preventDefault()}>{greeting}</button>
      <ul>{items.map(item -> <li>{item}</li>)}</ul>
    </div>;
  }

  static function show(argName: String): Int {
    function inner(localArg: Int): Int {
      return localArg + argName.length;
    }
    return inner(1);
  }

  static function withDefault(count: Int = 1): Int {
    return count;
  }

  static function aliased(): Element {
    final Card = Badge;
    return <Card label="aliased" />;
  }

  static function direct(): Element {
    return Badge({label: "direct"});
  }

  static function recover(): String {
    try {
      throw "failed";
    } catch (failure:String) {
      return failure;
    }
  }

  @:async static function delayed(delayedArg: Int): Promise<Int> {
    final settled = await(Promise.resolve(delayedArg));
    final doubled = settled * 2;
    return doubled;
  }

  #if display_protocol_unknown_tag
  static function unknownTag(): Element {
    return <Bad />;
  }
  #end

  #if display_protocol_empty_section
  static function emptySection(): Element {
    return <b>{}</b>;
  }
  #end

  static function main(): Void {
    final plain = "control".length;
    delayed(plain).then(value -> trace(value));
    trace(view("x", ["a"]) != null
      && aliased() != null
      && plain > show("y") + withDefault() + recover().length
      && findName(["abcd"]) != null
      && Plain.twice(1) > 0);
  }
}
