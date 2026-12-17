package genes;

#if macro
import haxe.ds.ObjectMap;
import haxe.macro.Type;
import genes.DynamicImportBindingPlan.DynamicImportBindingToken;
import genes.LexicalBindingUsePlan.LexicalBindingProfile;
import genes.react.ReactStateProjectionPlan;

using haxe.macro.TypedExprTools;

/** Selects naming policy without changing the shared local identities. */
enum abstract NamePlanProfile(String) to String {
  /** Preserve the compact Haxe/vanilla spelling used by classic Genes. */
  var ClassicStable = "classic-stable";

  /** Close TS function-scope collisions and improve safe generated names. */
  var TypeScriptReadable = "typescript-readable";
}

private typedef AllocationScope = {
  final counts: Map<String, Int>;
  final reserved: Map<String, Bool>;
  final used: Map<String, Bool>;

  /** The function whose body declares these locals; null at module level. */
  final owner: Null<TFunc>;

  /** Haxe local names of the member (or module code) around this scope. */
  final authored: AuthoredLocalNames;
}

/**
 * Every Haxe local name declared in one member, including its closures.
 *
 * Why: a local that cannot keep its own name gets a suffix (`label_1`). A
 * classic local keeps its Haxe name, so a suffix that another local of the
 * same function already spells (`final label_1`) would declare one name
 * twice, which JavaScript rejects. A closure can also read a local of the
 * enclosing function, or the enclosing function can be read from a closure;
 * a suffix equal to a local in either place would hide that local.
 *
 * What: the names of every `TVar`, function argument, loop variable, and
 * catch variable under the member's root expressions. The module scope uses
 * the roots of all module-level code.
 *
 * How: the names are collected on the first query only. Only a local that
 * cannot keep its own name asks, so most modules never walk them.
 */
private class AuthoredLocalNames {
  final roots: Array<TypedExpr>;
  var names: Null<Map<String, Bool>> = null;

  public function new(roots: Array<TypedExpr>) {
    this.roots = roots;
  }

  public function contains(name: String): Bool {
    var known = names;
    if (known == null) {
      known = [];
      for (root in roots)
        collect(root, known);
      names = known;
    }
    return known.exists(name);
  }

  static function collect(expression: TypedExpr,
      names: Map<String, Bool>): Void {
    switch expression.expr {
      case TVar(local, _):
        names.set(local.name, true);
      case TFunction(func):
        for (argument in func.args)
          names.set(argument.v.name, true);
      case TFor(local, _, _):
        names.set(local.name, true);
      case TTry(_, catches):
        for (entry in catches)
          names.set(entry.v.name, true);
      default:
    }
    genes.incremental.RequestMeasure.plannerNode();
    expression.iter(child -> collect(child, names));
  }
}

private typedef ObjectFieldLocalUse = {
  final local: TVar;
  final fieldName: String;
}

/**
 * Immutable emitted-name plan for every typed local in one module.
 *
 * Why: TypeScript naming previously depended on the order in which the printer
 * happened to encounter `TLocal` nodes. That mixed symbol identity, collision
 * repair, JSX/object readability heuristics, and formatting in one 5k-line
 * emitter. It also meant a formatting refactor could rename later locals.
 *
 * What: the plan maps stable `TVar.id` values to target-policy names. Classic
 * keeps the Haxe spelling. TS plans function-local collision suffixes and the
 * existing safe readability preferences before any source is written. In both
 * profiles a local never takes the name of an import binding or a same-module
 * direct binding that its function or a closure inside it reads: the local
 * gets the next free suffix instead (`jar` becomes `jar_1`), so the import
 * line and every public name stay the same. Such a suffix skips every Haxe
 * local name of the member (`AuthoredLocalNames`).
 *
 * How: `NamePlanBuilder` walks module expressions deterministically. Ordinary
 * Haxe blocks share their function allocation scope because historical Genes
 * can emit `var`; switch cases receive explicit child scopes because the TS
 * printer wraps them in braces. Nested functions receive independent counters.
 * Once built, printers perform lookup only—no name counters or preference maps
 * remain in either emitter.
 */
class NamePlan {
  final names: Map<Int, String>;
  final reactStateSetters: Map<Int, String>;
  final moduleBindings: Array<String>;

  public static function build(module: Module, temps: TempPlan,
      profile: NamePlanProfile, jsxEmitTsx = false): NamePlan {
    return new NamePlanBuilder(temps, profile, jsxEmitTsx, module.jsxPlan,
      module.reactStateProjectionPlan).build(module);
  }

  public function new(names: Map<Int, String>,
      reactStateSetters: Map<Int, String>, moduleBindings: Array<String>) {
    this.names = names;
    this.reactStateSetters = reactStateSetters;
    this.moduleBindings = moduleBindings.copy();
  }

  /** Returns a precomputed raw name; identifier escaping remains printer syntax. */
  public function nameFor(local: TVar): String {
    final planned = names.get(local.id);
    if (planned != null)
      return planned;
    throw '[GTS-NAME-PLAN-001] Missing emitted name for TVar '
      + local.id
      + ' ('
      + local.name
      + '). The typed expression must be added to NamePlan traversal.';
  }

  /** Returns locals emitted outside a function in deterministic order. */
  public function moduleBindingNames(): Array<String> {
    return moduleBindings.copy();
  }

  /** Returns the separately allocated dispatcher name for one projected State. */
  public function reactStateSetterFor(local: TVar): String {
    final planned = reactStateSetters.get(local.id);
    if (planned != null)
      return planned;
    throw '[GTS-NAME-PLAN-003] Missing React dispatcher name for TVar '
      + local.id
      + ' ('
      + local.name
      + ').';
  }
}

/**
 * Builds one immutable `TVar.id` projection without emitting target text.
 *
 * Why: Haxe local identity is stronger than a source spelling. Inline expansion
 * can create several distinct `TVar` values named `value`, while lowered record
 * and JSX expressions can expose mechanically correct but noisy names.
 *
 * What/How: each function receives an independent allocation scope, switch
 * cases receive child scopes matching the braces emitted by TS, and module
 * initializers share their historical module scope. Preferences are computed
 * from complete blocks before any local is allocated, so traversal and printer
 * formatting cannot retroactively rename a symbol.
 */
private class NamePlanBuilder {
  final temps: TempPlan;
  final profile: NamePlanProfile;
  final jsxEmitTsx: Bool;
  final jsxPlan: JsxPlan;
  final reactStateProjectionPlan: ReactStateProjectionPlan;
  final names: Map<Int, String> = [];
  final reactStateSetters: Map<Int, String> = [];
  final moduleBindings: Array<String> = [];
  final generatedCounts: Map<String, Int> = [];
  final plannedFunctions = new ObjectMap<TFunc, Bool>();
  var currentModule: Null<Module> = null;
  var runtimeBindingNames: Null<Map<String, Bool>> = null;

  public function new(temps: TempPlan, profile: NamePlanProfile,
      jsxEmitTsx: Bool, jsxPlan: JsxPlan,
      reactStateProjectionPlan: ReactStateProjectionPlan) {
    this.temps = temps;
    this.profile = profile;
    this.jsxEmitTsx = jsxEmitTsx;
    this.jsxPlan = jsxPlan;
    this.reactStateProjectionPlan = reactStateProjectionPlan;
  }

  public function build(module: Module): NamePlan {
    currentModule = module;
    final moduleRoots: Array<TypedExpr> = [];
    for (member in module.members)
      switch member {
        case MClass(cl, _, fields):
          for (field in fields)
            if (field.isStatic && field.expr != null
              && !field.expr.expr.match(TFunction(_)))
              moduleRoots.push(field.expr);
          if (cl.init != null)
            moduleRoots.push(cl.init);
        case MMain(expression):
          moduleRoots.push(expression);
        case MEnum(_, _) | MType(_, _):
      }
    final moduleScope = allocationScope(new AuthoredLocalNames(moduleRoots));
    final preferences: Map<Int, String> = [];
    for (member in module.members) {
      switch member {
        case MClass(cl, _, fields):
          // Methods are printed before static initializers in both profiles.
          for (field in fields) {
            if (field.expr == null)
              continue;
            switch field.expr.expr {
              case TFunction(func):
                planFunction(func, new AuthoredLocalNames([field.expr]));
              default:
            }
          }
          for (field in fields) {
            if (!field.isStatic || field.expr == null)
              continue;
            switch field.expr.expr {
              case TFunction(_):
              default:
                visit(field.expr, moduleScope, preferences, true);
            }
          }
          if (cl.init != null)
            visit(cl.init, moduleScope, preferences, true);
        case MMain(expression):
          visit(expression, moduleScope, preferences, true);
        case MEnum(_, _) | MType(_, _):
      }
    }
    return new NamePlan(names, reactStateSetters, moduleBindings);
  }

  /** Plans arguments and body locals in one independent function scope. */
  function planFunction(func: TFunc, authored: AuthoredLocalNames,
      ?fixedBindings: Map<String, Bool>): Void {
    if (plannedFunctions.exists(func))
      return;
    plannedFunctions.set(func, true);
    final bindings = inheritedFunctionBindings(func, fixedBindings);
    final scope = allocationScope(authored, bindings, func);
    final preferences: Map<Int, String> = [];
    reserveDirectBindings(func.expr, scope);
    for (argument in func.args)
      allocate(argument.v, scope, preferences, false);
    visit(func.expr, scope, preferences, false);
  }

  /**
   * Reserves synthetic dispatchers captured by this exact function body.
   *
   * A projected setter has no authored `TVar` of its own. Without this step, a
   * nested parameter can reuse its generated name and silently redirect an
   * outer `state.set(...)` call. Exact planned dispatcher accesses identify
   * every binding captured through this lexical scope, including accesses in
   * deeper functions whose closures must pass through it.
   */
  function inheritedFunctionBindings(func: TFunc,
      fixedBindings: Null<Map<String, Bool>>): Map<String, Bool> {
    final bindings: Map<String, Bool> = [];
    if (fixedBindings != null)
      for (name in fixedBindings.keys())
        bindings.set(name, true);
    reactStateProjectionPlan.forEachDispatcherCapturedByFunction(func,
      local -> {
        final setter = reactStateSetters.get(local.id);
        if (setter != null)
          bindings.set(setter, true);
      });
    return bindings;
  }

  /** Traverses typed expressions using the lexical scopes the printers expose. */
  function visit(expression: TypedExpr, scope: AllocationScope,
      preferences: Map<Int, String>, moduleContext: Bool): Void {
    switch expression.expr {
      case TBlock(elements):
        final blockPreferences = copyPreferences(preferences);
        if (profile == TypeScriptReadable)
          addObjectConstructionPreferences(elements, blockPreferences);
        if (jsxEmitTsx) {
          if (profile == TypeScriptReadable)
            addTsxElementPreferences(elements, blockPreferences);
        }
        for (element in elements)
          visit(element, scope, blockPreferences, moduleContext);
      case TVar(local, initializer):
        allocate(local, scope, preferences, moduleContext);
        if (initializer != null)
          visit(initializer, scope, preferences, moduleContext);
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'genes.Genes'},
            _.get() => {name: 'ignore'}))
      }, [{expr: TArrayDecl(bindings)}, {expr: TFunction(func)}]):
        final fixed: Map<String, Bool> = [];
        for (binding in bindings)
          switch binding.expr {
            case TConst(TString(encoded)):
              switch DynamicImportBindingPlan.decode(encoded) {
                case Declaration(_, _, _, localName, _) |
                  StaticField(_, _, _, localName, _):
                  fixed.set(localName, true);
                case null:
              }
            default:
          }
        planFunction(func, scope.authored, fixed);
      case TFunction(func):
        planFunction(func, scope.authored);
      case TFor(variable, iterator, body):
        visit(iterator, scope, preferences, moduleContext);
        allocate(variable, scope, preferences, moduleContext);
        visit(body, scope, preferences, moduleContext);
      case TTry(body, catches):
        visit(body, scope, preferences, moduleContext);
        for (entry in catches) {
          allocate(entry.v, scope, preferences, moduleContext);
          visit(entry.expr, scope, preferences, moduleContext);
        }
      case TSwitch(condition, cases, fallback):
        visit(condition, scope, preferences, moduleContext);
        for (entry in cases) {
          for (value in entry.values)
            visit(value, scope, preferences, moduleContext);
          visit(entry.expr,
            allocationScope(scope.authored, scope.reserved, scope.owner),
            preferences, moduleContext);
        }
        if (fallback != null)
          visit(fallback,
            allocationScope(scope.authored, scope.reserved, scope.owner),
            preferences, moduleContext);
      default:
        genes.incremental.RequestMeasure.plannerNode();
        expression.iter(child -> visit(child, scope, preferences,
          moduleContext));
    }
  }

  /**
   * Allocates one raw target-policy name exactly once.
   *
   * Haxe-generated `_gN` locals retain the historical module-wide suffix
   * sequence; ordinary TS locals use function/case counts; classic locals keep
   * their upstream spelling. Identifier escaping remains printer syntax and is
   * applied only after this identity-based lookup.
   */
  function allocate(local: TVar, scope: AllocationScope,
      preferences: Map<Int, String>, moduleContext: Bool): Void {
    if (names.exists(local.id))
      return;
    if (jsxEmitTsx && jsxPlan.isSourceInlineChild(local))
      return;
    if (jsxEmitTsx && profile == ClassicStable && preferences.exists(local.id)) {
      final preferred = preferences.get(local.id);
      final planned = allocateScopedName(scope, preferred);
      finishAllocation(local, planned, scope, moduleContext);
      return;
    }
    if (profile == ClassicStable) {
      final keepsName = !scope.reserved.exists(local.name)
        && !hidesRuntimeBinding(scope, local.name);
      final planned = keepsName ? local.name : allocateScopedName(scope,
        local.name);
      scope.used.set(planned, true);
      finishAllocation(local, planned, scope, moduleContext);
      return;
    }

    final temp = temps.tempForLocal(local);
    if (temp != null && temp.kind == HaxeGeneratedLocal) {
      final planned = allocateGeneratedName(scope, local.name);
      finishAllocation(local, planned, scope, moduleContext);
      return;
    }

    final baseName = preferences.exists(local.id) ? preferences.get(local.id) : local.name;
    final planned = allocateScopedName(scope, baseName);
    finishAllocation(local, planned, scope, moduleContext);
  }

  /** Freezes the local and its optional synthetic React dispatcher together. */
  function finishAllocation(local: TVar, planned: String,
      scope: AllocationScope, moduleContext: Bool): Void {
    names.set(local.id, planned);
    if (moduleContext)
      addModuleBinding(planned);
    if (!reactStateProjectionPlan.projectsLocal(local)
      || !reactStateProjectionPlan.usesDispatcher(local))
      return;
    final setterBase = 'set'
      + planned.substr(0, 1).toUpperCase()
      + planned.substr(1);
    final setter = allocateReactSetterName(local, scope, setterBase);
    // Classic normally preserves authored spelling unless an exact fixed name
    // is reserved. Reserve this generated binding so later locals cannot reuse
    // it even though they have no TVar identity of their own for the setter.
    scope.reserved.set(setter, true);
    reactStateSetters.set(local.id, setter);
  }

  function addModuleBinding(name: String): Void {
    if (moduleBindings.indexOf(name) == -1)
      moduleBindings.push(name);
  }

  static function countAndIncrement(counts: Map<String, Int>,
      name: String): Int {
    final count = counts.exists(name) ? counts.get(name) : 0;
    counts.set(name, count + 1);
    return count;
  }

  static inline function suffix(name: String, count: Int): String {
    return count == 0 ? name : '' + name + '_' + count;
  }

  static function allocationScope(authored: AuthoredLocalNames,
      ?reserved: Map<String, Bool>, ?owner: TFunc): AllocationScope {
    final inherited: Map<String, Bool> = [];
    if (reserved != null)
      for (name in reserved.keys())
        inherited.set(name, true);
    return {
      counts: [],
      reserved: inherited,
      used: [],
      owner: owner,
      authored: authored
    };
  }

  /**
   * Reserves exact same-module bare direct bindings before local allocation.
   *
   * This covers reads in the function's own body. A read in a nested closure
   * only matters for a local with that name, so `hidesRuntimeBinding` asks
   * the lexical plan about it when such a local is allocated.
   */
  function reserveDirectBindings(expression: TypedExpr,
      scope: AllocationScope): Void {
    if (currentModule == null || expression == null)
      return;
    switch expression.expr {
      case TFunction(_):
        return;
      case TField(_, FStatic(ownerRef, fieldRef)):
        final request = currentModule.resolveModuleFunction(ownerRef, fieldRef);
        if (request != null && request.isSourceModuleBinding
          && ownerRef.get().module == currentModule.module)
          scope.reserved.set(request.requestedName, true);
        final valueName = ModuleValuePlan.requestedName(fieldRef.get());
        if (valueName != null
          && DirectModuleBinding.isModuleFieldsOwner(ownerRef.get())
          && ownerRef.get().module == currentModule.module)
          scope.reserved.set(valueName, true);
      default:
    }
    genes.incremental.RequestMeasure.plannerNode();
    expression.iter(child -> reserveDirectBindings(child, scope));
  }

  /**
   * Whether a local named `candidate` in this scope would hide a module-level
   * runtime binding: an import, or a direct function or value of this module.
   *
   * Why: Haxe types `Store.jar()` as a static field read, but Genes emits it
   * as a call of the import binding `jar`. Haxe therefore sees no conflict
   * with a local `jar`. In JavaScript `const jar = await jar();` reads the
   * local before its initialization and throws a ReferenceError; strict
   * TypeScript reports TS2448. A closure inside the local's scope reads the
   * local too. A same-module direct function `direct` is emitted as a call of
   * the module binding `direct`, so a local `direct` hides it in the same way.
   * `reserveDirectBindings` moves that local only when its own function calls
   * `direct`; when only a closure calls it, the closure reaches the local and
   * throws a TypeError, or reads the local's value for a direct value.
   *
   * What: true only when the name is an import binding of this profile's
   * projection or a direct binding of this module, and the scope's function,
   * or a closure inside it, reads a runtime binding of that name. A local of
   * an unrelated function keeps its name.
   *
   * How: the set lookup keeps the common case free. Only a name match builds
   * `LexicalBindingUsePlan`, which records every runtime read with its scope.
   * Once built, that plan also makes each emitter assert that it prints only
   * reads the plan recorded, so this decision cannot rest on a missed read.
   * Renaming the local, not the binding, follows `reserveDirectBindings` and
   * keeps the import line and the module's declarations identical in both
   * profiles.
   */
  function hidesRuntimeBinding(scope: AllocationScope,
      candidate: String): Bool {
    final module = currentModule;
    if (module == null)
      return false;
    if (runtimeBindingNames == null) {
      final names: Map<String, Bool> = [];
      final projection = profile == TypeScriptReadable ? module.implementationProjection : module.runtimeProjection;
      for (name in projection.bindings.localBindingNames())
        names.set(name, true);
      // The module's own direct functions and values: the names that
      // `reserveDirectBindings` reserves for a direct read. An invalid request
      // only costs one plan query; the plan records no read of it.
      for (member in module.members)
        switch member {
          case MClass(owner, _, fields)
            if (DirectModuleBinding.isModuleFieldsOwner(owner)):
            for (field in Module.emittableFields(fields)) {
              final name = DirectModuleBinding.requestedNameFromField(field);
              if (name != null)
                names.set(name, true);
            }
          default:
        }
      runtimeBindingNames = names;
    }
    if (!runtimeBindingNames.exists(candidate))
      return false;
    return module.requestLexicalBindingUsePlan()
      .functionReadsRuntimeRoot(scope.owner, candidate,
        lexicalBindingProfile());
  }

  /**
   * Allocates one suffix that cannot collide with a fixed or prior binding.
   *
   * A local whose own name is reserved or hides a runtime binding must move.
   * Its suffix also skips every Haxe local name of the member, so it cannot
   * take the name of a later classic local (which keeps its Haxe spelling) or
   * of a local in an enclosing function or closure. TypeScript's ordinary
   * repeated-name suffixes keep their existing sequence.
   */
  function allocateScopedName(scope: AllocationScope,
      baseName: String): String {
    final mustMove = scope.reserved.exists(baseName)
      || hidesRuntimeBinding(scope, baseName);
    var count = scope.counts.exists(baseName) ? scope.counts.get(baseName) : 0;
    var candidate = suffix(baseName, count);
    while (scope.reserved.exists(candidate)
      || scope.used.exists(candidate)
      || hidesRuntimeBinding(scope, candidate)
      || (mustMove && scope.authored.contains(candidate))) {
      count++;
      candidate = suffix(baseName, count);
    }
    scope.counts.set(baseName, count + 1);
    scope.used.set(candidate, true);
    return candidate;
  }

  /** Allocates a synthetic setter without shadowing a finalized ESM import. */
  function allocateReactSetterName(local: TVar, scope: AllocationScope,
      baseName: String): String {
    var count = scope.counts.exists(baseName) ? scope.counts.get(baseName) : 0;
    var candidate = suffix(baseName, count);
    while (scope.reserved.exists(candidate)
      || scope.used.exists(candidate)
      || reactStateProjectionPlan.dispatcherConflicts(local, candidate,
        lexicalBindingProfile())) {
      count++;
      candidate = suffix(baseName, count);
    }
    scope.counts.set(baseName, count + 1);
    scope.used.set(candidate, true);
    return candidate;
  }

  inline function lexicalBindingProfile(): LexicalBindingProfile {
    return
      profile == TypeScriptReadable ? TypeScriptLexicalBindings : ClassicLexicalBindings;
  }

  /**
   * Preserves the module-wide `_gN` sequence without bypassing fixed names.
   */
  function allocateGeneratedName(scope: AllocationScope,
      baseName: String): String {
    var count = generatedCounts.exists(baseName) ? generatedCounts.get(baseName) : 0;
    var candidate = suffix(baseName, count);
    while (scope.reserved.exists(candidate) || scope.used.exists(candidate)
      || hidesRuntimeBinding(scope, candidate)) {
      count++;
      candidate = suffix(baseName, count);
    }
    generatedCounts.set(baseName, count + 1);
    scope.used.set(candidate, true);
    return candidate;
  }

  static function copyPreferences(source: Map<Int, String>): Map<Int, String> {
    final result: Map<Int, String> = [];
    for (key in source.keys())
      result.set(key, source.get(key));
    return result;
  }

  /** Plans readable field names without changing lowered evaluation order. */
  static function addObjectConstructionPreferences(elements: Array<TypedExpr>,
      preferences: Map<Int, String>): Void {
    final declarations: Map<Int, TVar> = [];
    final declarationOrder: Map<Int, Int> = [];
    final uses: Map<Int, Int> = [];

    for (index in 0...elements.length) {
      switch unwrap(elements[index]).expr {
        case TVar(local, _):
          declarations.set(local.id, local);
          declarationOrder.set(local.id, index);
        default:
      }
      countLocalUses(elements[index], uses);
    }

    for (index in 0...elements.length) {
      switch unwrap(elements[index]).expr {
        case TVar(objectLocal, initializer) if (initializer != null):
          final objectParts = numberedLocalName(objectLocal.name);
          if (objectParts == null || objectParts.index == null)
            continue;
          switch unwrap(initializer).expr {
            case TObjectDecl(fields):
              var foundFieldTemp = false;
              final fieldUses: Array<ObjectFieldLocalUse> = [];
              for (field in fields)
                collectObjectFieldLocalUses(field.expr, field.name, fieldUses);
              for (fieldUse in fieldUses) {
                final fieldLocal = fieldUse.local;
                final fieldParts = numberedLocalName(fieldLocal.name);
                if (fieldParts == null
                  || fieldParts.prefix != objectParts.prefix)
                  continue;
                final fieldIndex = fieldParts.index == null ? 0 : fieldParts.index;
                if (fieldIndex >= objectParts.index)
                  continue;
                if (!declarations.exists(fieldLocal.id)
                  || declarationOrder.get(fieldLocal.id) >= index)
                  continue;
                if ((uses.exists(fieldLocal.id) ? uses.get(fieldLocal.id) : 0) != 1)
                  continue;
                final preferred = preferredNameForObjectField(fieldUse.fieldName);
                if (preferred == null)
                  continue;
                preferences.set(fieldLocal.id, preferred);
                foundFieldTemp = true;
              }
              if (foundFieldTemp && isValidIdentifier(objectParts.prefix))
                preferences.set(objectLocal.id, objectParts.prefix);
            default:
          }
        default:
      }
    }
  }

  /** Plans readable TSX child names for single-use Haxe marker locals. */
  static function addTsxElementPreferences(elements: Array<TypedExpr>,
      preferences: Map<Int, String>): Void {
    final uses: Map<Int, Int> = [];
    for (element in elements)
      countLocalUses(element, uses);
    for (element in elements) {
      switch unwrap(element).expr {
        case TVar(local, initializer)
          if (initializer != null && isLowQualityTempName(local.name)
            && (uses.exists(local.id) ? uses.get(local.id) : 0) == 1):
          final preferred = preferredNameForJsxElement(initializer);
          if (preferred != null)
            preferences.set(local.id, preferred);
        default:
      }
    }
  }

  static function preferredNameForJsxElement(expression: TypedExpr): Null<String> {
    return switch unwrap(expression).expr {
      case TCall(callee, arguments):
        switch JsxPlan.markerName(callee) {
          case '__jsx':
            arguments.length == 3 ? preferredNameForJsxTag(arguments[0]) : null;
          case '__frag':
            'fragment';
          case _:
            null;
        }
      default:
        null;
    }
  }

  static function preferredNameForJsxTag(tag: TypedExpr): Null<String> {
    return switch unwrap(tag).expr {
      case TConst(TString(name)):
        preferredNameFromJsxTagString(name);
      case TLocal(local):
        sanitizePreferredName(local.name);
      default:
        null;
    }
  }

  static function preferredNameFromJsxTagString(tag: String): Null<String> {
    if (tag == null || tag.length == 0)
      return null;
    final parts = tag.split('-');
    var result = '';
    for (partValue in parts) {
      final part = sanitizePreferredName(partValue);
      if (part == null)
        continue;
      result += result.length == 0 ? part : part.substr(0, 1).toUpperCase()
        + part.substr(1);
    }
    return result.length == 0 ? null : result;
  }

  static function sanitizePreferredName(name: String): Null<String> {
    if (name == null || name.length == 0)
      return null;
    final result = new StringBuf();
    for (index in 0...name.length) {
      final code = name.charCodeAt(index);
      final valid = (code >= "a".code && code <= "z".code)
        || (code >= "A".code && code <= "Z".code)
        || (index > 0 && code >= "0".code && code <= "9".code)
        || code == "_".code
        || code == "$".code;
      if (valid)
        result.addChar(code);
    }
    final sanitized = result.toString();
    return sanitized.length == 0 ? null : sanitized;
  }

  static function collectObjectFieldLocalUses(expression: TypedExpr,
      fieldName: String, result: Array<ObjectFieldLocalUse>): Void {
    final direct = directLocalValue(expression);
    if (direct != null) {
      result.push({local: direct, fieldName: fieldName});
      return;
    }
    switch unwrap(expression).expr {
      case TObjectDecl(fields):
        for (field in fields)
          collectObjectFieldLocalUses(field.expr, field.name, result);
      default:
    }
  }

  static function directLocalValue(expression: TypedExpr): Null<TVar> {
    return switch unwrap(expression).expr {
      case TLocal(local): local;
      default: null;
    }
  }

  static function preferredNameForObjectField(name: String): Null<String> {
    if (name == null || name.length == 0)
      return null;
    final cleaned = name == "function" ? "fn" : name;
    return isValidIdentifier(cleaned) ? cleaned : null;
  }

  static function numberedLocalName(name: String): Null<{
    prefix: String,
    index: Null<Int>
  }> {
    if (name == null || name.length == 0)
      return null;
    var split = name.length;
    while (split > 0) {
      final code = name.charCodeAt(split - 1);
      if (code < "0".code || code > "9".code)
        break;
      split--;
    }
    final prefix = name.substr(0, split);
    if (prefix.length == 0)
      return null;
    return split == name.length ? {
      prefix: prefix,
      index: null
    } : {prefix: prefix, index: Std.parseInt(name.substr(split))};
  }

  static function countLocalUses(expression: TypedExpr,
      uses: Map<Int, Int>): Void {
    switch unwrap(expression).expr {
      case TLocal(local):
        uses.set(local.id,
          (uses.exists(local.id) ? uses.get(local.id) : 0) + 1);
      default:
    }
    genes.incremental.RequestMeasure.plannerNode();
    expression.iter(child -> countLocalUses(child, uses));
  }

  static function unwrap(expression: TypedExpr): TypedExpr {
    var current = expression;
    while (current != null) {
      switch current.expr {
        case TMeta(_, inner) | TParenthesis(inner) | TCast(inner, null):
          current = inner;
        default:
          return current;
      }
    }
    return expression;
  }

  static function isLowQualityTempName(name: String): Bool {
    if (name == "tmp")
      return true;
    if (!StringTools.startsWith(name, "tmp") || name.length == 3)
      return false;
    for (index in 3...name.length) {
      final code = name.charCodeAt(index);
      if (code < "0".code || code > "9".code)
        return false;
    }
    return true;
  }

  static function isValidIdentifier(name: String): Bool {
    if (name == null || name.length == 0)
      return false;
    final first = name.charCodeAt(0);
    if (!((first >= "a".code && first <= "z".code)
      || (first >= "A".code && first <= "Z".code)
      || first == "_".code
      || first == "$".code))
      return false;
    for (index in 1...name.length) {
      final code = name.charCodeAt(index);
      if (!((code >= "a".code && code <= "z".code)
        || (code >= "A".code && code <= "Z".code)
        || (code >= "0".code && code <= "9".code)
        || code == "_".code
        || code == "$".code))
        return false;
    }
    return true;
  }
}
#end
