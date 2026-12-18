import genes.ts.UnknownArray;
import haxe.ds.ReadOnlyArray;
import haxe.extern.EitherType;

typedef Names = ReadOnlyArray<String>;

/** An abstract of the user that wraps a read-only list. */
abstract Tags(ReadOnlyArray<String>) from ReadOnlyArray<String> {
  public var count(get, never): Int;

  inline function get_count(): Int
    return this.length;

  public inline function joined(): String {
    final parts = [];
    for (tag in this)
      parts.push("#" + tag);
    return parts.join(" ");
  }
}

typedef Holder = {
  final items: ReadOnlyArray<String>;
  final nested: ReadOnlyArray<ReadOnlyArray<Int>>;
  final rows: Array<ReadOnlyArray<Int>>;
  final views: ReadOnlyArray<Array<Int>>;
  final maybe: Null<ReadOnlyArray<String>>;
  final sparse: ReadOnlyArray<Null<String>>;
  final callbacks: ReadOnlyArray<(value: Int) -> String>;
  final names: Names;
  final tagLists: Array<Tags>;
  final frozenTagLists: ReadOnlyArray<Tags>;
  final unknownLists: Array<UnknownArray>;
}

/** One more field than `WritablePage`, so TypeScript sees unrelated types. */
typedef FrozenPage = {
  final rows: ReadOnlyArray<String>;
  final title: String;
}

typedef WritablePage = {
  final rows: Array<String>;
}

typedef FrozenBook = {
  final part: {final chapter: {final page: FrozenPage;};};
}

typedef WritableBook = {
  final part: {final chapter: {final page: WritablePage;};};
}

/** Accepts any list type that can be read as a list of numbers. */
@:keep
class Box<T:ReadOnlyArray<Int>> {
  final values: T;

  public function new(values: T) {
    this.values = values;
  }

  public function sum(): Int {
    var total = 0;
    for (value in values)
      total += value;
    return total;
  }
}

/** Keeps a list that its users can read but not change. */
@:keep
class Roster {
  public final members: ReadOnlyArray<String>;

  public function new(members: ReadOnlyArray<String>) {
    this.members = members;
  }
}

typedef Tree = {
  @:optional final left: Tree;
  @:optional final right: Tree;
}

typedef SameTree = {
  @:optional final left: SameTree;
  @:optional final right: SameTree;
}

abstract TreeView(Tree) from Tree {
  public inline function isLeaf(): Bool
    return this.left == null && this.right == null;
}

/** The type arguments of both branches grow, so this type has no end. */
typedef Growing<T> = {
  @:optional final left: Growing<Array<T>>;
  @:optional final right: Growing<{final value: T;}>;
}

typedef SameGrowing<T> = {
  @:optional final left: SameGrowing<Array<T>>;
  @:optional final right: SameGrowing<{final value: T;}>;
}

typedef Lists = {
  final first: Array<Int>;
  final second: Array<Int>;
}

/** Uses `ReadOnlyArray` in every position that a public API can have. */
@:keep
class ReadOnlyArrays {
  static final SHARED: ReadOnlyArray<String> = ["shared"];

  /** A static field needs its `try` as one value, so Genes prints a function. */
  public static final triedValue: Array<String> = try cast SHARED catch (_) [];

  public static function first(values: ReadOnlyArray<String>): String
    return values[0];

  public static function generic<T>(values: ReadOnlyArray<T>): Null<T>
    return values[0];

  public static function make(): Holder
    return {
      items: ["a"],
      nested: [[1], [2, 3]],
      rows: [[4]],
      views: [[5]],
      maybe: null,
      sparse: ["b", null],
      callbacks: [value -> "n" + value],
      names: ["c"],
      tagLists: [(["d"] : ReadOnlyArray<String>)],
      frozenTagLists: [(["e"] : ReadOnlyArray<String>)],
      unknownLists: []
    };

  public static function fromArray(values: Array<String>): ReadOnlyArray<String> {
    final view: ReadOnlyArray<String> = values;
    return view;
  }

  public static function loop(values: ReadOnlyArray<Int>): Int {
    var total = 0;
    for (value in values)
      total += value;
    return total;
  }

  public static function indexed(values: ReadOnlyArray<String>): String {
    final parts = [];
    for (index => value in values)
      parts.push(index + value);
    return parts.join(",");
  }

  public static function iterator(values: ReadOnlyArray<String>): Iterator<String>
    return values.iterator();

  public static function iterable(values: ReadOnlyArray<String>): Iterable<String>
    return values;

  public static function viaLambda(values: ReadOnlyArray<String>): Array<String>
    return Lambda.map(values, value -> value.toUpperCase());

  public static function comprehension(values: ReadOnlyArray<ReadOnlyArray<Int>>): Array<Int>
    return [for (row in values) for (value in row) value * 2];

  public static function methods(values: ReadOnlyArray<String>): Array<String> {
    final mapped = values.map(value -> value + "!");
    final filtered = values.filter(value -> value != "b");
    final joined = values.concat(["z"]).join("-");
    final copied = values.copy();
    copied.push("copy");
    return [
      mapped.join(","),
      filtered.join(","),
      joined,
      copied.join(","),
      values.slice(1).join(","),
      values.contains("a") ? "has" : "no",
      "" + values.indexOf("b"),
      "" + values.length
    ];
  }

  public static function lengthOrZero(values: Null<ReadOnlyArray<String>>): Int
    return values == null ? 0 : values.length;

  public static function members(roster: Roster): ReadOnlyArray<String>
    return roster.members;

  public static function names(members: ReadOnlyArray<Member>): Array<String>
    return [for (member in members) member.name];

  public static function aliasLoop(names: Names): String {
    var text = "";
    for (name in names)
      text += name;
    return text;
  }

  public static function tags(values: Tags): String
    return values.count + ":" + values.joined();

  public static function concatenated(left: ReadOnlyArray<String>,
      right: ReadOnlyArray<String>): Array<String>
    return left.concat(right);

  public static function nullableLoop(values: Null<ReadOnlyArray<String>>): Int {
    var total = 0;
    if (values != null)
      for (value in values)
        total += value.length;
    return total;
  }

  public static function methodValue(values: ReadOnlyArray<String>): String {
    final join = values.join;
    return join("+");
  }

  /** The author asks for a writable array, so the assertion must stay. */
  public static function explicitCast(values: ReadOnlyArray<String>): Array<String> {
    final writable: Array<String> = cast values;
    writable.push("cast");
    (cast values : Array<String>).push("inline");
    (cast values : Array<String>)[0] = "first";
    final push = (cast values : Array<String>).push;
    push("bound");
    return cast values;
  }

  public static function explicitNestedCast(values: Array<ReadOnlyArray<Int>>): Array<Array<Int>>
    return cast values;

  public static function explicitMapCast(values: Map<String,
    ReadOnlyArray<Int>>): Map<String, Array<Int>>
    return cast values;

  public static function explicitNumberWrites(values: ReadOnlyArray<Int>): Int {
    (cast values : Array<Int>)[0] += 5;
    (cast values : Array<Int>)[0]
    ++;
    return (cast values : Array<Int>).pop();
  }

  public static function nullableWrite(values: Null<ReadOnlyArray<String>>): Void
    (cast values : Null<Array<String>>).push("nullable");

  public static function explicitNullableCast(values: ReadOnlyArray<String>): Null<Array<String>>
    return (cast values : Null<Array<String>>);

  public static function restTags(...lists: Tags): Int
    return lists.length;

  /** The list type is a type parameter, so its bound has the items. */
  public static function boundedSum<T: ReadOnlyArray<Int>>(values: T): Int {
    var total = 0;
    for (value in values)
      total += value;
    return total;
  }

  public static function boxSum(values: ReadOnlyArray<Int>): Int
    return new Box(values).sum();

  /** Haxe inlines these two calls to `length = 1` and to `splice`. */
  public static function explicitResizeAndInsert(values: ReadOnlyArray<String>): Void {
    (cast values : Array<String>).resize(1);
    (cast values : Array<String>).insert(0, "inserted");
  }

  public static function explicitChoice(values: ReadOnlyArray<String>,
      mode: Int): Array<String>
    return append(switch mode {
      case 0: cast values;
      default: [];
    });

  /** `as` binds tighter than `?:`, so the output needs parentheses. */
  public static function explicitConditional(first: Bool,
      left: ReadOnlyArray<String>, right: ReadOnlyArray<String>): Array<String>
    return cast(first ? left : right);

  /** The cast also makes the inner lists writable. */
  public static function explicitNestedWrites(values: ReadOnlyArray<ReadOnlyArray<Int>>): Int {
    (cast values : Array<Array<Int>>)[0].push(4);
    (cast values : Array<Array<Int>>)[0][0] = 5;
    final copied: Array<Array<Int>> = (cast values : Array<Array<Int>>)
      .slice(0);
    return copied[0].length;
  }

  public static function explicitPageCast(page: FrozenPage): WritablePage
    return cast page;

  public static function explicitPageWrite(page: FrozenPage): Void
    (cast page : WritablePage).rows.push("row");

  public static function explicitSamePage(page: FrozenPage,
      other: WritablePage): Bool
    return (cast page : WritablePage) == other;

  public static function explicitBookCast(book: FrozenBook): WritableBook
    return cast book;

  /** Two fields of its own type must not double the work at each level. */
  public static function isLeaf(tree: TreeView): Bool
    return tree.isLeaf();

  public static function explicitTreeCast(tree: Tree): SameTree
    return cast tree;

  public static function explicitGrowingCast(value: Growing<Int>): SameGrowing<Int>
    return cast value;

  /** Both functions have a `T`. Only the inner one is a read-only list. */
  public static function sameParameterName<T: Array<Int>>(writable: T,
      frozen: ReadOnlyArray<Int>): Lists {
    function sameParameterName<T: ReadOnlyArray<Int>>(list: T): Lists
      return cast {first: writable, second: list};
    return sameParameterName(frozen);
  }

  public static function explicitFunctionCast(map: ReadOnlyArray<Int>->
    ReadOnlyArray<Int>): Array<Int>->Array<Int>
    return cast map;

  public static function explicitEitherCast(value: EitherType<String,
    ReadOnlyArray<String>>): Array<String>
    return cast value;

  public static function nullableLength(values: ReadOnlyArray<String>): Int
    return (cast values : Null<Array<String>>)?.length ?? 0;

  /** Control: an ordinary array stays a mutable TypeScript array. */
  public static function append(values: Array<String>): Array<String> {
    values.push("x");
    return values;
  }

  static function main() {
    DirectoryReader.hasEntries();
    DirectoryWriter.clear();
    DirectorySize.count();
  }
}
