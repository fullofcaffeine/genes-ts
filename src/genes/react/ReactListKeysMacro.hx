package genes.react;

#if macro
import genes.AfterTypingPasses.AfterTypingClass;
import genes.JsxPlan;
import genes.JsxPlan.JsxMarkerKind;
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.Type;

using Lambda;
using haxe.macro.TypeTools;
using haxe.macro.TypedExprTools;

/**
 * What `GTS-REACT-KEY-001` does with a list item that has no key.
 * `-D genes.react.list_keys=warning|error|off` selects it.
 *
 * `warning` is the default. The check arrived after projects had already
 * built HXX lists, and a missing key is a React runtime warning rather than
 * a type error, so an upgrade reports these lists without failing a build
 * that worked before. A project that wants compile-time enforcement, as the
 * TypeScript react/jsx-key lint rule gives, sets `error`.
 */
private enum ListKeySeverity {
  ListKeyError;
  ListKeyWarning;
  ListKeyOff;
}

/**
 * Reports one list-key error and stops the compilation.
 *
 * The full React audit passes a function that first reports a kept record
 * that the error disproves (its compare mode, see
 * `ReactDiagnosticsMacro.fail`). The standalone pass stops the compilation
 * directly.
 */
typedef ListKeyFailure = (code: String, message: String,
  position: Position) -> Void;

/**
 * The list-key check (`GTS-REACT-KEY-001`) of one class in one request.
 *
 * Why: two passes can run this check, and both must give the same answer.
 * The full React audit (`genes.react.ReactDiagnosticsMacro`) meets every
 * place where a value enters an array in its own walk over every body, so it
 * calls `items` and `indexedWrite` from there and costs no second walk. The
 * standalone pass of this module (`install`) has no walk of its own and calls
 * `scan`, which finds the same places. From those places, both follow the
 * stored value with `item`, so they report the same items with the same
 * message and span.
 *
 * What: `forClass` makes a check only for a class whose lists this request
 * checks. A `null` result means that the class gets no list-key check.
 */
final class ListKeyCheck {
  final severity: ListKeySeverity;
  final failure: ListKeyFailure;

  function new(severity: ListKeySeverity, failure: ListKeyFailure) {
    this.severity = severity;
    this.failure = failure;
  }

  /**
   * Returns the list-key check of `type` in this request, or `null` when the
   * severity is `off` or when Haxe did not expand HXX markup of the class in
   * this request (see `markupClasses`).
   *
   * It reads `-D genes.react.list_keys` again for each class, so no value
   * survives into a later request of a compilation server. An unknown value
   * stops the build with `GTS-REACT-KEY-002` (see `readSeverity`).
   */
  public static function forClass(type: ClassType,
      failure: ListKeyFailure): Null<ListKeyCheck> {
    final severity = readSeverity();
    if (severity == ListKeyOff || !markupClasses.exists(markupClassKey(type))) {
      return null;
    }
    return new ListKeyCheck(severity, failure);
  }

  /**
   * Finds each place in `expression` where a value enters an array, and
   * checks that value: an array literal item, an `Array.push` or
   * `Array.unshift` argument (also an array comprehension), and the value of
   * an indexed `Array` write. These are the places at which the full audit
   * calls `items` and `indexedWrite` in its own walk. Nested functions are
   * searched too, because a list may be built inside a callback.
   */
  public function scan(expression: TypedExpr): Void {
    switch expression.expr {
      case TArrayDecl(values):
        items(values);
      case TCall(callee, arguments) if (callsArrayInsertion(callee)):
        items(arguments);
      case TBinop(OpAssign, target, value):
        indexedWrite(target, value);
      case _:
    }
    expression.iter(scan);
  }

  /** Checks each value of an array literal or of an `Array.push` call. */
  public function items(values: Array<TypedExpr>): Void {
    for (value in values) {
      item(value);
    }
  }

  /**
   * Checks the value of an indexed write into an `Array`, `items[i] = value`.
   * Haxe inlines `Array.map` into a loop that writes each callback result in
   * this way.
   */
  public function indexedWrite(target: TypedExpr, value: TypedExpr): Void {
    switch target.expr {
      case TArray(array, _) if (isArrayType(array.t)):
        item(value);
      case _:
    }
  }

  /**
   * Reports each authored HXX element or fragment without a key that
   * `expression` places into an array (`GTS-REACT-KEY-001`).
   *
   * Why: React matches the items of an array between two renders by their
   * `key`. Without one it prints "Each child in a list should have a unique
   * key prop" and can give an item's state and DOM node to a different item
   * when the list changes. TypeScript projects find this before running with
   * the react/jsx-key lint rule; Genes finds it while Haxe compiles.
   *
   * What: the callers pass a value that the typed tree stores in an `Array`:
   * an array literal item, an `Array.push` or `Array.unshift` argument (also
   * an array comprehension), or the value of an indexed `Array` write. From
   * there this function follows only the places that give the stored value:
   * parentheses, casts, and metadata; the last expression of a block; both
   * branches of an `if` or a `?:`; every `switch` case; and the `return`
   * values of a function literal that is called at once. That last form is
   * how Haxe inlines a callback passed to `Array.map`, `Lambda.map`, or
   * `genes.js.ArrayCallbacks.mapWithIndex`. An element at any other place is
   * a fixed child, a property value, or a local, and React does not need a
   * key for it.
   *
   * How: both passes run after typing and before the analyzer, when a list
   * is still written the way the author wrote it. The generation-time
   * `JsxPlan` sees the analyzer's form instead, where elements may already
   * sit in temporary locals. Only the authored HXX root markers count
   * (`__hxxJsx`, `__hxxFrag`); the low-level markers that ts2hx emits keep
   * the meaning of their original TSX. Deliberate limits: an element stored
   * in a local before it reaches the array, and a callback passed by name
   * (`items.map(renderRow)`), are not followed.
   */
  function item(expression: TypedExpr): Void {
    switch expression.expr {
      case TParenthesis(inner) | TCast(inner, _) | TMeta(_, inner):
        item(inner);
      case TBlock(expressions) if (expressions.length > 0):
        item(expressions[expressions.length - 1]);
      case TIf(_, positive, negative):
        item(positive);
        if (negative != null) {
          item(negative);
        }
      case TSwitch(_, cases, fallback):
        for (caseValue in cases) {
          item(caseValue.expr);
        }
        if (fallback != null) {
          item(fallback);
        }
      case TCall(callee, arguments):
        switch JsxPlan.unwrap(callee).expr {
          case TFunction(callback):
            returnedItems(callback.expr);
          case _:
            marker(expression, callee, arguments);
        }
      case _:
    }
  }

  /**
   * Checks every value that a function body returns. A nested function
   * returns to its own caller, so the search does not enter it.
   */
  function returnedItems(expression: TypedExpr): Void {
    switch expression.expr {
      case TReturn(result):
        if (result != null) {
          item(result);
        }
      case TFunction(_):
      case _:
        expression.iter(returnedItems);
    }
  }

  /** Reports `call` when it is an authored HXX root marker without a key. */
  function marker(call: TypedExpr, callee: TypedExpr,
      arguments: Array<TypedExpr>): Void {
    switch JsxPlan.markerKind(callee) {
      case HxxElementMarker
        if (arguments.length == 4 && !hasListKey(arguments[2])):
        report(listItemLabel(arguments[1])
          + ' is an item of an '
          + 'array (an array literal, push, an array comprehension, or a map '
          + 'callback) but has no key.',
          'Add a key that identifies the item, for example key={item.id}.',
          arguments[1].pos);
      case HxxFragmentMarker:
        report('A <>...</> fragment is an item of an array (an '
          + 'array literal, push, an array comprehension, or a map callback), '
          + 'and the fragment shorthand cannot carry a key.',
          'Wrap the item in one element that has a key, or use a keyed '
          + 'fragment component such as React\'s Fragment with key={item.id}.',
          call.pos);
      case _:
    }
  }

  function report(problem: String, remedy: String, position: Position): Void {
    final message = '$problem React needs a key on every list item to keep '
      + 'each item\'s state and DOM node with the right data when the list '
      + 'changes, and it logs a warning when one is missing. $remedy '
      + '-D $LIST_KEYS_DEFINE selects how Genes reports this: warning (the '
      + 'default), error, or off.';
    switch severity {
      case ListKeyError:
        failure(LIST_KEY_CODE, message, position);
      case ListKeyWarning:
        Context.warning('[$LIST_KEY_CODE] $message', position);
      case ListKeyOff:
    }
  }
}
#end

/**
 * The HXX list-key check, `GTS-REACT-KEY-001`, and a pass that installs it
 * on its own.
 *
 * Why: the full React audit (`genes.react.ReactDiagnosticsMacro`, installed
 * by Genes' `extraParams.hxml`) checks list keys together with its Hook,
 * purity, and component rules. A project can leave that audit out, for
 * example a framework that replaces those rules with rules of its own. Such a
 * project still needs the list-key check, and it still needs
 * `-D genes.react.list_keys` to be read, so that a misspelled severity fails
 * instead of being ignored.
 *
 * What: `install()` adds the check as its own after-typing pass. It reads the
 * same define and reports the same diagnostics at the same spans as the full
 * audit, because both use `ListKeyCheck`. When the full audit is installed in
 * the same compilation, the audit runs the check in its own walk and this
 * pass does nothing, in either install order, so no item is reported twice.
 *
 * ```hxml
 * --macro genes.react.ReactListKeysMacro.install()
 * ```
 *
 * This is a compiler-only module because the check owns no runtime object,
 * inheritance contract, or constructible identity.
 *
 * See also `docs/typescript-target/REACT_HXX.md`, section "List items need a
 * key", and `yarn test:react-hooks`.
 */

#if macro
/** The define that selects the severity of `GTS-REACT-KEY-001`. */
private inline final LIST_KEYS_DEFINE = "genes.react.list_keys";

private inline final LIST_KEY_CODE = "GTS-REACT-KEY-001";

/** The name of the standalone pass in `AfterTypingPasses` and its report. */
private inline final PASS = "reactListKeys";

/** Whether `install` added the standalone pass in this compilation. */
private var installed: Bool = false;

/**
 * Whether the full React audit checks list keys in this compilation
 * (`checkInAudit`). The standalone pass then does nothing.
 *
 * The flag is read when the pass visits a class, after typing, not when it is
 * installed. An install call runs from an init macro, before Haxe types the
 * program, or from a macro while Haxe types it; both come before the
 * after-typing walk, so the install order does not matter. Like `installed`,
 * it is an ordinary module variable, so Haxe resets it for each compilation,
 * also on a compilation server.
 */
private var auditChecks: Bool = false;

/**
 * The classes whose HXX markup `genes.react.JSX.jsx` expanded in this
 * request, by module and class name.
 *
 * Why: a compilation server gives the after-typing passes the body that Haxe
 * already optimized for a module that it did not type again. In that body
 * Haxe's analyzer has moved list items into temporary locals and merged
 * single-use locals into their use, so the list-key check could give another
 * answer than a cold build: it could miss an item, or report one that the
 * cold build accepted. Markup expansion happens only while Haxe types a
 * module, so a class in this set has its authored body in this request. A
 * class outside it passed the same check when Haxe last typed it, with the
 * same defines; Haxe types it again when it or a module that it reads
 * changes. Errors (`-D genes.react.list_keys=error`) therefore match a cold
 * build. Warnings (the default severity) appear only in a request that types
 * the module; unlike Haxe's own typing warnings, the server does not replay
 * them for an unchanged module, because replaying them would need warning
 * records kept between requests.
 *
 * Lifetime: an ordinary module variable, so Haxe empties it at the start of
 * each compilation, also on a compilation server. It holds strings only.
 */
private final markupClasses: Map<String, Bool> = [];

/**
 * Installs the list-key check as its own after-typing pass, once per
 * compilation. A project that installs the full React audit does not need
 * it; installing both reports each item once.
 */
function install(): Void {
  if (installed) {
    return;
  }
  installed = true;
  genes.AfterTypingPasses.add(PASS, current -> checkClass(current));
}

/**
 * Tells the standalone pass that the full React audit checks list keys in
 * its own walk in this compilation. `ReactDiagnosticsMacro.install` calls it.
 */
function checkInAudit(): Void {
  auditChecks = true;
}

/**
 * True for a call of `Array.push` or `Array.unshift`, the two calls that add
 * their arguments to a Haxe array. An array comprehension
 * (`[for (item in items) <li />]`) reaches this check too, because Haxe types
 * it as a loop that pushes each value. `Array.insert` does not: Haxe inlines
 * it into a native `splice` call through a temporary local.
 *
 * It takes the field name and the owner reference, which the full audit has
 * already resolved for its other checks of the same call; `owner.toString()`
 * does not copy the class record.
 */
function isArrayInsertion(owner: Ref<ClassType>, name: String): Bool {
  return (name == "push" || name == "unshift") && owner.toString() == "Array";
}

/**
 * Records that Haxe is expanding HXX markup of the class that it types now.
 * `genes.react.JSX.jsx` calls it for each markup literal; see
 * `markupClasses`. It reads the text of the class reference, not the class
 * record, because `ref.get()` copies the whole declaration.
 */
function noteMarkupClass(): Void {
  final local = Context.getLocalClass();
  if (local != null) {
    markupClasses.set(Context.getLocalModule() + ":" + local.toString(), true);
  }
}

/**
 * The standalone pass for one class: checks the bodies of its static fields,
 * instance fields, constructor, and `__init__`, as the full audit does.
 * `current.body` shares each body copy with the other after-typing passes.
 */
private function checkClass(current: AfterTypingClass): Void {
  if (auditChecks) {
    return;
  }
  final check = ListKeyCheck.forClass(current.type, stop);
  if (check == null) {
    return;
  }
  for (field in current.statics()) {
    final body = current.body(field, true);
    if (body != null) {
      check.scan(body);
    }
  }
  for (field in current.fields()) {
    final body = current.body(field, false);
    if (body != null) {
      check.scan(body);
    }
  }
  final constructor = current.constructor();
  if (constructor != null) {
    final body = current.body(constructor, false);
    if (body != null) {
      check.scan(body);
    }
  }
  final init = current.type.init;
  if (init != null) {
    check.scan(init);
  }
}

/** The `ListKeyFailure` of the standalone pass. */
private function stop(code: String, message: String, position: Position): Void {
  Context.fatalError('[$code] $message', position);
}

/**
 * Reads `-D genes.react.list_keys`. A missing define means `warning`; any
 * value other than `warning`, `error`, or `off` stops the build, so a
 * misspelled severity is never ignored.
 */
private function readSeverity(): ListKeySeverity {
  return switch Context.definedValue(LIST_KEYS_DEFINE) {
    case null | "warning": ListKeyWarning;
    case "error": ListKeyError;
    case "off": ListKeyOff;
    case other: Context.fatalError('[GTS-REACT-KEY-002] -D $LIST_KEYS_DEFINE=$other '
        + 'is not a list-key severity. Use warning, error, or off.',
        Context.currentPos());
  };
}

/**
 * The key of a class in `markupClasses`: its module, then the dotted path
 * that the text of a class reference gives (`pack.Name`).
 */
private function markupClassKey(type: ClassType): String {
  return type.module + ":" + type.pack.concat([type.name]).join(".");
}

/**
 * True when `callee` calls `Array.push` or `Array.unshift`. It looks through
 * parentheses, casts, and metadata, as the full audit does for its calls.
 */
private function callsArrayInsertion(callee: TypedExpr): Bool {
  var current = callee;
  while (true) {
    switch current.expr {
      case TParenthesis(inner) | TCast(inner, _) | TMeta(_, inner):
        current = inner;
      case TField(_, FInstance(owner, _, field)):
        return isArrayInsertion(owner, field.get().name);
      case _:
        return false;
    }
  }
}

private function isArrayType(type: Type): Bool {
  return switch type.follow() {
    case TInst(owner, _): owner.toString() == "Array";
    case _: false;
  };
}

/**
 * Reads the props carrier of one HXX element and says whether it gives the
 * element a key: a `key` attribute (any value; React turns even `null` into
 * the key "null"), or a spread whose typed structure declares `key`.
 *
 * The carrier is the linked record that `genes.react.JSX` builds, one
 * attribute or spread per node. An unexpected shape answers `true`: this
 * check does not own the marker protocol, and `JsxPlan` rejects a malformed
 * carrier with its own diagnostic.
 */
private function hasListKey(props: TypedExpr): Bool {
  var current = props;
  while (true) {
    final fields = switch JsxPlan.unwrap(current).expr {
      case TObjectDecl(fields): fields;
      case _: return true;
    };
    var next: Null<TypedExpr> = null;
    for (field in fields) {
      switch field.name {
        case "__genesJsxPropsEnd":
          return false;
        case "__genesJsxPropName":
          switch JsxPlan.unwrap(field.expr).expr {
            case TConst(TString("key")): return true;
            case _:
          }
        case "__genesJsxSpreadValue":
          if (spreadMayCarryKey(field.expr.t, 0)) {
            return true;
          }
        case "__genesJsxPropNext":
          next = field.expr;
        case _:
      }
    }
    if (next == null) {
      return true;
    }
    current = next;
  }
}

/**
 * True when a spread of `type` can give the element a key: its structure
 * declares a `key` field, optional or not, or the check cannot read its
 * structure (HXX's own spread check owns that case). React reads a key that
 * arrives in a spread, so the list check accepts it.
 */
private function spreadMayCarryKey(type: Type, depth: Int): Bool {
  if (depth > 16) {
    return true;
  }
  switch type.follow() {
    case TAnonymous(anonymous):
      return anonymous.get().fields.exists(field -> field.name == "key");
    case TInst(owner, _):
      final declaration = owner.get();
      switch declaration.kind {
        case KTypeParameter(constraints):
          if (constraints.length == 0) {
            return true;
          }
          for (constraint in constraints) {
            if (spreadMayCarryKey(constraint, depth + 1)) {
              return true;
            }
          }
          return false;
        case _:
      }
      var current: Null<ClassType> = declaration;
      while (current != null) {
        if (current.fields.get().exists(field -> field.name == "key")) {
          return true;
        }
        final parent = current.superClass;
        current = parent == null ? null : parent.t.get();
      }
      return false;
    case TAbstract(owner, _):
      final declaration = owner.get();
      if (declaration.meta.has(":coreType") || declaration.meta.has(":enum")) {
        return true;
      }
      return spreadMayCarryKey(declaration.type, depth + 1);
    case _:
      return true;
  }
}

/** Names the tag of an unkeyed element for the diagnostic, as `<li>`. */
private function listItemLabel(tag: TypedExpr): String {
  switch JsxPlan.unwrap(tag).expr {
    case TConst(TString(name)):
      return '<$name>';
    case TField(_, FInstance(_, _, field)) | TField(_, FStatic(_, field)):
      return '<' + field.get().name + '>';
    case TTypeExpr(TClassDecl(owner)):
      return '<' + owner.get().name + '>';
    case TLocal(variable):
      return '<' + variable.name + '>';
    case _:
      return 'A component element';
  }
}
#end
