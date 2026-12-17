package genes.react;

#if macro
import genes.AfterTypingPasses.AfterTypingClass;
import genes.incremental.GenerationChangeSet;
import genes.incremental.KeptRecords;
import genes.react.ReactListKeysMacro.ListKeyCheck;
import genes.react.ReactListKeysMacro.ListKeyFailure;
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
#end

/**
 * Audits locally provable React Hook placement and render-purity mistakes,
 * and HXX list items that have no `key`.
 *
 * Calls are classified from typed field identity and reviewed metadata. Names
 * alone never turn an ordinary Haxe function into a Hook.
 *
 * The list-key check (`GTS-REACT-KEY-001`, see
 * `genes.react.ReactListKeysMacro.ListKeyCheck`) shares this walk over every
 * typed body, so it costs no second pass over the program. A project that
 * leaves this audit out can install that check alone with
 * `genes.react.ReactListKeysMacro.install()`; with both installed, this audit
 * runs the check and the standalone pass does nothing.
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

/**
 * The list-key check of the class under audit, or `null` when this request
 * does not check its lists. `auditMembers` sets it for each class, so no
 * value survives into a later request.
 */
private var listKeys: Null<ListKeyCheck> = null;

/** Reports a list-key error through `fail`, for its compare mode. */
private final failListKey: ListKeyFailure = (code, message, position) -> {
  fail(code, message, position);
};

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
  final check = listKeys;
  if (check != null && resolved != null
    && ReactListKeysMacro.isArrayInsertion(resolved.owner,
      resolved.field.name)) {
    check.items(arguments);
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
  if (resolved == null || !isReactHookName(resolved.field.name)) {
    return;
  }
  fail("GTS-REACT-NAME-006",
    'Ordinary function ' + fieldLabel(resolved.owner.get(),
      resolved.field) +
    ' uses React\'s reserved use-prefixed spelling inside a component or custom Hook. Haxe does not classify it as a Hook, but official React lint must treat that emitted name as one. Rename the ordinary helper without the use prefix, or mark and structure a genuine Hook with @:genes.reactHook.',
    position);
}

private function isReactHookName(name: String): Bool {
  if (name.length < 3)
    return false;
  if (StringTools.fastCodeAt(name, 0) != 'u'.code
    || StringTools.fastCodeAt(name, 1) != 's'.code
    || StringTools.fastCodeAt(name, 2) != 'e'.code)
    return false;
  if (name.length == 3)
    return true;
  final next = StringTools.fastCodeAt(name, 3);
  return (next >= 'A'.code && next <= 'Z'.code)
    || (next >= '0'.code && next <= '9'.code);
}

private function startsWithUpperAscii(name: String): Bool {
  if (name.length == 0)
    return false;
  final first = StringTools.fastCodeAt(name, 0);
  return first >= 'A'.code && first <= 'Z'.code;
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

/** Checks each value of an array literal; see `ListKeyCheck.items`. */
private function checkListItems(values: Array<TypedExpr>): Void {
  final check = listKeys;
  if (check != null) {
    check.items(values);
  }
}

/** Checks an indexed `Array` write; see `ListKeyCheck.indexedWrite`. */
private function checkIndexedArrayWrite(target: TypedExpr,
    value: TypedExpr): Void {
  final check = listKeys;
  if (check != null) {
    check.indexedWrite(target, value);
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
  if (hooks.length == 1 && !isReactHookName(field.name)) {
    fail("GTS-REACT-METADATA-005",
      'Custom Hook ' + fieldLabel(type,
        field) +
      ' must retain React\'s use-prefixed naming convention as well as declaring @:genes.reactHook.',
      entry.pos);
  }
  if (components.length == 1 && !startsWithUpperAscii(field.name)) {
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
 * again, and only then does the list-key check run for it
 * (`ReactListKeysMacro.markupClasses`).
 */
private function auditMembers(current: AfterTypingClass): ReactClassAudit {
  final type = current.type;
  listKeys = ListKeyCheck.forClass(type, failListKey);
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

/** Installs one typed React diagnostics pass for the compilation. */
function install(): Void {
  if (installed) {
    return;
  }
  installed = true;
  ReactListKeysMacro.checkInAudit();
  ReactAnalyzerFunctionMacro.install();
  genes.AfterTypingPasses.add(AUDIT_PASS, current -> auditClass(current));
}
#end
