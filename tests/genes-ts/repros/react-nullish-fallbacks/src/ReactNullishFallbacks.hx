import genes.react.JSX.*;
import genes.react.Element;
import genes.react.MouseEvent;
import genes.react.ButtonElement;
import genes.ts.Undefinable;
import haxe.extern.EitherType;

@:ts.type("string | number")
abstract ProjectedUnion(EitherType<String, Int>) from String from Int {}

typedef OpenTarget = {
  final ?blockAnchor: String;
}

typedef GraphNode = {
  final openTarget: OpenTarget;
}

typedef NestedArchive = {
  var syncNote: Null<String>;
}

typedef ArchiveProps = {
  var syncNote: Null<String>;
  var otherNote: Null<String>;
  final nested: NestedArchive;
  @:optional var optNote: String;
  @:optional @:ts.optional var tsOptNote: String;
  @:optional var undefNote: Undefinable<String>;
  var directUndef: Undefinable<String>;
  var eitherNote: Null<EitherType<String, Int>>;
  var oneOfNote: Null<ProjectedUnion>;
  var dynField: Dynamic;
  final node: GraphNode;
  final otherTarget: OpenTarget;
}

typedef LabelBox = {
  final label: String;
}

typedef OptionalTagProps = {
  @:optional final opt: Undefinable<Null<String>>;
  @:optional final undefOpt: Undefinable<String>;
}

class GetterBox {
  var calls: Int = 0;

  public var syncNote(get, never): Null<String>;

  public function new() {}

  function get_syncNote(): Null<String> {
    calls++;
    return calls == 1 ? "first-read-only" : null;
  }
}

class ReactNullishFallbacks {
  static function consumeNonNull(value: String): String {
    return value;
  }

  static function formatNullable(value: Null<String>): String {
    return value == null ? "missing" : value;
  }

  static function clearAlias(target: ArchiveProps): Bool {
    target.syncNote = null;
    return true;
  }

  static function lookupBox(anchor: Null<String>): Null<LabelBox> {
    return anchor == null ? {label: "fallback-box"} : {label: anchor};
  }

  static function optionalTag(props: OptionalTagProps): Element {
    final label = props.opt.orNull() ?? "omitted";
    final undefLabel = props.undefOpt.orNull() ?? "absent";
    return <span>{label + ":" + undefLabel}</span>;
  }

  @:keep
  public static function exactFallbacks(props: ArchiveProps, fallback: String,
      otherFallback: String, flag: Bool, notes: Map<String, String>,
      key: String): String {
    final noteEq = props.syncNote == null ? fallback : props.syncNote;
    final noteNeq = props.syncNote != null ? props.syncNote : fallback;
    final noteCoal = props.syncNote ?? fallback;
    final noteCompound = props.syncNote != null
      && props.syncNote != "" ? props.syncNote : fallback;
    final noteNegated = !(props.syncNote == null) ? props.syncNote : fallback;
    final nestedSyncNote = props.nested.syncNote == null ? fallback : props.nested.syncNote;
    final optEq = props.optNote == null ? fallback : props.optNote;
    final optNeq = props.optNote != null ? props.optNote : fallback;
    final optCoal = props.optNote ?? fallback;
    final tsOptEq = props.tsOptNote == null ? fallback : props.tsOptNote;
    final tsOptCoal = props.tsOptNote ?? fallback;
    final undefCoal = props.undefNote.orNull() ?? fallback;
    final rawUndef = props.undefNote.orNull();
    final undefLocalEq = rawUndef == null ? fallback : rawUndef;
    final nestedCond = props.syncNote == null ? (props.optNote == null ? fallback : props.optNote) : props.syncNote;
    final outerToInner = props.syncNote == null ? fallback : (flag ? props.syncNote : otherFallback);
    final mapCond = notes.exists(key) ? notes.get(key) : fallback;
    final raw: Null<String> = props.syncNote;
    var guardedLocalOut = fallback;
    if (raw != null) {
      final guardedLocal = raw;
      guardedLocalOut = consumeNonNull(guardedLocal);
    }
    var guardedOptOut = fallback;
    if (props.optNote != null) {
      final guardedOpt = props.optNote;
      guardedOptOut = consumeNonNull(guardedOpt);
    }
    var guardedMapOut = fallback;
    if (notes.exists(key)) {
      final guardedMap = notes.get(key);
      guardedMapOut = consumeNonNull(guardedMap);
    }
    final parts = [
      consumeNonNull(noteEq),
      consumeNonNull(noteNeq),
      consumeNonNull(noteCoal),
      consumeNonNull(noteCompound),
      consumeNonNull(noteNegated),
      consumeNonNull(nestedSyncNote),
      consumeNonNull(optEq),
      consumeNonNull(optNeq),
      consumeNonNull(optCoal),
      consumeNonNull(tsOptEq),
      consumeNonNull(tsOptCoal),
      consumeNonNull(undefCoal),
      consumeNonNull(undefLocalEq),
      consumeNonNull(nestedCond),
      consumeNonNull(outerToInner),
      consumeNonNull(mapCond),
      guardedLocalOut,
      guardedOptOut,
      guardedMapOut
    ];
    return parts.join("|");
  }

  @:keep
  public static function earlyExitGuard(raw: Null<String>,
      fallback: String): String {
    if (raw == null)
      return fallback;
    final afterExit = raw;
    return consumeNonNull(afterExit);
  }

  @:keep
  public static function failClosedControls(props: ArchiveProps,
      fallback: String, dynVal: Dynamic,
      eitherFallback: EitherType<String, Int>, oneOfFallback: ProjectedUnion,
      box: GetterBox): String {
    var mutNote = props.syncNote == null ? fallback : props.syncNote;
    mutNote = null;
    final dynNote: Null<String> = dynVal == null ? fallback : dynVal;
    final dynPair = props.dynField == null ? dynVal : props.dynField;
    final eitherNote = props.eitherNote == null ? eitherFallback : props.eitherNote;
    final oneOfNote = props.oneOfNote == null ? oneOfFallback : props.oneOfNote;
    final keptUndef: Undefinable<String> = props.undefNote == null ? fallback : props.undefNote;
    final castBranch: Null<String> = props.syncNote != null ? cast(props.syncNote,
      String) : fallback;
    final castOuter: Null<String> = cast(props.syncNote == null ? fallback : props.syncNote);
    final alias = props;
    final aliasCondNote = (props.syncNote != null && clearAlias(alias)) ? props.syncNote : fallback;
    final aliasBlockNote = props.otherNote != null ? {
      clearAlias(alias);
      props.otherNote;
    } : fallback;
    final getterNote = box.syncNote == null ? fallback : box.syncNote;
    final reversedNote = props.syncNote == null ? props.syncNote : fallback;
    final mismatchedNote = props.syncNote != null ? props.otherNote : fallback;
    final chainedLabel = lookupBox(props.otherTarget.blockAnchor).label;
    return [
      mutNote == null ? "null" : mutNote,
      dynNote == null ? "null" : dynNote,
      dynPair == null ? "null" : Std.string(dynPair),
      eitherNote == null ? "null" : Std.string(eitherNote),
      oneOfNote == null ? "null" : Std.string(oneOfNote),
      keptUndef.orNull() ?? "undef",
      castBranch == null ? "null" : castBranch,
      castOuter == null ? "null" : castOuter,
      aliasCondNote == null ? "null" : aliasCondNote,
      aliasBlockNote == null ? "null" : aliasBlockNote,
      getterNote == null ? "null" : getterNote,
      reversedNote == null ? "null" : reversedNote,
      mismatchedNote == null ? "null" : mismatchedNote,
      chainedLabel
    ].join("|");
  }

  @:keep
  public static function renderArchiveAction(props: ArchiveProps, flag: Bool,
      onAnchor: (Null<String>) -> Void): Element {
    final Tag = optionalTag;
    final directProp = <Tag opt={props.tsOptNote} undefOpt={props.directUndef} />;
    final condProp = <Tag opt={flag ? props.tsOptNote : props.optNote} />;
    final directLink = <a href={props.directUndef}>link</a>;
    return <div>
      <button
        aria-label={flag ? (props.node.openTarget.blockAnchor ?? "none") : "other"}
        title={formatNullable(props.node.openTarget.blockAnchor)}
        onClick={_ -> {
          final anchor = props.node.openTarget.blockAnchor ?? null;
          onAnchor(anchor);
          onAnchor(props.node.openTarget.blockAnchor);
        }}
      >
        {directProp}
        {condProp}
        {directLink}
      </button>
    </div>;
  }

  static function main() {
    final notes: Map<String, String> = ["k" => "mapped"];
    final props: ArchiveProps = {
      syncNote: "synced",
      otherNote: "other",
      nested: {syncNote: "nested"},
      optNote: "opt",
      tsOptNote: "tsOpt",
      undefNote: "undef",
      directUndef: Undefinable.absent(),
      eitherNote: "either",
      oneOfNote: "oneOf",
      dynField: "dyn",
      node: {
        openTarget: {blockAnchor: "blk-1"}
      },
      otherTarget: {}
    };
    exactFallbacks(props, "fb", "fb2", true, notes, "k");
    earlyExitGuard("present", "fb");
    failClosedControls(props, "fb", "d", "ef", "of", new GetterBox());
    renderArchiveAction(props, true, _ -> {});
  }
}
