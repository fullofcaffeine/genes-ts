package genes.js;

#if macro
import haxe.macro.Compiler;
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.ExprTools;
import haxe.macro.Type;
import genes.util.NamePositions;

using haxe.macro.TypeTools;

/** Compile-only function role used to validate the innermost await owner. */
private enum FunctionContextKind {
  SynchronousFunction;
  AnonymousAsyncFunction;
  NamedAsyncFunction;
}

private typedef FunctionContextRange = {
  final file: String;
  final min: Int;
  final max: Int;
  final kind: FunctionContextKind;
}

private typedef AwaitedTyping = {
  final expr: Expr;
  final typed: TypedExpr;
}
#end

/**
 * Provides typed Haxe authoring for native JavaScript/TypeScript async code.
 *
 * Why: Haxe 4 has no native async function effect, so a normal Haxe method
 * cannot express that its body returns `T` while callers receive `Promise<T>`.
 *
 * What: `@:async` marks named or anonymous functions, while `await(...)` and
 * `@:await expression` unwrap typed `js.lib.Promise` values. Both classic
 * Genes and genes-ts emit native `async`/`await`; no Promise-chain simulation
 * or magic source marker is involved.
 *
 * How: a build macro rewrites return typing, records private function-context
 * ranges, and attaches the typed `:jsAsync` fact consumed by both emitters.
 * Exact compiler-owned calls carry anonymous functions and rewritten returns
 * to a request-local Genes plan. Calls fail during typing when they are outside
 * an async function. Stock Haxe keeps the explicit anonymous-function syntax
 * fallback because it does not run that Genes plan.
 *
 * Usage:
 * - Mark functions with `@:async` metadata.
 * - Import the macro `await` function: `import genes.js.Async.await;`
 * - Use `await(promiseExpr)` inside `@:async` functions.
 * - Or use `@:await promiseExpr` inside `@:async` functions when metadata
 *   syntax reads closer to the target TypeScript.
 *
 * `@:async` functions must declare a return type. A declared `T` is lifted to
 * `Promise<T>`; an existing `Promise<T>` remains unchanged. The compile-only
 * carriers used to bridge Haxe's missing async effect are documented at the
 * rewrite site and are erased from generated user code.
 */
class Async {
  #if macro
  static inline final ASYNC_CONTEXT_METADATA = ':genes.asyncContext';
  #end

  /** Installs the compile-local build macro used by the library HXML. */
  public static function enable(): Void {
    #if macro
    Compiler.addGlobalMetadata('', '@:build(genes.js.Async.build())', true,
      true, false);
    #end
  }

  /**
   * Rewrites async authoring syntax before Haxe types each class.
   *
   * The returned fields retain ordinary Haxe expressions and private metadata;
   * no process-global occurrence table is used, so compile-server reuse cannot
   * leak async ownership between compilations.
   *
   * Each field is changed in place, never rebuilt as a new object. A field
   * from `Context.getBuildFields()` also carries the position of its name,
   * which the `Field` typedef does not declare. Haxe gives a new field object
   * the position of the whole field as its name position. A warm compiler
   * server finds the declaration of a cached field through its name position,
   * so inside a rebuilt field it answered hover and go-to-definition with
   * `null`, and go-to-definition on a use of the field selected the whole
   * field instead of its name. `assertWarmDisplayAnswers` in
   * `scripts/test-async-await-evidence.ts` protects this.
   */
  public static macro function build(): Array<Field> {
    final fields = Context.getBuildFields();
    final localClass = Context.getLocalClass();
    // The global hook also reaches this helper's target-side class after its
    // macro side has been loaded. Rewriting that class would ask Haxe to return
    // an already-compiled macro function from a build macro. Async authoring
    // semantics never belong to the helper implementation itself.
    if (localClass != null && localClass.get().module == 'genes.js.Async')
      return fields;

    for (field in fields) {
      var isMacroField = false;
      if (field.access != null) {
        for (access in field.access) {
          if (access == AMacro) {
            isMacroField = true;
            break;
          }
        }
      }
      // Macro functions execute in a separate compiler context and cannot be
      // native JavaScript async functions. Returning a rewritten macro field
      // after its owner was loaded by another macro is also rejected by Haxe.
      if (isMacroField)
        continue;
      final asyncRanges: Array<FunctionContextRange> = [];
      switch field.kind {
        case FFun(fn):
          if (fn == null)
            continue;

          if (hasAsyncMeta(field.meta)) {
            transformAsyncField(field, fn, asyncRanges);
          } else {
            fn.args = processFunctionArgs(fn.args, asyncRanges);
            if (fn.expr != null)
              fn.expr = processExpression(fn.expr, false, asyncRanges);
          }

        case FVar(t, e) if (e != null):
          field.kind = FVar(t, processExpression(e, false, asyncRanges));

        case FProp(get, set, t, e) if (e != null):
          field.kind = FProp(get, set, t,
            processExpression(e, false, asyncRanges));

        default:
      }
      addAsyncContextRanges(field, asyncRanges);
    }

    return fields;
  }

  /** Unwraps one Promise only after validating target and lexical ownership. */
  public static macro function await(expr: Expr): Expr {
    final callPos = Context.currentPos();
    if (requireAsyncContext(callPos))
      requireGenesGenerator(callPos);
    return awaitExpression(expr);
  }

  #if macro
  /**
   * Lowers one Promise expression to native JS/TS `await`.
   *
   * Why: this is the typed primitive behind `await(promise)`. Metadata-style
   * `@:await promise` is desugared to a call to this macro later, after the
   * build macro has returned and method locals are in scope.
   *
   * Genes uses `NativeAsyncMarker.awaitValue` to mark the expression for
   * native `await` emission. Stock Haxe uses `js.Syntax.code` for the
   * anonymous function fallback. Both Genes emitters group the awaited
   * value before a member read, an index read, or a call. For example,
   * `(await promise)._hx_index` reads the case number from the resolved enum.
   *
   * Haxe checks the result against the Promise element type when possible.
   * A void result needs no value check. If the type cannot be expressed
   * at the call site, the macro keeps the marker's Dynamic return type.
   */
  static function awaitExpression(expr: Expr): Expr {
    final expected = expectedAwaitedType();
    final resolved = typeAwaitedExpression(expr, expected);
    final awaitedType = unwrapPromiseType(resolved.typed.t);
    final awaitedExpr = if (Context.defined(genes.CompilerInternal.GENERATOR_ACTIVE_DEFINE))
      macro genes.internal.NativeAsyncMarker.awaitValue(${resolved.expr}) else
      macro js.Syntax.code('await {0}', ${resolved.expr});
    awaitedExpr.pos = expr.pos;
    // `awaitValue` / `js.Syntax.code` returns `Dynamic`, which cannot be
    // checked to `Void`. For `Promise<Void>`, avoid adding a `Void` check-type
    // and rely on the expression being used for side effects only.
    if (isVoidType(awaitedType))
      return awaitedExpr;
    final ct = toAccessibleComplexType(awaitedType, expr.pos);
    if (ct == null)
      return {
        expr: ECheckType(awaitedExpr, macro : Dynamic),
        pos: expr.pos
      };
    return {
      expr: ECheckType(awaitedExpr, ct),
      pos: expr.pos
    };
  }

  /**
   * Returns a concrete surrounding expected type that can safely guide an
   * awaited `Promise<Expected>` expression, or `null` when unconstrained.
   *
   * Why: `await(...)` expands as a macro. Calling bare `Context.typeExpr(expr)`
   * discards the caller's expected type (for example from an async return
   * carrier, a typed local, or a typed call argument), which causes anonymous
   * records returned through awaited callbacks or `Promise.resolve(...)` to
   * infer non-`final` fields and fail unification against `final` typedefs.
   *
   * What/How: skip missing, unresolved-monomorph, `Dynamic`/`Any`, `Void`, and
   * `Promise`/`Thenable` expected types. Skipping `Promise`/`Thenable` also
   * avoids redundant probes during `NativeAsyncMarker.returnValue` overload
   * resolution because native `await` recursively unwraps Promises.
   */
  static function expectedAwaitedType(): Null<Type> {
    final raw = Context.getExpectedType();
    if (raw == null)
      return null;
    final expected = unwrapMonoAndLazy(raw);
    if (expected == null)
      return null;
    if (isVoidType(expected)
      || isDynamicOrAnyType(expected)
      || isPromiseOrThenableType(expected)
      || containsUnboundMono(expected, [])) {
      return null;
    }
    return expected;
  }

  /**
   * Types one awaited expression with expected-type guidance first, falling
   * back to unconstrained typing only for valid covariant/subtyping, deeper
   * Promise nesting, or non-Promise cases.
   *
   * Why: trying `(expr : js.lib.Promise<Expected>)` before unconstrained typing
   * avoids polluting outer unbound monomorphs with non-`final` anonymous fields
   * and avoids running a second typing pass on ordinary expected-typed awaits.
   * When the depth-1 check fails, unconstrained typing preserves valid
   * covariance (`Int` -> `Float`, subclass -> base, structural subtyping,
   * abstract conversions), nested `Promise<Promise<...>>`, and non-Promise
   * awaits. If both checks still fail and returning the unconstrained type
   * would mask a real field-type mismatch behind `Cannot unify final and
   * non-final fields`, re-running the checked Promise type directly lets Haxe
   * report the exact field-level diagnostic cleanly.
   */
  static function typeAwaitedExpression(expr: Expr,
      expected: Null<Type>): AwaitedTyping {
    if (expected == null)
      return {expr: expr, typed: Context.typeExpr(expr)};

    final expectedCt = toAccessibleComplexType(expected, expr.pos);
    if (expectedCt == null)
      return {expr: expr, typed: Context.typeExpr(expr)};

    final checked1 = wrapPromiseCheckType(expr, expectedCt, 1);
    try {
      return {expr: checked1, typed: Context.typeExpr(checked1)};
    } catch (_:Dynamic) {
      // Expected-first depth-1 check failed; inspect unconstrained typing to
      // handle valid covariance/subtyping, deeper Promise nesting, non-Promise
      // expressions, or true inner diagnostics.
    }

    final unconstrained = Context.typeExpr(expr);
    final depth = promiseNestingDepth(unconstrained.t);
    if (depth == 0)
      return {expr: expr, typed: unconstrained};

    final awaitedType = unwrapPromiseType(unconstrained.t);
    if (!containsUnboundMono(awaitedType, [])
      && Context.unify(awaitedType, expected)) {
      return {expr: expr, typed: unconstrained};
    }

    if (depth > 1) {
      final checkedDeep = wrapPromiseCheckType(expr, expectedCt, depth);
      try {
        return {expr: checkedDeep, typed: Context.typeExpr(checkedDeep)};
      } catch (_:Dynamic) {
        // Fall through to diagnostic selection below.
      }
    }

    if (hasAnonymousFinalMismatch(awaitedType, expected, [])) {
      final checkedTarget = depth > 1 ? wrapPromiseCheckType(expr, expectedCt,
        depth) : checked1;
      return {expr: checkedTarget, typed: Context.typeExpr(checkedTarget)};
    }

    return {expr: expr, typed: unconstrained};
  }

  static function wrapPromiseCheckType(expr: Expr, innerCt: ComplexType,
      promiseDepth: Int): Expr {
    var targetCt = innerCt;
    for (_ in 0...promiseDepth)
      targetCt = toJsPromiseType(targetCt);
    return {
      expr: ECheckType(expr, targetCt),
      pos: expr.pos
    };
  }

  static function toAccessibleComplexType(t: Type,
      pos: Position): Null<ComplexType> {
    final direct = t.toComplexType();
    if (direct != null && isPromiseTargetAccessible(direct, pos))
      return direct;
    final expanded = expandInaccessibleTypedefs(t, Context.getLocalModule(),
      []);
    if (expanded == null)
      return null;
    final expandedCt = expanded.toComplexType();
    if (expandedCt != null && isPromiseTargetAccessible(expandedCt, pos))
      return expandedCt;
    return null;
  }

  static function isPromiseTargetAccessible(ct: ComplexType,
      pos: Position): Bool {
    final probe: Expr = {
      expr: ECheckType(macro null, toJsPromiseType(ct)),
      pos: pos
    };
    try {
      Context.typeExpr(probe);
      return true;
    } catch (_:Dynamic) {
      return false;
    }
  }

  static function expandInaccessibleTypedefs(t: Type, currentModule: String,
      seenDefs: Array<DefType>): Null<Type> {
    return switch t {
      case TMono(r):
        final bound = r.get();
        bound == null ? t : expandInaccessibleTypedefs(bound, currentModule,
          seenDefs);
      case TLazy(f):
        expandInaccessibleTypedefs(f(), currentModule, seenDefs);
      case TType(defRef, params):
        final def = defRef.get();
        if (def.isPrivate && def.module != currentModule) {
          for (seen in seenDefs) {
            if (seen == def)
              return null;
          }
          seenDefs.push(def);
          final followed = Context.follow(t, true);
          return expandInaccessibleTypedefs(followed, currentModule, seenDefs);
        }
        final nextParams = expandTypeParamList(params, currentModule, seenDefs);
        nextParams == null ? null : TType(defRef, nextParams);
      case TInst(c, params):
        final nextParams = expandTypeParamList(params, currentModule, seenDefs);
        nextParams == null ? null : TInst(c, nextParams);
      case TEnum(e, params):
        final nextParams = expandTypeParamList(params, currentModule, seenDefs);
        nextParams == null ? null : TEnum(e, nextParams);
      case TAbstract(a, params):
        final nextParams = expandTypeParamList(params, currentModule, seenDefs);
        nextParams == null ? null : TAbstract(a, nextParams);
      case TFun(args, ret):
        final nextArgs: Array<{name: String, opt: Bool, t: Type}> = [];
        for (arg in args) {
          final nextArgType = expandInaccessibleTypedefs(arg.t, currentModule,
            seenDefs);
          if (nextArgType == null)
            return null;
          nextArgs.push({name: arg.name, opt: arg.opt, t: nextArgType});
        }
        final nextRet = expandInaccessibleTypedefs(ret, currentModule,
          seenDefs);
        nextRet == null ? null : TFun(nextArgs, nextRet);
      case TDynamic(inner):
        if (inner == null)
          return t;
        final nextInner = expandInaccessibleTypedefs(inner, currentModule,
          seenDefs);
        nextInner == null ? null : TDynamic(nextInner);
      case TAnonymous(_):
        t;
    };
  }

  static function expandTypeParamList(params: Array<Type>,
      currentModule: String, seenDefs: Array<DefType>): Null<Array<Type>> {
    if (params.length == 0)
      return params;
    final out: Array<Type> = [];
    for (param in params) {
      final next = expandInaccessibleTypedefs(param, currentModule, seenDefs);
      if (next == null)
        return null;
      out.push(next);
    }
    return out;
  }

  static function hasAnonymousFinalMismatch(got: Type, want: Type,
      seenAnons: Array<AnonType>): Bool {
    final gotInner = unwrapAliasAndNull(got);
    final wantInner = unwrapAliasAndNull(want);
    if (gotInner == null || wantInner == null)
      return false;
    return switch [gotInner, wantInner] {
      case [TAnonymous(gotRef), TAnonymous(wantRef)]:
        final wantAnon = wantRef.get();
        for (seen in seenAnons) {
          if (seen == wantAnon)
            return false;
        }
        seenAnons.push(wantAnon);
        final gotFields = new Map<String, ClassField>();
        for (field in gotRef.get().fields)
          gotFields.set(field.name, field);
        for (wantField in wantAnon.fields) {
          final gotField = gotFields.get(wantField.name);
          if (gotField == null)
            continue;
          if (wantField.isFinal && !gotField.isFinal)
            return true;
          if (hasAnonymousFinalMismatch(gotField.type, wantField.type,
            seenAnons))
            return true;
        }
        false;
      default:
        false;
    };
  }

  static function promiseNestingDepth(t: Type): Int {
    var cur = t;
    var depth = 0;
    while (true) {
      switch Context.followWithAbstracts(cur) {
        case TInst(_.get() => {module: 'js.lib.Promise', name: 'Promise'},
          [inner]):
          depth++;
          cur = inner;
        case _:
          return depth;
      }
    }
    return depth;
  }

  static function unwrapMonoAndLazy(t: Type): Null<Type> {
    var cur = t;
    while (true) {
      switch cur {
        case TMono(r):
          final bound = r.get();
          if (bound == null)
            return null;
          cur = bound;
        case TLazy(f):
          cur = f();
        default:
          return cur;
      }
    }
    return cur;
  }

  static function unwrapAliasAndNull(t: Type): Null<Type> {
    var cur = unwrapMonoAndLazy(t);
    while (cur != null) {
      switch cur {
        case TType(_, _):
          cur = unwrapMonoAndLazy(Context.follow(cur, true));
        case TAbstract(_.get() => {pack: [], name: 'Null'}, [inner]):
          cur = unwrapMonoAndLazy(inner);
        default:
          return cur;
      }
    }
    return null;
  }

  static function isDynamicOrAnyType(t: Type): Bool {
    final inner = unwrapAliasAndNull(t);
    if (inner == null)
      return false;
    return switch inner {
      case TDynamic(_):
        true;
      case TAbstract(_.get() => {pack: [], name: 'Any'}, _):
        true;
      default:
        false;
    };
  }

  static function isPromiseOrThenableType(t: Type): Bool {
    final inner = unwrapAliasAndNull(t);
    if (inner == null)
      return false;
    switch inner {
      case TInst(_.get() => {module: 'js.lib.Promise', name: 'Promise'}, _):
        return true;
      case TAbstract(_.get() => {module: 'js.lib.Promise', name: 'Thenable'},
        _):
        return true;
      default:
    }
    return switch Context.followWithAbstracts(inner) {
      case TInst(_.get() => {module: 'js.lib.Promise', name: 'Promise'}, _):
        true;
      default:
        false;
    };
  }

  static function containsUnboundMono(t: Type,
      seenAnons: Array<AnonType>): Bool {
    return switch t {
      case TMono(r):
        final bound = r.get();
        bound == null ? true : containsUnboundMono(bound, seenAnons);
      case TLazy(f):
        containsUnboundMono(f(), seenAnons);
      case TEnum(_, params) | TInst(_, params) | TType(_, params) |
        TAbstract(_, params):
        for (param in params) {
          if (containsUnboundMono(param, seenAnons))
            return true;
        }
        false;
      case TFun(args, ret):
        for (arg in args) {
          if (containsUnboundMono(arg.t, seenAnons))
            return true;
        }
        containsUnboundMono(ret, seenAnons);
      case TAnonymous(a):
        final anon = a.get();
        for (seen in seenAnons) {
          if (seen == anon)
            return false;
        }
        seenAnons.push(anon);
        for (field in anon.fields) {
          if (containsUnboundMono(field.type, seenAnons))
            return true;
        }
        false;
      case TDynamic(inner): inner != null && containsUnboundMono(inner,
          seenAnons);
    };
  }

  /**
   * Records typed-field ownership for every source-level async function.
   *
   * Why: `await(...)` expands after the build macro, when Haxe exposes the
   * enclosing named field but not an explicit anonymous-function stack. A
   * process-global range table would leak through compile-server reuse.
   *
   * What: each outer field receives private metadata containing the file,
   * source offsets, and async/synchronous role of every relevant function.
   * The public await macro chooses the innermost function containing its call
   * and accepts the call only when that function is async.
   *
   * How: the fact travels on the field that Haxe is already typing. It has no
   * runtime representation, is ignored by both emitters, and is recreated for
   * each compilation, so nested anonymous functions work without mutable
   * compiler-global state. The metadata is added to the field in place, so the
   * field keeps the position of its name (see `build`).
   */
  static function addAsyncContextRanges(field: Field,
      ranges: Array<FunctionContextRange>): Void {
    if (ranges.length == 0)
      return;
    final meta = field.meta == null ? [] : field.meta;
    field.meta = meta;
    for (range in ranges) {
      meta.push({
        name: ASYNC_CONTEXT_METADATA,
        params: [
          macro $v{range.file},
          macro $v{range.min},
          macro $v{range.max},
          macro $v{functionContextName(range.kind)}
        ],
        pos: field.pos
      });
    }
  }

  static function addFunctionSourceRange(ranges: Array<FunctionContextRange>,
      pos: Position, kind: FunctionContextKind): Void {
    final info = Context.getPosInfos(pos);
    for (existing in ranges) {
      if (existing.file == info.file
        && existing.min == info.min
        && existing.max == info.max
        && existing.kind == kind)
        return;
    }
    ranges.push({
      file: info.file,
      min: info.min,
      max: info.max,
      kind: kind
    });
  }

  static function functionContextName(kind: FunctionContextKind): String {
    return switch kind {
      case SynchronousFunction: 'sync';
      case AnonymousAsyncFunction: 'anonymous-async';
      case NamedAsyncFunction: 'named-async';
    };
  }

  /**
   * Stops async authoring from publishing syntactically invalid stock-Haxe JS.
   *
   * The active-generator define is private, compile-local capability evidence.
   * Checking `genes.disable` alone would miss manual classpath use and could
   * accept a build whose printer never sees the `:jsAsync` semantic fact.
   */
  static function requireGenesGenerator(pos: Position): Void {
    requireJsTarget(pos);
    if (!Context.defined(genes.CompilerInternal.GENERATOR_ACTIVE_DEFINE)) {
      Context.error('[GENES-ASYNC-TARGET-001] named @:async methods require the active Genes JS generator',
        pos);
    }
  }

  /** Rejects native async syntax on targets that cannot execute JavaScript. */
  static function requireJsTarget(pos: Position): Void {
    if (!Context.defined('js')) {
      Context.error('[GENES-ASYNC-TARGET-001] @:async and await require the JavaScript target',
        pos);
    }
  }

  /**
   * Requires an await expression to belong to its innermost async function.
   *
   * Source containment alone is not enough: a normal nested function lies
   * inside its async parent's range but cannot contain `await`. Selecting the
   * smallest recorded function/default-expression range preserves that lexical
   * boundary without a mutable macro registry.
   */
  static function requireAsyncContext(pos: Position): Bool {
    final localClass = Context.getLocalClass();
    final info = Context.getPosInfos(pos);
    var nearestKind: Null<String> = null;
    var nearestSpan = -1;
    final fields = localClass == null ? [] : localClass.get()
      .fields.get()
      .concat(localClass.get().statics.get());
    for (field in fields) {
      for (entry in field.meta.extract(ASYNC_CONTEXT_METADATA)) {
        switch entry.params {
          case [
            {expr: EConst(CString(file))},
            {expr: EConst(CInt(minValue))},
            {expr: EConst(CInt(maxValue))},
            {expr: EConst(CString(kind))}
          ]:
            final min = Std.parseInt(minValue);
            final max = Std.parseInt(maxValue);
            if (min != null
              && max != null
              && file == info.file
              && info.min >= min
              && info.max <= max) {
              final span = max - min;
              if (nearestSpan < 0 || span < nearestSpan) {
                nearestSpan = span;
                nearestKind = kind;
              }
            }
          default:
        }
      }
    }
    return switch nearestKind {
      case 'anonymous-async': false;
      case 'named-async': true;
      default:
        Context.error('[GENES-ASYNC-CONTEXT-001] await(...) and @:await require an enclosing @:async function',
          pos);
    };
  }

  static function hasAsyncMeta(meta: Metadata): Bool {
    if (meta == null)
      return false;
    for (entry in meta) {
      if (entry.name == ':async' || entry.name == 'async')
        return true;
    }
    return false;
  }

  static function removeAsyncMeta(meta: Metadata): Metadata {
    if (meta == null)
      return null;
    final out: Metadata = [];
    for (entry in meta) {
      if (entry.name == ':async' || entry.name == 'async')
        continue;
      out.push(entry);
    }
    return out;
  }

  static function addJsAsyncMeta(meta: Metadata, pos: Position): Metadata {
    final out = meta != null ? meta : [];
    out.push({name: ':jsAsync', params: [], pos: pos});
    return out;
  }

  static function isJsPromiseType(t: ComplexType, pos: Position,
      ?params: Array<TypeParamDecl>): Bool {
    final resolved = Context.resolveType(eraseLocalTypeParams(t, params), pos);
    return switch Context.followWithAbstracts(resolved) {
      case TInst(_.get() => {module: 'js.lib.Promise', name: 'Promise'}, _):
        true;
      default:
        false;
    }
  }

  static function toJsPromiseType(inner: ComplexType): ComplexType {
    return TPath({
      name: 'Promise',
      pack: ['js', 'lib'],
      params: [TPType(inner)]
    });
  }

  static function promiseInnerType(promise: ComplexType, pos: Position,
      ?params: Array<TypeParamDecl>): Type {
    final resolved = Context.resolveType(eraseLocalTypeParams(promise,
      params), pos);
    return switch Context.followWithAbstracts(resolved) {
      case TInst(_.get() => {module: 'js.lib.Promise', name: 'Promise'},
        [inner]):
        inner;
      case TInst(_.get() => {module: 'js.lib.Promise', name: 'Promise'}, []):
        resolved;
      default:
        Context.error('Expected js.lib.Promise return type', pos);
    }
  }

  static function isVoidType(t: Type): Bool {
    return switch Context.followWithAbstracts(t) {
      case TAbstract(_.get() => {name: 'Void', pack: []}, _):
        true;
      default:
        false;
    }
  }

  /**
   * Preserves generic async signatures while letting the macro inspect Promise
   * shape outside the method's local type-parameter scope.
   *
   * Why: build macros run while rewriting a field declaration. A method-local
   * parameter such as `function id<T>(v:T): Promise<T>` is valid Haxe, but
   * `Context.resolveType()` cannot resolve that `T` from the macro helper's
   * scope. The async transform only needs to know whether the declared return is
   * a `js.lib.Promise` and whether its inner type is `Void`; it must not erase
   * or rewrite the actual function signature.
   *
   * What/How: before macro-only Promise inspection, replace references to the
   * current function's local type parameters with `Dynamic` in a copy of the
   * `ComplexType`. The transformed field still uses the original `ComplexType`
   * and `fn.params`, so generated Haxe/TS surfaces keep `Promise<T>`.
   */
  static function eraseLocalTypeParams(t: ComplexType,
      ?params: Array<TypeParamDecl>): ComplexType {
    if (params == null || params.length == 0)
      return t;
    final names = new Map<String, Bool>();
    for (param in params)
      names.set(param.name, true);
    return eraseLocalTypeParamRefs(t, names);
  }

  static function eraseLocalTypeParamRefs(t: ComplexType,
      names: Map<String, Bool>): ComplexType {
    return switch t {
      case TPath(path) if (path.pack.length == 0 && names.exists(path.name)):
        macro : Dynamic;
      case TPath(path):
        TPath({
          pack: path.pack,
          name: path.name,
          sub: path.sub,
          params: path.params.map(param -> switch param {
            case TPType(inner): TPType(eraseLocalTypeParamRefs(inner, names));
            case TPExpr(expr): TPExpr(expr);
          })
        });
      case TFunction(args, ret):
        TFunction(args.map(arg -> eraseLocalTypeParamRefs(arg, names)),
          eraseLocalTypeParamRefs(ret, names));
      case TAnonymous(fields):
        TAnonymous(fields.map(field -> eraseFieldLocalTypeParams(field,
          names)));
      case TParent(inner):
        TParent(eraseLocalTypeParamRefs(inner, names));
      case TOptional(inner):
        TOptional(eraseLocalTypeParamRefs(inner, names));
      case TNamed(name, inner):
        TNamed(name, eraseLocalTypeParamRefs(inner, names));
      case TExtend(paths, fields):
        TExtend(paths,
          fields.map(field -> eraseFieldLocalTypeParams(field, names)));
      case TIntersection(types):
        TIntersection(types.map(inner -> eraseLocalTypeParamRefs(inner,
          names)));
    }
  }

  static function eraseFieldLocalTypeParams(field: Field,
      names: Map<String, Bool>): Field {
    return {
      name: field.name,
      doc: field.doc,
      meta: field.meta,
      access: field.access,
      kind: eraseFieldKindLocalTypeParams(field.kind, names),
      pos: field.pos
    };
  }

  static function eraseFieldKindLocalTypeParams(kind: haxe.macro.Expr.FieldType,
      names: Map<String, Bool>): haxe.macro.Expr.FieldType {
    return switch kind {
      case FVar(ct, e):
        FVar(ct == null ? null : eraseLocalTypeParamRefs(ct, names), e);
      case FProp(get, set, ct, e):
        FProp(get, set,
          ct == null ? null : eraseLocalTypeParamRefs(ct, names), e);
      case FFun(fn):
        FFun({
          args: fn.args.map(arg -> NamePositions.argWithType(arg,
            arg.type == null ? null : eraseLocalTypeParamRefs(arg.type,
              names))),
          ret: fn.ret == null ? null : eraseLocalTypeParamRefs(fn.ret, names),
          expr: fn.expr,
          params: fn.params
        });
    }
  }

  static inline function isAwaitMeta(meta: MetadataEntry): Bool {
    return meta.name == ':await' || meta.name == 'await';
  }

  /**
   * Desugars `@:await expr` to the existing `genes.js.Async.await(expr)` macro.
   *
   * This must stay syntax-only. Build macros run before method-local typing, so
   * typing `inner` here would fail for locals introduced in the async function.
   * The quoted macro call is typed later in the original lexical scope, where
   * the existing await macro can infer Promise<T> correctly.
   */
  static function lowerAwaitMeta(whole: Expr, meta: MetadataEntry,
      inner: Expr, ranges: Array<FunctionContextRange>): Expr {
    if (meta.params.length > 0) {
      Context.error('@:await does not take metadata arguments. Use `@:await expr`, `@:await (expr)` with a space, or `await(expr)`.',
        meta.pos);
    }

    final operand = processExpression(inner, true, ranges);
    final out = macro genes.js.Async.await($operand);
    out.pos = whole.pos;
    return out;
  }

  /**
   * Rewrites one `@:async` method in place: it returns `Promise<T>`, its
   * returns carry the typed value, and `:jsAsync` replaces `@:async`.
   */
  static function transformAsyncField(field: Field, fn: Function,
      ranges: Array<FunctionContextRange>): Void {
    if (field.name == 'new')
      Context.error('[GENES-ASYNC-CONSTRUCTOR-001] @:async is not supported on constructors',
        field.pos);
    requireGenesGenerator(field.pos);
    addFunctionSourceRange(ranges, fn.expr == null ? field.pos : fn.expr.pos,
      NamedAsyncFunction);

    final newReturnType = switch fn.ret {
      case null:
        Context.error('[GENES-ASYNC-RETURN-001] @:async functions must declare a return type',
          field.pos);
      case ret if (isJsPromiseType(ret, field.pos, fn.params)):
        ret;
      case ret:
        toJsPromiseType(ret);
    }

    final fnExpr = fn.expr != null ? processExpression(fn.expr, true,
      ranges) : null;
    final rewritten = fnExpr != null ? rewriteReturns(fnExpr,
      newReturnType) : fnExpr;

    final isVoidPromise = isVoidType(promiseInnerType(newReturnType,
      field.pos, fn.params));

    final ensured = isVoidPromise ? ensureVoidPromiseReturn(rewritten,
      newReturnType, field.pos) : rewritten;

    final newFunc: Function = {
      args: processFunctionArgs(fn.args, ranges),
      ret: newReturnType,
      expr: ensured,
      params: fn.params
    };

    field.kind = FFun(newFunc);
    field.meta = addJsAsyncMeta(removeAsyncMeta(field.meta), field.pos);
  }

  static function processExpression(expr: Expr, insideAsync: Bool,
      ranges: Array<FunctionContextRange>): Expr {
    if (expr == null)
      return expr;

    return switch expr.expr {
      case EMeta(meta, inner) if (meta != null && isAwaitMeta(meta)):
        if (!insideAsync) {
          Context.error('[GENES-ASYNC-CONTEXT-001] await(...) and @:await require an enclosing @:async function',
            expr.pos);
        }
        lowerAwaitMeta(expr, meta, inner, ranges);
      case EMeta(meta, inner)
        if (meta != null && (meta.name == ':async' || meta.name == 'async')):
        switch inner.expr {
          case EFunction(kind, fn):
            transformAsyncFunctionExpr(inner.pos, kind, fn, ranges);
          default:
            Context.error('[GENES-ASYNC-AUTHORING-001] @:async can only be applied to functions',
              expr.pos);
        }
      case EFunction(kind, fn):
        // A normal nested function is a new async boundary even when it is
        // declared inside an async method. Its smallest source range wins over
        // the enclosing async range when the await macro validates placement.
        addFunctionSourceRange(ranges, expr.pos, SynchronousFunction);
        {
          expr: EFunction(kind, {
            args: processFunctionArgs(fn.args, ranges),
            ret: fn.ret,
            expr: fn.expr == null ? null : processExpression(fn.expr, false,
              ranges),
            params: fn.params
          }),
          pos: expr.pos
        };
      default:
        // `NamePositions.map` keeps the name positions of the local and
        // catch variables that it rebuilds, so editors find them.
        NamePositions.map(expr,
          child -> processExpression(child, insideAsync, ranges));
    }
  }

  /**
   * Processes parameter defaults outside the async body contract.
   *
   * JavaScript does not allow `await` in an async function's parameter
   * initializer. Recording each default as a synchronous source range also
   * keeps direct `await(...)` macro calls from inheriting the surrounding
   * function's async permission when Haxe types them later.
   *
   * An argument without a default value is returned unchanged, and one with
   * a default value is copied with `NamePositions`. Both keep the
   * argument's name position, which Haxe stores in a field that
   * `FunctionArg` does not declare: an object literal here once made
   * go-to-definition on every parameter answer `[null]`.
   */
  static function processFunctionArgs(args: Array<FunctionArg>,
      ranges: Array<FunctionContextRange>): Array<FunctionArg> {
    return args.map(arg -> {
      final value = arg.value;
      if (value == null)
        arg;
      else {
        addFunctionSourceRange(ranges, value.pos, SynchronousFunction);
        NamePositions.argWithValue(arg,
          processExpression(value, false, ranges));
      }
    });
  }

  static function transformAsyncFunctionExpr(pos: Position,
      kind: Null<FunctionKind>, fn: Function,
      ranges: Array<FunctionContextRange>): Expr {
    requireJsTarget(pos);
    addFunctionSourceRange(ranges, pos, AnonymousAsyncFunction);
    final newReturnType = switch fn.ret {
      case null:
        Context.error('[GENES-ASYNC-RETURN-001] @:async functions must declare a return type',
          pos);
      case ret if (isJsPromiseType(ret, pos, fn.params)):
        ret;
      case ret:
        toJsPromiseType(ret);
    }

    final fnExpr = fn.expr != null ? processExpression(fn.expr, true,
      ranges) : null;
    final rewritten = fnExpr != null ? rewriteReturns(fnExpr,
      newReturnType) : fnExpr;

    final isVoidPromise = isVoidType(promiseInnerType(newReturnType, pos,
      fn.params));
    final ensured = isVoidPromise ? ensureVoidPromiseReturn(rewritten,
      newReturnType, pos) : rewritten;

    final newFunc: Function = {
      args: processFunctionArgs(fn.args, ranges),
      ret: newReturnType,
      expr: ensured,
      params: fn.params
    };

    final fnExprOut: Expr = {
      expr: EFunction(kind, newFunc),
      pos: pos
    };

    final fnType: ComplexType = TFunction([
      for (arg in newFunc.args)
        // An anonymous argument without a source type gives Haxe no stronger
        // contract to preserve here. Keep that existing weakness inside this
        // macro-only check type; explicitly typed arguments remain precise,
        // and generated user modules do not receive an added Dynamic/any.
        if (arg.opt || arg.value != null)
          TOptional(arg.type != null ? arg.type : (macro : Dynamic)) else
          arg.type != null ? arg.type : (macro : Dynamic)
    ], newReturnType);

    final emptyPos = emptyPosition();
    final out = if (Context.defined(genes.CompilerInternal.GENERATOR_ACTIVE_DEFINE))
      {
      expr: ECall(markerExpr(emptyPos, 'functionValue'), [fnExprOut]),
      pos: pos
    } else macro js.Syntax.code('async {0}', $fnExprOut);
    out.pos = pos;
    return {expr: ECheckType(out, fnType), pos: pos};
  }

  /**
   * Returns a sentinel position outside every source file (`file: "?"`,
   * `min: -1`, `max: -1`) so purely synthetic wrapper nodes
   * (`NativeAsyncMarker.*`, `js.Syntax.code('undefined')`, `null`, and the
   * expected-type carrier) never match `DisplayPosition.enclosed_in` (which is
   * inclusive, `min <= cursor <= max`) during editor `display/definition`,
   * `display/typeDefinition`, and `display/hover` requests (genes-562s.21).
   */
  static function emptyPosition(): Position {
    return Context.makePosition({
      file: '?',
      min: -1,
      max: -1
    });
  }

  /** Builds `genes.internal.NativeAsyncMarker.<field>` with `markerPos` on every node. */
  static function markerExpr(markerPos: Position, field: String): Expr {
    final genesIdent: Expr = {expr: EConst(CIdent('genes')), pos: markerPos};
    final internalField: Expr = {
      expr: EField(genesIdent, 'internal'),
      pos: markerPos
    };
    final markerType: Expr = {
      expr: EField(internalField, 'NativeAsyncMarker'),
      pos: markerPos
    };
    return {expr: EField(markerType, field), pos: markerPos};
  }

  /** Builds `js.Syntax.code('undefined')` with `markerPos` on every synthetic node. */
  static function undefinedExpr(markerPos: Position): Expr {
    final jsIdent: Expr = {expr: EConst(CIdent('js')), pos: markerPos};
    final syntaxField: Expr = {expr: EField(jsIdent, 'Syntax'), pos: markerPos};
    final codeField: Expr = {expr: EField(syntaxField, 'code'), pos: markerPos};
    return {
      expr: ECall(codeField,
        [{expr: EConst(CString('undefined', SingleQuotes)), pos: markerPos}]),
      pos: markerPos
    };
  }

  /**
   * Bridges Haxe's synchronous return type to native async function semantics.
   *
   * Why: Haxe checks the rewritten field as `Promise<T>`, while the body of a
   * native JavaScript async function returns `T`. Haxe has no async effect type
   * that can express this relationship directly.
   *
   * What/How: one exact `NativeAsyncMarker.returnValue` call surrounds each
   * source return when Genes is active. `NativeAsyncPlan` admits it only in the
   * innermost native async function, and both emitters print its payload.
   * Synthetic wrapper nodes (`NativeAsyncMarker.returnValue`, `null`,
   * `js.Syntax.code('undefined')`, and the `ECheckType` expected carrier) use
   * `emptyPosition()` and the outer call uses `v.pos` (or `emptyPosition()`
   * for bare `return;`) so display requests on `return f(x)` reach `f(x)`
   * while cursors on `|return` or `re|turn` do not hit internal marker nodes
   * (genes-562s.21).
   * Returns inside nested synchronous functions are deliberately untouched.
   * Stock Haxe keeps the established targetless-cast fallback because its JS
   * generator must carry anonymous async functions without the Genes plan.
   */
  static function rewriteReturns(expr: Expr,
      expectedPromise: ComplexType): Expr {
    if (expr == null)
      return expr;

    return switch expr.expr {
      case EFunction(_, _):
        // Do not rewrite returns inside nested function bodies.
        expr;
      case EReturn(v):
        final emptyPos = emptyPosition();
        final value = v != null ? v : undefinedExpr(emptyPos);
        final nullExpr: Expr = {expr: EConst(CIdent('null')), pos: emptyPos};
        final expected: Expr = {
          expr: ECheckType(nullExpr, expectedPromise),
          pos: emptyPos
        };
        final bridgedPos = v != null ? v.pos : emptyPos;
        final bridgedValue: Expr = if (Context.defined(genes.CompilerInternal.GENERATOR_ACTIVE_DEFINE))
          {
          expr: ECall(markerExpr(emptyPos, 'returnValue'), [expected, value]),
          pos: bridgedPos
        } else {
          expr: ECast(value, null),
          pos: bridgedPos
        };
        {expr: EReturn(bridgedValue), pos: expr.pos};
      default:
        NamePositions.map(expr,
          child -> rewriteReturns(child, expectedPromise));
    }
  }

  /**
   * Adds the compile-only fallthrough return required for `Promise<Void>`.
   *
   * Haxe checks the transformed function as returning a Promise even though a
   * native async body completes with `undefined`. The exact return carrier
   * expresses that missing effect to Haxe; both Genes emitters erase it and
   * print normal native completion, so no weak type reaches generated code.
   */
  static function ensureVoidPromiseReturn(expr: Expr,
      expectedPromise: ComplexType, pos: Position): Expr {
    final emptyPos = emptyPosition();
    final undefinedValue = undefinedExpr(emptyPos);
    final nullExpr: Expr = {expr: EConst(CIdent('null')), pos: emptyPos};
    final expected: Expr = {
      expr: ECheckType(nullExpr, expectedPromise),
      pos: emptyPos
    };
    final bridgedValue: Expr = if (Context.defined(genes.CompilerInternal.GENERATOR_ACTIVE_DEFINE))
      {
      expr: ECall(markerExpr(emptyPos, 'returnValue'),
        [expected, undefinedValue]),
      pos: emptyPos
    } else {
      expr: ECast(undefinedValue, null),
      pos: emptyPos
    };
    final retExpr: Expr = {
      expr: EReturn(bridgedValue),
      pos: pos
    };

    if (expr == null)
      return {expr: EBlock([retExpr]), pos: pos};

    return switch expr.expr {
      case EBlock(exprs):
        final out = exprs.copy();
        out.push(retExpr);
        {expr: EBlock(out), pos: expr.pos};
      default:
        {expr: EBlock([expr, retExpr]), pos: expr.pos};
    }
  }

  static function unwrapPromiseType(t: Type): Type {
    var cur = t;
    while (true) {
      switch Context.followWithAbstracts(cur) {
        case TInst(_.get() => {module: 'js.lib.Promise', name: 'Promise'},
          [inner]):
          cur = inner;
        case _:
          return cur;
      }
    }
    return cur;
  }
  #end
}
