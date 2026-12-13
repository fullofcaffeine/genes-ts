package genes.react;

#if macro
import genes.AfterTypingPasses.AfterTypingClass;
import genes.JsxPlan;
import genes.JsxPlan.JsxMarkerKind;
import genes.incremental.GenerationChangeSet;
import genes.incremental.KeptRecords;
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.Type;
import haxe.macro.Type.ClassField;
import haxe.macro.Type.ClassType;
import haxe.macro.Type.FieldAccess;

using Lambda;
using haxe.macro.TypeTools;
using haxe.macro.TypedExprTools;

private enum ReactFunctionKind {
  OrdinaryFunction;
  ReactComponent;
  CustomHook;
}

private enum ReactCallKind {
  ReviewedHook(owner: ClassType, field: ClassField);
  ReactUse(owner: ClassType, field: ClassField);
  KnownImpure(label: String);
}

private typedef ReactPlacement = {
  final functionKind: ReactFunctionKind;
  final conditional: Bool;
  final loop: Bool;
  final nestedFunction: Bool;
  final protectedBlock: Bool;
  final afterEarlyReturn: Bool;
}

private typedef ReturnFlow = {
  final mayReturn: Bool;
  final alwaysReturns: Bool;
}

/**
 * One field that a typed expression reads or calls.
 *
 * `owner` stays a compiler reference. Reading a `ClassType` from it makes the
 * macro interpreter copy the class record, and the audit meets one field use
 * for almost every call in the program. Only a check that already matched the
 * field name, or a diagnostic message, reads the owner.
 */
private typedef FieldUse = {
  final owner: Ref<ClassType>;
  final field: ClassField;
}

/** What the audit did for one class in this request. */
private enum ReactClassAudit {
  /**
   * The audit read every member of the class in this request and raised no
   * diagnostic. Only this result permits a record for the class.
   */
  Clean;

  /**
   * The audit did not read the class: the keep rule holds for the record of
   * an earlier request, and the request asked for reuse.
   */
  SkippedByRecord;
}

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
#end

/**
 * Audits locally provable React Hook placement and render-purity mistakes,
 * and HXX list items that have no `key`.
 *
 * Calls are classified from typed field identity and reviewed metadata. Names
 * alone never turn an ordinary Haxe function into a Hook.
 *
 * The list-key check (`GTS-REACT-KEY-001`, see `checkListItem`) shares this
 * walk over every typed body, so it costs no second pass over the program.
 *
 * This is a compiler-only module because the pass owns no runtime object,
 * inheritance contract, or constructible identity.
 *
 * Between requests of a compilation server (only with
 * `-D genes.dev_incremental`, see `genes.incremental.GenerationChangeSet`):
 * the audit keeps one plain record for each class that it found clean: the
 * class key, the stamp of the class, and its member list. It keeps no typed
 * value. The record is written only after `auditMembers` returned `Clean`.
 * In a later request the audit of a class can be skipped when the keep rule
 * holds for its record. That is correct because the result for a class
 * depends only on the class itself, on declarations that it reads (Haxe
 * types the class again when one of them changes), and on the defines (they
 * are part of the session key). The request descriptor selects one of three
 * behaviors: `measure` audits every class and only counts the keep
 * decisions; `reuse` skips the kept classes; `compare` audits every class
 * and reports `GENES-INCREMENTAL-AUDIT-001` when a class with a kept record
 * fails.
 */
#if macro
private inline final COMPONENT_METADATA = ":genes.reactComponent";
private inline final HOOK_METADATA = ":genes.reactHook";
private inline final REACT_USE_METADATA = ":genes.reactUse";

/** The name of this pass in `KeptRecords` and in the after-typing report. */
private inline final AUDIT_PASS = "reactAudit";

private final NO_RETURN: ReturnFlow = {mayReturn: false, alwaysReturns: false};
private final MAY_RETURN: ReturnFlow = {mayReturn: true, alwaysReturns: false};
private var installed: Bool = false;

/** The define that selects the severity of `GTS-REACT-KEY-001`. */
private inline final LIST_KEYS_DEFINE = "genes.react.list_keys";

private inline final LIST_KEY_CODE = "GTS-REACT-KEY-001";

/**
 * The list-key severity of this request. `auditMembers` reads the define
 * again for each class it audits, so no value survives into a later request.
 */
private var listKeySeverity: ListKeySeverity = ListKeyWarning;

/**
 * Whether the class under audit gets the list-key check: the severity is not
 * `off`, and Haxe expanded HXX markup of the class in this request
 * (`markupClasses`). `auditMembers` sets it for each class.
 */
private var checkListKeys: Bool = false;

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
 * Compare mode only: the key of the class under audit when the keep rule
 * kept its record, else `null`. `fail` reads it.
 */
private var comparedClass: Null<String> = null;

/**
 * Raises one audit diagnostic and stops the compilation. It never returns.
 *
 * In compare mode, when the class under audit has a kept record, the keep
 * rule said that this audit would be clean. That is a defect of the rule, so
 * it is reported first, as its own error, and written to the report.
 */
private function fail<T>(code: String, message: String, position: Position): T {
  final compared = comparedClass;
  if (compared != null) {
    comparedClass = null;
    KeptRecords.of(AUDIT_PASS).countCompareFailure(compared);
    GenerationChangeSet.writeReport();
    Context.reportError('[GENES-INCREMENTAL-AUDIT-001] The React audit record of '
      + compared
      + ' passed the keep rule, but a new audit of the class fails with '
      + code
      + '. The record of an earlier request was not valid. Report this, and '
      + 'build without -D genes.dev_incremental.',
      position);
  }
  return Context.fatalError('[$code] $message', position);
}

private function fullTypeName(type: ClassType): String {
  final primaryTypeName = type.pack.concat([type.name]).join(".");
  return type.module == primaryTypeName ? primaryTypeName : ''
    + type.module
    + '.'
    + type.name;
}

private function fieldLabel(owner: ClassType, field: ClassField): String {
  if (owner.module == "genes.react.ReactHookBindings"
    && owner.name == "ReactHookBindings") {
    return switch field.name {
      case "useStateValue": "genes.react.React.useState";
      case "useStateLazy": "genes.react.React.useStateLazy";
      case "useMemo": "genes.react.React.useMemo";
      case "useCallback": "genes.react.React.useCallback";
      case "useOptimistic": "genes.react.React.useOptimistic";
      case "useId": "genes.react.React.useId";
      case "useSyncExternalStore": "genes.react.React.useSyncExternalStore";
      case "useActionState": "genes.react.React.useActionState";
      case _: '' + fullTypeName(owner) + '.' + field.name;
    };
  }
  return '' + fullTypeName(owner) + '.' + field.name;
}

private function placement(functionKind: ReactFunctionKind): ReactPlacement {
  return {
    functionKind: functionKind,
    conditional: false,
    loop: false,
    nestedFunction: false,
    protectedBlock: false,
    afterEarlyReturn: false
  };
}

private function withConditional(value: ReactPlacement): ReactPlacement {
  return {
    functionKind: value.functionKind,
    conditional: true,
    loop: value.loop,
    nestedFunction: value.nestedFunction,
    protectedBlock: value.protectedBlock,
    afterEarlyReturn: value.afterEarlyReturn
  };
}

private function withLoop(value: ReactPlacement): ReactPlacement {
  return {
    functionKind: value.functionKind,
    conditional: value.conditional,
    loop: true,
    nestedFunction: value.nestedFunction,
    protectedBlock: value.protectedBlock,
    afterEarlyReturn: value.afterEarlyReturn
  };
}

private function withNestedFunction(value: ReactPlacement): ReactPlacement {
  return {
    functionKind: value.functionKind,
    conditional: value.conditional,
    loop: value.loop,
    nestedFunction: true,
    protectedBlock: value.protectedBlock,
    afterEarlyReturn: false
  };
}

private function withProtectedBlock(value: ReactPlacement): ReactPlacement {
  return {
    functionKind: value.functionKind,
    conditional: value.conditional,
    loop: value.loop,
    nestedFunction: value.nestedFunction,
    protectedBlock: true,
    afterEarlyReturn: value.afterEarlyReturn
  };
}

private function withEarlyReturn(value: ReactPlacement): ReactPlacement {
  return {
    functionKind: value.functionKind,
    conditional: value.conditional,
    loop: value.loop,
    nestedFunction: value.nestedFunction,
    protectedBlock: value.protectedBlock,
    afterEarlyReturn: true
  };
}

private function mergeFlows(values: Array<ReturnFlow>): ReturnFlow {
  return {
    mayReturn: values.exists(value -> value.mayReturn),
    alwaysReturns: values.length > 0
    && values.foreach(value -> value.alwaysReturns)
  };
}

private function fieldAccess(value: FieldAccess): Null<FieldUse> {
  return switch value {
    case FInstance(owner, _, field) | FStatic(owner, field):
      {owner: owner, field: field.get()};
    case FClosure(owner, field) if (owner != null):
      {owner: owner.c, field: field.get()};
    case _:
      null;
  };
}

/** Returns the field that a call expression calls, or `null` for another callee. */
private function calledField(callee: TypedExpr): Null<FieldUse> {
  return switch unwrapCallee(callee).expr {
    case TField(_, access): fieldAccess(access);
    case _: null;
  };
}

private function unwrapCallee(expression: TypedExpr): TypedExpr {
  return switch expression.expr {
    case TParenthesis(inner) | TCast(inner,
      _) | TMeta(_, inner): unwrapCallee(inner);
    case _: expression;
  };
}

private function callKind(resolved: Null<FieldUse>): Null<ReactCallKind> {
  return if (resolved == null) {
    null;
  } else if (resolved.field.meta.has(REACT_USE_METADATA)) {
    ReactUse(resolved.owner.get(), resolved.field);
  } else if (resolved.field.meta.has(HOOK_METADATA)) {
    ReviewedHook(resolved.owner.get(), resolved.field);
  } else if (resolved.field.name == "random"
    && resolved.owner.get().module == "Math") {
    KnownImpure("Math.random");
  } else if (resolved.field.name == "now"
    && resolved.owner.get().module == "Date") {
    KnownImpure("Date.now");
  } else {
    null;
  };
}

private function isReactFunction(value: ReactPlacement): Bool {
  return switch value.functionKind {
    case ReactComponent | CustomHook: true;
    case OrdinaryFunction: false;
  };
}

private function hookPlacementReason(value: ReactPlacement): Null<String> {
  if (value.nestedFunction) {
    return "a nested function or event-handler callback";
  }
  if (value.protectedBlock) {
    return "a try/catch block";
  }
  if (value.loop) {
    return "a loop";
  }
  if (value.conditional) {
    return "a conditional branch";
  }
  if (value.afterEarlyReturn) {
    return "code reached after a conditional early return";
  }
  return null;
}

private function validateHookCall(owner: ClassType, field: ClassField,
    value: ReactPlacement, position: Position): Void {
  final label = fieldLabel(owner, field);
  if (!isReactFunction(value)) {
    fail("GTS-REACT-HOOK-001",
      'Reviewed React Hook $label may only be called from a @:genes.reactComponent or @:genes.reactHook function. Mark a genuine component or custom Hook; keep ordinary helpers Hook-free.',
      position);
  }
  final reason = hookPlacementReason(value);
  if (reason != null) {
    fail("GTS-REACT-HOOK-002",
      'Reviewed React Hook $label is called inside $reason. Call Hooks unconditionally at the top level of the component or custom Hook, before any conditional early return.',
      position);
  }
}

private function validateReactUse(owner: ClassType, field: ClassField,
    value: ReactPlacement, position: Position): Void {
  final label = fieldLabel(owner, field);
  if (!isReactFunction(value)) {
    fail("GTS-REACT-USE-003",
      'React use binding $label may only be called from a @:genes.reactComponent or @:genes.reactHook function.',
      position);
  }
  if (value.nestedFunction) {
    fail("GTS-REACT-USE-003",
      'React use binding $label cannot be called from a nested function or event-handler callback. Call it directly while the component or custom Hook is rendering.',
      position);
  }
  if (value.protectedBlock) {
    fail("GTS-REACT-USE-003",
      'React use binding $label cannot be called inside try/catch because React uses throwing to suspend. Use an Error Boundary; conditions and loops remain valid for React use.',
      position);
  }
}

private function isCurrentDateConstruction(resolved: Null<FieldUse>,
    arguments: Array<TypedExpr>): Bool {
  if (arguments.length != 1) {
    return false;
  }
  if (resolved == null || resolved.field.name != "construct"
    || resolved.owner.get().module != "js.Syntax") {
    return false;
  }
  return switch unwrapCallee(arguments[0]).expr {
    case TTypeExpr(TClassDecl(type)): type.get().module == "Date";
    case _: false;
  };
}

private function failImpureCall(label: String, value: ReactPlacement,
    position: Position): Void {
  if (isReactFunction(value) && !value.nestedFunction) {
    fail("GTS-REACT-PURITY-004",
      'React render calls known non-idempotent function $label. Pass a stable value, initialize state lazily, or move the call into an event handler or Effect.',
      position);
  }
}

private function validateCall(call: TypedExpr, callee: TypedExpr,
    arguments: Array<TypedExpr>, value: ReactPlacement): Void {
  // Four checks ask about the same called field; resolve it once.
  final resolved = calledField(callee);
  if (isArrayInsertion(resolved)) {
    checkListItems(arguments);
  }
  if (isCurrentDateConstruction(resolved, arguments)) {
    failImpureCall("Date.now", value, call.pos);
  }
  final kind = callKind(resolved);
  if (kind == null) {
    validateOrdinaryUseName(resolved, value, call.pos);
    return;
  }
  switch kind {
    case ReviewedHook(owner, field):
      validateHookCall(owner, field, value, call.pos);
    case ReactUse(owner, field):
      validateReactUse(owner, field, value, call.pos);
    case KnownImpure(label):
      failImpureCall(label, value, call.pos);
  }
}

private function validateOrdinaryUseName(resolved: Null<FieldUse>,
    value: ReactPlacement, position: Position): Void {
  if (!isReactFunction(value)) {
    return;
  }
  if (resolved == null || !~/^use(?:$|[A-Z0-9])/.match(resolved.field.name)) {
    return;
  }
  fail("GTS-REACT-NAME-006",
    'Ordinary function ' + fieldLabel(resolved.owner.get(),
      resolved.field) +
    ' uses React\'s reserved use-prefixed spelling inside a component or custom Hook. Haxe does not classify it as a Hook, but official React lint must treat that emitted name as one. Rename the ordinary helper without the use prefix, or mark and structure a genuine Hook with @:genes.reactHook.',
    position);
}

private function validateConstruction(type: Ref<ClassType>,
    arguments: Array<TypedExpr>, value: ReactPlacement,
    position: Position): Void {
  if (arguments.length == 0 && type.get().module == "Date") {
    failImpureCall("Date.now", value, position);
  }
}

private function staticFieldTarget(expression: TypedExpr): Null<FieldUse> {
  final value = unwrapCallee(expression);
  return switch value.expr {
    case TField(_, access):
      final resolved = fieldAccess(access);
      switch access {
        case FStatic(_, _): resolved;
        case _: null;
      }
    case _:
      null;
  };
}

private function validateStaticMutation(target: TypedExpr,
    value: ReactPlacement, position: Position): Void {
  if (!isReactFunction(value) || value.nestedFunction) {
    return;
  }
  final resolved = staticFieldTarget(target);
  if (resolved != null) {
    fail("GTS-REACT-PURITY-004",
      'React render mutates non-local static field ' +
      fieldLabel(resolved.owner.get(),
        resolved.field) +
      '. Create per-render local data, or update state from an event handler or Effect.',
      position);
  }
}

/**
 * Reads `-D genes.react.list_keys`. A missing define means `warning`; any
 * value other than `warning`, `error`, or `off` stops the build, so a
 * misspelled severity is never ignored.
 */
private function readListKeySeverity(): ListKeySeverity {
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
 * True for `Array.push` and `Array.unshift`, the two calls that add their
 * arguments to a Haxe array. An array comprehension
 * (`[for (item in items) <li />]`) reaches this check too, because Haxe types
 * it as a loop that pushes each value. `Array.insert` does not: Haxe inlines
 * it into a native `splice` call through a temporary local.
 */
private function isArrayInsertion(resolved: Null<FieldUse>): Bool {
  if (resolved == null) {
    return false;
  }
  final name = resolved.field.name;
  return (name == "push" || name == "unshift")
    && resolved.owner.toString() == "Array";
}

private function isArrayType(type: Type): Bool {
  return switch type.follow() {
    case TInst(owner, _): owner.toString() == "Array";
    case _: false;
  };
}

/** Checks each value of an array literal or of an `Array.push` call. */
private function checkListItems(values: Array<TypedExpr>): Void {
  if (!checkListKeys) {
    return;
  }
  for (value in values) {
    checkListItem(value);
  }
}

/**
 * Checks the value of an indexed write into an `Array`, `items[i] = value`.
 * Haxe inlines `Array.map` into a loop that writes each callback result in
 * this way.
 */
private function checkIndexedArrayWrite(target: TypedExpr,
    value: TypedExpr): Void {
  if (!checkListKeys) {
    return;
  }
  switch target.expr {
    case TArray(array, _) if (isArrayType(array.t)):
      checkListItem(value);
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
 * values of a function literal that is called at once. That last form is how
 * Haxe inlines a callback passed to `Array.map`, `Lambda.map`, or
 * `genes.js.ArrayCallbacks.mapWithIndex`. An element at any other place is a
 * fixed child, a property value, or a local, and React does not need a key
 * for it.
 *
 * How: the audit runs after typing and before the analyzer, when a list is
 * still written the way the author wrote it. The generation-time `JsxPlan`
 * sees the analyzer's form instead, where elements may already sit in
 * temporary locals. Only the authored HXX root markers count (`__hxxJsx`,
 * `__hxxFrag`); the low-level markers that ts2hx emits keep the meaning of
 * their original TSX. Deliberate limits: an element stored in a local before
 * it reaches the array, and a callback passed by name
 * (`items.map(renderRow)`), are not followed.
 */
private function checkListItem(expression: TypedExpr): Void {
  switch expression.expr {
    case TParenthesis(inner) | TCast(inner, _) | TMeta(_, inner):
      checkListItem(inner);
    case TBlock(expressions) if (expressions.length > 0):
      checkListItem(expressions[expressions.length - 1]);
    case TIf(_, positive, negative):
      checkListItem(positive);
      if (negative != null) {
        checkListItem(negative);
      }
    case TSwitch(_, cases, fallback):
      for (caseValue in cases) {
        checkListItem(caseValue.expr);
      }
      if (fallback != null) {
        checkListItem(fallback);
      }
    case TCall(callee, arguments):
      switch JsxPlan.unwrap(callee).expr {
        case TFunction(callback):
          checkReturnedListItems(callback.expr);
        case _:
          checkListMarker(expression, callee, arguments);
      }
    case _:
  }
}

/**
 * Checks every value that a function body returns. A nested function
 * returns to its own caller, so the search does not enter it.
 */
private function checkReturnedListItems(expression: TypedExpr): Void {
  switch expression.expr {
    case TReturn(result):
      if (result != null) {
        checkListItem(result);
      }
    case TFunction(_):
    case _:
      expression.iter(checkReturnedListItems);
  }
}

/** Reports `call` when it is an authored HXX root marker without a key. */
private function checkListMarker(call: TypedExpr, callee: TypedExpr,
    arguments: Array<TypedExpr>): Void {
  switch JsxPlan.markerKind(callee) {
    case HxxElementMarker
      if (arguments.length == 4 && !hasListKey(arguments[2])):
      reportUnkeyedListItem(listItemLabel(arguments[1])
        + ' is an item of an '
        + 'array (an array literal, push, an array comprehension, or a map '
        + 'callback) but has no key.',
        'Add a key that identifies the item, for example key={item.id}.',
        arguments[1].pos);
    case HxxFragmentMarker:
      reportUnkeyedListItem('A <>...</> fragment is an item of an array (an '
        + 'array literal, push, an array comprehension, or a map callback), '
        + 'and the fragment shorthand cannot carry a key.',
        'Wrap the item in one element that has a key, or use a keyed '
        + 'fragment component such as React\'s Fragment with key={item.id}.',
        call.pos);
    case _:
  }
}

private function reportUnkeyedListItem(problem: String, remedy: String,
    position: Position): Void {
  final message = '$problem React needs a key on every list item to keep '
    + 'each item\'s state and DOM node with the right data when the list '
    + 'changes, and it logs a warning when one is missing. $remedy '
    + '-D $LIST_KEYS_DEFINE selects how Genes reports this: warning (the '
    + 'default), error, or off.';
  switch listKeySeverity {
    case ListKeyError:
      fail(LIST_KEY_CODE, message, position);
    case ListKeyWarning:
      Context.warning('[$LIST_KEY_CODE] $message', position);
    case ListKeyOff:
  }
}

/**
 * Reads the props carrier of one HXX element and says whether it gives the
 * element a key: a `key` attribute (any value; React turns even `null` into
 * the key "null"), or a spread whose typed structure declares `key`.
 *
 * The carrier is the linked record that `genes.react.JSX` builds, one
 * attribute or spread per node. An unexpected shape answers `true`: this
 * audit does not own the marker protocol, and `JsxPlan` rejects a malformed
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
 * declares a `key` field, optional or not, or the audit cannot read its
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

/**
 * Audits every expression of a list in order. The result says whether one of
 * them may return; a list never proves that control always returns.
 *
 * The audit visits every typed expression of the program, so this function
 * and its callers do not build an array or a closure for each node.
 */
private function analyzeList(expressions: Array<TypedExpr>,
    value: ReactPlacement): ReturnFlow {
  var mayReturn = false;
  for (expression in expressions) {
    if (analyze(expression, value).mayReturn) {
      mayReturn = true;
    }
  }
  return mayReturn ? MAY_RETURN : NO_RETURN;
}

/** Audits the values of an object literal in order; see `analyzeList`. */
private function analyzeObjectFields(fields: Array<{name: String, expr: TypedExpr}>,
    value: ReactPlacement): ReturnFlow {
  var mayReturn = false;
  for (field in fields) {
    if (analyze(field.expr, value).mayReturn) {
      mayReturn = true;
    }
  }
  return mayReturn ? MAY_RETURN : NO_RETURN;
}

/** Joins two flows that were both audited: either one may return. */
private function eitherMayReturn(first: ReturnFlow,
    second: ReturnFlow): ReturnFlow {
  return first.mayReturn || second.mayReturn ? MAY_RETURN : NO_RETURN;
}

private function analyzeBlock(expressions: Array<TypedExpr>,
    value: ReactPlacement): ReturnFlow {
  var current = value;
  var mayReturn = false;
  var alwaysReturns = false;
  for (expression in expressions) {
    if (alwaysReturns) {
      break;
    }
    final flow = analyze(expression, current);
    mayReturn = mayReturn || flow.mayReturn;
    if (flow.alwaysReturns) {
      alwaysReturns = true;
    } else if (flow.mayReturn) {
      current = withEarlyReturn(current);
    }
  }
  return {mayReturn: mayReturn, alwaysReturns: alwaysReturns};
}

private function analyze(expression: TypedExpr,
    value: ReactPlacement): ReturnFlow {
  return switch expression.expr {
    case TConst(_) | TLocal(_) | TTypeExpr(_) | TBreak | TContinue | TIdent(_):
      NO_RETURN;
    case TArray(left, right):
      eitherMayReturn(analyze(left, value), analyze(right, value));
    case TBinop(op, left, right): switch op {
        case OpAssign:
          validateStaticMutation(left, value, expression.pos);
          checkIndexedArrayWrite(left, right);
        case OpAssignOp(_): validateStaticMutation(left, value, expression.pos);
        case _:
      } final rightPlacement = switch op {
        case OpBoolAnd | OpBoolOr | OpNullCoal: withConditional(value);
        case _: value;
      }; analyze(left,
        value).mayReturn || analyze(right,
        rightPlacement).mayReturn ? MAY_RETURN : NO_RETURN;
    case TField(target, _):
      analyze(target, value);
    case TParenthesis(inner) | TCast(inner, _) | TMeta(_, inner) |
      TEnumParameter(inner, _, _) | TEnumIndex(inner):
      analyze(inner, value);
    case TObjectDecl(fields):
      analyzeObjectFields(fields, value);
    case TArrayDecl(expressions):
      checkListItems(expressions);
      analyzeList(expressions, value);
    case TCall(callee, arguments):
      validateCall(expression, callee, arguments, value);
      eitherMayReturn(analyze(callee, value), analyzeList(arguments, value));
    case TNew(type, _, arguments):
      validateConstruction(type, arguments, value, expression.pos);
      analyzeList(arguments, value);
    case TUnop(op, _, inner):
      switch op {
        case OpIncrement | OpDecrement: validateStaticMutation(inner, value,
            expression.pos);
        case _:
      }
      analyze(inner, value);
    case TFunction(functionValue):
      analyze(functionValue.expr, withNestedFunction(value));
      NO_RETURN;
    case TVar(_, initializer):
      initializer == null ? NO_RETURN : analyze(initializer, value);
    case TBlock(expressions):
      analyzeBlock(expressions, value);
    case TFor(_, iterator, body):
      final loopPlacement = withLoop(value);
      final flow = mergeFlows([analyze(iterator,
        value), analyze(body, loopPlacement)]);
      {mayReturn: flow.mayReturn, alwaysReturns: false};
    case TIf(condition, positive, negative):
      final conditionFlow = analyze(condition, value);
      final branchPlacement = withConditional(value);
      final positiveFlow = analyze(positive, branchPlacement);
      final negativeFlow = negative == null ? NO_RETURN : analyze(negative,
        branchPlacement);
      {
        mayReturn: conditionFlow.mayReturn || positiveFlow.mayReturn
        || negativeFlow.mayReturn,
        alwaysReturns: conditionFlow.alwaysReturns
        || (negative != null && positiveFlow.alwaysReturns
          && negativeFlow.alwaysReturns)
      };
    case TWhile(condition, body, _):
      final loopPlacement = withLoop(value);
      final flow = mergeFlows([analyze(condition,
        loopPlacement), analyze(body, loopPlacement)]);
      {mayReturn: flow.mayReturn, alwaysReturns: false};
    case TSwitch(subject, cases, fallback):
      final subjectFlow = analyze(subject, value);
      final branchPlacement = withConditional(value);
      final branchFlows = [
        for (caseValue in cases)
          analyze(caseValue.expr, branchPlacement)
      ];
      final fallbackFlow = fallback == null ? NO_RETURN : analyze(fallback,
        branchPlacement);
      {
        mayReturn: subjectFlow.mayReturn
        || branchFlows.exists(flow -> flow.mayReturn)
        || fallbackFlow.mayReturn,
        alwaysReturns: subjectFlow.alwaysReturns
        || (fallback != null
          && branchFlows.length > 0
          && branchFlows.foreach(flow -> flow.alwaysReturns)
          && fallbackFlow.alwaysReturns)};
    case TTry(body, catches):
      final protectedPlacement = withProtectedBlock(value);
      final bodyFlow = analyze(body, protectedPlacement);
      final catchFlows = [
        for (catchValue in catches)
          analyze(catchValue.expr, protectedPlacement)
      ];
      {
        mayReturn: bodyFlow.mayReturn
        || catchFlows.exists(flow -> flow.mayReturn),
        alwaysReturns: bodyFlow.alwaysReturns
        && catchFlows.foreach(flow -> flow.alwaysReturns)
      };
    case TReturn(result):
      if (result != null) {
        analyze(result, value);
      }
      {mayReturn: true, alwaysReturns: true};
    case TThrow(inner):
      analyze(inner, value);
  };
}

private function metadataEntries(field: ClassField,
    name: String): Array<MetadataEntry> {
  return field.meta.get().filter(entry -> entry.name == name);
}

private function validateMetadata(type: ClassType, field: ClassField,
    isStatic: Bool): Void {
  final components = metadataEntries(field, COMPONENT_METADATA);
  final hooks = metadataEntries(field, HOOK_METADATA);
  final reactUses = metadataEntries(field, REACT_USE_METADATA);
  final entries = components.concat(hooks).concat(reactUses);
  if (components.length > 1
    || hooks.length > 1
    || reactUses.length > 1
    || entries.length > 1) {
    final position = entries.length > 1 ? entries[1].pos : entries[0].pos;
    fail("GTS-REACT-METADATA-005",
      '' + fieldLabel(type,
        field) +
      ' must declare exactly one React component, Hook, or use-binding role.',
      position);
  }
  final entry = entries.length == 1 ? entries[0] : null;
  if (entry == null) {
    return;
  }
  if (entry.params.length != 0) {
    fail("GTS-REACT-METADATA-005",
      '@' + entry.name.substr(1) + ' on ' + fieldLabel(type,
        field) + ' does not accept arguments.',
      entry.pos);
  }
  if (!isStatic) {
    fail("GTS-REACT-METADATA-005",
      '@'
      + entry.name.substr(1)
      + ' requires a static or module-level function; '
      + fieldLabel(type, field)
      + ' is an instance field.',
      entry.pos);
  }
  if (components.length == 1 && !field.kind.match(FMethod(_))) {
    fail("GTS-REACT-COMPONENT-SIGNATURE-010",
      'Ordinary React component ' + fieldLabel(type,
        field) +
      ' must be declared as a module-level function or public static method, not as a variable that stores a function value. Function-valued fields do not receive analyzer-visible module-function lowering.',
      entry.pos);
  }
  switch field.type.follow() {
    case TFun(arguments, result):
      if (components.length == 1 && arguments.length > 1) {
        fail("GTS-REACT-COMPONENT-SIGNATURE-007",
          'Ordinary React component '
          + fieldLabel(type, field)
          + ' accepts zero arguments or one props argument; found '
          + arguments.length
          +
          '. Ref callbacks, legacy context, and other callable roles require a separate exact contract.',
          entry.pos);
      }
      if (components.length == 1 && arguments.length == 1
        && genes.util.TypeUtil.isRest(arguments[0].t)) {
        fail("GTS-REACT-COMPONENT-SIGNATURE-009",
          'Ordinary React component ' + fieldLabel(type,
            field) +
          ' accepts one props value, not a rest parameter. Variadic and other callable roles require a separate exact contract.',
          entry.pos);
      }
      if (components.length == 1
        && !genes.JsxTypeChecker.isExactElementContract(result)) {
        fail("GTS-REACT-COMPONENT-SIGNATURE-008",
          'Ordinary React component '
          + fieldLabel(type, field)
          +
          ' must return the exact genes.react.Element contract, an element subtype, or its nullable form; found '
          + result.toString()
          +
          '. Broad nodes, async components, forwardRef, and other callable roles require a separate exact contract.',
          entry.pos);
      }
    case _:
      fail("GTS-REACT-METADATA-005",
        '@'
        + entry.name.substr(1)
        + ' may annotate only a function; found '
        + field.type.toString()
        + '.',
        entry.pos);
  }
  if (hooks.length == 1 && !~/^use(?:$|[A-Z0-9])/.match(field.name)) {
    fail("GTS-REACT-METADATA-005",
      'Custom Hook ' + fieldLabel(type,
        field) +
      ' must retain React\'s use-prefixed naming convention as well as declaring @:genes.reactHook.',
      entry.pos);
  }
  if (components.length == 1 && !~/^[A-Z]/.match(field.name)) {
    fail("GTS-REACT-METADATA-005",
      'React component ' + fieldLabel(type,
        field) +
      ' must begin with an uppercase letter so React and its analyzers preserve component identity.',
      entry.pos);
  }
  if (reactUses.length == 1 && field.expr() != null) {
    fail("GTS-REACT-METADATA-005",
      '@:genes.reactUse is reserved for an extern binding to React use; ' +
      fieldLabel(type, field) + ' has a Haxe body.',
      entry.pos);
  }
}

private function auditField(current: AfterTypingClass, field: ClassField,
    isStatic: Bool): Void {
  validateMetadata(current.type, field, isStatic);
  // The pre-DCE capture passes read the same body; share one copy.
  final expression = current.body(field, isStatic);
  if (expression == null) {
    return;
  }
  final functionKind = if (field.meta.has(COMPONENT_METADATA)) {
    ReactComponent;
  } else if (field.meta.has(HOOK_METADATA)) {
    CustomHook;
  } else {
    OrdinaryFunction;
  };
  final root = placement(functionKind);
  switch expression.expr {
    case TFunction(functionValue):
      analyze(functionValue.expr, root);
    case _:
      analyze(expression, root);
  }
}

/**
 * Audits every member of one class and returns `Clean`.
 *
 * A diagnostic stops the compilation inside this function (`fail`), so a
 * caller that gets a value back knows that every member was read and none
 * failed. The explicit result is what permits a record: a path that is added
 * later and returns early must name another result. A list-key warning does
 * not prevent a record: the class is then unchanged until Haxe types it
 * again, and only then does the list-key check run for it (`markupClasses`).
 */
private function auditMembers(current: AfterTypingClass): ReactClassAudit {
  final type = current.type;
  listKeySeverity = readListKeySeverity();
  checkListKeys = listKeySeverity != ListKeyOff
    && markupClasses.exists(markupClassKey(type));
  for (field in current.statics()) {
    auditField(current, field, true);
  }
  for (field in current.fields()) {
    auditField(current, field, false);
  }
  final constructor = current.constructor();
  if (constructor != null) {
    auditField(current, constructor, false);
  }
  if (type.init != null) {
    analyze(type.init, placement(OrdinaryFunction));
  }
  return Clean;
}

/**
 * Audits one class, or skips it when a record of an earlier request is still
 * valid and the request asked for reuse.
 *
 * Without `-D genes.dev_incremental` the class has no stamp, and this is the
 * plain audit. With it, the keep rule is decided first. The audit then runs
 * unless the rule holds and the mode is `reuse`. A record is written only
 * when the audit ran in this request and returned `Clean`.
 */
private function auditClass(current: AfterTypingClass): ReactClassAudit {
  final stamp = current.stamp;
  if (stamp == null) {
    return auditMembers(current);
  }
  final records = KeptRecords.of(AUDIT_PASS);
  final reuse = GenerationChangeSet.reuse();
  final kept = records.decide(stamp, current.memberList).match(Keep);
  if (kept && reuse == Reuse) {
    records.countSkipped();
    return SkippedByRecord;
  }
  comparedClass = kept && reuse == Compare ? stamp.key : null;
  final started = haxe.Timer.stamp();
  final result = auditMembers(current);
  comparedClass = null;
  records.countWorked(haxe.Timer.stamp() - started);
  switch result {
    case Clean:
      records.write(stamp, current.memberList());
    case SkippedByRecord:
  }
  return result;
}

/**
 * The key of a class in `markupClasses`: its module, then the dotted path
 * that the text of a class reference gives (`pack.Name`).
 */
private function markupClassKey(type: ClassType): String {
  return type.module + ":" + type.pack.concat([type.name]).join(".");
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

/** Installs one typed React diagnostics pass for the compilation. */
function install(): Void {
  if (installed) {
    return;
  }
  installed = true;
  ReactAnalyzerFunctionMacro.install();
  genes.AfterTypingPasses.add(AUDIT_PASS, current -> auditClass(current));
}
#end
