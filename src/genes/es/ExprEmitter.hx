package genes.es;

import haxe.macro.Expr;
import haxe.macro.Context;
import haxe.macro.Type;
import haxe.ds.Option;
import genes.TypeAccessor;
import genes.CompilerDiagnostic;
import genes.CompilerInternal;
import genes.Dependencies;
import genes.Module;
import genes.NamePlan;
import genes.NamePlan.NamePlanProfile;
import genes.LexicalBindingUsePlan;
import genes.LexicalBindingUsePlan.LexicalBindingProfile;
import genes.TempPlan;
import genes.TempPlan.LoweredForIterator;
import genes.NullishContract;
import genes.JsxPlan;
import genes.JsxPlan.JsxCapabilityPolicy;
import genes.JsxPlan.JsxEmissionProfile;
import genes.JsxPlan.JsxSourceInlineConsumer;
import genes.JsxPlan.JsxSourcePropsConsumer;
import genes.JsxPlan.JsxIntent;
import genes.JsxPlan.JsxChildIntent;
import genes.JsxPlan.JsxPropIntent;
import genes.JsxPlan.JsxTagIntent;
import genes.JsxPlan.JsxValueAccess;
import genes.JsxPlan.JsxValueSource;
import genes.TemplateLiteralPlan;
import genes.TemplateLiteralPlan.TemplateLiteralIntent;
import genes.ModuleFunctionPlan;
import genes.DynamicImportBindingPlan;
import genes.DynamicImportBindingPlan.DynamicImportBindingToken;
import genes.IdentifierPolicy;
import genes.react.ReactStateProjectionPlan;
import genes.react.ReactStateProjectionPlan.ReactStateProjectedAccess;
import genes.util.TypeUtil.*;
import genes.util.IteratorUtil.*;

using haxe.macro.TypedExprTools;

class ExprEmitter extends Emitter {
  var indent: Int = 0;
  var valueIifeDepth: Int = 0;

  /** Positions of `__js__` calls already reported; see `warnLegacyJs`. */
  final legacyJsWarnings: Map<String, Bool> = new Map();

  var inLoop: Bool = false;
  var extendsExtern: Option<TypeAccessor> = None;
  var currentExpectedValueType: Null<Type> = null;
  var currentReturnType: Null<Type> = null;
  var jsxPlan: Null<JsxPlan> = null;
  var templateLiteralPlan: Null<TemplateLiteralPlan> = null;
  var jsxRuntimeBinding: Null<String> = null;
  var jsxEmissionProfile: Null<JsxEmissionProfile> = null;
  var jsxSourceInlineConsumer: Null<JsxSourceInlineConsumer> = null;
  var jsxSourcePropsConsumer: Null<JsxSourcePropsConsumer> = null;

  /** An emitter of the same module whose JSX accounting this one continues. */
  var jsxConsumptionSource: Null<ExprEmitter> = null;

  /** True when a later emitter of the same module validates the accounting. */
  var jsxConsumptionValidationDeferred = false;

  /**
   * Lets this emitter continue the source-JSX accounting of `previous`.
   *
   * Why: one module can be written as two files (a React Fast Refresh split,
   * `genes.ReactRefreshModulePlan`). Each file prints only some of the
   * module's markup, but each planned rewrite must still be printed exactly
   * once in the module. Call it before the module is emitted; `previous`
   * must have called `deferJsxConsumptionValidation`.
   */
  public function continueJsxConsumption(previous: ExprEmitter): Void {
    jsxConsumptionSource = previous;
  }

  /** Leaves the exact-once JSX check to the emitter that continues this one. */
  public function deferJsxConsumptionValidation(): Void {
    jsxConsumptionValidationDeferred = true;
  }

  var namePlan: Null<NamePlan> = null;
  var tempPlan: Null<TempPlan> = null;
  var localBindingPlan: Null<LocalBindingPlan> = null;
  var nativeAsyncPlan: Null<NativeAsyncPlan> = null;
  var reactStateProjectionPlan: Null<ReactStateProjectionPlan> = null;
  var directImportLocals: Array<String> = [];
  var currentModule: Null<Module> = null;
  var lexicalBindingUsePlan: Null<LexicalBindingUsePlan> = null;
  var lexicalBindingProfile: LexicalBindingProfile = ClassicLexicalBindings;
  var activeBindingExpression: Null<TypedExpr> = null;
  var declare = #if (js_es == 6) 'let'; #else 'var'; #end

  /**
   * Installs the immutable JSX facts and their profile-specific capability.
   *
   * Module emitters call this once before printing imports. The semantic plan
   * is shared; only `emitJsxIntent` is target-polymorphic. Resolving the runtime
   * name through `Dependencies` ensures the expression printer uses the exact
   * namespace alias that the import printer selected after collision handling.
   */
  public function configureJsx(plan: JsxPlan, capability: JsxCapabilityPolicy,
      dependencies: Dependencies): Void {
    jsxPlan = plan;
    jsxEmissionProfile = capability.profile;
    jsxRuntimeBinding = capability.resolveRuntimeBinding(dependencies, plan);
    if (jsxConsumptionSource != null) {
      jsxSourceInlineConsumer = jsxConsumptionSource.jsxSourceInlineConsumer;
      jsxSourcePropsConsumer = jsxConsumptionSource.jsxSourcePropsConsumer;
      return;
    }
    jsxSourceInlineConsumer = emitsJsxSource() ? plan.sourceInlineConsumer(capability.profile) : null;
    jsxSourcePropsConsumer = emitsJsxSource() ? plan.sourcePropsConsumer(capability.profile) : null;
  }

  /** Whether Haxe introduced this local solely for the typed JSX carrier. */
  function isJsxCarrierLocal(id: Int): Bool {
    return jsxPlan != null && jsxPlan.isCarrierLocal(id);
  }

  /** True only when this printer preserves JSX syntax in emitted source. */
  function emitsJsxSource(): Bool {
    return jsxEmissionProfile == JavaScriptJsxAutomatic;
  }

  /** Resolves one planned source-only JSX local without affecting call output. */
  function sourceInlineJsxValue(expression: TypedExpr): TypedExpr {
    if (!emitsJsxSource() || jsxSourceInlineConsumer == null)
      return expression;
    final initializer = jsxSourceInlineConsumer.initializerForChildValue(expression);
    return initializer == null ? expression : initializer;
  }

  /** Whether a macro-created JSX declaration is replaced at its sole child use. */
  function skipsSourceInlineJsxDeclaration(expression: TypedExpr): Bool {
    if (!emitsJsxSource() || jsxSourceInlineConsumer == null)
      return false;
    return
      jsxSourceInlineConsumer.initializerForDeclaration(expression) != null;
  }

  /**
   * Emits one HXX-owned linked property carrier as an ordinary source object.
   *
   * Haxe sometimes lifts the property record before nested children to retain
   * left-to-right evaluation. Source JSX keeps that declaration at the same
   * point, but readable output should expose `label` and `value`, not the
   * compiler protocol's `__genesJsxProp*` links. `JsxPlan` authorizes only a
   * fully accounted declaration, sole static HXX element, and exact inline
   * named-prop chain. The forgeable HXX candidate itself grants no permission;
   * spreads, aliases, sharing, and malformed or extended shapes remain linked.
   */
  function emitSourceJsxPropsCarrier(declaration: TypedExpr, local: TVar,
      initializer: TypedExpr): Bool {
    if (!emitsJsxSource() || jsxSourcePropsConsumer == null)
      return false;
    final props = jsxSourcePropsConsumer.propsForDeclaration(declaration,
      local, initializer);
    if (props == null)
      return false;
    write('' + localDeclaration(local, true) + ' ');
    emitLocalVar(local);
    write(' = {');
    for (prop in join(props, write.bind(', '))) {
      emitString(prop.name);
      write(': ');
      emitSourceJsxPropValue(prop.value);
    }
    write('}');
    return true;
  }

  function emitSourceJsxPropValue(value: TypedExpr): Void {
    emitJsxValue(value, DirectValue);
  }

  /** Validates exact source-inline consumption before the writer is closed. */
  override public function finish(): Void {
    if (jsxSourceInlineConsumer != null && !jsxConsumptionValidationDeferred)
      jsxSourceInlineConsumer.validate();
    if (jsxSourcePropsConsumer != null && !jsxConsumptionValidationDeferred)
      jsxSourcePropsConsumer.validate();
    super.finish();
  }

  /** Installs the validated target-neutral string-template plan. */
  public function configureTemplateLiterals(plan: TemplateLiteralPlan): Void {
    templateLiteralPlan = plan;
  }

  /**
   * Installs target-neutral temporary facts and the selected naming projection.
   *
   * Why: local allocation used to happen while expressions were being printed,
   * so formatting order could alter later identifiers and TS/classic could make
   * independent iterator-temporary decisions.
   *
   * What/How: `TempPlan` first captures semantic reuse and Haxe-generated local
   * identity. `NamePlan` then precomputes the profile spelling for every TVar.
   * Expression emission performs lookup only. TypeScript requests collision-
   * safe readable names; classic Genes preserves its vanilla-compatible names.
   */
  public function configureLowering(module: Module, profile: NamePlanProfile,
      jsxEmitTsx = false): Void {
    currentModule = module;
    final plannedNativeAsync = module.nativeAsyncPlanForEmission();
    nativeAsyncPlan = plannedNativeAsync != null
      && plannedNativeAsync.hasCarriers() ? plannedNativeAsync : null;
    tempPlan = module.tempPlan;
    localBindingPlan = module.localBindingPlan;
    reactStateProjectionPlan = module.reactStateProjectionPlan;
    namePlan = module.namePlan(profile, jsxEmitTsx);
    lexicalBindingUsePlan = module.plannedLexicalBindingUses();
    lexicalBindingProfile = profile == TypeScriptReadable ? TypeScriptLexicalBindings : ClassicLexicalBindings;
  }

  /** Resolves one runtime accessor through optional fail-closed inventory. */
  function runtimeTypeAccessor(accessor: TypeAccessor): String {
    if (lexicalBindingUsePlan != null) {
      if (activeBindingExpression != null)
        lexicalBindingUsePlan.assertRuntimeAccessor(activeBindingExpression,
          accessor, directImportLocals, lexicalBindingProfile);
      else
        lexicalBindingUsePlan.assertModuleRuntimeAccessor(accessor,
          lexicalBindingProfile);
    }
    return ctx.typeAccessor(accessor);
  }

  /**
   * Hook for a reference to a selected module function: it can print the
   * `Owner.field` slot read instead of the direct function binding, and
   * returns true when it did. Ordinary output prints the direct binding. The
   * TypeScript emitter uses it in the sibling of a split React module
   * (`genes.ReactRefreshModulePlan.readsThroughSlot`).
   */
  function emitModuleFunctionSlotRead(owner: ClassType,
      field: ClassField): Bool {
    return false;
  }

  /**
   * Writes the `import("...")` call of one `Genes.dynamicImport` request.
   * `path` is the extension-free path from the calling module. The
   * TypeScript emitter overrides it for a module that is split for React
   * Fast Refresh (`genes.ReactRefreshModulePlan`).
   */
  function emitDynamicImportRequest(path: String): Void {
    write('import(');
    emitString(path + Genes.runtimeImportExtension(Genes.outExtension));
    write(')');
  }

  /**
   * Writes the TypeScript type of the namespace that a `Genes.dynamicImport`
   * request loads: `typeof import("...")` with the current runtime suffix.
   * `path` is the extension-free path from the calling module
   * (`DynamicImportMarker.typeOf`). The TypeScript emitter overrides it for a
   * module that is split for React Fast Refresh.
   */
  function emitDynamicImportType(path: String): Void {
    write('typeof import(');
    emitString(path + Genes.runtimeImportExtension(Genes.outExtension));
    write(')');
  }

  /** Emits one exact bare runtime binding through the same assertion seam. */
  function runtimeDirectBinding(name: String): String {
    if (lexicalBindingUsePlan != null) {
      if (activeBindingExpression != null)
        lexicalBindingUsePlan.assertDirectBinding(activeBindingExpression,
          name, lexicalBindingProfile);
      else
        lexicalBindingUsePlan.assertModuleDirectBinding(name,
          lexicalBindingProfile);
    }
    return name;
  }

  /** Emits one exact planned State field as its native local binding. */
  function emitReactStateProjectedAccess(expression: TypedExpr): Bool {
    final decision = reactStateProjectionPlan == null ? null : reactStateProjectionPlan.accessFor(expression);
    if (decision == null)
      return false;
    emitExpressionPos(expression);
    switch decision.access {
      case CurrentValue:
        emitLocalVar(decision.local);
      case Dispatcher:
        emitLocalIdent(requireNamePlan().reactStateSetterFor(decision.local));
    }
    return true;
  }

  /** Emits one admitted State declaration as React's native value/dispatcher pair. */
  function emitReactStateProjectionDeclaration(declaration: TypedExpr,
      local: TVar, initializer: Null<TypedExpr>): Bool {
    if (initializer == null
      || reactStateProjectionPlan == null
      || !reactStateProjectionPlan.projectsDeclaration(declaration, local,
        initializer))
      return false;
    write('' + localDeclaration(local, true) + ' [');
    final usesCurrentValue = reactStateProjectionPlan.usesCurrentValue(local);
    final usesDispatcher = reactStateProjectionPlan.usesDispatcher(local);
    if (usesCurrentValue)
      emitLocalVar(local);
    if (usesDispatcher) {
      write(', ');
      emitLocalIdent(requireNamePlan().reactStateSetterFor(local));
    }
    write('] = ');
    emitValue(initializer);
    return true;
  }

  /**
   * Emits the local values created by `Genes.dynamicImport` without a static import.
   *
   * Why: the macro deliberately removes these declarations from the normal
   * dependency graph, then creates callback-local values after `import()`
   * resolves. Exact import lookup must not reject those values or accidentally
   * add a top-level ESM import that defeats code splitting.
   *
   * What/How: `Genes.ignore([binding tokens], body)` carries the exact
   * declaration or static-field origin plus its planned callback-local name.
   * This method scopes that compiler-owned list while emitting the body. Every
   * other type expression still requires an exact origin-to-binding mapping.
   */
  function withDirectImportLocals(names: TypedExpr, emit: Void->Void): Void {
    final previous = directImportLocals;
    final scoped = previous.copy();
    switch names.expr {
      case TArrayDecl(values):
        for (value in values)
          switch value.expr {
            case TConst(TString(fullName)):
              if (scoped.indexOf(fullName) == -1) scoped.push(fullName);
            default:
          }
      default:
    }
    directImportLocals = scoped;
    final previousAccessor = ctx.typeAccessor;
    ctx.typeAccessor = type -> {
      final local = directImportLocalName(type);
      return local == null ? previousAccessor(type) : local;
    };
    emit();
    ctx.typeAccessor = previousAccessor;
    directImportLocals = previous;
  }

  /** Returns the callback-local spelling for an exact dynamic-import origin. */
  function directImportLocalName(type: TypeAccessor): Null<String> {
    for (offset in 0...directImportLocals.length) {
      final encoded = directImportLocals[directImportLocals.length
        - offset
        - 1];
      final token = DynamicImportBindingPlan.decode(encoded);
      switch [type, token] {
        case [
          ImportedDeclaration(key, _, _, _, _),
          Declaration(kind, module, name, localName, _)
        ] if (Std.string(key.kind) == kind && key.module == module
          && key.name == name):
          return localName;
        case [
          ImportedStaticField(key, _, _),
          StaticField(ownerModule, ownerName, fieldName, localName, _)
        ]
          if (key.ownerModule == ownerModule && key.ownerName == ownerName
            && key.fieldName == fieldName):
          return localName;
        default:
      }
    }
    return null;
  }

  /**
   * Emits a value that will immediately receive property or index access.
   *
   * Raw syntax templates are opaque expressions, so their internal operators
   * cannot safely participate in the surrounding access precedence. The shared
   * `TypeUtil` fact wraps non-identity templates as one semantic value while
   * retaining the classic emitter's existing object-literal protection.
   */
  /**
   * Whether an unchecked cast (`TCast(inner, null)`) owns a planned target
   * projection and must not be stripped by classic access-receiver helpers.
   */
  function shouldPreserveImplicitCast(e: TypedExpr): Bool {
    return false;
  }

  function wrapAccessReceiverObjectDecl(e: TypedExpr): TypedExpr {
    function loop(cur: TypedExpr): TypedExpr
      return switch cur.expr {
        case TCast(e1, null) if (!shouldPreserveImplicitCast(cur)):
          loop(e1);
        case TMeta(_, e1):
          loop(e1);
        case TObjectDecl(_):
          with(cur, TParenthesis(cur));
        case _:
          cur;
      }
    return loop(e);
  }

  function emitAccessReceiver(receiver: TypedExpr): Void {
    emitPostfixOperand(wrapAccessReceiverObjectDecl(receiver));
  }

  /**
   * Emits the value that a member read, an index read, or a call follows.
   *
   * Why: `.name`, `[index]`, and `(arguments)` bind more tightly than
   * `await` and the other operators inside a raw syntax template. Without a
   * group, `switch await(load())` on an enum without arguments would print
   * `await load()._hx_index`: the index would come from the Promise, no case
   * would match, and the code after the switch would run as if no case
   * applied. `await(load())(1)` would call the Promise in the same way.
   *
   * What: a native `await` or a raw syntax template other than `{0}` is
   * printed inside parentheses (`TypeUtil.rawSyntaxReceiverNeedsParens`).
   * Every other value prints unchanged.
   *
   * How: field and index reads call this through `emitAccessReceiver`; enum
   * index and argument reads and call callees call it directly. The
   * TypeScript emitter uses it for its own callees (`emitCallCallee`) and
   * asks the same `TypeUtil` fact for its field and index reads
   * (`emitChainedAccessReceiver`).
   */
  function emitPostfixOperand(value: TypedExpr): Void {
    final group = rawSyntaxReceiverNeedsParens(value);
    if (group)
      write('(');
    emitValue(value);
    if (group)
      write(')');
  }

  /**
   * Emits a literal `js.Syntax.code` template through Genes-owned expressions.
   *
   * Why: delegating the entire raw-syntax call to Haxe's stock JS printer also
   * delegates each `{n}` argument. That printer uses flat internal names for
   * Haxe module-level fields, while Genes emits ESM imports and accesses those
   * fields through their imported module container. Mixing the two name plans
   * produces valid-looking output with an undefined identifier at runtime.
   *
   * What/How: the template follows Haxe's interpolation rules
   * (`RawCodeTemplate.parts`: `{{`/`}}` unescaping and OCaml integer
   * placeholders), and operator-expression arguments (`TBinop`, `TUnop`, `TIf`)
   * are wrapped in parentheses (`rawCodeValueNeedsParens`) just like stock Haxe
   * so `js.Syntax.code("{0} * 2", a + b)` prints `(a + b) * 2`. Each
   * placeholder value is expanded with this emitter's ordinary value path,
   * preserving dependency aliases, module-field access, temporary names, and
   * target-specific expression rules. The TypeScript emitter overrides only
   * `emitRawSyntaxTemplateValue` for its explicit-undefined boundary; parsing
   * and accessor ownership remain shared by both profiles. Non-literal or
   * argument-free forms return `false`. `emitSyntaxCode` then prints the
   * argument-free form, or reports the non-literal one.
   */
  public function emitSyntaxCodeWithArgs(args: Array<TypedExpr>): Bool {
    if (args.length <= 1)
      return false;
    final template = switch args[0].expr {
      case TConst(TString(value)):
        value;
      default:
        return false;
    }
    emitRawCodeTemplate(template, args[0].pos, args.slice(1), true);
    return true;
  }

  /**
   * Emits one raw-template placeholder using the active target's value rules.
   *
   * Classic JavaScript needs no special boundary behavior. TypeScript extends
   * this hook to retain literal JavaScript `undefined` instead of applying its
   * ordinary Haxe-null normalization while inside a raw syntax contract.
   */
  public function emitRawSyntaxTemplateValue(value: TypedExpr): Void {
    emitValue(value);
  }

  /**
   * Emits one `js.Syntax.code` call without help from Haxe's own printer.
   *
   * Why: Genes used to print only a literal template that has value
   * arguments. Every other call went to Haxe's stock JavaScript printer
   * (`genes.Context.expr` and `value`). Incremental generation cannot prove
   * that a module printed that way is unchanged, so one call such as
   * `js.Syntax.code("globalThis")` made its whole module be printed again
   * after every edit.
   *
   * What: three cases.
   *
   * - A literal template with values: `emitSyntaxCodeWithArgs` (Haxe's
   *   `RawCodeTemplate` rules plus operator parentheses via
   *   `rawCodeValueNeedsParens`).
   * - A literal template without values, such as
   *   `js.Syntax.code("[{{a: 1}}]")`: the text is printed with Haxe's rules
   *   (`RawCodeTemplate`), here `[{a: 1}]`. The bytes are the ones that
   *   Haxe's printer produced.
   * - A template that is not a string constant: the same error text that
   *   Haxe reports. It is raised as a `CompilerDiagnostic`, so the output
   *   transaction is rolled back.
   *
   * The template `this` needs no special case. Haxe prints it through a
   * fresh printer state, which always answers `this`; so does the plain text.
   *
   * See also: `tests/syntax-code-forms/README.md`.
   */
  function emitSyntaxCode(call: TypedExpr, args: Array<TypedExpr>): Void {
    if (emitSyntaxCodeWithArgs(args))
      return;
    if (args.length == 0) {
      CompilerDiagnostic.fail('Unknown js.Syntax method `code` with 0 arguments',
        call.pos);
    }
    emitRawCodeTemplate(literalCodeTemplate(args[0]), args[0].pos, []);
  }

  /**
   * Emits a legacy `__js__(template, values...)` call the way Haxe 4 prints it.
   *
   * Why: Haxe 4 treats `__js__` as an old name of `js.Syntax.code`. Genes
   * printed only the single-identifier form itself (`emitLegacyJsIdentifier`)
   * and gave every other call to Haxe's printer. Haxe 5 no longer knows the
   * helper and prints a call to a function `__js__` that does not exist.
   *
   * What: the template follows Haxe's rules (`RawCodeTemplate`), also with
   * values: `__js__("[{{a: {0}}}]", a)` prints `[{a: a}]`. Haxe puts
   * parentheses around a value that is a binary operation, a unary operation,
   * or a conditional, so `__js__("{0} * 2", a + b)` prints `(a + b) * 2`.
   * Genes does the same. Each value is printed by this emitter's value path,
   * as for `js.Syntax.code`, so an imported name uses the import that Genes
   * planned.
   *
   * One exception: when a value is not a plain expression (a `throw`, a
   * loop, a `switch`, a `try`, a block, a function), the whole call goes to
   * Haxe's printer, as it did before Genes printed `__js__`.
   * `isPlainRawCodeValue` explains why. `asStatement` tells which of Haxe's
   * two printer entries the caller used before, so the text stays the same.
   *
   * The single-identifier form stays silent, because old externs such as
   * hxnodejs use it and their user cannot change them. Every other form
   * keeps Haxe's deprecation warning; see `warnLegacyJs`.
   *
   * Limits: a value has Genes' text, not Haxe's. Often only the layout
   * differs, for example the array literal `[a, b]` (Haxe: `[a,b]`). In the
   * TypeScript profile the result can differ too: a value follows the
   * genes-ts rule for missing values, so an optional field `o.x` prints as
   * `(o.x ?? null)` and `__js__("{0} === undefined", o.x)` is `false` for a
   * missing field. `js.Syntax.code` with values does the same. The fixture
   * README lists every difference.
   */
  function emitLegacyJsCode(call: TypedExpr, callee: TypedExpr,
      args: Array<TypedExpr>, asStatement: Bool): Void {
    if (emitLegacyJsIdentifier(args))
      return;
    for (value in args.slice(1))
      if (!isPlainRawCodeValue(value)) {
        // See `isPlainRawCodeValue`: Haxe prints this call, as it always did.
        write(asStatement ? ctx.expr(call) : ctx.value(call));
        return;
      }
    warnLegacyJs(callee.pos);
    if (args.length == 0) {
      CompilerDiagnostic.fail('Unknown js.Syntax method `code` with 0 arguments',
        callee.pos);
    }
    emitRawCodeTemplate(literalCodeTemplate(args[0]), args[0].pos,
      args.slice(1), true);
  }

  /** Returns the text of a literal template, or reports Haxe's own error. */
  function literalCodeTemplate(template: TypedExpr): String {
    return switch template.expr {
      case TConst(TString(value)):
        value;
      default:
        CompilerDiagnostic.fail('The `code` argument for js.Syntax.code must be a string constant',
          template.pos);
    }
  }

  /**
   * Prints a template that follows Haxe's interpolation rules.
   *
   * `RawCodeTemplate.parts` owns the rules. This method prints the text
   * parts unchanged and each placeholder as its value. A placeholder without
   * a value gets Haxe's message and Haxe's position: the template literal,
   * moved forward by the number of template bytes before the placeholder.
   *
   * `groupOperators` selects Haxe's parentheses for operator-expression values.
   */
  function emitRawCodeTemplate(template: String, position: Position,
      values: Array<TypedExpr>, groupOperators = false): Void {
    for (part in genes.RawCodeTemplate.parts(template))
      switch part {
        case Text(text):
          write(text);
        case Placeholder(index, source, offset):
          if (index < 0 || index >= values.length)
            failRawCodePlaceholder(template, position, source, offset);
          final value = values[index];
          final group = groupOperators && rawCodeValueNeedsParens(value);
          if (group)
            write('(');
          emitRawSyntaxTemplateValue(value);
          if (group)
            write(')');
        case OversizedPlaceholder(source, offset):
          failRawCodePlaceholder(template, position, source, offset);
      }
  }

  function failRawCodePlaceholder(template: String, position: Position,
      source: String, offset: Int): Void {
    final info = Context.getPosInfos(position);
    final bytesBefore = haxe.io.Bytes.ofString(template.substr(0, offset))
      .length;
    CompilerDiagnostic.fail('Out-of-bounds special parameter: $source',
      Context.makePosition({
        file: info.file,
        min: info.min + bytesBefore,
        max: info.max
      }));
  }

  /**
   * Reports whether Genes may print a legacy `__js__` value itself.
   *
   * Why: before Genes sees a program, Haxe rewrites every expression so that
   * a statement never stands where a value is expected. `var x = try f()
   * catch (e) 0` becomes a `try` statement that assigns `x`. Genes' value
   * printer relies on that and is exercised only on such rewritten code.
   * Haxe does NOT rewrite the arguments of `__js__`, because it treats a call
   * of an unknown identifier as opaque. A `__js__` value can therefore hold a
   * `throw`, a loop, a `switch`, a block, or a function whose body was never
   * rewritten. Genes' value printer has no sound output for these: a `throw`
   * value, for example, made it call itself without end.
   *
   * What: a value is "plain" when it is built only from the expression kinds
   * that also reach Genes in ordinary code: constants, locals, field and
   * array reads, calls, `new`, unary and binary operations, conditionals,
   * array and object literals, parentheses, casts, metadata, and enum reads.
   * Anything else is not plain: a block, `var`, `for`, `while`, `switch`,
   * `try`, `throw`, `return`, `break`, `continue`, or a function expression.
   *
   * How: `emitLegacyJsCode` asks this for every value. If one value is not
   * plain, the whole call goes to Haxe's own printer, exactly as it did
   * before Genes printed `__js__`; `genes.HaxePrinterUse` then reports the
   * module. The list below names what is allowed, so a kind that a later
   * Haxe adds is declined until someone decides about it.
   *
   * See also: `tests/syntax-code-forms/src/syntaxcodeforms/LegacyJsStatements.hx`
   * holds one call for each kind that is declined.
   */
  static function isPlainRawCodeValue(value: TypedExpr): Bool {
    return switch value.expr {
      case TConst(_) | TLocal(_) | TArray(_, _) | TBinop(_, _, _) |
        TField(_, _) | TTypeExpr(_) | TParenthesis(_) | TObjectDecl(_) |
        TArrayDecl(_) | TCall(_, _) | TNew(_, _, _) | TUnop(_, _, _) |
        TIf(_, _, _) | TCast(_, _) | TMeta(_, _) | TEnumParameter(_, _, _) |
        TEnumIndex(_) | TIdent(_):
        var plain = true;
        value.iter(child -> if (plain && !isPlainRawCodeValue(child))
          plain = false);
        plain;
      default:
        false;
    }
  }

  /**
   * Emits one planned native-async `await` expression with the same grouping
   * rules previously applied through `js.Syntax.code('await {0}', value)`.
   */
  function emitNativeAwait(e: TypedExpr, value: TypedExpr): Void {
    emitExpressionPos(e);
    write('await ');
    final group = rawCodeValueNeedsParens(value);
    if (group)
      write('(');
    emitRawSyntaxTemplateValue(value);
    if (group)
      write(')');
  }

  /**
   * Reports whether Haxe prints a raw-code placeholder value inside parentheses.
   *
   * Haxe looks through casts and metadata, then groups a conditional, a
   * binary operation, and a unary operation (`gen_syntax` in `genjs.ml`).
   */
  static function rawCodeValueNeedsParens(value: TypedExpr): Bool {
    return switch value.expr {
      case TCast(inner, _) | TMeta(_, inner):
        rawCodeValueNeedsParens(inner);
      case TIf(_, _, _) | TBinop(_, _, _) | TUnop(_, _, _):
        true;
      default: rawSyntaxReceiverNeedsParens(value) || rawSyntaxOperandNeedsParens(value);
    }
  }

  /**
   * Repeats Haxe's deprecation warning for a `__js__` call.
   *
   * Why: Haxe's printer reported "__js__ is deprecated" when it printed the
   * call. Genes prints the call now, so it must report the warning, or the
   * author loses the hint that Haxe 5 has no `__js__`.
   *
   * How: `-D no-deprecation-warnings` turns it off, as it does in Haxe. One
   * position is reported once for each module, also when an emitter prints an
   * expression more than once.
   *
   * Limit: a macro cannot choose the class of a warning. Haxe therefore
   * treats this one as a general warning, and `-w -WDeprecated` or
   * `@:haxe.warning("-WDeprecated")` does not remove it. The text keeps the
   * `(WDeprecated)` prefix so that it reads as it did before.
   *
   * The incremental shadow records each reported warning for its module. A
   * later request that does not print the module again must still report
   * it; see `genes.incremental.GenerationCache`, "Print warnings".
   */
  function warnLegacyJs(position: Position): Void {
    if (Context.defined('no_deprecation_warnings'))
      return;
    final key = Std.string(position);
    if (legacyJsWarnings.exists(key))
      return;
    legacyJsWarnings.set(key, true);
    // Haxe prints the warning class before its own text; keep that spelling.
    final message = '(WDeprecated) __js__ is deprecated, use js.Syntax.code instead';
    genes.incremental.IncrementalShadow.printWarning(message, position);
    // The rolling replay audit prints a replayed module a second time, after
    // the request reported the stored warnings of that module; it records
    // the warning for its comparison, but it must not report it again.
    if (!genes.incremental.IncrementalShadow.auditing())
      Context.warning(message, position);
  }

  /**
   * Emits the table that `haxe.Resource` reads: `__resources__()`.
   *
   * Why: only Haxe's printer could produce this table.
   * Its bytes are simple, `[{ name : "n", data : "base64"}]`, but the ORDER
   * of several entries is the iteration order of a hash table inside the
   * Haxe compiler. A macro can read the resources (`Context.getResources`),
   * but not that order.
   *
   * What: with no resource or one resource there is no order to choose, so
   * Genes prints the table itself, byte-identical to Haxe. With two or more
   * resources Genes still asks Haxe's printer. Only the module
   * `haxe.Resource` contains this call, so at most that one module of a
   * build stays on Haxe's printer, and only when the build embeds two or
   * more resources. `genes.HaxePrinterUse` reports it.
   *
   * How: the data is unpadded standard base64, as `Codegen.bytes_serialize`
   * in the Haxe compiler writes it. It needs no escape, so it is written in
   * one piece; the name goes through the ordinary string printer. A name
   * that is not valid UTF-8 also stays on Haxe's printer.
   */
  function emitResources(callee: TypedExpr): Void {
    // Haxe has no cheaper question than this one: `getResources` copies every
    // resource into the macro interpreter, also when only the count matters.
    // It runs once in a build, for the module `haxe.Resource`.
    final resources = Context.getResources();
    final keys = [for (key in resources.keys()) key];
    if (keys.length == 0) {
      write('[]');
      return;
    }
    if (keys.length > 1) {
      emitResourcesWithHaxe(callee);
      return;
    }
    final key = keys[0];
    // Haxe 4.3.7 marks every key of this map as ASCII text, also when it
    // holds UTF-8 bytes. Reading one character of such a key stops the
    // compiler. Its bytes are correct, so decode them into a sound string.
    final keyBytes = haxe.io.Bytes.ofString(key);
    final name = keyBytes.toString();
    final data = resources.get(key);
    if (data == null || haxe.io.Bytes.ofString(name).compare(keyBytes) != 0) {
      emitResourcesWithHaxe(callee);
      return;
    }
    write('[{ name : ');
    emitString(name);
    write(', data : "');
    write(haxe.crypto.Base64.encode(data, false));
    write('"}]');
  }

  /**
   * Asks Haxe's own printer for the resource table. Besides this, only a
   * `__js__` call with a value that is not a plain expression still does so.
   */
  function emitResourcesWithHaxe(callee: TypedExpr): Void {
    write(ctx.value({expr: TCall(callee, []), pos: callee.pos, t: callee.t}));
  }

  /**
   * Emits the narrow legacy `__js__("identifier")` form used by older externs.
   *
   * Why: hxnodejs 10 exposes Node globals such as `process` and `console`
   * through Haxe's former `__js__` intrinsic. Haxe 5 leaves that call visible
   * in the typed tree, and delegating it prints a nonexistent `__js__` function
   * into generated TypeScript and JavaScript.
   *
   * What: this method accepts only one literal, ASCII JavaScript identifier
   * and returns `false` for every other call. It reports no deprecation
   * warning, because the author of a program cannot change such an extern.
   *
   * How: the validated identifier is written as the value that Haxe 4 already
   * produced. `emitLegacyJsCode` prints the calls with values, operators, or
   * other text, and reports nonliteral text.
   */
  function emitLegacyJsIdentifier(args: Array<TypedExpr>): Bool {
    if (args.length != 1)
      return false;
    final identifier = switch args[0].expr {
      case TConst(TString(value)): value;
      default: return false;
    }
    if (identifier.length == 0)
      return false;
    for (index in 0...identifier.length) {
      final code = identifier.charCodeAt(index);
      final letter = (code >= "A".code && code <= "Z".code)

        || (code >= "a".code && code <= "z".code);
      final allowed = letter
        || code == "_".code
        || code == "$".code
        || (index > 0 && code >= "0".code && code <= "9".code);
      if (!allowed)
        return false;
    }
    write(identifier);
    return true;
  }

  /** Emits one binary-operator operand with its hidden nullish or raw syntax grouped. */
  function emitBinopOperand(op: Binop, value: TypedExpr): Void {
    final wrap = binopOperandNeedsNullishParens(op, value)
      || (!op.match(OpAssign | OpAssignOp(_))
        && rawSyntaxOperandNeedsParens(value));
    if (wrap)
      write('(');
    emitValue(value);
    if (wrap)
      write(')');
  }

  /** Emits one unary-operator operand with its hidden nullish or raw syntax grouped. */
  function emitUnopOperand(op: Unop, value: TypedExpr): Void {
    final wrap = unopOperandNeedsNullishParens(op, value)
      || (!op.match(OpIncrement | OpDecrement
        #if (haxe_ver >= 4.2) | OpSpread #end)
        && rawSyntaxOperandNeedsParens(value));
    if (wrap)
      write('(');
    emitValue(value);
    if (wrap)
      write(')');
  }

  /** Emits a value grouping raw syntax operands (`js.Syntax.code`, etc.). */
  function emitRawSyntaxGroupedValue(value: TypedExpr): Void {
    final wrap = rawSyntaxOperandNeedsParens(value);
    if (wrap)
      write('(');
    emitValue(value);
    if (wrap)
      write(')');
  }

  /** Emits a value with an expected destination type, grouping raw syntax operands. */
  function emitRawSyntaxGroupedValueWithExpectedType(expected: Null<Type>,
      value: TypedExpr): Void {
    final wrap = rawSyntaxOperandNeedsParens(value);
    if (wrap)
      write('(');
    emitValueWithExpectedType(expected, value);
    if (wrap)
      write(')');
  }

  /**
   * Records the authored position that owns one emitted typed expression.
   *
   * Most expressions use their Haxe typed-tree position directly. A
   * `Genes.dynamicImport()` expansion is different: Haxe assigns its generated
   * promise chain to the macro implementation, while the compiler marker
   * carries the user's call range. Both classic and TypeScript emitters call
   * this shared helper so the authored mapping is recorded first.
   */
  function emitExpressionPos(expression: TypedExpr): Void {
    genes.incremental.RequestMeasure.printerNode();
    final dynamicImportMarker = CompilerInternal.dynamicImportExpansionMarker(expression);
    emitPos(dynamicImportMarker == null ? expression.pos : dynamicImportMarker.pos);
  }

  public function emitExpr(e: TypedExpr) {
    if (lexicalBindingUsePlan != null && activeBindingExpression != e) {
      final previous = activeBindingExpression;
      activeBindingExpression = e;
      emitExpr(e);
      activeBindingExpression = previous;
      return;
    }
    #if genes.lexical_binding_inventory
    if (CompilerInternal.lexicalBindingQueryMarkerCall(e) != null)
      return;
    #end
    // TypeArguments.call(...) uses a typed carrier so nested macro output keeps
    // each occurrence's witness. Classic JS emits only the original statement.
    final explicitTypeArgumentCall = genes.ExplicitTypeArguments.callSiteMarker(e);
    if (explicitTypeArgumentCall != null) {
      emitExpr(explicitTypeArgumentCall.value);
      return;
    }
    if (emitReactStateProjectedAccess(e))
      return;
    if (CompilerInternal.isSideEffectImportMarkerCall(e))
      return;
    final dynamicBinding = CompilerInternal.dynamicBindingDeclarationMarkerCall(e);
    if (dynamicBinding != null) {
      emitExpr(dynamicBinding.value);
      return;
    }
    if (nativeAsyncPlan != null) {
      switch nativeAsyncPlan.projection(e) {
        case AwaitValue(value):
          emitNativeAwait(e, value);
          return;
        case AnonymousFunction(_) | ReturnPayload(_) | null:
      }
    }
    emitExpressionPos(e);
    switch e.expr {
      case TConst(c):
        emitConstant(c);

      case TLocal(v):
        emitLocalVar(v);
      case TArray(e1, e2):
        emitAccessReceiver(e1);
        write('[');
        emitValue(e2);
        write(']');
      case TBinop(op, {expr: TField(x, f)}, e2) if (fieldName(f) == 'iterator'):
        emitAccessReceiver(x);
        emitField('iterator');
        writeSpace();
        writeBinop(op);
        writeSpace();
        emitBinopOperand(op, e2);
      case TBinop(op, e1, e2):
        switch op {
          case OpAssign | OpAssignOp(_):
            emitValue(e1);
            writeSpace();
            writeBinop(op);
            writeSpace();
            emitValueWithExpectedType(e1.t, e2);
          default:
            emitBinopOperand(op, e1);
            writeSpace();
            writeBinop(op);
            writeSpace();
            emitBinopOperand(op, e2);
        }
      case TField(x, f) if (fieldName(f) == "iterator" && isDynamicIterator(x)):
        switch (f) {
          case FStatic(c, cf):
            emitValue(x);
            emitField("iterator");
          default:
            ctx.addFeature("use.$iterator");
            write(runtimeTypeAccessor(registerType));
            write('.iterator(');
            emitValue(x);
            write(')');
        }
      case TUnop(op, postFix, fe = {expr: TField(x, f)})
        if (fieldName(f) == 'iterator' && isDynamicIterator(x)):
        switch postFix {
          case false:
            writeUnop(op);
            emitValue(x);
            write('.iterator');
          case true:
            emitValue(x);
            write('.iterator');
            writeUnop(op);
        }
      /*
        case TField(x, FClosure(Some({c:{cl_path:{a:[], b:"Array"}}}), {cf_name:"push"})):
          // see https://github.com/HaxeFoundation/haxe/issues/1997
          add_feature(ctx, "use.$arrayPush");
          add_feature(ctx, "use.$bind");
          print(ctx, "$bind(");
          gen_emitValue(ctx, x);
          print(ctx, ",$arrayPush");
       */
      case TField(x, FClosure(_, _.get() => {name: name})):
        final receiver = simpleBindReceiver(x);
        switch (receiver.expr) {
          case TConst(_) | TLocal(_):
            write(runtimeTypeAccessor(registerType));
            write('.bind(');
            emitValue(receiver);
            write(', ');

            emitValue(receiver);
            emitField(name);
            write(')');
          case _:
            // Todo: figure out this mess, also take care of selfCall
            write('(o=>');
            write(runtimeTypeAccessor(registerType));
            write('.bind(o, o');

            emitField(name);
            write('))(');
            emitValue(x);
            write(')');
        }
      case TEnumIndex(x):
        emitAccessReceiver(x);
        write("._hx_index");
      case TEnumParameter(x, f, i):
        emitAccessReceiver(x);
        emitField(switch f.type {
          case TFun(args, _): args[i].name;
          case _: throw 'assert';
        });
      case TField(_, FStatic(owner, _.get() => field))
        if (field.meta.has(':jsRequire')):
        emitJsRequireField(owner.get(), field);
      case TField(_, FStatic(ownerRef, fieldRef))
        if (currentModule != null
          && currentModule.resolveModuleFunction(ownerRef,
            fieldRef)?.isSourceModuleBinding == true
          && emitModuleFunctionSlotRead(ownerRef.get(), fieldRef.get())):
        // The hook printed the `Owner.field` slot read.
      case TField(_, FStatic(ownerRef, fieldRef))
        if (currentModule != null
          && currentModule.resolveModuleFunction(ownerRef,
            fieldRef)?.isSourceModuleBinding == true):
        final owner = ownerRef.get();
        final field = fieldRef.get();
        final request = currentModule.resolveModuleFunction(ownerRef, fieldRef);
        if (owner.module == currentModule.module)
          write(runtimeDirectBinding(request.requestedName));
        else
          write(runtimeTypeAccessor(TypeAccessor.forStaticFieldBinding(owner,
            field, request.requestedName)));
      case TField(_, FStatic(ownerRef, fieldRef))
        if (currentModule != null
          && DirectModuleBinding.isModuleFieldsOwner(ownerRef.get())
          && ModuleValuePlan.requestedName(fieldRef.get()) != null):
        final owner = ownerRef.get();
        final field = fieldRef.get();
        final requestedName = ModuleValuePlan.requestedName(field);
        if (owner.module == currentModule.module)
          write(runtimeDirectBinding(requestedName));
        else
          write(runtimeTypeAccessor(TypeAccessor.forStaticFieldBinding(owner,
            field, requestedName)));
      case TField(_, FStatic(_.get() => {
        pack: [],
        name: ''
      }, _.get().name => fname)):
        write(runtimeDirectBinding(fname));
      case TField(x, f) if (isSelfCallField(f)):
        emitValue(x);
      case TField(x, f):
        function skip(e: TypedExpr): TypedExpr
          return switch e.expr {
            case TCast(e1, null) if (!shouldPreserveImplicitCast(e)): skip(e1);
            case TMeta(_, e1): skip(e1);
            case TConst(TInt(_) | TFloat(_)) | TObjectDecl(_): with(e,
                TParenthesis(e));
            case _: e;
          }

        emitAccessReceiver(skip(x));
        switch f {
          case FStatic(_.get() => c, _):
            emitStaticField(c, fieldName(f));

          case FEnum(_), FInstance(_), FAnon(_), FDynamic(_), FClosure(_):
            emitField(fieldName(f));
        }

      case TTypeExpr(t):
        write(runtimeTypeAccessor(t));
      case TParenthesis(e1):
        write('(');
        emitValue(e1);
        write(')');
      case TMeta({name: name}, {expr: TFunction(f)})
        if (name == ':jsAsync' || name == 'jsAsync'):
        final valueIifeDepth = this.valueIifeDepth;
        final inLoop = this.inLoop;
        this.valueIifeDepth = 0;

        this.inLoop = false;
        write('async function (');
        emitFunctionArguments(f);
        write(') ');
        emitFunctionBody(f);
        this.valueIifeDepth = valueIifeDepth;
        this.inLoop = inLoop;
      case TMeta({name: ':loopLabel', params: [{expr: EConst(CInt(n))}]}, e):
        switch (e.expr) {
          case TWhile(_, _, _), TFor(_, _, _):
            write('_hx_loop' + n + ': ');
            emitExpr(e);
          case TBreak:
            write('break _hx_loop' + n);
          case _: throw 'assert';
        }
      case TMeta(_, e):
        emitExpr(e);
      case TReturn(e):
        switch e {
          case null: write('return');
          case eo:
            emitPos(e.pos);
            write('return ');
            emitValueWithExpectedType(currentReturnType, eo);
        }
      case TBreak:
        if (!inLoop)
          throw 'Unsupported';
        write('break');
      case TContinue:
        if (!inLoop)
          throw 'Unsupported';
        write('continue');
      case TBlock(el):
        write('{');
        increaseIndent();
        for (e in el)
          emitBlockElement(e);
        decreaseIndent();
        writeNewline();
        write('}');
      case TFunction(f):
        final valueIifeDepth = this.valueIifeDepth;
        final inLoop = this.inLoop;
        this.valueIifeDepth = 0;
        this.inLoop = false;
        write('function (');
        emitFunctionArguments(f);
        write(') ');
        emitFunctionBody(f);
        this.valueIifeDepth = valueIifeDepth;
        this.inLoop = inLoop;
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      }, [{expr: TConst(TString("$global"))}]):
        write(runtimeTypeAccessor(registerType));
        write(".$global");
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      }, args):
        emitSyntaxCode(e, args);
      case TCall(callee = {expr: TIdent('__js__')}, args):
        emitLegacyJsCode(e, callee, args, true);
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'genes.Genes'},
            _.get() => {name: 'ignore'}))
      }, [names, body]):
        withDirectImportLocals(names, () -> emitExpr(body));
      case TCall(callee, params):
        emitCall(callee, params, false, e);
      case TArrayDecl(el):
        write('[');
        final elementType = arrayElementType(currentExpectedValueType) ?? arrayElementType(e.t);
        for (e in join(el, write.bind(', ')))
          emitValueWithExpectedType(elementType, e);
        write(']');
      case TThrow(e):
        write('throw ');
        emitValue(e);
      case TVar(v, eo):
        emitVar(e, v, eo);
      case TNew(c, _, el):
        write(switch (c.get().constructor) {
          case null:
            'new ';
          case _.get() => cf if (cf.meta.has(':selfCall')):
            '';
          default:
            'new ';
        });
        write(runtimeTypeAccessor(TClassDecl(c)));
        write('(');
        for (e in join(el, write.bind(', ')))
          emitValue(e);
        write(')');
      case TIf(cond, e, eelse):
        write('if ');
        emitValue(cond);
        writeSpace();
        emitExpr(block(e));
        switch eelse {
          case null:
          case e2:
            emitPos(e2.pos);
            write(' else ');
            emitExpr(switch e2.expr {
              case TIf(_, _, _): e2;
              case _: block(e2);
            });
        }
      case TUnop(op, false, e):
        writeUnop(op);
        emitUnopOperand(op, e);
      case TUnop(op, true, e):
        emitUnopOperand(op, e);
        writeUnop(op);
      case TWhile(cond, e, true):
        final inLoop = this.inLoop;
        this.inLoop = true;
        write('while ');
        emitValue(cond);
        writeSpace();
        emitExpr(e);
        this.inLoop = inLoop;
      case TWhile(cond, e, false):
        final inLoop = this.inLoop;
        this.inLoop = true;
        write('do {');
        increaseIndent();
        writeNewline();
        emitExpr(e);
        decreaseIndent();
        writeNewline();
        write('} while ');
        emitValue(cond);
        this.inLoop = inLoop;
      case TObjectDecl(fields):
        write('{');
        final objectType = currentExpectedValueType != null ? currentExpectedValueType : e.t;
        for (field in join(fields, write.bind(', '))) {
          emitPos(field.expr.pos);
          emitString(anonymousFieldName(objectType, field.name));
          write(': ');
          emitValueWithExpectedType(anonymousFieldType(objectType,
            field.name), field.expr);
        }
        write('}');
      case TFor(_, _, _):
        final inLoop = this.inLoop;
        this.inLoop = true;
        final lowered = requireTempPlan().loweredFor(e);
        final iteratorName = switch lowered.iterator {
          case ExistingIterator(local):
            localName(local);
          case TemporaryIterator(temp):
            write('$declare ' + getLocalIdent(temp.name) + ' = ');
            emitValue(temp.initializer);
            writeNewline();
            getLocalIdent(temp.name);
        };
        write('while (');
        write(iteratorName);
        write('.hasNext()) {');
        increaseIndent();
        writeNewline();
        write('' + localDeclaration(lowered.variable, true) + ' ');
        emitLocalVar(lowered.variable);
        write(' = ');
        write(iteratorName);
        write('.next()');
        writeNewline();
        emitBlockElement(lowered.body);
        decreaseIndent();
        writeNewline();
        write('}');
        this.inLoop = inLoop;
      case TTry(etry, [{v: v, expr: ecatch}]):
        write('try ');
        emitExpr(etry);
        write('catch (');
        emitLocalVar(v);
        write(') ');
        emitExpr(ecatch);
      case TTry(_):
        throw 'Unhandled try/catch, please report';
      case TSwitch(cond, cases, def):
        emitSwitch(cond, cases, def, e -> emitBlockElement(e));
      case TCast(e, null):
        emitExpr(e);
      case TCast(e1, t):
        write(runtimeTypeAccessor(bootType));
        write('.__cast(');
        emitValue(e1);
        write(', ');
        write(runtimeTypeAccessor(t));
        write(')');
      case TIdent("$hxEnums"):
        writeGlobalVar("$hxEnums");
      case TIdent("$hxClasses"):
        writeGlobalVar("$hxClasses");
      case TIdent(s):
        write(s);
      default:
    }
  }

  function emitFunctionArguments(f: TFunc) {
    for (arg in join(f.args, write.bind(', '))) {
      if (isRest(arg.v.t))
        write('...');
      emitLocalVar(arg.v);
      /* see getFunctionBody() and https://github.com/benmerckx/genes/issues/54 */
      // if (arg.value != null) {
      //   write(' = ');
      //   emitValue(arg.value);
      // }
    }
  }

  function emitCall(e: TypedExpr, params: Array<TypedExpr>, inValue: Bool,
      callExpression: Null<TypedExpr> = null) {
    if (emitPlannedTemplateLiteralCall(e, params))
      return;
    if (emitLeadingCommentCall(e, params))
      return;
    if (emitPlannedJsxCall(callExpression, e, params))
      return;
    final dynamicImportType = CompilerInternal.dynamicImportTypeMarkerPath(e,
      params);
    if (dynamicImportType != null) {
      emitDynamicImportType(dynamicImportType);
      return;
    }
    if (CompilerInternal.isDynamicImportMarkerCallee(e)) {
      final marker = CompilerInternal.dynamicImportMarkerCall(e, params);
      if (marker == null)
        CompilerDiagnostic.fail('GENES-DYNAMIC-IMPORT-MARKER-001: the compiler-owned dynamic '
          + 'import marker requires a literal module path and source range.',
          e.pos);
      emitPos(marker.pos);
      emitDynamicImportRequest(marker.path);
      return;
    }
    emitPos(e.pos);
    switch [e.expr, params] {
      case [TIdent('`trace'), [e, info]]:
        write('console.log(');
        switch info.expr {
          case TObjectDecl(posInfo(_) => info) if (info != null):
            write('"' + info.file + ':' + info.line + ':",');
          default:
        }
        emitValue(e);
        write(')');
      case [TCall(x, _), el] if (switch (x.expr) {
          case TIdent('__js__'): false;
          case _: true;
        }):
        write('(');
        emitValue(e);
        write(')(');
        for (e in join(el, write.bind(', ')))
          emitValue(e);
        write(')');
      case [
        TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: name})),
        args
      ]:
        emitSyntax(name, args,
          callExpression == null ? e.pos : callExpression.pos);
      case [TIdent("__resources__"), []]:
        emitResources(e);
      case [TIdent("__new__"), args]:
        emitSyntax("new_", args);
      case [TIdent("__instanceof__"), args]:
        emitSyntax("instanceof", args);
      case [TIdent("__typeof__"), args]:
        emitSyntax("typeof", args);
      case [TIdent("__strict_eq__"), args]:
        emitSyntax("strictEq", args);
      case [TIdent("__strict_neq__"), args]:
        emitSyntax("strictNeq", args);
      case [TIdent('__define_feature__'), [_, e]]:
        emitExpr(e);
      case [TIdent('__feature__'), [{expr: TConst(TString(f))}, eif]]:
        if (ctx.hasFeature(f))
          emitValue(eif);
      case [TIdent('__feature__'), [{expr: TConst(TString(f))}, eif, eelse]]:
        if (ctx.hasFeature(f))
          emitValue(eif)
        else
          emitValue(eelse);
      case [TField(x, f), []]
        if (fieldName(f) == "iterator" && isDynamicIterator(x)):
        ctx.addFeature("use.$getIterator");
        write(runtimeTypeAccessor(registerType));
        write('.getIterator(');
        emitValue(x);
        write(')');
      case [TConst(TSuper), args]:
        switch extendsExtern {
          case Some(t):
            write(runtimeTypeAccessor(t));
            write(args.length > 0 ? '.call(this, ' : '.call(this');
          case None:
            write('super[');
            write(runtimeTypeAccessor(registerType));
            write('.new](');
        }
        for (param in join(args, write.bind(', ')))
          emitValue(param);
        write(')');
      default:
        emitAccessReceiver(e);
        write('(');
        emitCallParams(e, params);
        write(')');
    }
  }

  /**
   * Prints a `genes.LeadingComment.value` marker as its comment and value.
   *
   * Why: tools that read the generated program, such as gettext extractors,
   * attach a block comment to the expression that directly follows it. The
   * marker must therefore disappear completely: the comment, a space, and the
   * value take the place of the call, in both output profiles.
   *
   * What: the value is emitted once, where the call was, with the same
   * destination type. A call is a primary expression, so a value that is not
   * one (an operator, a conditional, a function, an assertion) is grouped in
   * parentheses; otherwise `2 * marker(a + b)` would print as `2 * a + b`.
   * A Haxe call that prints as raw syntax, such as `genes.js.Async.await(x)`
   * (`await x`), is grouped too, so `marker(await(x)).length` prints
   * `(await x).length` rather than `await x.length`.
   *
   * How: `CompilerInternal.leadingCommentMarkerCall` decodes the marker. The
   * macro is its only producer and already checked the comment, so a failure
   * here means the internal marker was called directly; it stops before the
   * output transaction publishes anything. Returning `false` leaves every
   * other call on the ordinary path.
   */
  function emitLeadingCommentCall(callee: TypedExpr,
      arguments: Array<TypedExpr>): Bool {
    if (!CompilerInternal.isLeadingCommentMarkerCallee(callee))
      return false;
    final marker = CompilerInternal.leadingCommentMarkerCall(callee, arguments);
    if (marker == null)
      CompilerDiagnostic.fail('GENES-LEADING-COMMENT-MARKER-001: the compiler-owned leading-comment '
        +
        'marker requires a one-line string literal that holds text and cannot end the block comment, '
        + 'and one value; use genes.LeadingComment.value.',
        callee.pos);
    if (localBindingPlan != null
      && localBindingPlan.isRelocatedLeadingComment(callee)) {
      emitValue(marker.value);
      return true;
    }
    emitPos(callee.pos);
    write('/* ' + marker.text + ' */ ');
    // A call that prints as raw syntax, such as native `await x`, is not primary either.
    final group = !isPrimaryForLeadingComment(marker.value)
      || rawSyntaxReceiverNeedsParens(marker.value);
    if (group)
      write('(');
    emitValue(marker.value);
    if (group)
      write(')');
    return true;
  }

  /**
   * Emits any leading comments relocated from a `LeadingCommentMarker.__emit`
   * call onto a compiler-hoisted temporary's initializer (`genes-7zgc`).
   */
  function emitLeadingCommentsForVar(v: TVar, init: TypedExpr,
      emitInit: Void->Void): Void {
    final comments = localBindingPlan == null ? null : localBindingPlan.hoistedLeadingCommentsFor(v);
    if (comments == null || comments.length == 0) {
      emitInit();
      return;
    }
    for (comment in comments) {
      emitPos(comment.pos);
      write('/* ' + comment.text + ' */ ');
    }
    final group = !isPrimaryForLeadingComment(init)
      || rawSyntaxReceiverNeedsParens(init);
    if (group)
      write('(');
    emitInit();
    if (group)
      write(')');
  }

  /**
   * Reports whether a value prints as a primary expression, which can take a
   * call's place without parentheses: a constant, a local, a field or array
   * read, a call, a `new`, an array literal, a type reference, or an already
   * parenthesized value. Metadata and untyped casts are looked through,
   * because they print their inner value unchanged.
   */
  static function isPrimaryForLeadingComment(value: TypedExpr): Bool {
    return switch value.expr {
      case TMeta(_, inner) | TCast(inner, null):
        isPrimaryForLeadingComment(inner);
      // Syntax intrinsics can emit operators even without template arguments.
      // Keep their entire result together without parsing the raw text.
      case TCall({expr: TField(_, FStatic(owner, _))}, _)
        if (owner.get().module == 'js.Syntax'):
        false;
      case TCall({expr: TIdent('__js__' | '__typeof__')}, _):
        false;
      case TConst(_) | TLocal(_) | TField(_, _) | TArray(_, _) | TCall(_, _) |
        TNew(_, _, _) | TArrayDecl(_) | TTypeExpr(_) | TParenthesis(_) |
        TIdent(_):
        true;
      default:
        false;
    }
  }

  /**
   * Routes only the exact compiler marker through shared template semantics.
   *
   * Why/What: ordinary string concatenation must keep its historical spelling;
   * a validated marker alone opts into the stronger template contract. Returning
   * `false` leaves every unrelated call on the existing emitter path.
   *
   * How: `TemplateLiteralPlan` owns identity and carrier validation. This method
   * chooses no syntax itself, so the classic and TypeScript emitters consume the
   * same ordered chunks and values without re-parsing target text.
   */
  function emitPlannedTemplateLiteralCall(callee: TypedExpr,
      arguments: Array<TypedExpr>): Bool {
    if (templateLiteralPlan == null)
      return false;
    final intent = templateLiteralPlan.intentForCall(callee, arguments);
    if (intent == null)
      return false;
    emitTemplateLiteralIntent(intent);
    return true;
  }

  /**
   * Emits the classic-JS spelling for target-neutral string-template intent.
   *
   * Why: classic output cannot rely on TypeScript's contextual template-literal
   * inference, but it must execute the same values in the same order.
   *
   * What/How: a static template stays a string literal; a dynamic template is
   * parenthesized concatenation beginning with a literal chunk. Each slot is
   * also parenthesized so an embedded operator cannot reassociate with the
   * surrounding `+` chain. Interpolations are already typed as `String`, are
   * printed once, and temporarily use their own expected type so an outer
   * destination cannot alter nested emission.
   */
  function emitTemplateLiteralIntent(intent: TemplateLiteralIntent): Void {
    emitPos(intent.pos);
    if (intent.values.length == 0) {
      emitString(intent.chunks[0]);
      return;
    }
    write('(');
    emitString(intent.chunks[0]);
    for (index in 0...intent.values.length) {
      write(' + (');
      final value = intent.values[index];
      emitValueWithExpectedType(value.t, value);
      write(') + ');
      emitString(intent.chunks[index + 1]);
    }
    write(')');
  }

  /** Emits one marker call through the shared semantic plan when applicable. */
  function emitPlannedJsxCall(callExpression: Null<TypedExpr>,
      callee: TypedExpr, arguments: Array<TypedExpr>): Bool {
    if (jsxPlan == null)
      return false;
    final intent = jsxPlan.intentForCall(callee, arguments);
    if (intent == null)
      return false;
    final marker = callExpression == null ? null : JsxPlan.unwrap(callExpression);
    if (marker != null && jsxSourcePropsConsumer != null)
      jsxSourcePropsConsumer.consumeMarker(marker);
    emitJsxIntent(intent, marker);
    return true;
  }

  /**
   * JavaScript lowering for target-neutral JSX intent.
   *
   * `.jsx` keeps source markup after Haxe types are erased. Classic `.js` and
   * plain `.ts` use the same React-compatible runtime contract. The TypeScript
   * emitter reuses the source-markup methods for `.tsx`, so syntax behavior
   * cannot drift between the two JSX-preserving profiles.
   */
  function emitJsxIntent(intent: JsxIntent,
      marker: Null<TypedExpr> = null): Void {
    if (jsxEmissionProfile == JavaScriptJsxAutomatic) {
      switch intent {
        case ElementIntent(tag, props, children, pos):
          emitPos(pos);
          emitJsxSourceElement(tag, props, children, marker);
        case FragmentIntent(children, pos):
          emitPos(pos);
          emitJsxSourceFragment(children);
      }
      return;
    }
    final runtime = requireJsxRuntimeBinding(intent);
    switch intent {
      case ElementIntent(tag, props, children, pos):
        emitPos(pos);
        write(runtime);
        write('.createElement(');
        emitValue(JsxPlan.tagExpression(tag));
        write(', ');
        emitClassicJsxProps(props);
        for (child in children) {
          write(', ');
          emitJsxChildValue(child);
        }
        write(')');
      case FragmentIntent(children, pos):
        emitPos(pos);
        write(runtime);
        write('.createElement(');
        write(runtime);
        write('.Fragment, null');
        for (child in children) {
          write(', ');
          emitJsxChildValue(child);
        }
        write(')');
    }
  }

  /** Shared syntax printer for type-preserving TSX and type-erased JSX. */
  function emitJsxSourceFragment(children: Array<JsxChildIntent>): Void {
    write('<>');
    emitJsxSourceChildren(children);
    write('</>');
  }

  /** Shared syntax printer for type-preserving TSX and type-erased JSX. */
  function emitJsxSourceElement(tag: JsxTagIntent,
      props: Array<JsxPropIntent>, children: Array<JsxChildIntent>,
      marker: Null<TypedExpr> = null): Void {
    switch tag {
      case DynamicIntrinsicTag(_):
        emitJsxDynamicIntrinsicElement(tag, props, children);
        return;
      default:
    }
    write('<');
    emitJsxSourceTagName(tag);
    emitJsxSourceAttributes(props, marker);
    if (children.length == 0) {
      write(' />');
      return;
    }
    write('>');
    emitJsxSourceChildren(children);
    write('</');
    emitJsxSourceTagName(tag);
    write('>');
  }

  function emitJsxDynamicIntrinsicElement(tag: JsxTagIntent,
      props: Array<JsxPropIntent>, children: Array<JsxChildIntent>): Void {
    final runtime = jsxRuntimeBinding;
    if (runtime == null)
      CompilerDiagnostic.fail('[GTS-JSX-CAPABILITY-005] Dynamic intrinsic '
        + 'tag has no planned JSX runtime namespace.',
        JsxPlan.tagExpression(tag).pos);
    write(runtime);
    write('.createElement(');
    emitValue(JsxPlan.tagExpression(tag));
    write(', ');
    emitClassicJsxProps(props);
    for (child in children) {
      write(', ');
      emitJsxChildValue(child);
    }
    write(')');
  }

  function emitJsxSourceTagName(tag: JsxTagIntent): Void {
    switch tag {
      case IntrinsicTag(name, _):
        write(name);
      case ComponentTag(expression):
        emitValue(expression);
      case DynamicIntrinsicTag(expression):
        CompilerDiagnostic.fail('[GTS-JSX-CAPABILITY-006] Dynamic intrinsic '
          + 'tag reached JSX tag-name printing instead of createElement.',
          expression.pos);
    }
  }

  function emitJsxSourceAttributes(props: Array<JsxPropIntent>,
      marker: Null<TypedExpr>): Void {
    for (prop in props) {
      switch prop {
        case SpreadProp(expression, source):
          write(' {...');
          emitJsxValue(expression, source);
          write('}');
        case NamedProp(name, value, source):
          write(' ');
          write(name);
          switch [source, JsxPlan.unwrap(value).expr] {
            case [DirectValue, TConst(TBool(true))]:
              // JSX boolean shorthand.
            case [DirectValue, TConst(TString(text))]:
              write('=');
              emitString(text);
            default:
              write('={');
              switch source {
                case RuntimeValuePath(root, path)
                  if (marker != null && jsxSourcePropsConsumer != null):
                  final local = jsxSourcePropsConsumer.localForFieldRead(marker,
                    root, path, name, value);
                  if (local == null) {
                    emitJsxValue(value, source);
                  } else {
                    emitTokenPos(value.pos);
                    // `emitLocalVar` writes only the allocated identifier. It
                    // must stay position-silent so the authored HXX value owns
                    // the sole mapping at this generated column.
                    emitLocalVar(local);
                    emitField(name);
                  }
                default:
                  emitJsxValue(value, source);
              }
              write('}');
          }
      }
    }
  }

  function emitJsxSourceChildren(children: Array<JsxChildIntent>): Void {
    for (child in children) {
      switch child {
        case ChildIntent(expression, source):
          final emittedExpression = source.match(DirectValue) ? sourceInlineJsxValue(expression) : expression;
          if (source.match(DirectValue)
            && JsxPlan.isMarkerCallExpression(emittedExpression)) {
            emitValue(emittedExpression);
            continue;
          }
          switch [source, JsxPlan.unwrap(expression).expr] {
            case [DirectValue, TConst(TString(value))]:
              write(value);
            default:
              write('{');
              emitJsxValue(expression, source);
              write('}');
          }
      }
    }
  }

  function emitClassicJsxProps(props: Array<JsxPropIntent>): Void {
    if (props.length == 0) {
      write('null');
      return;
    }
    write('{');
    for (prop in join(props, write.bind(', '))) {
      switch prop {
        case NamedProp(name, value, source):
          emitString(name);
          write(': ');
          emitJsxValue(value, source);
        case SpreadProp(expression, source):
          write('...');
          emitJsxValue(expression, source);
      }
    }
    write('}');
  }

  function emitJsxChildValue(child: JsxChildIntent): Void {
    switch child {
      case ChildIntent(expression, source):
        emitJsxValue(expression, source);
    }
  }

  /** Emits an expression once, or reads the local path that already holds it. */
  function emitJsxValue(expression: TypedExpr, source: JsxValueSource): Void {
    switch source {
      case DirectValue:
        emitValue(sourceInlineJsxValue(expression));
      case RuntimeValuePath(root, path):
        emitValue(root);
        for (access in path) {
          switch access {
            case JsxObjectField(name):
              emitField(name);
          }
        }
    }
  }

  function requireJsxRuntimeBinding(intent: JsxIntent): String {
    if (jsxRuntimeBinding != null)
      return jsxRuntimeBinding;
    final pos = switch intent {
      case ElementIntent(_, _, _, found) | FragmentIntent(_, found): found;
    }
    return
      CompilerDiagnostic.fail('[GTS-JSX-CAPABILITY-004] JSX intent reached the expression '
      +
        'printer without a runtime namespace. This is a compiler planning error.',
      pos);
  }

  /**
   * Emits call arguments with their typed function-parameter context.
   *
   * Why: object literals passed directly to functions or methods can need the
   * destination parameter type to preserve anonymous-field metadata such as
   * `@:native("...")`. A common example is `Array<T>.push({ ... })`, where the
   * literal should be emitted as a `T` even though its own inferred anonymous
   * type no longer carries the target typedef metadata.
   *
   * How: use the callee's typed `TFun` signature as contextual emission state
   * for each argument. This does not cast or retype the expression; it only
   * gives object-literal emission access to the destination field contracts.
   */
  function emitCallParams(callee: TypedExpr, params: Array<TypedExpr>) {
    final expected = callParamTypes(callee);
    for (i in 0...params.length) {
      if (i > 0)
        write(', ');
      final expectedType = i < expected.length ? expected[i] : null;
      emitValueWithExpectedType(expectedType, params[i]);
    }
  }

  function callParamTypes(callee: TypedExpr): Array<Type> {
    return switch Context.follow(callee.t) {
      case TFun(args, _):
        [for (arg in args) arg.t];
      case TLazy(f):
        callParamTypes(with(callee, null, f()));
      default:
        [];
    }
  }

  function emitSyntax(method: String, args: Array<TypedExpr>,
      ?callPos: Position)
    switch method {
      case 'plainCode':
        if (args.length != 1)
          CompilerDiagnostic.fail('Unknown js.Syntax method `plainCode` with '
            + args.length
            + ' arguments',
            callPos == null ? Context.currentPos() : callPos);
        switch args[0].expr {
          case TConst(TString(code)):
            write(code);
          default:
            CompilerDiagnostic.fail('The `code` argument for js.Syntax.plainCode must be a string constant',
              args[0].pos);
        }
      case 'construct':
        write('new ');
        emitAccessReceiver(args[0]);
        write('(');
        for (arg in join(args.slice(1), write.bind(', ')))
          emitValue(arg);
        write(')');
      case 'instanceof':
        write('((');
        emitValue(args[0]);
        write(') instanceof ');
        emitRawSyntaxGroupedValue(args[1]);
        write(')');
      case 'typeof':
        write('typeof(');
        emitValue(args[0]);
        write(')');
      case 'strictEq':
        write('((');
        emitValue(args[0]);
        write(') === (');
        emitValue(args[1]);
        write('))');
      case 'strictNeq':
        write('((');
        emitValue(args[0]);
        write(') !== (');
        emitValue(args[1]);
        write('))');
      case 'delete':
        write('delete(');
        emitAccessReceiver(args[0]);
        write('[');
        emitValue(args[1]);
        write('])');
      case 'field':
        emitAccessReceiver(args[0]);
        write('[');
        emitValue(args[1]);
        write(']');
      default:
        throw 'Unknown js.Syntax method "$method"';
    }

  /**
   * Returns the innermost `TThrow` when `e` only terminates by throwing (through
   * inert wrappers) and therefore has no value to assign or return.
   */
  public static function unwrapThrowingValueLeaf(e: TypedExpr): Null<TypedExpr> {
    return switch e.expr {
      case TThrow(_):
        e;
      case TMeta(_, inner) | TParenthesis(inner) | TBlock([inner]) |
        TCast(inner, null):
        unwrapThrowingValueLeaf(inner);
      default:
        null;
    }
  }

  function asValue(expression: TypedExpr,
      assigner: (assign: TypedExpr->Void)->Void) {
    final result = requireTempPlan().loweredValue(expression).result;
    final valueIifeDepth = this.valueIifeDepth;
    final inLoop = this.inLoop;
    this.valueIifeDepth++;
    this.inLoop = false;
    function assign(e: TypedExpr) {
      final thrown = unwrapThrowingValueLeaf(e);
      if (thrown != null) {
        emitExpr(thrown);
        return;
      }
      write('' + result.name + ' = ');
      emitValue(e);
    }
    write("(function($this) {");
    increaseIndent();
    write('var ' + result.name);
    writeNewline();
    assigner(assign);
    writeNewline();
    write('return ' + result.name);
    decreaseIndent();
    write('})');
    this.valueIifeDepth = valueIifeDepth;
    this.inLoop = inLoop;
    write('(');
    emitThis();
    write(')');
  }

  function emitValue(e: TypedExpr): Void {
    if (lexicalBindingUsePlan != null && activeBindingExpression != e) {
      final previous = activeBindingExpression;
      activeBindingExpression = e;
      emitValue(e);
      activeBindingExpression = previous;
      return;
    }
    // Explicit type witnesses affect TS syntax only; classic JS erases the
    // compiler-owned carrier and emits the original runtime value unchanged.
    final explicitTypeArgumentCall = genes.ExplicitTypeArguments.callSiteMarker(e);
    if (explicitTypeArgumentCall != null) {
      emitValue(explicitTypeArgumentCall.value);
      return;
    }
    final dynamicBinding = CompilerInternal.dynamicBindingDeclarationMarkerCall(e);
    if (dynamicBinding != null) {
      emitValue(dynamicBinding.value);
      return;
    }
    if (nativeAsyncPlan != null) {
      switch nativeAsyncPlan.projection(e) {
        case AnonymousFunction(value):
          emitExpressionPos(e);
          write('async ');
          emitValue(value);
          return;
        case ReturnPayload(value):
          emitValue(value);
          return;
        case AwaitValue(value):
          emitNativeAwait(e, value);
          return;
        case null:
      }
    }
    if (emitReactStateProjectedAccess(e))
      return;
    if (CompilerInternal.isSideEffectImportMarkerCall(e)) {
      CompilerDiagnostic.fail('GENES-SIDE-EFFECT-IMPORT-CONTEXT-001: compiler marker must be a direct statement',
        e.pos);
      return;
    }
    emitExpressionPos(e);
    switch e.expr {
      case TMeta(_, e1):
        emitValue(e1);
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      }, args):
        emitSyntaxCode(e, args);
      case TCall(callee = {expr: TIdent('__js__')}, args):
        emitLegacyJsCode(e, callee, args, false);
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'genes.Genes'},
            _.get() => {name: 'ignore'}))
      }, [names, body]):
        withDirectImportLocals(names, () -> emitValue(body));
      case TCall(callee, params)
        if (Context.defined('genes.ts') && isNativeArrayRemovalCall(e)):
        // Only built-in Array removal crosses this undefined-to-null boundary.
        // Same-named user methods retain their declared Haxe result semantics.
        write('(');
        emitCall(callee, params, true, e);
        write(' ?? null)');
      case TCall(callee, params):
        emitCall(callee, params, true, e);
      case TReturn(_) | TBreak | TContinue:
        failStatementAsValue(e);
      case TCast(e1, null):
        emitValue(e1);
      /*case TCast(e1, t):
        print(ctx, '${ctx.type_accessor(TClassDecl(core.Type.null_class.with({cl_path:{a:["js"], b:"Boot"}})))}.__cast(');
        gen_value(ctx, e1);
        spr(ctx, " , ");
        spr(ctx, (ctx.type_accessor(t)));
        spr(ctx, ")"); */
      case TThrow(_):
        // A throw has no result to assign. Emit its statement once inside a
        // value wrapper; feeding it back into `emitValue` would recurse forever.
        asValue(e, _ -> emitExpr(e));
      case TVar(_), TFor(_, _, _), TWhile(_, _, _):
        failStatementAsValue(e);
      case TBlock([]): // Todo: hm?
        write('null');
      case TBlock([e]):
        emitValue(e);
      case TBlock(el):
        asValue(e, assign -> {
          for (element in el.slice(0, el.length - 1)) {
            emitExpr(element);
            write(';');
            writeNewline();
          }
          assign(el[el.length - 1]);
        });
      case TIf(cond, e, eo):
        final expected = currentExpectedValueType;
        emitRawSyntaxGroupedValue(cond);
        write(' ? ');
        emitRawSyntaxGroupedValueWithExpectedType(expected, e);
        write(' : ');
        switch eo {
          case null:
            write('null');
          case e:
            emitRawSyntaxGroupedValueWithExpectedType(expected, e);
        }
      case TSwitch(cond, cases, def):
        asValue(e, assign -> {
          emitSwitch(cond, cases, def, assign, false, true);
        });
      case TTry(etry, [{v: v, expr: ecatch}]):
        asValue(e, assign -> {
          write('try {');
          increaseIndent();
          writeNewline();
          assign(etry);
          decreaseIndent();
          writeNewline();
          write('} catch (');
          emitLocalVar(v);
          write(') {');
          increaseIndent();
          writeNewline();
          assign(ecatch);
          decreaseIndent();
          writeNewline();
          write('}');
        });
      default:
        emitExpr(e);
    }
  }

  /**
   * Stops the build when a statement stands where a value is expected.
   *
   * Why: Haxe rewrites ordinary code so that this never happens, and
   * `isPlainRawCodeValue` keeps the one known exception, `__js__` values,
   * away from this printer. This arm used to print the same expression again
   * without end, which ended the build with "Stack overflow" and no source
   * position. If another path ever reaches it, the author now gets the
   * position of the expression.
   */
  function failStatementAsValue(expression: TypedExpr): Void {
    CompilerDiagnostic.fail('GENES-VALUE-STATEMENT-001: Genes cannot print this statement where a value is expected',
      expression.pos);
  }

  /**
   * Emits a value with the type expected by its destination.
   *
   * Why: anonymous object literals can lose declaration metadata on their own
   * typed expression, while the destination type still knows field contracts
   * such as `@:native("...")`. Threading expected type context lets both JS and
   * TS emitters preserve external property names for local initializers,
   * assignments, nested object fields, conditional-expression branches, and
   * returns.
   *
   * How: this is only contextual emission state. It does not cast or retag the
   * Haxe expression; callees may consult `currentExpectedValueType` when they
   * need destination metadata that is absent from `expr.t`.
   */
  function emitValueWithExpectedType(expected: Null<Type>, expr: TypedExpr) {
    final previous = currentExpectedValueType;
    currentExpectedValueType = expected;
    emitValue(expr);
    currentExpectedValueType = previous;
  }

  function emitFunctionBody(f: TFunc) {
    final previous = currentReturnType;
    currentReturnType = f.t;
    emitExpr(getFunctionBody(f));
    currentReturnType = previous;
  }

  function emitSwitch(cond: TypedExpr,
      cases: Array<{values: Array<TypedExpr>, expr: TypedExpr}>,
      def: Null<TypedExpr>, leaf: TypedExpr->Void,
      ?leafStartsWithNewline: Bool = true, ?isValueSwitch: Bool = false) {
    write('switch ');
    emitValue(cond);
    write(' {');
    increaseIndent();
    writeNewline();
    var hasClause = false;
    // Insert separators before later clauses. Emitting one after every clause
    // would eagerly indent a blank line before the switch's closing brace.
    function startClause() {
      if (hasClause)
        writeNewline();
      hasClause = true;
    }
    for (c in cases) {
      startClause();
      emitPos(c.expr.pos);
      for (v in c.values) {
        emitPos(v.pos);
        switch v.expr {
          case TConst(TNull):
            write('case null: case undefined:');
          default:
            write('case ');
            emitValue(v);
            write(':');
        }
      }
      increaseIndent();
      leaf(c.expr);
      writeNewline();
      write('break'); // Todo: implement needs_switch_break
      decreaseIndent();
    }
    switch def {
      case null:
      case e:
        startClause();
        emitPos(e.pos);
        write('default:');
        leaf(e);
    }
    decreaseIndent();
    writeNewline();
    write('}');
  }

  public function emitConstant(c: TConstant)
    switch (c) {
      case TInt(i):
        write('' + i);
      case TFloat(s):
        write('' + s);
      case TString(s):
        emitString(s);
      case TBool(b):
        write(if (b) 'true' else 'false');
      case TNull:
        write('null');
      case TThis:
        emitThis();
      case TSuper:
        write('super');
    }

  function emitThis() {
    if (valueIifeDepth == 0)
      write('this')
    else
      write("$this");
  }

  function emitBlockElement(e: TypedExpr, after = false) {
    #if genes.lexical_binding_inventory
    if (CompilerInternal.lexicalBindingQueryMarkerCall(e) != null)
      return;
    #end
    if (CompilerInternal.isSideEffectImportMarkerCall(e))
      return;
    if (skipsSourceInlineJsxDeclaration(e))
      return;
    emitPos(e.pos);
    switch e.expr {
      case TBlock(el):
        for (e in el)
          emitBlockElement(e, after);
      case TCall({expr: TIdent('__feature__')},
        [{expr: TConst(TString(f))}, eif]):
        if (ctx.hasFeature(f))
          emitBlockElement(eif, after);
      case TCall({expr: TIdent('__feature__')},
        [{expr: TConst(TString(f))}, eif, eelse]):
        if (ctx.hasFeature(f))
          emitBlockElement(eif, after)
        else
          emitBlockElement(eelse, after);
      case TFunction(_):
        emitBlockElement(with(e, TParenthesis(e)), after);
      case TObjectDecl(fl):
        for (field in fl)
          emitBlockElement(field.expr, after);
      case _:
        if (!after)
          writeNewline();
        emitExpr(e);
        write(';');
        if (after)
          writeNewline();
    }
  }

  function emitString(input: String) {
    writeQuotes();
    for (char in input)
      write(switch char {
        case '\n'.code: "\\n";
        case '\t'.code: "\\t";
        case '\r'.code: "\\r";
        case '"'.code: "\\\"";
        case '\\'.code: "\\\\";
        case code:
          if (code < 32) "\\x"
            + StringTools.hex(code, 2) else String.fromCharCode(code);
      });
    writeQuotes();
  }

  function emitFieldName(f: FieldAccess) {
    write(fieldName(f));
  }

  /**
   * Emits a field-level package binding from its exact typed owner.
   *
   * Import form, exported root, and dotted member suffix were normalized by
   * dependency planning. Re-reading metadata here would lose the collision-safe
   * local and could choose another same-named export, so this emitter performs
   * only an origin lookup and prints the resolved accessor.
   */
  function emitJsRequireField(owner: haxe.macro.Type.ClassType,
      field: haxe.macro.Type.ClassField) {
    write(runtimeTypeAccessor(TypeAccessor.forStaticField(owner, field)));
  }

  function transformIdent(name: String) {
    return if (IdentifierPolicy.isKeyword(name)) "$" + name; else name;
  }

  function emitIdent(name: String) {
    write(transformIdent(name));
  }

  function emitLocalIdent(name: String) {
    write(getLocalIdent(name));
  }

  /** Returns the escaped spelling selected before source emission begins. */
  function localName(local: TVar): String {
    final raw = requireNamePlan().nameFor(local);
    return getLocalIdent(raw);
  }

  /** Emits a typed local by stable `TVar.id`, never by encounter-order text. */
  function emitLocalVar(local: TVar): Void {
    write(localName(local));
  }

  function requireTempPlan(): TempPlan {
    if (tempPlan != null)
      return tempPlan;
    throw '[GTS-TEMP-PLAN-002] Expression emission began before configureLowering.';
  }

  function requireNamePlan(): NamePlan {
    if (namePlan != null)
      return namePlan;
    throw '[GTS-NAME-PLAN-002] Expression emission began before configureLowering.';
  }

  function emitStaticField(c: ClassType, s: String)
    return switch s {
      case 'length' | 'name' if (!c.isExtern || c.meta.has(':hxGen')):
        write(".$" + s);
      case s: emitField(s);
    }

  function emitField(name: String) {
    if (isComputedMemberName(name))
      write(name)
    else if (IdentifierPolicy.isAsciiIdentifier(name)
      && !IdentifierPolicy.isKeyword(name))
      write('.' + name);
    else {
      write('[');
      emitString(name);
      write(']');
    }
  }

  public function emitMemberName(name: String) {
    if (isComputedMemberName(name))
      write(name);
    else if (IdentifierPolicy.isAsciiIdentifier(name)
      && !IdentifierPolicy.isKeyword(name))
      write(name);
    else {
      write('[');
      emitString(name);
      write(']');
    }
  }

  static function isComputedMemberName(name: String): Bool {
    return StringTools.startsWith(name, "[") && StringTools.endsWith(name, "]");
  }

  function simpleBindReceiver(e: TypedExpr): TypedExpr {
    return switch e.expr {
      case TCast(e1, null) if (!shouldPreserveImplicitCast(e)):
        simpleBindReceiver(e1);
      case TMeta(_, e1) | TParenthesis(e1):
        simpleBindReceiver(e1);
      case _:
        e;
    }
  }

  /**
   * Selects the strongest local declaration supported by the output profile.
   *
   * Why: Haxe's public typed-macro API does not expose source `final`, but the
   * complete typed module does show every ordinary local write. Printing an
   * initialized binding with no writes as `let` loses useful source information
   * and makes generated TypeScript or modern JavaScript look more mutable than
   * the Haxe program.
   *
   * What: an initialized local with no writes becomes `const` in the ES2015
   * profile. Mutable locals and declarations without an initializer retain the
   * surrounding `let`/`var` policy. Requiring the initializer is important:
   * JavaScript does not permit a bare `const name;` declaration.
   *
   * How: both implementation emitters call this shared helper from their
   * `TVar` path, so TypeScript, TSX, and classic ES2015 JavaScript agree on
   * mutability without re-scanning assignment syntax in either printer.
   */
  function localDeclaration(v: TVar, hasInitializer: Bool): String {
    #if (js_es == 6)
    return localBindingPlan != null
      && localBindingPlan.canUseConst(v, hasInitializer) ? 'const' : declare;
    #else
    return declare;
    #end
  }

  public function emitVar(declaration: TypedExpr, v: TVar,
      eo: Null<TypedExpr>) {
    if (emitReactStateProjectionDeclaration(declaration, v, eo))
      return;
    if (eo != null && emitSourceJsxPropsCarrier(declaration, v, eo))
      return;
    write('' + localDeclaration(v, eo != null) + ' ');
    emitLocalVar(v);
    switch (eo) {
      case null:
      case e:
        write(' = ');
        emitLeadingCommentsForVar(v, e,
          () -> emitValueWithExpectedType(v.t, e));
    }
  }

  /**
   * Emits one conventional JSDoc block without whitespace-only lines.
   *
   * Why: downstream formatters and bundlers indent empty comment lines, which
   * turns a visually blank hxdoc line into trailing whitespace even when the
   * direct Genes output was clean. What/How: every content line carries the
   * standard visible ` *` prefix. A block whose source lines all carry the
   * conventional leading `*` is normalized before that prefix is added. Empty
   * hxdoc lines therefore remain explicit comment lines, and generated source
   * reads like ordinary handwritten JS/TS.
   */
  public function emitComment(text: Null<String>) {
    if (text == null)
      return;
    final comment = text.trim();
    final lines = comment.split('\n');
    var usesSourceStarLeaders = false;
    var allContentUsesStarLeaders = true;
    for (line in lines) {
      final content = line.trim();
      if (content.length > 0) {
        usesSourceStarLeaders = true;
        if (content.charAt(0) != '*')
          allContentUsesStarLeaders = false;
      }
    }
    usesSourceStarLeaders = usesSourceStarLeaders && allContentUsesStarLeaders;
    write('/**\n');
    for (line in lines) {
      var content = line.trim();
      if (usesSourceStarLeaders && content.charAt(0) == '*') {
        content = content.substr(1);
        if (content.charAt(0) == ' ')
          content = content.substr(1);
      }
      for (i in 0...indent)
        write('\t');
      write(' *');
      if (content.length > 0)
        write(' ' + content);
      write('\n');
    }
    for (i in 0...indent)
      write('\t');
    write(' */');
    writeNewline();
  }

  public function writeUnop(op: Unop)
    write(switch (op) {
      case OpIncrement: "++";
      case OpDecrement: "--";
      case OpNot: "!";
      case OpNeg: "-";
      case OpNegBits: "~";
      #if (haxe_ver >= 4.2)
      case OpSpread: "...";
      #end
    });

  public function writeBinop(op: Binop)
    write(switch (op) {
      case OpAdd: '+';
      case OpMult: '*';
      case OpDiv: '/';
      case OpSub: '-';
      case OpAssign: '=';
      case OpEq: '==';
      case OpNotEq: '!=';
      case OpGte: '>=';
      case OpLte: '<=';
      case OpGt: '>';
      case OpLt: '<';
      case OpAnd: '&';
      case OpOr: '|';
      case OpXor: '^';
      case OpBoolAnd: '&&';
      case OpBoolOr: '||';
      case OpShr: '>>';
      case OpUShr: '>>>';
      case OpShl: '<<';
      case OpMod: '%';
      case OpAssignOp(op):
        writeBinop(op);
        '=';
      case OpInterval: '...';
      case OpArrow: '=>';
      case OpIn: ' in ';
      #if (haxe_ver >= 4.3)
      case OpNullCoal: '??';
      #end
    });

  public function writeNewline() {
    write('\n');
    for (i in 0...indent)
      write('\t');
  }

  /**
   * Starts a member line and inserts one clean separator for documentation.
   *
   * Why: two consecutive ordinary newline calls eagerly indent the empty line,
   * leaving invisible trailing tabs before documented members. What/How: the
   * separator is emitted as part of the newline sequence before indentation,
   * preserving source-map columns on the actual member line.
   */
  public function writeMemberNewline(hasDocumentation: Bool) {
    write(hasDocumentation ? '\n\n' : '\n');
    for (i in 0...indent)
      write('\t');
  }

  function writeSpace()
    write(' ');

  function writeQuotes()
    write('"');

  function writeKeyword(keyword: String)
    write(keyword);

  function writeGlobalVar(name) {
    write(runtimeTypeAccessor(registerType));
    switch (name) {
      case "$hxEnums":
        write(".hxEnums()");
      case "$hxClasses":
        write(".hxClasses()");
      default:
        write('.global(');
        emitString(name);
        write(')');
    }
  }

  static function typeAllowsNull(t: Type): Bool {
    return NullishContract.forType(t).haxeAllowsNull;
  }

  // Utilities

  public function increaseIndent()
    indent++;

  public function decreaseIndent()
    indent--;

  // ref: https://github.com/HaxeFoundation/haxe/blob/6eb36b2aa38591203005ea30f8334e41de292111/src/core/texpr.ml#L542-L546
  function getFunctionBody(f: TFunc) {
    return with(f.expr, switch f.expr {
      case {expr: TBlock(body)}:
        // insert a `if(arg == null) arg = value` for each arg with default value
        TBlock([
          for (arg in f.args)
            switch arg.value {
              case null | {expr: TConst(TNull)}:
                continue;
              case value:
                final ident = with(value, TIdent(localName(arg.v)));
                {
                  t: value.t,
                  pos: value.pos,
                  expr: TIf(with(value,
                    TParenthesis(with(value,
                      TBinop(OpEq, ident, with(value, TConst(TNull)))))),
                    with(value, TBinop(OpAssign, ident, value)), null),
                }
            }
        ].concat(body));
      case _: throw 'expected function body to be TBlock';
    });
  }

  function getLocalIdent(name: String) {
    return IdentifierPolicy.isUnavailableLocal(name) ? '$$$name' : name;
  }
}
