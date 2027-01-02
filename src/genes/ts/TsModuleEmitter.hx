package genes.ts;

import genes.SourceMapGenerator.SourcePosition;
import genes.Dependencies;
import genes.CompilerDiagnostic;
import genes.CompilerInternal;
import genes.ExplicitTypeArguments;
import genes.ExplicitTypeArguments.ExplicitTypeArgument;
import genes.Module;
import genes.TypeAccessor;
import genes.Module.Field as GenesField;
import genes.Module.FieldKind;
import genes.es.ModuleEmitter as JsModuleEmitter;
import genes.dts.TypeEmitter;
import genes.util.Timer.timer;
import genes.util.TypeUtil;
import genes.PublicSurface;
import genes.PublicSurface.PublicMember;
import genes.PublicSurface.PublicMemberOwnership;
import genes.NullishContract;
import genes.DependencyPlan.DependencyModuleRequest;
import genes.NullishContract.NullishMissingValue;
import genes.NamePlan.NamePlanProfile;
import genes.TempPlan.LoweredForIterator;
import genes.JsxPlan;
import genes.JsxPlan.JsxCapabilityPolicy;
import genes.JsxPlan.JsxIntent;
import genes.JsxPlan.JsxChildIntent;
import genes.JsxPlan.JsxPropIntent;
import genes.JsxPlan.JsxTagIntent;
import genes.JsxPlan.JsxValueSource;
import genes.TemplateLiteralPlan.TemplateLiteralIntent;
import genes.JsonTypeSupport;
import genes.ModuleFunctionPlan.ModuleFunctionEntry;
import genes.CallableSignaturePlan;
import genes.ts.SignatureCache.CachedSig;
import genes.ts.TsBoundaryPlan.TsRuntimeByteCacheRead;
import genes.ts.TsBoundaryPlan.TsRuntimeByteCacheReadAction;
import genes.ts.TsIndexedAccessPlan.TsIndexedReceiverProjection;
import genes.ts.TsIndexedAccessPlan.TsIndexedTargetDecision;
import genes.ts.TsIndexedAccessPlan.TsIndexedReadProjection;
import genes.ts.TsIndexedAccessPlan.TsIndexedTargetProjection;
import genes.ts.TsIndexedAccessPlan.TsIndexedTargetWrapper;
import genes.react.ReactStateInitializationPlan;
import genes.ReactRefreshModulePlan;
import haxe.ds.Option;
import haxe.macro.Expr;
import haxe.macro.Type;
import genes.util.IteratorUtil.*;

using genes.util.TypeUtil;
using Lambda;
using haxe.macro.Tools;

typedef PrivateMethodCall = {
  final owner: ClassType;
  final field: ClassField;
  final receiver: Null<TypedExpr>;
}

/**
 * Minimal TS module emitter (M1):
 * - Emits `.ts` modules with ESM imports/exports
 * - Emits `export class` declarations (not `export const Foo = class Foo`)
 * - Adds enough type annotations for `tsc --noEmit` under `strict`
 *
 * This is intentionally incomplete. Expression coverage and richer typing land in later milestones.
 */
class TsModuleEmitter extends JsModuleEmitter {
  var emitTsMemberSourcePositions = true;
  var inJsxCarrierLiteral = false;

  /**
   * Which part of a module this emitter writes (`ReactRefreshModulePlan`).
   * `Whole` keeps the ordinary single-file output.
   */
  var refreshPart: ReactRefreshPart = Whole;

  /** Top-level bindings that the `Fields` part declared, in emitted order. */
  final refreshBindings: Array<ReactRefreshBinding> = [];

  final refreshBindingNames: Map<String, Bool> = [];

  /**
   * Returns the top-level bindings that this emitter declared while it wrote
   * the `Fields` part of a split React module. The `Components` part imports
   * them all and re-exports, as types only, the declarations with a type side
   * that one ordinary file exports.
   */
  public function reactRefreshBindings(): Array<ReactRefreshBinding> {
    return refreshBindings.copy();
  }

  /**
   * Records one top-level declaration of the `Fields` part.
   *
   * A declaration can be written in several pieces (an enum is a namespace,
   * a type and a function); only the first piece is recorded.
   */
  override function noteTopLevelBinding(name: String, isType: Bool,
      exported: Bool, typeSide = false): Void {
    if (!refreshPart.match(Fields) || refreshBindingNames.exists(name))
      return;
    refreshBindingNames.set(name, true);
    refreshBindings.push(new ReactRefreshBinding(name, isType,
      exported, isType || typeSide));
  }

  /**
   * In the sibling of a split React module, prints a same-module component as
   * a read of its `Owner.field` slot (`ReactRefreshModulePlan.readsThroughSlot`).
   *
   * The owner is a class of this same file, so its name is printed directly;
   * the planned expression bindings still name the direct function, which this
   * file does not declare.
   */
  override function emitModuleFunctionSlotRead(owner: ClassType,
      field: ClassField): Bool {
    if (!refreshPart.match(Fields) || moduleFunctionPlan == null
      || !ReactRefreshModulePlan.readsThroughSlot(owner, field, currentModule))
      return false;
    for (entry in moduleFunctionPlan.entriesFor(owner))
      if (entry.field.name == field.name) {
        emitIdent(TypeUtil.className(owner));
        emitField(entry.classPropertyName);
        return true;
      }
    return false;
  }

  /**
   * Writes `export ` before one top-level declaration when the module
   * exports it, or when it is in the sibling of a split React module: the
   * component file must be able to import every declaration.
   *
   * `typeSide` is true for a runtime declaration that also names a
   * TypeScript type (a class, an interface or an enum).
   */
  function writeTopLevelExport(name: String, isType: Bool, exported: Bool,
      typeSide = false): Void {
    noteTopLevelBinding(name, isType, exported, typeSide);
    if (exported || refreshPart.match(Fields))
      write('export ');
  }

  /**
   * Applies the shared compiler-internal provenance projection in TS mode.
   *
   * Why: the TS enum printer emits several merged type/value declarations, so
   * suppressing only the first token would still map invented constructors and
   * runtime assignments back to user source. What/How: the member loop scopes
   * this flag around the complete top-level type, and the inherited emitter
   * keeps mapping every neighboring ordinary member as before.
   */
  override public function emitPos(pos: SourcePosition) {
    if (emitTsMemberSourcePositions)
      super.emitPos(pos);
  }

  var jsxEmitTsx: Bool = false;
  var inAssignTarget: Bool = false;
  var currentAssignmentTarget: Null<TypedExpr> = null;
  var inTypeQueryEntityName: Bool = false;
  var currentClass: Null<ClassType> = null;
  var currentReturnIsVoidLike: Bool = false;
  var localTsTypeOverrides: Map<Int, String> = [];
  var narrowingPlan: Null<TsNarrowingPlan> = null;
  var boundaryPlan: Null<TsBoundaryPlan> = null;
  var indexedAccessPlan: Null<TsIndexedAccessPlan> = null;
  var reactStateInitializationPlan: Null<ReactStateInitializationPlan> = null;
  var currentCallableSignature: Null<CallableSignaturePlan> = null;
  var inRawSyntaxTemplate: Bool = false;
  var suppressedOptionalFieldTarget: Null<TypedExpr> = null;
  var suppressPromiseResolveNullThenableCast: Bool = false;

  /**
   * Type witnesses scoped to the value inside one compiler-owned carrier call.
   *
   * The carrier stores the checked Haxe types on the exact typed-AST occurrence,
   * so nested macro output cannot borrow facts through equal source positions or
   * stale process state. The previous scope is restored after the carried value,
   * and neither the carrier nor these witnesses reaches generated output.
   */
  var currentExplicitTypeArguments: Null<Array<ExplicitTypeArgument>> = null;

  function typeEmitsAny(t: Type): Bool {
    final fast = switch t {
      case TDynamic(null):
        true;
      case TInst(_.get() => cl, _)
        if (cl.module != null && cl.module.startsWith('haxe.macro')):
        true;
      case TType(_.get() => dt, _)
        if (dt.module != null && dt.module.startsWith('haxe.macro')):
        true;
      default:
        false;
    };
    if (fast)
      return true;

    final out = new StringBuf();
    final noop = function() {}
    final writer: genes.dts.TypeEmitter.TypeWriter = {
      write: out.add,
      writeNewline: noop,
      emitComment: function(_comment: String) {},
      increaseIndent: noop,
      decreaseIndent: noop,
      emitPos: function(_pos) {},
      includeType: function(_type: Type) {},
      typeAccessor: ctx.typeAccessor,
      typeParameterName: parameter -> parameter.name
    };
    TypeEmitter.emitType(writer, t);
    return out.toString() == 'any';
  }

  /**
   * Whether one authored null literal already matches an exact TS projection.
   *
   * This is intentionally narrower than general union parsing. It only removes
   * a compiler-inserted assertion when the actual expression is literally
   * `null` and the expected Haxe boundary prints as exactly `null`. Nullable
   * locals flowing to ordinary non-null parameters retain their existing
   * strict-TypeScript safeguard. The shared literal check unwraps only inert
   * compile-time wrappers; a checked `cast(value, Type)` remains executable.
   */
  function acceptsExactProjectedNull(expected: Type, actual: TypedExpr): Bool {
    return TypeUtil.isNullConstant(actual)
      && explicitTypeProjection(expected) == 'null';
  }

  /**
   * Reads an explicit host projection without invoking the type printer.
   *
   * Why: expression emission runs after dependency planning, so probing a
   * general imported type through `TypeEmitter` can request an unplanned
   * accessor. What: only metadata owned by the expected nominal type is
   * relevant to the exact-null exception. How: inspect instance/abstract
   * metadata directly and unwrap only compiler-lazy shells; typedefs remain
   * their own named TypeScript boundary rather than borrowing an underlying
   * projection.
   */
  static function explicitTypeProjection(type: Type): Null<String> {
    return TypeUtil.explicitTypeProjection(type);
  }

  /**
   * Decides whether a raw JavaScript `undefined` literal should become `null`.
   *
   * Why: ordinary Haxe nullable values use `null`, while JavaScript host APIs
   * often use `undefined`. genes-ts normally normalizes raw
   * `js.Syntax.code("undefined")` into `null` when the surrounding Haxe type is
   * nullable, preserving Haxe runtime expectations under TS strict null checks.
   *
   * What/How: `genes.ts.Undefinable<T>` and `genes.ts.Unknown` are explicit
   * boundary contracts where `undefined` is semantically meaningful. For those
   * types, and for expected/return contexts of those types, keep the real
   * JavaScript `undefined` value instead of collapsing it to Haxe `null`.
   */
  function shouldNormalizeUndefinedToNull(t: Type): Bool {
    final value = NullishContract.forType(t);
    final expectedPreserves = currentExpectedValueType != null
      && NullishContract.forType(currentExpectedValueType).preservesUndefined;
    final returnPreserves = currentReturnType != null
      && NullishContract.forType(currentReturnType).preservesUndefined;
    return !isVoidLike(t)
      && value.shouldNormalizeRawUndefinedToNull()
      && !expectedPreserves
      && !returnPreserves;
  }

  function shouldNormalizeOptionalFieldRead(e: TypedExpr): Bool {
    final expected = currentExpectedValueType;
    final field = nullishFieldContract(e);
    return field != null
      && field.normalizeUndefinedReadToNull
      && expected != null
      && NullishContract.forType(expected).haxeAllowsNull
      && !NullishContract.forType(expected).preservesUndefined
      && !isNarrowedOptionalField(e);
  }

  function nativeMapReadNeedsAssertion(e: TypedExpr): Bool {
    final expected = currentExpectedValueType;
    if (expected == null)
      return false;
    final mapRead = NullishContract.forNativeMapRead(e.t);
    final destination = NullishContract.forType(expected);
    return mapRead.missingValue == MissingAsNull
      && !destination.haxeAllowsNull && !destination.preservesUndefined;
  }

  /**
   * Writes one generated TypeScript module, or one part of a module that
   * `ReactRefreshModulePlan` splits for React Fast Refresh.
   *
   * `part` is `Whole` for ordinary output. For a split module, Generator
   * first writes `Fields` (every declaration except the components) and
   * then `Components` with the bindings that `Fields` declared.
   */
  public function emitTsModule(module: Module, importExtension: Null<String>,
      part: ReactRefreshPart = Whole) {
    final endTimer = timer('emitTsModule');
    refreshPart = part;
    moduleFunctionPlan = module.moduleFunctionPlan;
    moduleValuePlan = module.moduleValuePlan;
    jsxEmitTsx = genes.Genes.outExtension == '.tsx';
    configureLowering(module, TypeScriptReadable, jsxEmitTsx);
    configureTemplateLiterals(module.templateLiteralPlan);
    narrowingPlan = module.tsNarrowingPlan;
    boundaryPlan = module.tsBoundaryPlan;
    indexedAccessPlan = module.tsIndexedAccessPlan;
    #if genes.ts.indexed_access_inventory
    for (entry in indexedAccessPlan.inventoryEntries())
      haxe.macro.Context.info("[GTS-INDEX-INVENTORY] "
        + module.module
        + ":"
        + entry.ordinal
        + ":"
        + entry.description,
        entry.pos);
    #end
    final jsxPlan = module.jsxPlan;
    final jsxCapability = JsxCapabilityPolicy.current();
    final needsJsxNamespaceImport = jsxPlan.hasIntents
      || module.dependencyPlan.usesJsxNamespaceType;

    // Runtime and type-only bindings share one collision-safe allocator, while
    // only the ordered runtime request array controls ESM evaluation order.
    final projection = module.implementationProjection;
    reactStateInitializationPlan = module.plannedReactStateInitializations();
    final deps = projection.bindings;
    ctx.typeAccessor = type -> TypeAccessor.forTypeScript(type,
      deps.typeAccessor);
    configureJsx(jsxPlan, jsxCapability, deps);

    emitDirectivePrologue(module);
    if (haxe.macro.Context.defined('genes.banner')) {
      write(haxe.macro.Context.definedValue('genes.banner'));
      writeNewline();
    }

    // Some JSX runtimes expose `JSX` as a module export instead of a global
    // namespace. This optional type import keeps `JSX.Element` annotations
    // resolvable in both `.ts` and `.tsx` output without forcing a runtime
    // binding. A module can need the type even when it contains no markup, so
    // the typed dependency plan contributes independently from `JsxPlan`.
    final jsxImportSource = haxe.macro.Context.definedValue('genes.ts.jsx_import_source');
    if (needsJsxNamespaceImport && jsxImportSource != null
      && jsxImportSource.length > 0) {
      write('import type {JSX} from ');
      emitString(jsxImportSource);
      writeNewline();
    }

    final endImportTimer = timer('emitImports');
    for (declaration in projection.declarations) {
      final requestPlan = declaration.requestPlan;
      final request = requestPlan.request;
      final where = request.external ? request.path : module.toPath(request.path);
      if (!declaration.typeOnly && requestPlan.bindings.length == 0)
        emitTsSideEffectImport(request, where, importExtension);
      else if (declaration.typeOnly
        || !emitReactRefreshSplitImports(module, request, where,
          [for (binding in requestPlan.bindings) binding], importExtension))
        emitTsImports(where, [for (binding in requestPlan.bindings) binding],
          importExtension, declaration.typeOnly);
    }
    emitReactRefreshPartImports(module, importExtension);
    endImportTimer();

    if (module.usesJsonTypes || JsonTypeSupport.dependenciesUseJsonTypes(deps)) {
      writeNewline();
      JsonTypeSupport.emitAliases(line -> {
        write(line);
        writeNewline();
      });
    }

    // Keep Genes behavior for js.Lib.global feature.
    final hasRuntimeCode = module.members.exists(m -> switch m {
      case MClass(cl, _, _) if (cl.isInterface): false;
      case MType(_, _): false;
      case _: true;
    });
    if (hasRuntimeCode && module.module != 'genes.Register'
      && ctx.hasFeature('js.Lib.global')) {
      writeNewline();
      write("const $global = ");
      write(runtimeTypeAccessor(TypeUtil.registerType));
      write(".$global");
      writeNewline();
    }

    for (member in module.members) {
      final memberProjection = Module.memberProjection(member);
      if (!memberProjection.emitImplementation)
        continue;
      final previousSourcePositions = emitTsMemberSourcePositions;
      emitTsMemberSourcePositions = memberProjection.emitSourcePosition;
      if (refreshPart.match(Components(_))) {
        // The component part holds only the component functions.
        switch member {
          case MClass(cl, _, fields) if (!cl.isInterface):
            emitTsModuleFunctions(cl);
            if (!DirectModuleBinding.canOmitSyntheticOwner(cl,
              Module.emittableFields(fields)))
              emitTsModuleFunctionBindings(cl);
          default:
        }
        emitTsMemberSourcePositions = previousSourcePositions;
        continue;
      }
      switch member {
        case MClass(cl, params, _) if (cl.isInterface):
          emitTsInterface(cl, params, memberProjection.exportImplementation);
        case MClass(cl, _, fields):
          final emittableFields = Module.emittableFields(fields);
          emitTsModuleFunctions(cl);
          emitTsModuleValues(cl);
          if (DirectModuleBinding.canOmitSyntheticOwner(cl, emittableFields))
            continue;
          final endClassTimer = timer('emitClass');
          emitTsClass(module.isCyclic, cl, emittableFields,
            memberProjection.exportImplementation,
            memberProjection.registerRuntimeType);
          endClassTimer();
          final endStaticsTimer = timer('emitStatics');
          emitTsStatics(module.isCyclic, cl, emittableFields);
          endStaticsTimer();
          emitInit(cl);
        case MEnum(et, _):
          final endEnumTimer = timer('emitEnums');
          emitTsEnum(et, memberProjection.exportImplementation,
            memberProjection.registerRuntimeType);
          endEnumTimer();
        case MType(def, params):
          emitTsTypeDefinition(def, params,
            memberProjection.exportImplementation);
        case MMain(e):
          writeNewline();
          emitExpr(e);
        default:
      }
      emitTsMemberSourcePositions = previousSourcePositions;
    }

    emitReactRefreshReexports();

    for (export in module.expose)
      emitTsExport(module, export, importExtension);

    return endTimer();
  }

  static function isReactJsxMarkerCallExpr(e: TypedExpr): Bool {
    return JsxPlan.isMarkerCallExpression(e);
  }

  static function isReactJsxMarkerCallee(callee: TypedExpr): Null<String> {
    return JsxPlan.markerName(callee);
  }

  static function unwrapExpr(e: TypedExpr): TypedExpr {
    var cur = e;
    while (cur != null) {
      switch cur.expr {
        case TMeta(_, e1):
          cur = e1;
        case TCast(e1, null):
          cur = e1;
        case TParenthesis(e1):
          cur = e1;
        default:
          return cur;
      }
    }
    return e;
  }

  /**
   * Writes the import from the sibling into the component file of a split
   * React module.
   *
   * The `Components` part imports every binding that `Fields` declared, so
   * the component bodies can use any declaration of their Haxe module. The
   * import comes after the ordinary imports, so the load order of other
   * modules does not change. The sibling never imports the component file
   * (see `ReactRefreshModulePlan.readsThroughSlot`).
   */
  function emitReactRefreshPartImports(module: Module,
      extension: Null<String>): Void {
    switch refreshPart {
      case Whole | Fields:
      case Components(bindings):
        final where = ReactRefreshModulePlan.siblingSpecifier(module, true);
        final values = [for (binding in bindings) if (!binding.isType) binding.name];
        final types = [for (binding in bindings) if (binding.isType) binding.name];
        if (values.length > 0)
          emitReactRefreshPartImport(values, where, extension, false);
        if (types.length > 0)
          emitReactRefreshPartImport(types, where, extension, true);
    }
  }

  /**
   * Returns the Haxe module that a `Genes.dynamicImport` path names. The
   * macro writes the path relative to the calling module, which is the
   * module that this emitter prints.
   */
  function dynamicImportTarget(path: String): Null<String> {
    if (currentModule == null)
      return null;
    final file = haxe.io.Path.normalize(haxe.io.Path.join([haxe.io.Path.directory(currentModule.path), path]));
    return file.split('/').join('.');
  }

  /**
   * Writes the `import()` of a `Genes.dynamicImport` request. For a module
   * that is split for React Fast Refresh, it loads both files and merges the
   * two namespaces, so the callback finds every binding of the Haxe module:
   *
   * ```ts
   * import("./Lazy.js").then(components => import("./Lazy.fields.js")
   *   .then(fields => ({...fields, ...components})))
   * ```
   *
   * The component file loads first, so it has set its slots
   * (`ReactRefreshModulePlan.readsThroughSlot`) before the callback runs.
   */
  override function emitDynamicImportRequest(path: String): Void {
    final target = dynamicImportTarget(path);
    if (target == null || currentModule.reactRefreshSplitOf(target) == null) {
      super.emitDynamicImportRequest(path);
      return;
    }
    final extension = Genes.runtimeImportExtension(Genes.outExtension);
    write('import(');
    emitString(path + extension);
    write(').then(components => import(');
    emitString(path + ReactRefreshModulePlan.FIELDS_SUFFIX + extension);
    write(').then(fields => ({...fields, ...components})))');
  }

  /**
   * Writes the namespace type of a `Genes.dynamicImport` binding. For a
   * module that is split for React Fast Refresh, the namespace is the merge
   * of both files (`emitDynamicImportRequest`), so the type is
   * `typeof import("./Lazy.js") & typeof import("./Lazy.fields.js")`.
   */
  override function emitDynamicImportType(path: String): Void {
    final target = dynamicImportTarget(path);
    if (target == null || currentModule.reactRefreshSplitOf(target) == null) {
      super.emitDynamicImportType(path);
      return;
    }
    write('(');
    super.emitDynamicImportType(path);
    write(' & ');
    super.emitDynamicImportType(path + ReactRefreshModulePlan.FIELDS_SUFFIX);
    write(')');
  }

  /**
   * Writes one `export {name} from` line of the module's public entries.
   *
   * When the source module is split for React Fast Refresh and the entry is
   * not one of its components, the value comes from the sibling
   * `X.fields.tsx`. An `import "./X.js"` comes first, so that the component
   * file loads and sets its slots before any code can call the value (see
   * `emitReactRefreshSplitImports`).
   */
  function emitTsExport(module: Module, export: ModuleExport,
      extension: Null<String>): Void {
    final from = module.toPath(export.module);
    final components = export.isType ? null : module.reactRefreshSplitOf(export.module);
    if (components == null || components.indexOf(export.name) >= 0) {
      emitExport(export, from, extension, export.isType);
      return;
    }
    writeNewline();
    write('import ');
    emitString(extension != null ? from + extension : from);
    emitExport(export, from + ReactRefreshModulePlan.FIELDS_SUFFIX, extension,
      false);
  }

  /**
   * Writes the value imports from a module that Genes splits for React Fast
   * Refresh, and returns true; returns false when the ordinary import is
   * right (an external module, a module that is one file, or only component
   * bindings).
   *
   * The component file `X.tsx` exports only its components, so each other
   * value comes from the sibling `X.fields.tsx`. Example, for `App` that
   * uses the component `Panel` and the class `Counter` of `Panel.hx`:
   *
   * ```ts
   * import {Panel} from "./Panel.js"
   * import {Counter} from "./Panel.fields.js"
   * ```
   *
   * The import of `X` comes first, also when no component is used
   * (`import "./Panel.js"`): it loads the sibling and then sets the slots
   * through which sibling code reads a component
   * (`ReactRefreshModulePlan.readsThroughSlot`). So module load order is the
   * same as with one file. Type-only imports keep the path of `X`, which
   * re-exports the types.
   */
  function emitReactRefreshSplitImports(module: Module,
      request: DependencyModuleRequest, where: String,
      bindings: Array<genes.Dependencies.Dependency>,
      extension: Null<String>): Bool {
    if (request.external)
      return false;
    final components = module.reactRefreshSplitOf(request.path);
    if (components == null)
      return false;
    final fromComponents = [];
    final fromFields = [];
    for (binding in bindings)
      switch binding.type {
        case DName if (components.indexOf(binding.name) < 0):
          fromFields.push(binding);
        default:
          fromComponents.push(binding);
      }
    if (fromFields.length == 0)
      return false;
    if (fromComponents.length > 0)
      emitTsImports(where, fromComponents, extension, false);
    else
      emitTsSideEffectImport(request, where, extension);
    emitTsImports(where + ReactRefreshModulePlan.FIELDS_SUFFIX, fromFields,
      extension, false);
    return true;
  }

  function emitReactRefreshPartImport(names: Array<String>, where: String,
      extension: Null<String>, typeOnly: Bool): Void {
    write(typeOnly ? 'import type {' : 'import {');
    write(names.join(', '));
    write('} from ');
    emitString(extension != null ? where + extension : where);
    writeNewline();
  }

  /**
   * Re-exports, from the `Components` part, the type side of every `Fields`
   * declaration that the ordinary single file exports: typedefs, and the
   * type of each class, interface and enum. Type-only imports of the module
   * (`import type {Model, PanelProps} from "./Panel.js"`) keep their path.
   *
   * `export type` creates no runtime export. It re-exports no runtime value. React Fast Refresh accepts an update of
   * this file only when each runtime export is a component or the same
   * object as before. An edit of the sibling makes new objects of all its
   * values, so a re-exported value would make the dev server reload the
   * page. Importers read those values from the sibling
   * (`emitReactRefreshSplitImports`).
   */
  function emitReactRefreshReexports(): Void {
    switch refreshPart {
      case Components(bindings):
        final types = [
          for (binding in bindings)
            if (binding.hasTypeSide && binding.wasExported) binding.name
        ];
        if (types.length > 0) {
          writeNewline();
          write('export type {' + types.join(', ') + '}');
          writeNewline();
        }
      default:
    }
  }

  function emitTsImports(where: String,
      imports: Array<genes.Dependencies.Dependency>, extension: Null<String>,
      typeOnly: Bool) {
    final named: Array<genes.Dependencies.Dependency> = [];
    for (def in imports)
      switch def.type {
        case genes.Dependencies.DependencyType.DAsterisk | genes.Dependencies.DependencyType.DDefault:
          emitTsImport([def], where, extension, typeOnly);
        default:
          named.push(def);
      }
    for (group in Dependencies.groupByImportAttribute(named))
      emitTsImport(group, where, extension, typeOnly);
  }

  /** Emits a bare ESM request from the shared runtime-order projection. */
  function emitTsSideEffectImport(request: DependencyModuleRequest,
      where: String, extension: Null<String>): Void {
    write('import');
    writeSpace();
    emitPos(request.pos);
    emitString(if (!request.external && extension != null)
      '$where$extension' else where);
    if (request.importAttributeType != null) {
      write(' with { type: ');
      emitString(request.importAttributeType);
      write(' }');
    }
    writeNewline();
  }

  function emitTsImport(what: Array<genes.Dependencies.Dependency>,
      where: String, extension: Null<String>, typeOnly: Bool) {
    write(typeOnly ? 'import type' : 'import');
    writeSpace();
    switch what {
      case [def = {type: genes.Dependencies.DependencyType.DAsterisk}]:
        emitPos(def.pos);
        write('* as ' + if (def.alias != null) def.alias else def.name);
      case [def = {type: genes.Dependencies.DependencyType.DDefault}]:
        emitPos(def.pos);
        write(if (def.alias != null) def.alias else def.name);
      case defs:
        write('{');
        for (def in join(defs, write.bind(', '))) {
          emitPos(def.pos);
          write(def.name
            + if (def.alias != null && def.alias != def.name) ' as '
              + def.alias else '');
        }
        write('}');
    }
    writeSpace();
    write('from');
    writeSpace();
    var isExternal = false;
    for (dependency in what)
      if (dependency.external) {
        isExternal = true;
        break;
      }
    emitString(if (!isExternal && extension != null) '$where$extension' else
      where);
    final importAttributeType = Dependencies.commonImportAttributeType(what);
    if (!typeOnly && importAttributeType != null) {
      write(' with { type: ');
      emitString(importAttributeType);
      write(' }');
    }
    writeNewline();
  }

  function emitTsStatics(checkCycles: (module: String) -> Bool, cl: ClassType,
      fields: Array<GenesField>) {
    // Emit typed declarations inside the class (for TS), then reuse JS emitter's
    // static initialization logic outside the class.
    //
    // NOTE: This is intentionally conservative to avoid semantic changes.
    // We only declare static fields here; actual initialization remains outside.

    // No-op for now: declarations are emitted in emitTsClass.
    super.emitStatics(checkCycles, cl, fields);
  }

  override function emitStatic(cl: ClassType, field: GenesField) {
    // Some TS special-cases for strict type-checking.
    // `unique symbol` statics must be `readonly`, but Haxe emits assignments after
    // the class body. Keep runtime behavior but silence TS on that assignment.
    if (field.tsType == 'unique symbol') {
      writeNewline();
      write('// @ts-ignore');
      writeNewline();
      emitPos(field.pos);
      emitIdent(TypeUtil.className(cl));
      emitField(staticName(cl, field));
      write(' = ');
      emitValueWithExpectedType(field.type, field.expr);
      return;
    }
    super.emitStatic(cl, field);
  }

  override function emitCall(e: TypedExpr, params: Array<TypedExpr>,
      inValue: Bool, callExpression: Null<TypedExpr> = null) {
    if (emitPlannedTemplateLiteralCall(e, params))
      return;
    if (emitLeadingCommentCall(e, params))
      return;
    if (emitPlannedJsxCall(callExpression, e, params))
      return;
    if (CompilerInternal.isUndefinablePresentMarkerCallee(e)) {
      final marker = CompilerInternal.undefinablePresentMarkerCall(e, params);
      if (marker == null)
        CompilerDiagnostic.fail('GENES-UNDEFINABLE-PRESENT-MARKER-001: the compiler-owned '
          + 'presence marker requires exactly one typed value.',
          e.pos);
      emitPos(e.pos);
      write('((');
      // Preserve the source value's own undefined contract before applying
      // the exact `T` assertion. The first, erased `!` also prevents TS2352
      // when TypeScript has over-narrowed a local to `undefined` because its
      // absence proof was stored in a separate boolean. The final assertion
      // restores the exact Haxe result, including a legitimate nested null.
      // An ambient destination must not turn an optional read into Haxe null
      // first. Group the complete operand separately: a conditional expression
      // has lower precedence than `! as T`, so relying on the outer assertion
      // parentheses would prove only its final branch.
      emitValueWithExpectedType(null, marker.value);
      write(')! as ');
      TypeEmitter.emitType(this, marker.resultType);
      write(')');
      return;
    }
    final privateMethod = privateMethodCall(e);
    if (privateMethod != null) {
      emitPrivateMethodCall(privateMethod, params);
      return;
    }
    switch [e.expr, params] {
      case [TConst(TSuper), args]:
        // Constructors (`new`) are implemented via the `[Register.new]` runtime
        // initializer. In TS output we still emit a normal `constructor`, but
        // `super(...)` calls inside Haxe constructor bodies must target the
        // initializer chain.
        emitPos(e.pos);
        switch extendsExtern {
          case Some(t):
            write(runtimeTypeAccessor(t));
            write(args.length > 0 ? '.call(this, ' : '.call(this');
          case None:
            // `[Register.new]` overload signatures are intentionally typed as
            // uncallable (`never[]`) to avoid forcing TS constructor signature
            // compatibility across inheritance. Use an unsafe cast here to
            // call the super initializer without leaking `any`.
            write(runtimeTypeAccessor(TypeUtil.registerType));
            write('.unsafeCast<Function>(');
            write('super[');
            write(runtimeTypeAccessor(TypeUtil.registerType));
            write('.new]');
            write(').call(this');
            if (args.length > 0) write(', ');
        }
        for (param in join(args, write.bind(', ')))
          emitValue(param);
        write(')');
        return;
      default:
    }
    // An annotated generic extern asks TypeScript to reuse Haxe's already
    // checked instantiation. This is intentionally declaration-driven: an
    // ordinary generic call keeps native TS inference, and classic JS never
    // enters this emitter. See `ExplicitTypeArguments` for validation and the
    // structural type-parameter binding contract.
    final explicitCallSite = currentExplicitTypeArguments;
    final declarationTypeArguments = ExplicitTypeArguments.forCall(e,
      explicitCallSite,
      currentModule == null ? null : currentModule.explicitTypeArgumentDeclarations());
    if (explicitCallSite != null && declarationTypeArguments != null) {
      // A carrier belongs to one direct call occurrence. Clear it as soon as
      // that call claims the witness so a nested call to the same extern field
      // cannot accidentally receive the outer call's type argument.
      currentExplicitTypeArguments = null;
    }
    final stateInitialization = reactStateInitializationPlan == null ? null : reactStateInitializationPlan.forCall(callExpression);
    // A callable replacement through either a projected React dispatcher or a
    // whole-State `state[1]` fallback names the State type explicitly so
    // TypeScript never mis-infers `Value` from React's updater union or a
    // narrower replacement such as `LabelFormatter` or `null`; see
    // `ReactStateProjectionPlan.callableReplacementType`.
    final callableReplacementType = stateInitialization != null
      || reactStateProjectionPlan == null ? null : reactStateProjectionPlan.callableReplacementType(callExpression);
    final explicitTypeArguments = if (stateInitialization != null) {
      [stateValueTypeArgument(stateInitialization.valueType)];
    } else if (callableReplacementType != null) {
      [stateValueTypeArgument(callableReplacementType)];
    } else {
      declarationTypeArguments;
    }
    final enumDecision = boundaryPlan == null ? null : boundaryPlan.enumCall(e);
    if (enumDecision != null) {
      // A Haxe enum constructor is a generic function in emitted TS. TypeScript
      // normally infers from payloads alone. The immutable boundary plan owns
      // the exact destination application, payload bridges, and every type-only
      // dependency this expression is allowed to print.
      emitValue(e);
      if (enumDecision.capturedSourceParameters
        && enumDecision.parameters.length > 0) {
        write('<');
        for (index in 0...enumDecision.parameters.length) {
          if (index > 0)
            write(', ');
          TypeEmitter.emitCapturedSourceType(this,
            enumDecision.parameters[index]);
        }
        write('>');
      } else
        TypeEmitter.emitParams(this, enumDecision.parameters, false);
      write('(');
      for (i in 0...params.length) {
        if (i > 0)
          write(', ');
        final expectedArg = i < enumDecision.argumentTypes.length ? enumDecision.argumentTypes[i] : null;
        final actual = params[i];
        final bridge = enumDecision.bridgeAt(i);
        if (bridge != null) {
          write(runtimeTypeAccessor(TypeUtil.registerType));
          write('.unsafeCast<');
          if (bridge.capturedSourceType)
            TypeEmitter.emitCapturedSourceType(this, bridge.target);
          else
            TypeEmitter.emitType(this, bridge.target);
          write('>(');
          // Preserve the source value's own null/undefined contract before the
          // planned TypeScript assertion. Passing the enum payload's non-null
          // destination here would suppress `?? null` on an optional field and
          // could expose raw JavaScript `undefined` to Haxe code.
          emitValueWithExpectedType(null, bridge.source);
          write(')');
        } else {
          emitValueWithExpectedType(expectedArg, actual);
        }
      }
      write(')');
      return;
    }
    final callDecision = boundaryPlan == null ? null : boundaryPlan.call(e);
    if (callDecision != null) {
      // The dependency planner has already reserved every assertion target.
      // This branch only renders those immutable decisions and evaluates each
      // original argument once.
      emitPos(e.pos);
      emitCallCallee(e, explicitTypeArguments);
      write('(');
      for (i in 0...params.length) {
        if (i > 0)
          write(', ');
        final expectedArg = i < callDecision.argumentTypes.length ? callDecision.argumentTypes[i] : null;
        final bridge = callDecision.bridgeAt(i);
        if (bridge != null) {
          write(runtimeTypeAccessor(TypeUtil.registerType));
          write('.unsafeCast<');
          TypeEmitter.emitType(this, bridge.target);
          write('>(');
          // Emit the source value using its own null/undefined rules first.
          // The assertion is a later TypeScript assignment boundary; object
          // literals bridged from `Promise.resolve` retain the planned target
          // type so `@:native` keys and `@:ts.optional` writes stay intact.
          emitValueWithExpectedType(bridge.preserveObjectExpectedType ? bridge.target : null,
            bridge.source);
          write(')');
        } else {
          emitValueWithExpectedType(expectedArg, params[i]);
        }
      }
      write(')');
      return;
    }
    // A few established literal and metadata projections still need a custom
    // argument writer: an unconstrained generic receiving literal `null`,
    // an explicit host type override, or an authored type whose TypeScript
    // projection is exactly `null`. These are not general Haxe-to-TypeScript
    // conversions; nullability-only value conversions are owned by the
    // immutable boundary plan above.
    final isEnumCtorCall = switch unwrapExpr(e).expr {
      case TField(_, FEnum(_, _)): true;
      default: false;
    }
    final fnType = haxe.macro.Context.followWithAbstracts(e.t);
    final args = switch fnType {
      case TFun(a, _): a;
      default: null;
    }
    final cachedArgTsTypes = cachedCallableArgTsTypes(e);
    if (params.length > 0) {
      inline function isUnresolvedMono(t: Type): Bool
        return switch t {
          case TMono(r): r.get() == null;
          default: false;
        }
      var needsCasts = false;
      if (isEnumCtorCall && params.exists(p -> isNullConst(unwrapExpr(p))))
        needsCasts = true;
      if (!needsCasts && args != null) {
        final max = params.length < args.length ? params.length : args.length;
        for (i in 0...max) {
          final expected = args[i].t;
          final actual = params[i];
          final actualUnwrapped = unwrapExpr(actual);
          // Route exact projected nulls through the plain-call argument writer
          // below. A generic TCast would otherwise emit a redundant assertion
          // before this expected-type fact can be observed.
          if (acceptsExactProjectedNull(expected, actual)) {
            needsCasts = true;
            break;
          }
          if (isUnresolvedMono(expected) && isNullConst(actualUnwrapped)) {
            needsCasts = true;
            break;
          }
        }
      }
      if (!needsCasts && cachedArgTsTypes.length > 0) {
        final max = params.length < cachedArgTsTypes.length ? params.length : cachedArgTsTypes.length;
        for (i in 0...max) {
          final expectedTsType = cachedArgTsTypes[i];
          if (expectedTsType != null
            && needsEnumAbstractExpectedAssertion(expectedTsType, params[i])) {
            needsCasts = true;
            break;
          }
        }
      }
      final isPlainCall = switch unwrapExpr(e).expr {
        case TIdent('`trace' | "__resources__" | "__new__" | "__instanceof__" | "__typeof__" | "__strict_eq__" | "__strict_neq__" | "__define_feature__" | "__feature__"):
          false;
        case TCall(_, _):
          false;
        case TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: _})):
          false;
        default:
          true;
      }
      if (needsCasts && isPlainCall) {
        emitPos(e.pos);
        emitCallCallee(e, explicitTypeArguments);
        write('(');
        for (i in 0...params.length) {
          if (i > 0)
            write(', ');
          final expected = args != null && i < args.length ? args[i].t : null;
          final expectedTsType = i < cachedArgTsTypes.length ? cachedArgTsTypes[i] : null;
          final actual = params[i];
          final actualUnwrapped = unwrapExpr(actual);
          if (expected != null && acceptsExactProjectedNull(expected, actual)) {
            emitPos(actual.pos);
            write('null');
          } else if (expectedTsType != null
            && needsEnumAbstractExpectedAssertion(expectedTsType, actual)) {
            write('(');
            emitValue(actual);
            write(' as ');
            write(expectedTsType);
            write(')');
          } else if (expected != null && isUnresolvedMono(expected)
            && isNullConst(unwrapExpr(actual))) {
            // Avoid TS inferring `null` for unconstrained generic params.
            // `never` keeps the call assignable without introducing `any`.
            write(runtimeTypeAccessor(TypeUtil.registerType));
            write('.unsafeCast<never>(null)');
          } else if (isEnumCtorCall && isNullConst(actualUnwrapped)
            && (expected == null || typeAllowsNull(expected))) {
            // Enum constructors are often used with `null` (e.g. `Noise`). Casting
            // to `never` avoids TS inferring `null` for generic params.
            write(runtimeTypeAccessor(TypeUtil.registerType));
            write('.unsafeCast<never>(null)');
          } else {
            // One sibling may have selected this manual argument loop. Keep
            // the normal expected-type context for every untouched argument;
            // object literals need it for host field names and optional
            // null-to-undefined writes.
            emitValueWithExpectedType(expected, actual);
          }
        }
        write(')');
        return;
      }
    }
    final elidedPromiseResolve = boundaryPlan == null ? null : boundaryPlan.elidedPromiseResolve(e);
    if (elidedPromiseResolve != null) {
      emitPos(e.pos);
      final resolveTypeArgs: Null<Array<ExplicitTypeArgument>> = explicitTypeArguments != null ? explicitTypeArguments : (elidedPromiseResolve.explicitUnknownTypeArg ? [
        ({
          type: elidedPromiseResolve.expected,
          tsType: 'unknown'
        } : ExplicitTypeArgument)
      ] : null);
      emitCallCallee(e, resolveTypeArgs);
      write('(');
      emitValueWithExpectedType(elidedPromiseResolve.expected,
        elidedPromiseResolve.inner);
      write(')');
      return;
    }
    if (isJsPromiseResolveCallee(e) && params.length == 1
      && isNullConst(unwrapExpr(params[0]))) {
      emitPromiseResolveCall(e, params, inValue, callExpression);
      return;
    }
    if (explicitTypeArguments != null) {
      emitPos(e.pos);
      emitCallCallee(e, explicitTypeArguments);
      write('(');
      emitCallParams(e, params);
      write(')');
    } else {
      super.emitCall(e, params, inValue, callExpression);
    }
  }

  /**
   * One React State value type as an explicit TypeScript type argument.
   *
   * `useState<T>(...)` and a projected `replaceCallable<T>(...)` print the
   * same spelling, including a closed enum-abstract literal union that Haxe
   * would otherwise erase to its underlying type.
   */
  static function stateValueTypeArgument(valueType: Type): ExplicitTypeArgument {
    return {
      type: valueType,
      tsType: SignatureCache.enumAbstractLiteralUnionTsType(valueType, true)
    };
  }

  /**
   * Reports whether `value` is a `@:selfCall` field access whose TypeScript
   * emission already wraps the receiver in a non-null assertion `(...!)`.
   *
   * Why: `emitExpr` prints nullable `@:selfCall` receivers through
   * `emitChainedAccessReceiver(..., true)`, which already emits `(x!)` or
   * `((await load())!)`. Skipping `emitPostfixOperand`'s outer grouping avoids
   * triple-parenthesizing `(((await load())!))(41)`.
   */
  function isNonNullAssertedSelfCall(value: TypedExpr): Bool {
    return switch value.expr {
      case TMeta(_, inner) | TBlock([inner]):
        isNonNullAssertedSelfCall(inner);
      case TCast(inner, null) if (!shouldPreserveImplicitCast(value)):
        isNonNullAssertedSelfCall(inner);
      case TField(x, f) if (TypeUtil.isSelfCallField(f)): typeAllowsNull(x.t) && !isNarrowedNonNull(x);
      default:
        false;
    };
  }

  /**
   * Emits a postfix operand, skipping extra outer parentheses when `value` is
   * already a non-null-asserted `@:selfCall` (`(x!)` or `((await load())!)`).
   */
  override function emitPostfixOperand(value: TypedExpr): Void {
    if (isNonNullAssertedSelfCall(value)) {
      emitValue(value);
      return;
    }
    super.emitPostfixOperand(value);
  }

  /**
   * Emits one typed callee plus an optional explicit TS instantiation.
   *
   * An awaited callee keeps its group, `(await load())(1)`, as in classic
   * output; see `emitPostfixOperand`.
   */
  function emitCallCallee(callee: TypedExpr,
      arguments: Null<Array<ExplicitTypeArgument>>): Void {
    emitAccessReceiver(callee);
    if (arguments != null) {
      write('<');
      for (index in 0...arguments.length) {
        if (index > 0)
          write(', ');
        final argument = arguments[index];
        if (argument.tsType == null) {
          TypeEmitter.emitType(this, argument.type);
        } else {
          write(argument.tsType);
        }
      }
      write('>');
    }
  }

  /**
   * Emits native TypeScript syntax that preserves contextual template inference.
   *
   * Why: `"prefix" + value` always widens to `string`, even when the destination
   * is a template-literal type. A backtick expression lets TypeScript prove the
   * shape without a cast or runtime helper.
   *
   * What/How: static intent remains an ordinary quoted literal. Dynamic intent
   * alternates escaped cooked chunks with each typed value exactly once. The
   * surrounding expected type is not propagated into interpolations, preventing
   * a route-like destination from manufacturing assertions inside `${...}`.
   */
  override function emitTemplateLiteralIntent(intent: TemplateLiteralIntent): Void {
    emitPos(intent.pos);
    if (intent.values.length == 0) {
      emitString(intent.chunks[0]);
      return;
    }
    write('`');
    for (index in 0...intent.values.length) {
      write(escapeTemplateLiteralChunk(intent.chunks[index]));
      write('$${');
      final value = intent.values[index];
      emitValueWithExpectedType(value.t, value);
      write('}');
    }
    write(escapeTemplateLiteralChunk(intent.chunks[intent.chunks.length - 1]));
    write('`');
  }

  /**
   * Escapes one cooked Haxe string chunk without changing its runtime value.
   *
   * Backticks, backslashes, and `${` would otherwise reopen TypeScript template
   * syntax. Control characters use explicit escapes so generated lines and
   * source-map columns stay deterministic, including authored multiline text.
   */
  static function escapeTemplateLiteralChunk(value: String): String {
    final result = new StringBuf();
    var index = 0;
    while (index < value.length) {
      final code = value.charCodeAt(index);
      if (code == '$'.code && index + 1 < value.length
        && value.charCodeAt(index + 1) == '{'.code) {
        result.add('\\$${');
        index += 2;
        continue;
      }
      result.add(switch code {
        case '\\'.code: '\\\\';
        case '`'.code: '\\`';
        case '\n'.code: '\\n';
        case '\r'.code: '\\r';
        case '\t'.code: '\\t';
        case value if (value < 32): '\\x' + StringTools.hex(value, 2);
        case value: String.fromCharCode(value);
      });
      index++;
    }
    return result.toString();
  }

  function emitPromiseResolveCall(e: TypedExpr, params: Array<TypedExpr>,
      inValue: Bool, callExpression: Null<TypedExpr> = null) {
    final previous = suppressPromiseResolveNullThenableCast;
    suppressPromiseResolveNullThenableCast = true;
    super.emitCall(e, params, inValue, callExpression);
    suppressPromiseResolveNullThenableCast = previous;
  }

  /** Chooses TSX spelling or typed createElement spelling for shared intent. */
  override function emitJsxIntent(intent: JsxIntent,
      marker: Null<TypedExpr> = null): Void {
    switch intent {
      case ElementIntent(tag, props, children, _):
        if (jsxEmitTsx)
          emitJsxSourceElement(tag, props, children, marker);
        else
          emitCreateElement(requireJsxRuntimeBinding(intent), tag, props,
            children);
      case FragmentIntent(children, _):
        if (jsxEmitTsx)
          emitJsxSourceFragment(children);
        else
          emitCreateElementFragment(requireJsxRuntimeBinding(intent), children);
    }
  }

  /** `.tsx` preserves JSX source; plain `.ts` retains createElement lowering. */
  override function emitsJsxSource(): Bool {
    return jsxEmitTsx;
  }

  /** JSX props preserve explicit `undefined`; omission is not Haxe `null`. */
  override function emitJsxValue(expression: TypedExpr,
      source: JsxValueSource): Void {
    final target = switch source {
      case DirectValue: sourceInlineJsxValue(expression);
      case RuntimeValuePath(root, _): root;
    };
    final previous = suppressedOptionalFieldTarget;
    final previousExpected = currentExpectedValueType;
    suppressedOptionalFieldTarget = target;
    currentExpectedValueType = expression.t;
    super.emitJsxValue(expression, source);
    currentExpectedValueType = previousExpected;
    suppressedOptionalFieldTarget = previous;
  }

  override function emitSourceJsxPropValue(value: TypedExpr): Void {
    emitJsxValue(value, DirectValue);
    if (isDirectStringLiteral(value)) {
      // A lifted source-props local has no contextual JSX attribute type.
      // Preserve direct string literal types so union attributes such as
      // `type="button"` do not widen to `string` when read from the temp.
      write(' as const');
    }
  }

  static function isDirectStringLiteral(expr: TypedExpr): Bool {
    return switch expr.expr {
      case TParenthesis(inner) | TMeta(_, inner):
        isDirectStringLiteral(inner);
      case TConst(TString(_)):
        true;
      default:
        false;
    }
  }

  function emitCreateElement(runtime: String, tag: JsxTagIntent,
      props: Array<JsxPropIntent>, children: Array<JsxChildIntent>) {
    final functionPropsType = validatedFunctionPropsType(tag);
    // React accepts nested children as later createElement arguments, but its
    // TypeScript overloads do not count those arguments when checking a
    // required `children` property. When HXX has already proved that nested
    // markup supplies that property, write it last in the property object.
    // This evaluates it once and preserves React's rule that nested content
    // overrides an earlier optional spread value.
    final childrenBelongInProps = jsxPlan != null
      && jsxPlan.nestedChildrenSupplyRequiredProperty(tag);
    final undeclared = jsxPlan == null ? [] : jsxPlan.undeclaredAttributes(tag);
    write(runtime);
    write('.createElement');
    if (functionPropsType != null || undeclared.length > 0) {
      write('<');
      emitComponentPropsType(runtime, tag, functionPropsType);
      if (undeclared.length > 0)
        emitUndeclaredAttributesType(undeclared);
      write('>');
    }
    write('(');
    emitValue(JsxPlan.tagExpression(tag));
    write(', ');
    emitCreateElementProps(runtime, tag, props, functionPropsType,
      childrenBelongInProps ? children : []);
    if (!childrenBelongInProps) {
      for (child in children) {
        write(', ');
        emitJsxChildValue(child);
      }
    }
    write(')');
  }

  function emitCreateElementFragment(runtime: String,
      children: Array<JsxChildIntent>) {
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

  function emitCreateElementProps(runtime: String, tag: JsxTagIntent,
      props: Array<JsxPropIntent>, functionPropsType: Null<Type>,
      requiredChildren: Array<JsxChildIntent>) {
    if (props.length == 0 && requiredChildren.length == 0) {
      write('null');
      return;
    }
    final hasTagSpecificPropsContract = switch tag {
      case IntrinsicTag(_, _) | ComponentTag(_): true;
      case DynamicIntrinsicTag(_): false;
    };
    if (hasTagSpecificPropsContract)
      write('(');
    write('{');
    for (p in join(props, write.bind(', '))) {
      switch p {
        case SpreadProp(e, source):
          write('...');
          emitJsxValue(e, source);
        case NamedProp(name, value, source):
          emitObjectKey(name);
          write(': ');
          emitJsxValue(value, source);
      }
    }
    if (requiredChildren.length > 0) {
      if (props.length > 0)
        write(', ');
      write('children: ');
      if (requiredChildren.length == 1) {
        emitJsxChildValue(requiredChildren[0]);
      } else {
        write('[');
        for (child in join(requiredChildren, write.bind(', ')))
          emitJsxChildValue(child);
        write(']');
      }
    }
    write('}');
    // A runtime String tells React which intrinsic to create only when this
    // code executes. There is therefore no single tag-specific
    // `ComponentPropsWithRef` contract that TypeScript can honestly check
    // here. HXX has already rejected unsafe values and non-object spreads, and
    // the exact object literal keeps its inferred TypeScript type for React's
    // string-tag overload. Static intrinsic and component tags continue below
    // and retain their stronger `satisfies` checks.
    if (!hasTagSpecificPropsContract)
      return;
    write(' satisfies ');
    write('(');
    emitComponentPropsType(runtime, tag, functionPropsType);
    // React's `key` belongs to Attributes rather than a component's ordinary
    // property object. HXX validates it separately and createElement accepts
    // the same intersection, matching JSX syntax without widening other props.
    write(' & ');
    write(runtime);
    write('.Attributes');
    // In TSX, TypeScript allows `data-*` / `aria-*` attributes by default.
    // In low-level `createElement(...)` mode, we add explicit mapped types so
    // real-world attributes don't get blocked by excess property checks. For a
    // component that does not declare them, `createElement` itself needs the
    // names too; see `emitUndeclaredAttributesType`.
    write(' & { [K in `data-$${string}`]?: string | number | boolean | null | undefined }');
    write(' & { [K in `aria-$${string}`]?: string | number | boolean | null | undefined }');
    write(')');
    write(')');
  }

  /** Prints the props type of a tag, without the attributes that React adds. */
  function emitComponentPropsType(runtime: String, tag: JsxTagIntent,
      functionPropsType: Null<Type>): Void {
    if (functionPropsType == null) {
      write(runtime);
      // React treats `ref` as a checked property of intrinsic elements and,
      // in React 19, of components that declare it. `ComponentPropsWithRef`
      // keeps that host contract visible in typed createElement output. HXX
      // has already validated the same closed property before this printer
      // runs, so the utility is an independent parity check, not a cast.
      write('.ComponentPropsWithRef<');
      emitComponentPropsTypeArgForTag(tag);
      write('>');
    } else {
      // The JSX plan retains this exact Haxe specialization before DCE.
      TypeEmitter.emitCapturedSourceType(this, functionPropsType);
    }
  }

  /**
   * Adds `aria-*` and `data-*` names that the component does not declare to the
   * props type argument of `createElement`.
   *
   * Why: without an explicit argument, TypeScript infers the props type from
   * the component alone. It then rejects the extra names in the property
   * object, although it accepts them in JSX syntax. It also rejects a spread
   * that shares no name with a component whose props are all optional.
   *
   * What: `createElement<P & Partial<Record<"aria-label", ...>>>(Button, ...)`.
   * This is a check and not a cast: TypeScript still proves that the component
   * accepts the wider props type. That holds because each added name is
   * optional.
   *
   * How: the names are listed one by one, so the argument allows only names
   * that the tag sets. The value type is the one that the `satisfies` check
   * after the property object uses for these two families.
   */
  function emitUndeclaredAttributesType(names: Array<String>): Void {
    write(' & Partial<Record<');
    for (name in join(names, write.bind(' | ')))
      emitString(name);
    write(', string | number | boolean | null | undefined>>');
  }

  /**
   * Returns Haxe's already-inferred property type for a function component.
   *
   * React's `ComponentPropsWithRef<typeof GenericComponent>` necessarily
   * substitutes `unknown` for a still-generic function. The typed Haxe tag has
   * already been unified with its HXX values, so carrying that exact argument
   * type into `createElement<P>` preserves inference without a cast or wrapper
   * component. The plan returns no specialization when a type parameter is
   * still unbound or when metadata supplies a wrapper/class contract; those
   * cases keep React's ordinary utility-type inference and never name a
   * checker-only schema in generated code.
   */
  function validatedFunctionPropsType(tag: JsxTagIntent): Null<Type> {
    return switch tag {
      case ComponentTag(_):
        jsxPlan == null ? null : jsxPlan.componentPropsType(tag);
      default: null;
    }
  }

  function emitObjectKey(name: String) {
    if (isValidTsObjectKey(name)) {
      write(name);
      return;
    }
    emitString(name);
  }

  static function isValidTsObjectKey(name: String): Bool {
    if (name == null || name.length == 0)
      return false;
    final first = name.charCodeAt(0);
    if (!((first >= 'a'.code && first <= 'z'.code)
      || (first >= 'A'.code && first <= 'Z'.code)
      || first == '_'.code
      || first == '$'.code))
      return false;
    for (i in 1...name.length) {
      final c = name.charCodeAt(i);
      if (!((c >= 'a'.code && c <= 'z'.code)
        || (c >= 'A'.code && c <= 'Z'.code)
        || (c >= '0'.code && c <= '9'.code) || c == '_'.code || c == '$'.code))
        return false;
    }
    return true;
  }

  function emitComponentPropsTypeArgForTag(tag: JsxTagIntent) {
    switch tag {
      case IntrinsicTag(name, _):
        emitString(name);
      case DynamicIntrinsicTag(expression) | ComponentTag(expression):
        write('typeof ');
        emitValue(expression);
    }
  }

  /**
   * Emits a class constructor where Haxe runtime reflection requires a
   * JavaScript `Function`.
   *
   * Why: a generated class can declare an unrelated static `toString` or
   * `apply` whose signature conflicts with TypeScript's structural Function
   * interface. The runtime value is still the ES class constructor and
   * therefore still a Function.
   *
   * What/How: the typed `TsReflectionClassValue` proof decides whether this
   * exact class surface needs `Register.unsafeCast<Function>`. The callback
   * prints the original local or imported class expression once. Callers use
   * this helper only for `__interfaces__`, `__super__`, `__class__`, and
   * runtime registration; ordinary class values remain fully structural.
   */
  function emitReflectedFunctionClassValue(owner: ClassType,
      emitClassValue: () -> Void): Void {
    final needsBridge = TsReflectionClassValue.needsFunctionBridge(owner);
    if (needsBridge) {
      write(runtimeTypeAccessor(TypeUtil.registerType));
      write('.unsafeCast<Function>(');
    }
    emitClassValue();
    if (needsBridge)
      write(')');
  }

  function emitTsClass(checkCycles: (module: String) -> Bool, cl: ClassType,
      fields: Array<GenesField>, export = true, registerRuntimeType = true) {
    final prevClass = currentClass;
    currentClass = cl;

    #if genes.compile_stage_profile
    final endClassHeaderTimer = timer('genes.emit.ts.class.header');
    #end

    writeNewline();
    emitComment(cl.doc);
    emitPos(cl.pos);
    writeTopLevelExport(TypeUtil.className(cl), false, export, true);
    #if (haxe_ver >= 4.2)
    if (cl.isAbstract)
      write('abstract ');
    #end
    write('class ');
    write(TypeUtil.className(cl));
    if (cl.params != null && cl.params.length > 0)
      emitTypeParamDecls(cl.params.map(p -> p.t), true);

    final extendsInherits = cl.superClass != null
      || JsModuleEmitter.hasConstructor(fields);
    if (extendsInherits) {
      write(' extends ');
      switch cl.superClass {
        case null:
          // Root classes still use `Register.inherits()` so we can share the same
          // `[Register.new]` initialization convention across the runtime.
          write(runtimeTypeAccessor(TypeUtil.registerType));
          write('.inherits()');
        case {t: ref, params: superParams}:
          final t: ModuleType = TClassDecl(ref);
          final isCyclic = checkCycles(TypeUtil.moduleTypeModule(t));
          // Preserve Genes' runtime semantics (especially cycle handling) by
          // always extending a `Register.inherits(...)` base class. We then cast
          // to the declared superclass type so TS can see inherited members.
          write('(');
          write(runtimeTypeAccessor(TypeUtil.registerType));
          write('.inherits(');
          if (isCyclic)
            write('() => ');
          write(runtimeTypeAccessor(t));
          if (isCyclic)
            write(', true');
          write(')');
          #if (haxe_ver >= 4.2)
          // The helper returns a concrete constructor. Widen it to an
          // extend-only constructor before projecting an abstract parent:
          // typeof Parent preserves its generics, statics and required methods.
          if (ref.get().isAbstract)
            write(' as (abstract new (...args: never[]) => object)');
          #end
          write(' as typeof ');
          write(runtimeTypeAccessor(t));
          write(')');
          if (superParams != null)
            TypeEmitter.emitParams(this, superParams, false);
      }
    }

    extendsExtern = switch cl.superClass {
      case null: None;
      case {t: t = _.get() => {isExtern: true}}:
        Some(cl.superClass.t.get());
      default: None;
    }

    write(' {');
    increaseIndent();
    #if genes.compile_stage_profile
    endClassHeaderTimer();
    final endClassConstructorTimer = timer('genes.emit.ts.class.constructor');
    #end

    // Emit a typed TS constructor wrapper that forwards to `super(...)`.
    //
    // The actual Haxe initialization logic lives in `[Register.new](...)` and is
    // invoked by the `Register.inherits(...)` constructor at runtime. Having a
    // real TS `constructor` gives correct `new (...)` typing for consumers.
    if (extendsInherits) {
      final ctorField = fields.find(f -> f.kind.equals(Constructor));
      if (ctorField != null)
        switch ctorField.expr {
          case {expr: TFunction(f)}:
            writeNewline();
            emitPos(ctorField.pos);
            write('constructor(');
            emitTypedFunctionArguments(f, ctorField);
            write(') {');
            increaseIndent();
            writeNewline();
            // Haxe constructors are routed through `Register.inherits(...)`
            // and `[Register.new]`. The superclass type may have an unrelated
            // TS constructor signature, so we silence `super(...)` arity/type
            // checks here while keeping the public constructor signature typed.
            if (cl.superClass != null) {
              write('// @ts-ignore');
              writeNewline();
            }
            write('super(');
            emitForwardArgs(f, ctorField);
            write(');');
            decreaseIndent();
            writeNewline();
            write('}');
          default:
        }
    }

    #if genes.compile_stage_profile
    endClassConstructorTimer();
    final endClassPropertiesTimer = timer('genes.emit.ts.class.properties');
    #end

    // Emit typed property declarations so TS code can type-check under `strict`.
    for (field in fields) {
      switch field.kind {
        case Property:
          if (moduleValuePlan != null
            && moduleValuePlan.entryFor(cl, field) != null)
            continue;
          if (isSyntheticAbstractReceiverProperty(cl, field))
            continue;
          currentCallableSignature = null;
          // Skip native accessors for now (handled by JS emitter behavior).
          // Still declare the property name as a field so TS knows it exists.
          writeNewline();
          emitPos(field.pos);
          write('declare ');
          if (field.isStatic) {
            if (field.tsType == 'unique symbol')
              write('static readonly ');
            else
              write('static ');
          }
          emitMemberName(field.isStatic ? staticName(cl,
            field) : moduleFieldName(field));
          final propertyNullish = NullishContract.forProperty(field.type,
            field.meta);
          if (propertyNullish.emitOptionalSyntax)
            write('?');
          write(': ');
          #if genes.compile_stage_profile
          final endPropertyTypeTimer = timer('genes.emit.ts.class.propertyType');
          #end
          // Node vs DOM timer handles: `setInterval` return type varies by lib.
          // Model `haxe.Timer.id` as whatever the host `setInterval` returns.
          if (!field.isStatic
            && field.name == 'id'
            && cl.pack.join('.') == 'haxe'
            && cl.name == 'Timer') {
            write('ReturnType<typeof setInterval> | null');
          } else {
            emitFieldTsType(field);
          }
          #if genes.compile_stage_profile
          endPropertyTypeTimer();
          #end
          write(';');
        case Method #if (haxe_ver >= 4.2) if (!field.isAbstract) #end:
          // Module-level externs (KModuleFields) can be declared as extern
          // functions (no body) with `@:jsRequire`. These appear as static
          // fields on the module fields class, so we declare them as function
          //-typed properties and bind them at runtime in the JS emitter.
          if (field.expr == null && field.isStatic && field.meta != null #if (haxe_ver >= 4.2)
            && cl.kind.match(KModuleFields(_)) #end
          ) {
            final hasJsRequire = switch field.meta.extract(':jsRequire') {
              case [_]: true;
              default: false;
            };
            if (!hasJsRequire)
              continue;
            writeNewline();
            emitPos(field.pos);
            write('declare static ');
            emitMemberName(staticName(cl, field));
            write(': ');
            currentCallableSignature = field.callableSignature;
            #if genes.compile_stage_profile
            final endExternPropertyTypeTimer = timer('genes.emit.ts.class.propertyType');
            #end
            emitType(field.type, field.callableSignature.parameters());
            #if genes.compile_stage_profile
            endExternPropertyTypeTimer();
            #end
            write(';');
          }
        default:
      }
    }

    #if genes.compile_stage_profile
    endClassPropertiesTimer();
    final endClassMethodsTimer = timer('genes.emit.ts.class.methods');
    #end

    // Emit methods/ctors with typed args/returns.
    for (field in fields) {
      final moduleFunction = moduleFunctionPlan == null ? null : moduleFunctionPlan.entryFor(cl,
        field);
      if (moduleFunction != null) {
        #if genes.compile_stage_profile
        final endModuleDescriptorTimer = timer('genes.emit.ts.class.moduleBindings');
        #end
        emitTsModuleFunctionDescriptorSeed(cl, moduleFunction);
        #if genes.compile_stage_profile
        endModuleDescriptorTimer();
        #end
        continue;
      }
      if (!shouldEmitClassMethod(cl, field))
        continue;
      switch field.kind {
        #if (haxe_ver >= 4.2)
        case Method if (field.isAbstract):
          writeMemberNewline(field.doc != null);
          emitComment(field.doc);
          emitClassMethodSignatures(cl, field,
            SignatureCache.getSig(cl, field.isStatic, field.name));
        #end
        case Constructor | Method:
          switch field.expr {
            case null:
            case {expr: TFunction(f)}:
              #if genes.compile_stage_profile
              final endMethodSignatureTimer = timer('genes.emit.ts.class.methodSignature');
              #end
              writeMemberNewline(field.doc != null);
              emitComment(field.doc);
              if (!field.kind.equals(Constructor) && field.overloads.length > 0) {
                emitClassMethodSignatures(cl, field);
                writeNewline();
              }
              emitPos(field.pos);
              final isAsync = field.meta != null
                && (field.meta.has(':jsAsync') || field.meta.has('jsAsync'));
              if (field.isStatic) {
                write('static ');
                if (isAsync)
                  write('async ');
                emitMemberName(staticName(cl, field));
              } else if (field.kind.equals(Constructor)) {
                // Provide an overload signature for `[Register.new]` so
                // subclasses can have different constructor signatures without
                // triggering override incompatibilities in TS.
                //
                // We intentionally make this overload uncallable (`never[]`) to
                // keep `[Register.new]` an internal runtime convention; TS
                // consumers should use `new (...)`.
                write('[');
                write(runtimeTypeAccessor(TypeUtil.registerType));
                write('.new](...args: never[]): void;');
                writeNewline();
                emitPos(field.pos);
                write('[');
                write(runtimeTypeAccessor(TypeUtil.registerType));
                write('.new]');
              } else {
                if (isAsync)
                  write('async ');
                emitMemberName(moduleFieldName(field));
              }

              if (field.overloads.length > 0 && !field.kind.equals(Constructor))
                emitOverloadedImplementationTypeParams(field);
              else
                emitMethodTypeParams(field);
              write('(');
              if (field.overloads.length > 0 && !field.kind.equals(Constructor))
                emitOverloadedImplementationArguments(f, field);
              else
                emitTypedFunctionArguments(f, field);
              write(')');

              // Return type
              if (field.kind.equals(Constructor)) {
                write(': void ');
              } else {
                write(': ');
                if (field.overloads.length > 0)
                  emitOverloadedImplementationReturnType(field, f);
                else
                  emitReturnTsType(field, f, null);
                write(' ');
              }

              #if genes.compile_stage_profile
              endMethodSignatureTimer();
              final endMethodBodyTimer = timer('genes.emit.ts.class.methodBody');
              #end

              final body = getFunctionBody(f);
              final returnOverride = field.meta != null ? (switch extractStringMeta(field.meta,
                ':ts.returnType') {
                case null: extractStringMeta(field.meta, ':genes.returnType');
                case v: v;
              }) : null;
              final isRuntimeUnsafeCast = field.isStatic
                && field.name == 'unsafeCast'
                && cl.module == 'genes.Register' && cl.name == 'Register';
              if (isRuntimeUnsafeCast) {
                // `Register.unsafeCast` must be the identity function at runtime.
                // Avoid emitter-inserted casts causing infinite recursion here.
                write('{');
                increaseIndent();
                writeNewline();
                write('return ');
                if (f.args.length > 0)
                  emitLocalVar(f.args[0].v);
                else
                  write('undefined');
                write(';');
                decreaseIndent();
                writeNewline();
                write('}');
              } else {
                switch [returnOverride, body.expr] {
                  case [v, TBlock([])]
                    if (v != null
                      && v != 'any'
                      && v != 'void'
                      && v != 'undefined'):
                    // TS requires a return for non-void declared return types.
                    // Preserve JS runtime behavior by returning `undefined`.
                    write('{');
                    increaseIndent();
                    writeNewline();
                    write('return ');
                    write(runtimeTypeAccessor(TypeUtil.registerType));
                    write('.unsafeCast<');
                    write(v);
                    write('>(undefined);');
                    decreaseIndent();
                    writeNewline();
                    write('}');
                  default:
                    final prevReturn = currentReturnType;
                    final prevVoidLike = currentReturnIsVoidLike;
                    currentReturnType = switch field.type {
                      case TFun(_, ret): ret;
                      default: null;
                    }
                    currentReturnIsVoidLike = switch returnOverride {
                      case "void" | "Promise<void>":
                        true;
                      default: currentReturnType != null && isVoidLike(currentReturnType);
                    }
                    emitExpr(body);
                    currentReturnType = prevReturn;
                    currentReturnIsVoidLike = prevVoidLike;
                }
              }
              #if genes.compile_stage_profile
              endMethodBodyTimer();
              #end
            default:
          }
        default:
      }
    }

    #if genes.compile_stage_profile
    endClassMethodsTimer();
    final endRuntimeMetadataTimer = timer('genes.emit.ts.class.runtimeMetadata');
    #end

    currentCallableSignature = null;

    // Keep Genes runtime identity helpers.
    writeNewline();
    write('static get __name__(): string {');
    increaseIndent();
    writeNewline();
    write('return ');
    emitString(cl.pack.concat([cl.name]).join('.'));
    decreaseIndent();
    writeNewline();
    write('}');

    switch cl.interfaces {
      case []:
      case v:
        writeNewline();
        write('static get __interfaces__(): Function[] {');
        increaseIndent();
        writeNewline();
        write('return [');
        for (i in join(v, write.bind(', '))) {
          final interfaceType = i.t.get();
          emitReflectedFunctionClassValue(interfaceType,
            () -> write(runtimeTypeAccessor(interfaceType)));
        }
        write(']');
        decreaseIndent();
        writeNewline();
        write('}');
    }

    switch cl.superClass {
      case null:
      case {t: superRef}:
        final t: ModuleType = TClassDecl(superRef);
        writeNewline();
        write('static get __super__(): Function {');
        increaseIndent();
        writeNewline();
        write('return ');
        final superType = superRef.get();
        emitReflectedFunctionClassValue(superType,
          () -> write(runtimeTypeAccessor(t)));
        decreaseIndent();
        writeNewline();
        write('}');
    }

    writeNewline();
    write('get __class__(): Function {');
    increaseIndent();
    writeNewline();
    write('return ');
    emitReflectedFunctionClassValue(cl,
      () -> emitIdent(TypeUtil.className(cl)));
    decreaseIndent();
    writeNewline();
    write('}');

    decreaseIndent();
    writeNewline();
    write('}');

    #if genes.compile_stage_profile
    endRuntimeMetadataTimer();
    final endModuleBindingsTimer = timer('genes.emit.ts.class.moduleBindings');
    #end

    emitTsModuleFunctionBindings(cl);
    #if genes.compile_stage_profile
    endModuleBindingsTimer();
    final endPrivateHelpersTimer = timer('genes.emit.ts.class.privateHelpers');
    #end
    emitPrivateMethodHelpers(cl, fields);
    #if genes.compile_stage_profile
    endPrivateHelpersTimer();
    final endRuntimeRegistrationTimer = timer('genes.emit.ts.class.runtimeRegistration');
    #end

    // Register class in $hxClasses registry (Genes runtime compatibility).
    final id = cl.pack.concat([TypeUtil.className(cl)]).join('.');
    if (registerRuntimeType && id != 'genes.Register'
      && !haxe.macro.Context.defined('genes.ts.minimal_runtime')) {
      writeNewline();
      write(runtimeTypeAccessor(TypeUtil.registerType));
      write('.setHxClass(');
      emitString(id);
      write(', ');
      emitReflectedFunctionClassValue(cl,
        () -> emitIdent(TypeUtil.className(cl)));
      write(');');
      writeNewline();
    }

    // Ensure Haxe/Genes reflection works similarly to the JS emitter:
    // - instance vars should appear on the prototype for Type.getInstanceFields()
    // - native accessor properties should exist at runtime for Reflect.field()
    final className = TypeUtil.className(cl);
    for (field in fields) {
      if (!field.kind.equals(Property) || field.isStatic)
        continue;

      if (field.getter || field.setter) {
        writeNewline();
        write(runtimeDirectBinding('Object'));
        write('.defineProperty(');
        emitIdent(className);
        write('.prototype, ');
        emitString(moduleFieldName(field));
        write(', {');
        increaseIndent();
        if (field.getter) {
          writeNewline();
          write('get: function ');
          if (cl.params.length > 0)
            emitTypeParamDecls(cl.params.map(param -> param.t), true);
          write('(this: ');
          emitIdent(className);
          if (cl.params.length > 0)
            TypeEmitter.emitParams(this, cl.params.map(param -> param.t),
              false);
          write(') { return this.get_');
          write(field.name);
          write('(); },');
        }
        if (field.setter) {
          writeNewline();
          write('set: function ');
          if (cl.params.length > 0)
            emitTypeParamDecls(cl.params.map(param -> param.t), true);
          write('(this: ');
          emitIdent(className);
          if (cl.params.length > 0)
            TypeEmitter.emitParams(this, cl.params.map(param -> param.t),
              false);
          write(', v: ');
          emitFieldTsType(field);
          write(') { this.set_');
          write(field.name);
          write('(v); },');
        }
        decreaseIndent();
        writeNewline();
        write('});');
        writeNewline();
      } else {
        writeNewline();
        write(runtimeTypeAccessor(TypeUtil.registerType));
        write('.seedProtoField(');
        emitIdent(className);
        write(', ');
        emitString(moduleFieldName(field));
        write(');');
        writeNewline();
      }
    }

    #if genes.compile_stage_profile
    endRuntimeRegistrationTimer();
    #end

    currentCallableSignature = null;
    currentClass = prevClass;
  }

  /**
   * Suppresses Haxe's storage-only copy of an abstract instance property.
   *
   * Why: Haxe represents `abstract Ref<T> { public var value(get, set):T; }`
   * with a compiler-generated static `value` field on `KAbstractImpl`, plus
   * typed `get_value<T>(this: Ref<T>)` and `set_value<T>(...)` helpers. The
   * helpers implement the runtime behavior. Printing the storage-shaped field
   * as `declare static value: T` leaks an unbound `T` onto a non-generic
   * TypeScript implementation class.
   *
   * What: only a static property classified as `AbstractInstanceProperty` is
   * omitted from that implementation class. A user-authored static property
   * whose accessor has no abstract receiver remains `Static` and visible. The
   * source-facing abstract property remains part of the public declaration
   * surface; classic JavaScript and the receiver helpers are unchanged.
   *
   * How: Module.fieldsOf carries the typed ownership captured before emission.
   * PublicSurface establishes that ownership from the Haxe `AccCall` property
   * and the exact accessor's typed abstract receiver. This emitter does not
   * rediscover the relationship from generated TypeScript text.
   */
  static function isSyntheticAbstractReceiverProperty(cl: ClassType,
      field: GenesField): Bool {
    return cl.kind.match(KAbstractImpl(_))
      && field.kind.match(Property)
      && field.isStatic
      && field.ownership == PublicMemberOwnership.AbstractInstanceProperty;
  }

  /** Emits selected method bodies once as genuine typed module functions. */
  function emitTsModuleFunctions(cl: ClassType): Void {
    if (moduleFunctionPlan == null)
      return;
    final previousClass = currentClass;
    currentClass = cl;
    for (entry in moduleFunctionPlan.entriesFor(cl)) {
      switch refreshPart {
        case Whole:
        case Components(_):
          if (!ReactRefreshModulePlan.isComponent(entry))
            continue;
        case Fields:
          if (ReactRefreshModulePlan.isComponent(entry))
            continue;
      }
      switch entry.field.expr {
        case {expr: TFunction(functionBody)}:
          writeNewline();
          emitPos(entry.field.pos);
          final isAsync = entry.field.meta != null
            && (entry.field.meta.has(':jsAsync')
              || entry.field.meta.has('jsAsync'));
          writeTopLevelExport(entry.requestedName, false,
            entry.publicExportName != null);
          if (isAsync)
            write('async ');
          write('function ');
          write(entry.requestedName);
          emitMethodTypeParams(entry.field);
          write('(');
          emitTypedFunctionArguments(functionBody, entry.field);
          write('): ');
          emitReturnTsType(entry.field, functionBody, null);
          write(' ');
          emitSelectedModuleFunctionBody(entry.field, functionBody);
        default:
          // ModuleFunctionPlan rejects missing/non-function bodies.
      }
    }
    currentCallableSignature = null;
    currentClass = previousClass;
  }

  /** Emits checked immutable values as typed direct ESM constants. */
  function emitTsModuleValues(cl: ClassType): Void {
    if (moduleValuePlan == null)
      return;
    final previousClass = currentClass;
    currentClass = cl;
    for (entry in moduleValuePlan.entriesFor(cl)) {
      writeNewline();
      emitComment(entry.field.doc);
      emitPos(entry.field.pos);
      noteTopLevelBinding(entry.requestedName, false, true);
      write('export const ');
      write(entry.requestedName);
      write(': ');
      emitFieldTsType(entry.field);
      write(' = ');
      emitValueWithExpectedType(entry.field.type, entry.field.expr);
      write(';');
    }
    currentClass = previousClass;
  }

  /**
   * Prints the moved body under the same return/nullability context as a method.
   *
   * The function keeps its original typed AST. In particular, recursive calls
   * remain `Owner.field(...)`, so later reassignment has the same observable
   * effect as it did before lowering.
   */
  function emitSelectedModuleFunctionBody(field: GenesField,
      functionBody: TFunc): Void {
    final body = getFunctionBody(functionBody);
    final returnOverride = field.meta != null ? (switch extractStringMeta(field.meta,
      ':ts.returnType') {
      case null: extractStringMeta(field.meta, ':genes.returnType');
      case value: value;
    }) : null;
    final previousReturn = currentReturnType;
    final previousVoidLike = currentReturnIsVoidLike;
    currentReturnType = switch field.type {
      case TFun(_, result): result;
      default: null;
    };
    currentReturnIsVoidLike = switch returnOverride {
      case 'void' | 'Promise<void>': true;
      default: currentReturnType != null && isVoidLike(currentReturnType);
    };
    emitExpr(body);
    currentReturnType = previousReturn;
    currentReturnIsVoidLike = previousVoidLike;
  }

  /**
   * Keeps the original non-enumerable method slot without retaining its body.
   *
   * TypeScript exposes the real public signature as an overload. The following
   * zero-argument `never` implementation creates the ordinary class-method
   * descriptor in the original key position; it cannot be observed because
   * the class property is replaced immediately after class evaluation.
   */
  function emitTsModuleFunctionDescriptorSeed(cl: ClassType,
      entry: ModuleFunctionEntry): Void {
    final field = entry.field;
    switch field.expr {
      case {expr: TFunction(functionBody)}:
        writeMemberNewline(field.doc != null);
        emitComment(field.doc);
        emitPos(field.pos);
        write('static ');
        emitMemberName(entry.classPropertyName);
        emitMethodTypeParams(field);
        write('(');
        // This declaration preserves the public method type but has no body.
        // The real module function above owns default-value evaluation.
        // TypeScript therefore needs only parameter names and types here:
        // writing `= null` in an overload signature is a compile error.
        emitTypedFunctionArguments(functionBody, field, false);
        write('): ');
        emitReturnTsType(field, functionBody, null);
        write(';');
        writeNewline();
        write('static ');
        emitMemberName(entry.classPropertyName);
        write('(): never {');
        increaseIndent();
        writeNewline();
        write('throw this;');
        decreaseIndent();
        writeNewline();
        write('}');
      default:
        // ModuleFunctionPlan rejects missing/non-function bodies.
    }
  }

  /**
   * Installs the exact module function before helpers, registration, or init.
   *
   * In a split React module the component file installs the components, after
   * the sibling has loaded (see `ReactRefreshModulePlan.readsThroughSlot`).
   */
  function emitTsModuleFunctionBindings(cl: ClassType): Void {
    if (moduleFunctionPlan == null)
      return;
    for (entry in moduleFunctionPlan.entriesFor(cl)) {
      final component = ReactRefreshModulePlan.isComponent(entry);
      switch refreshPart {
        case Whole:
        case Fields if (component):
          continue;
        case Components(_) if (!component):
          continue;
        default:
      }
      writeNewline();
      emitIdent(TypeUtil.className(cl));
      emitField(entry.classPropertyName);
      write(' = ');
      write(entry.requestedName);
      write(';');
    }
  }

  function emitPrivateMethodHelpers(cl: ClassType, fields: Array<GenesField>) {
    if (!canLowerPrivateMethods(cl))
      return;
    for (field in fields) {
      if (!canLowerPrivateStaticGenesField(cl, field))
        continue;
      if (isPrivateStaticMain(field))
        continue;
      #if (haxe_ver >= 4.2)
      if (field.isAbstract)
        continue;
      #end
      switch field.expr {
        case {expr: TFunction(f)}:
          writeMemberNewline(field.doc != null);
          emitComment(field.doc);
          emitPos(field.pos);
          final isAsync = field.meta != null
            && (field.meta.has(':jsAsync') || field.meta.has('jsAsync'));
          final helperName = privateMethodHelperName(cl, field.name);
          writeTopLevelExport(helperName, false, false);
          if (isAsync)
            write('async ');
          write('function ');
          write(helperName);
          emitMethodTypeParams(field);
          write('(');
          emitTypedFunctionArguments(f, field);
          write('): ');
          emitReturnTsType(field, f, null);
          write(' ');
          final prevReturn = currentReturnType;
          final prevVoidLike = currentReturnIsVoidLike;
          currentReturnType = switch field.type {
            case TFun(_, ret): ret;
            default: null;
          }
          currentReturnIsVoidLike = currentReturnType != null
            && isVoidLike(currentReturnType);
          emitExpr(getFunctionBody(f));
          currentReturnType = prevReturn;
          currentReturnIsVoidLike = prevVoidLike;
          emitPrivateMethodRuntimeAssignment(cl, field, helperName);
        default:
      }
    }
  }

  function emitPrivateMethodRuntimeAssignment(cl: ClassType,
      field: GenesField, helperName: String) {
    writeNewline();
    write(runtimeTypeAccessor(TypeUtil.registerType));
    write('.unsafeCast<{');
    emitMemberName(moduleFieldName(field));
    write(': typeof ');
    write(helperName);
    write('}>(');
    emitIdent(TypeUtil.className(cl));
    write(')');
    emitField(moduleFieldName(field));
    write(' = ');
    write(helperName);
    write(';');
  }

  /**
   * Emits the bodyless declarations for an abstract or overloaded method.
   *
   * Why: Haxe stores `@:overload` call signatures beside one runtime method.
   * Printing only the canonical implementation type makes valid Haxe calls
   * fail when the generated source is checked by TypeScript. Emitting several
   * method bodies would be worse: JavaScript has only one property and the last
   * body would silently replace the others.
   *
   * What/How: every alternate signature followed by the canonical signature is
   * printed from the typed field facts. Concrete overloads share one following
   * implementation. Abstract declarations let callers use the base type while
   * leaving dispatch entirely to the subclass at runtime.
   */
  function emitClassMethodSignatures(cl: ClassType, field: GenesField,
      ?canonical: CachedSig): Void {
    final signatures = field.overloads.copy();
    signatures.push(field);
    var first = true;
    for (signature in signatures) {
      if (!first)
        writeNewline();
      first = false;
      emitPos(signature.pos);
      #if (haxe_ver >= 4.2)
      if (field.isAbstract)
        write('abstract ');
      #end
      if (field.isStatic)
        write('static ');
      emitMemberName(field.isStatic ? staticName(cl,
        field) : moduleFieldName(field));
      emitMethodTypeParams(signature);
      write('(');
      // The cache holds the declared method, never an alternate overload.
      // Its enum literals may already have disappeared from the late type.
      final captured = signature == field ? canonical : null;
      emitFunctionTypeArguments(signature.type, captured);
      write('): ');
      emitFieldFunctionReturnType(signature, captured);
      write(';');
    }
  }

  /**
   * Declares all method-local type parameters needed by an overload body.
   *
   * Alternate Haxe signatures can introduce their own generic parameters. The
   * TypeScript implementation signature mentions a union of those argument and
   * return types, so their names must also be in scope there. Exact parameter
   * identities are emitted once; unrelated parameters with the same source
   * name receive collision-safe names. Each public overload declaration still
   * retains its own independently scoped generic list.
   */
  function emitOverloadedImplementationTypeParams(field: GenesField): Void {
    final signatures = field.overloads.copy();
    signatures.push(field);
    currentCallableSignature = CallableSignaturePlan.merge([
      for (signature in signatures)
        signature.callableSignature
    ]);
    emitTypeParamDecls(currentCallableSignature.parameterTypes(), true);
  }

  /**
   * Emits one TypeScript implementation parameter list for all Haxe overloads.
   *
   * Why: TypeScript requires an overload implementation to accept every
   * declared call shape, but the typed Haxe AST exposes one canonical body.
   * Weakening that body to `any`/`unknown` would leak unsafety into user modules.
   *
   * What/How: canonical formal parameters keep their stable local names while
   * their types become unions of the corresponding overload types. Missing or
   * optional positions become optional. Extra and rest positions are expressed
   * as a union of labeled tuples behind one rest parameter, which preserves the
   * JavaScript function-length behavior of the canonical Haxe method. The body
   * remains a single direct lowering and TypeScript can still reject an overload
   * whose implementation performs operations unsafe for its advertised union.
   */
  function emitOverloadedImplementationArguments(f: TFunc,
      field: GenesField): Void {
    final signatures = field.overloads.copy();
    signatures.push(field);
    final canonicalArgs = switch field.type {
      case TFun(args, _): args;
      default: [];
    };
    var maxArgs = 0;
    for (signature in signatures) {
      switch signature.type {
        case TFun(args, _):
          if (args.length > maxArgs)
            maxArgs = args.length;
        default:
      }
    }

    var prefixCount = canonicalArgs.length;
    for (i in 0...canonicalArgs.length) {
      if (genes.util.TypeUtil.isRest(canonicalArgs[i].t)) {
        prefixCount = i;
        break;
      }
    }

    final cachedSig = currentClass == null ? null : SignatureCache.getSig(currentClass,
      field.isStatic, field.name);
    final cachedArgs = cachedSig != null
      && cachedSig.args.length == canonicalArgs.length ? cachedSig.args : null;
    var noOptionalUntil = -1;
    for (i in 0...canonicalArgs.length) {
      final optional = cachedArgs != null ? cachedArgs[i].opt : canonicalArgs[i].opt;
      if (!optional && !TypeUtil.isRest(canonicalArgs[i].t))
        noOptionalUntil = i;
    }

    for (i in 0...prefixCount) {
      if (i > 0)
        write(', ');
      var missing = false;
      var optional = false;
      for (signature in signatures) {
        switch signature.type {
          case TFun(args, _):
            if (i >= args.length)
              missing = true;
            else if (args[i].opt)
              optional = true;
          default:
        }
      }
      final canonicalOptional = (cachedArgs != null ? cachedArgs[i].opt : canonicalArgs[i].opt)
        && i > noOptionalUntil;
      final canonicalNullish = NullishContract.forParameter(f.args[i].v.t,
        canonicalOptional);
      final usesNullDefault = canonicalOptional
        && (cachedArgs != null ? (cachedArgs[i].allowsNull
          && !cachedArgs[i].preservesUndefined) : canonicalNullish.usesNullDefault);
      emitLocalVar(f.args[i].v);
      if ((missing || optional) && !usesNullDefault)
        write('?');
      write(': ');
      var emittedTypes = 0;
      for (signature in signatures) {
        switch signature.type {
          case TFun(args, _) if (i < args.length):
            if (emittedTypes++ > 0)
              write(' | ');
            final fallbackType = signature == field
              && cachedArgs != null ? cachedArgs[i].tsType : null;
            final argumentOverride = signature == field ? (extractStringMeta(f.args[i].v.meta,
              ':ts.type') ?? extractStringMeta(f.args[i].v.meta,
                ':genes.type')) : null;
            final argumentNullish = NullishContract.forParameter(args[i].t,
              args[i].opt);
            final needsParens = args[i].t.match(TFun(_, _))
              || fallbackType != null || argumentOverride != null;
            if (needsParens)
              write('(');
            if (signature == field) {
              emitArgTsType(field, f, i, argumentNullish.emittedType,
                fallbackType);
            } else {
              emitType(argumentNullish.emittedType);
            }
            if (needsParens)
              write(')');
          default:
        }
      }
      if (usesNullDefault)
        write(' = null');
    }

    if (maxArgs > prefixCount) {
      if (prefixCount > 0)
        write(', ');
      write('...');
      if (prefixCount < f.args.length)
        emitLocalVar(f.args[prefixCount].v);
      else
        emitLocalIdent('_genesOverloadArgs');
      write(': ');
      var tupleIndex = 0;
      for (signature in signatures) {
        if (tupleIndex++ > 0)
          write(' | ');
        write('[');
        switch signature.type {
          case TFun(args, _):
            var tupleElement = 0;
            for (i in prefixCount...args.length) {
              if (tupleElement++ > 0)
                write(', ');
              final argument = args[i];
              if (genes.util.TypeUtil.isRest(argument.t))
                write('...');
              emitLocalIdent(argument.name != '' ? argument.name : 'arg$i');
              if (argument.opt)
                write('?');
              write(': ');
              emitType(argument.t);
            }
          default:
        }
        write(']');
      }
    }
  }

  /** Emits the union return accepted by the single overload implementation. */
  function emitOverloadedImplementationReturnType(field: GenesField,
      f: TFunc): Void {
    final signatures = field.overloads.copy();
    signatures.push(field);
    var index = 0;
    for (signature in signatures) {
      if (index++ > 0)
        write(' | ');
      final returnOverride = extractStringMeta(signature.meta,
        ':ts.returnType') ?? extractStringMeta(signature.meta,
          ':genes.returnType');
      final needsParens = returnOverride != null || switch signature.type {
        case TFun(_, result): result.match(TFun(_, _));
        default: false;
      };
      if (needsParens)
        write('(');
      if (signature == field)
        emitReturnTsType(field, f, null);
      else
        emitFieldFunctionReturnType(signature);
      if (needsParens)
        write(')');
    }
  }

  /** Use the same pre-DCE result type for method bodies and declarations. */
  function emitCapturedReturnType(captured: Null<CachedSig>): Bool {
    if (captured == null)
      return false;
    if (captured.retTsType != null)
      write(captured.retTsType);
    else if (captured.retSourceType != null)
      TypeEmitter.emitCapturedSourceType(this, captured.retSourceType);
    else
      return false;
    return true;
  }

  function emitFieldFunctionReturnType(field: GenesField,
      ?captured: CachedSig): Void {
    final returnOverride = extractStringMeta(field.meta,
      ':ts.returnType') ?? extractStringMeta(field.meta, ':genes.returnType');
    if (returnOverride != null) {
      write(returnOverride);
      return;
    }
    if (emitCapturedReturnType(captured))
      return;
    switch field.type {
      case TFun(_, result):
        emitType(result);
      default:
        write('never');
    }
  }

  function emitMethodTypeParams(field: GenesField) {
    currentCallableSignature = field.callableSignature;
    if (currentCallableSignature.isEmpty())
      return;
    emitTypeParamDecls(currentCallableSignature.parameterTypes(), true);
  }

  function emitTypeParamDecls(params: Array<Type>, withConstraints: Bool) {
    if (params.length == 0)
      return;
    write('<');
    for (param in join(params, write.bind(', '))) {
      switch param {
        case TInst(_.get() => {kind: KTypeParameter(constraints)}, _):
          // Use TypeEmitter so `@:ts.type` / `@:genes.type` overrides apply even
          // on type parameter names (see tests/TestTsTypes.hx expectations).
          TypeEmitter.emitType(this, param);
          if (withConstraints && constraints.length > 0) {
            write(' extends ');
            for (c in join(constraints, write.bind(' & ')))
              TypeEmitter.emitType(this, c);
          }
        default:
          // Fallback: best-effort rendering.
          TypeEmitter.emitType(this, param);
      }
    }
    write('>');
  }

  static inline function typeParamKey(param: Type): Null<String> {
    return switch param {
      case TInst(ref, _):
        final cl = ref.get();
        switch cl.kind {
          case KTypeParameter(_): CallableSignaturePlan.stableIdentity(cl);
          default: null;
        }
      default:
        null;
    }
  }

  /**
   * Collects generic parameters referenced by a public callable signature.
   *
   * Why: recursive anonymous types can point back to themselves. Public-surface
   * retention makes more such signatures visible than runtime DCE normally
   * leaves behind, so an unguarded walk can overflow before emission begins.
   *
   * What/How: the type-parameter result remains name-based, while anonymous
   * type refs are tracked by object identity for the duration of one signature
   * walk. Re-visiting a ref contributes no new generic parameters and is safe
   * to stop; sibling fields still share the same visited set.
   */
  static function collectUsedTypeParamKeys(type: Type,
      used: Map<String, Bool>,
      ?seenAnonymous: haxe.ds.ObjectMap<Ref<AnonType>, Bool>,
      ?boundKeys: Map<String, Bool>) {
    if (seenAnonymous == null)
      seenAnonymous = new haxe.ds.ObjectMap();
    // Do not call `followWithAbstracts` here. For this question, generic
    // arguments already expose every referenced type parameter, while following
    // recursive abstracts/typedefs can manufacture an unbounded structural
    // expansion before the anonymous-ref guard gets a chance to run.
    switch type {
      case TInst(ref, params):
        final cl = ref.get();
        switch cl.kind {
          case KTypeParameter(_):
            final key = CallableSignaturePlan.stableIdentity(cl);
            if (boundKeys == null || !boundKeys.exists(key)) used.set(key,
              true);
          default:
        }
        for (p in params)
          collectUsedTypeParamKeys(p, used, seenAnonymous, boundKeys);
      case TEnum(_, params) | TType(_, params) | TAbstract(_, params):
        for (p in params)
          collectUsedTypeParamKeys(p, used, seenAnonymous, boundKeys);
      case TFun(args, ret):
        for (a in args)
          collectUsedTypeParamKeys(a.t, used, seenAnonymous, boundKeys);
        collectUsedTypeParamKeys(ret, used, seenAnonymous, boundKeys);
      case TAnonymous(a):
        if (seenAnonymous.exists(a))
          return;
        seenAnonymous.set(a, true);
        for (f in a.get().fields) {
          if (f.params.length == 0) {
            collectUsedTypeParamKeys(f.type, used, seenAnonymous, boundKeys);
          } else {
            final added: Array<String> = [];
            final activeBound = boundKeys == null ? new Map<String,
              Bool>() : boundKeys;
            for (param in f.params)
              switch param.t {
                case TInst(ref, _):
                  final decl = ref.get();
                  if (decl.kind.match(KTypeParameter(_))) {
                    final key = CallableSignaturePlan.stableIdentity(decl);
                    if (!activeBound.exists(key)) {
                      activeBound.set(key, true);
                      added.push(key);
                    }
                  }
                default:
              }
            for (param in f.params)
              switch param.t {
                case TInst(_.get() => {kind: KTypeParameter(constraints)}, _):
                  for (constraint in constraints)
                    collectUsedTypeParamKeys(constraint, used, seenAnonymous,
                      activeBound);
                default:
              }
            collectUsedTypeParamKeys(f.type, used, seenAnonymous, activeBound);
            for (key in added)
              activeBound.remove(key);
          }
        }
      case TDynamic(t):
        if (t != null)
          collectUsedTypeParamKeys(t, used, seenAnonymous, boundKeys);
      case TMono(r):
        final inner = r.get();
        if (inner != null)
          collectUsedTypeParamKeys(inner, used, seenAnonymous, boundKeys);
      default:
    }
  }

  function emitTypeParamDeclsUnusedNever(params: Array<Type>,
      withConstraints: Bool, used: Map<String, Bool>, tsxSafe: Bool) {
    if (params.length == 0)
      return;
    write('<');
    var first = true;
    var seenDefault = false;
    for (param in params) {
      if (!first)
        write(', ');
      first = false;
      final key = typeParamKey(param);
      final defaultNever = key != null && !used.exists(key);
      final needsDefault = defaultNever || seenDefault;
      switch param {
        case TInst(_.get() => {kind: KTypeParameter(constraints)}, _):
          TypeEmitter.emitType(this, param);
          if (withConstraints && constraints.length > 0) {
            write(' extends ');
            for (c in join(constraints, write.bind(' & ')))
              TypeEmitter.emitType(this, c);
          }
        default:
          TypeEmitter.emitType(this, param);
      }
      if (needsDefault) {
        write(' = never');
        seenDefault = true;
      }
    }
    if (tsxSafe && jsxEmitTsx && params.length == 1)
      write(',');
    write('>');
  }

  function emitTypeParamDeclsTsxSafe(params: Array<Type>,
      withConstraints: Bool) {
    if (params.length == 0)
      return;
    write('<');
    var first = true;
    for (param in params) {
      if (!first)
        write(', ');
      first = false;
      switch param {
        case TInst(_.get() => {kind: KTypeParameter(constraints)}, _):
          TypeEmitter.emitType(this, param);
          if (withConstraints && constraints.length > 0) {
            write(' extends ');
            for (c in join(constraints, write.bind(' & ')))
              TypeEmitter.emitType(this, c);
          }
        default:
          TypeEmitter.emitType(this, param);
      }
    }
    // In TSX files, a single-type-param arrow function needs a trailing comma
    // to disambiguate from JSX (`<T,>(x) => ...`).
    if (jsxEmitTsx && params.length == 1)
      write(',');
    write('>');
  }

  /**
   * Remembers a local's exact emitted TypeScript type when Haxe may erase it.
   *
   * Why: closed enum abstracts can become their primitive backing type in a
   * later expression node even though the local or parameter declaration was
   * already printed as a literal union. Forgetting that declaration makes the
   * expected-type writer add a redundant `as` expression.
   *
   * What: only an explicit declaration-time override or a compiler-derived
   * enum-abstract literal union is recorded. Broad strings and other ordinary
   * locals contribute no fact, so their existing compatibility assertions are
   * preserved.
   *
   * How: Haxe local IDs are stable within one emitted module. Later local reads
   * compare the recorded TypeScript spelling with the expected union before
   * deciding whether an assertion is necessary. This changes TypeScript
   * syntax only; classic JavaScript never uses this emitter state.
   */
  function rememberEmittedLocalType(variable: TVar, haxeType: Type,
      typeOverride: Null<String>, capturedSourceType = false): Void {
    final exactType = typeOverride ?? SignatureCache.enumAbstractLiteralUnionTsType(haxeType,
      capturedSourceType);
    if (exactType != null)
      localTsTypeOverrides.set(variable.id, exactType);
  }

  /** Shared function-expression renderer; local declarations supply exact Haxe binders. */
  function emitFunctionExpression(e: TypedExpr, f: TFunc,
      ?parameters: Array<TypeParameter>): Void {
    final valueIifeDepth = this.valueIifeDepth;
    final inLoop = this.inLoop;
    final prevReturn = currentReturnType;
    final prevVoidLike = currentReturnIsVoidLike;
    final prevSuppressedOptionalFieldTarget = suppressedOptionalFieldTarget;
    final prevExpectedValueType = currentExpectedValueType;
    currentReturnType = switch e.t {
      case TFun(_, ret): ret;
      default: null;
    }
    currentReturnIsVoidLike = currentReturnType != null
      && isVoidLike(currentReturnType);
    this.valueIifeDepth = 0;
    this.inLoop = false;
    suppressedOptionalFieldTarget = null;
    currentExpectedValueType = null;
    final args = switch e.t {
      case TFun(args, _): args;
      default: [];
    }
    final noOptionalUntil = TypeUtil.lastRequiredParameterIndex(args);
    write('function ');
    if (parameters != null)
      TypeEmitter.emitParams(this, parameters.map(p -> p.t), true);
    write('(');
    for (i in joinIt(0...f.args.length, write.bind(', '))) {
      final arg = f.args[i];
      final capturedSourceType = SignatureCache.getLocalSourceType(arg.v);
      final t = capturedSourceType ?? (i < args.length ? args[i].t : arg.v.t);
      if (genes.util.TypeUtil.isRest(t))
        write('...');
      emitLocalVar(arg.v);
      final omitType = (arg.v.name == '_'
        || StringTools.startsWith(arg.v.name, '_'))
        && typeEmitsAny(t);
      if (!omitType) {
        final optional = i < args.length && args[i].opt && i > noOptionalUntil;
        final nullish = NullishContract.forParameter(t, optional);
        if (nullish.emitOptionalSyntax && !nullish.usesNullDefault)
          write('?');
        write(': ');
        if (capturedSourceType != null)
          TypeEmitter.emitCapturedSourceType(this, nullish.emittedType);
        else
          TypeEmitter.emitType(this, nullish.emittedType);
        rememberEmittedLocalType(arg.v, nullish.emittedType, null);
        if (nullish.usesNullDefault)
          write(' = null');
      }
    }
    // Omit explicit return annotations so TS can infer and preserve generic
    // inference. Writing `: any` here causes widespread `unknown` inference
    // under `strict` in downstream code (e.g. tink.*).
    write(') ');
    emitExpr(getFunctionBody(f));
    this.valueIifeDepth = valueIifeDepth;
    this.inLoop = inLoop;
    currentReturnType = prevReturn;
    currentReturnIsVoidLike = prevVoidLike;
    suppressedOptionalFieldTarget = prevSuppressedOptionalFieldTarget;
    currentExpectedValueType = prevExpectedValueType;
  }

  /**
   * Emits the exact generic signature owned by a Haxe local declaration.
   * Recursive functions start as a null-initialized local, so the binder must
   * not depend on an initializer being a function expression.
   */
  function emitGenericLocalType(v: TVar, type: Type,
      capturedSourceType: Bool): Bool {
    // The one reader of `TVar.extra` records the metadata of the parameters
    // for the incremental generator (genes-f8vc.9.27).
    final params = SignatureCache.localTypeParameters(v);
    if (params.length == 0)
      return false;
    final previousSignature = currentCallableSignature;
    currentCallableSignature = CallableSignaturePlan.local(params,
      previousSignature, currentClass == null ? [] : currentClass.params);
    TypeEmitter.emitParams(this, params.map(p -> p.t), true);
    if (capturedSourceType)
      TypeEmitter.emitCapturedSourceType(this, type, false);
    else
      TypeEmitter.emitType(this, type, false);
    currentCallableSignature = previousSignature;
    return true;
  }

  /** Uses the same local-owned binders for initialization and recursive assignment. */
  function emitGenericLocalValue(v: TVar, value: TypedExpr): Bool {
    final params = SignatureCache.localTypeParameters(v);
    if (params.length == 0)
      return false;
    switch value.expr {
      case TFunction(f):
        final previousSignature = currentCallableSignature;
        currentCallableSignature = CallableSignaturePlan.local(params,
          previousSignature, currentClass == null ? [] : currentClass.params);
        emitFunctionExpression(value, f, params);
        currentCallableSignature = previousSignature;
        return true;
      default:
        return false;
    }
  }

  override public function emitVar(declaration: TypedExpr, v: TVar,
      eo: Null<TypedExpr>) {
    if (emitReactStateProjectionDeclaration(declaration, v, eo))
      return;
    if (eo != null && emitSourceJsxPropsCarrier(declaration, v, eo))
      return;
    if (eo != null && isJsxCarrierLocal(v.id)) {
      // The linked HXX carrier is compiler-owned scaffolding, not a public
      // application value. Let TypeScript infer its exact recursive object
      // shape instead of widening a synthetic anonymous carrier to `any`.
      write('' + localDeclaration(v, true) + ' ');
      emitLocalVar(v);
      write(' = ');
      final previousCarrier = inJsxCarrierLiteral;
      inJsxCarrierLiteral = true;
      emitValue(eo);
      inJsxCarrierLiteral = previousCarrier;
      return;
    }
    // Haxe often creates `_g` temporaries while lowering loops. If such a temp
    // is initialized from an optional field already narrowed by a null guard,
    // emit the temp as non-null so generated TS matches the guarded branch.
    // A closed enum local can lose its domain during Haxe JS lowering.
    // Preserve its declared type even after cached initializer lowering. Haxe
    // checks every later assignment against that same source domain.
    final plan = localBindingPlan;
    final directSourceType = SignatureCache.getDirectEnumLocalSourceType(v);
    final capturedLocalSourceType = SignatureCache.getLocalSourceType(v) ?? directSourceType;
    final declaredType = capturedLocalSourceType ?? v.t;
    final isImmutableLocal = plan != null && !plan.isReassigned(v);
    final narrowedOptionalInit = eo != null
      && isImmutableLocal
      && requireTempPlan().tempForLocal(v) != null
      && typeAllowsNull(declaredType)
      && isNarrowedOptionalField(eo);
    final narrowedNonNullInit = eo != null
      && isImmutableLocal
      && typeAllowsNull(declaredType)
      && isNarrowedNonNull(eo);
    final narrowedConditionalInit = eo != null
      && isImmutableLocal
      && !TsNarrowingPlan.hasTsTypeOverride(v.meta)
      && TsNarrowingPlan.canNarrowNullishType(declaredType)
      && narrowingPlan != null
      && narrowingPlan.isKnownNonNullConditional(eo);
    final narrowedInit = narrowedOptionalInit || narrowedNonNullInit
      || narrowedConditionalInit;
    // TypeArguments.call(...) has already fixed the exact generic result in
    // the emitted call. An unmodified local can safely infer that narrower
    // result instead of reintroducing Haxe's erased backing type. A reassigned
    // local keeps its declared annotation: otherwise TypeScript would freeze
    // the first narrow result and reject a later assignment Haxe accepted.
    final inferExplicitCallType = eo != null && isImmutableLocal
      && ExplicitTypeArguments.infersPreciseLocalType(eo);
    final emittedType = narrowedInit ? stripNull(declaredType) : declaredType;
    // Only an unchanged local may inherit the closed state domain. A mutable
    // String local must still accept later values outside that enum.
    final projectedStateValue = eo != null
      && isImmutableLocal
      && reactStateProjectionPlan != null ? reactStateProjectionPlan.currentValueType(eo) : null;
    final projectedStateDomain = projectedStateValue == null ? null : SignatureCache.enumAbstractLiteralUnionTsType(projectedStateValue,
      true);
    final emittedTypeOverride = (narrowedInit || inferExplicitCallType) ? null : (projectedStateDomain ?? localTsTypeOverride(eo));
    rememberEmittedLocalType(v, emittedType, emittedTypeOverride,
      capturedLocalSourceType != null);
    write('' + localDeclaration(v, eo != null) + ' ');
    emitLocalVar(v);
    if (!inferExplicitCallType) {
      write(': ');
      if (!emitGenericLocalType(v, emittedType,
        capturedLocalSourceType != null))
        emitLocalType(emittedType, emittedTypeOverride,
          capturedLocalSourceType != null);
    }
    switch (eo) {
      case null:
      case {expr: TConst(TNull)}:
        write(' = ');
        emitLeadingCommentsForVar(v, eo, () -> {
          if (typeAllowsNull(emittedType)) {
            write('null');
          } else {
            // A non-nullable local initialized with `null` is an intentional
            // Haxe pattern for later assignment, commonly used for mutually
            // recursive callbacks. TypeScript's non-null assertion keeps the
            // runtime value as plain `null` without routing through Register.
            write('null!');
          }
        });
      case e:
        write(' = ');
        final runtimeGuardBridge = boundaryPlan == null ? null : boundaryPlan.runtimeGuardBridge(e);
        final valueBridge = boundaryPlan == null ? null : boundaryPlan.initializerBridge(e);
        if (runtimeGuardBridge != null) {
          // Haxe's lowered `Boot.__instanceof(raw, Target)` helper is opaque
          // to TypeScript. The immutable boundary plan has proved that this
          // initializer uses that exact `raw` local inside the guard's true
          // branch, so rendering the planned identity assertion is safe here.
          emitTokenPos(runtimeGuardBridge.pos);
          write(runtimeTypeAccessor(TypeUtil.registerType));
          write('.unsafeCast<');
          TypeEmitter.emitType(this, runtimeGuardBridge.target);
          write('>(');
          emitLeadingCommentsForVar(v, runtimeGuardBridge.source,
            () -> emitValueWithExpectedType(null, runtimeGuardBridge.source));
          write(')');
        } else if (valueBridge != null) {
          write(runtimeTypeAccessor(TypeUtil.registerType));
          write('.unsafeCast<');
          TypeEmitter.emitType(this, valueBridge.target);
          write('>(');
          emitLeadingCommentsForVar(v, valueBridge.source,
            () -> emitValueWithExpectedType(null, valueBridge.source));
          write(')');
        } else {
          emitLeadingCommentsForVar(v, e, () -> {
            if (!emitGenericLocalValue(v, e)) {
              emitValueWithExpectedType(emittedType, e);
            }
          });
        }
    }
  }

  /**
   * Reuses declaration-time TS literal unions for locals whose Haxe expression
   * type has already widened to the enum abstract's primitive representation.
   *
   * Why: Haxe enum abstracts erase to their underlying primitive in many typed
   * expression positions, so locals such as `final mode: Mode = choose()` or
   * `final mode: Mode = record.mode` can arrive here as `String` even though the
   * declaration that produced the value is emitted as `"a" | "b"`. TypeScript
   * then rejects passing that local to a parameter that still has the literal
   * union type.
   *
   * What: when the initializer is a call to a cached method, a cached class
   * field read, or an anonymous typedef field read, use the cached TS type for
   * the local annotation. The expression itself is unchanged, and classic JS
   * output is unaffected because this logic lives only in the TS emitter.
   *
   * How: `SignatureCache` records enum-abstract literal unions during
   * `onAfterTyping`, before later compiler phases follow abstracts. This helper
   * bridges that declaration-time fact back into local variable emission.
   */
  function localTsTypeOverride(eo: Null<TypedExpr>): Null<String> {
    if (eo == null)
      return null;
    if (TsBoundaryPlan.isLoweredCatchUnwrap(eo))
      return '{} | null | undefined';
    return cachedInitializerTsType(eo);
  }

  function cachedInitializerTsType(expr: TypedExpr): Null<String> {
    return switch expr.expr {
      case TCall(callee, _):
        cachedCallableReturnTsType(callee);
      case TParenthesis(inner) | TMeta(_, inner):
        cachedInitializerTsType(inner);
      case TCast(inner, null) if (!shouldPreserveImplicitCast(expr)):
        cachedInitializerTsType(inner);
      default:
        cachedFieldValueTsType(expr);
    }
  }

  function cachedCallableReturnTsType(expr: TypedExpr): Null<String> {
    return switch expr.expr {
      case TField(_, FStatic(_.get() => cl, _.get() => field)):
        final sig = SignatureCache.getSig(cl, true, field.name);
        sig == null ? null : sig.retTsType;
      case TField(_, FInstance(_.get() => cl, _, _.get() => field)):
        final sig = SignatureCache.getSig(cl, false, field.name);
        sig == null ? null : sig.retTsType;
      case TField(_, FClosure({c: _.get() => cl}, _.get() => field)):
        final sig = SignatureCache.getSig(cl, false, field.name);
        sig == null ? null : sig.retTsType;
      case TParenthesis(inner) | TMeta(_, inner):
        cachedCallableReturnTsType(inner);
      case TCast(inner, null) if (!shouldPreserveImplicitCast(expr)):
        cachedCallableReturnTsType(inner);
      default:
        null;
    }
  }

  function cachedCallableArgTsTypes(expr: TypedExpr): Array<Null<String>> {
    return switch expr.expr {
      case TField(_, FStatic(_.get() => cl, _.get() => field)):
        final sig = SignatureCache.getSig(cl, true, field.name);
        sig == null ? [] : [for (arg in sig.args) arg.tsType];
      case TField(_, FInstance(_.get() => cl, _, _.get() => field)):
        final sig = SignatureCache.getSig(cl, false, field.name);
        sig == null ? [] : [for (arg in sig.args) arg.tsType];
      case TField(_, FClosure({c: _.get() => cl}, _.get() => field)):
        final sig = SignatureCache.getSig(cl, false, field.name);
        sig == null ? [] : [for (arg in sig.args) arg.tsType];
      case TParenthesis(inner) | TMeta(_, inner):
        cachedCallableArgTsTypes(inner);
      case TCast(inner, null) if (!shouldPreserveImplicitCast(expr)):
        cachedCallableArgTsTypes(inner);
      default:
        [];
    }
  }

  /**
   * Returns a receiver's retained Haxe source type only when its emitted local
   * kept that contract.
   *
   * A parameter-level `@:ts.type` can deliberately expose a broader host type
   * than Haxe sees. In that case the emitted override, not the nominal Haxe
   * type, controls field reads, so this lookup fails closed and leaves the
   * existing boundary assertion in place.
   */
  function cachedReceiverSourceType(expr: TypedExpr): Null<Type> {
    return switch expr.expr {
      case TLocal(variable):
        receiverHasEmittedTypeOverride(expr) ? null : SignatureCache.getLocalSourceType(variable);
      case TParenthesis(inner) | TMeta(_, inner):
        cachedReceiverSourceType(inner);
      case TCast(inner, null) if (!shouldPreserveImplicitCast(expr)):
        cachedReceiverSourceType(inner);
      default:
        null;
    }
  }

  /** Whether target metadata replaced the receiver's emitted type or an intermediate field's type. */
  function receiverHasEmittedTypeOverride(expr: TypedExpr, depth = 0): Bool {
    if (depth > 32)
      return true;
    return switch expr.expr {
      case TLocal(variable):
        localTsTypeOverrides.exists(variable.id);
      case TField(next, FAnon(_.get() => parentField)) |
        TField(next, FInstance(_, _, _.get() => parentField)): explicitFieldTsType(parentField) != null || receiverHasEmittedTypeOverride(next,
          depth
          + 1);
      case TField(_, FStatic(_, _.get() => parentField)):
        explicitFieldTsType(parentField) != null;
      case TParenthesis(inner) | TMeta(_, inner):
        receiverHasEmittedTypeOverride(inner, depth + 1);
      case TCast(inner, null) if (!shouldPreserveImplicitCast(expr)):
        receiverHasEmittedTypeOverride(inner, depth + 1);
      case TCast(inner, t) if (t != null):
        receiverHasEmittedTypeOverride(inner, depth + 1);
      default:
        false;
    }
  }

  /**
   * Resolves only outer typedef/abstract shells to one expected class owner.
   *
   * A semantic zero-runtime abstract can retain exact source type arguments
   * even when its emitted receiver is the underlying extern class. Applying
   * those arguments to the accessed field proves a value already has the
   * literal union expected by TypeScript and avoids an unnecessary assertion.
   */
  static function sourceInstanceParameters(type: Type, owner: ClassType,
      depth = 0): Null<Array<Type>> {
    if (depth > 64)
      return null;
    return switch type {
      case TInst(reference, parameters): final sourceOwner = reference.get(); sourceOwner.module == owner.module && sourceOwner.name == owner.name ? parameters : null;
      case TType(reference, parameters):
        final alias = reference.get();
        sourceInstanceParameters(alias.type.applyTypeParameters(alias.params,
          parameters), owner,
          depth
          + 1);
      case TAbstract(reference, parameters):
        final abstraction = reference.get();
        sourceInstanceParameters(abstraction.type.applyTypeParameters(abstraction.params,
          parameters),
          owner, depth
          + 1);
      case TLazy(resolve):
        sourceInstanceParameters(resolve(), owner, depth + 1);
      case TMono(reference) if (reference.get() != null):
        sourceInstanceParameters(reference.get(), owner, depth + 1);
      default:
        null;
    }
  }

  function cachedFieldValueTsType(expr: TypedExpr,
      ?expectedTsType: String): Null<String> {
    return switch expr.expr {
      case TField(_, FStatic(_.get() => cl, _.get() => field)):
        switch field.kind {
          case FVar(_, _):
            explicitFieldTsType(field) ?? SignatureCache.getFieldTsType(cl,
              true, field.name);
          default:
            null;
        }
      case TField(receiver,
        FInstance(_.get() => cl, parameters, _.get() => field)):
        switch field.kind {
          case FVar(_, _):
            // A generic field declaration only contains its owner's type
            // parameter, so the declaration cache cannot know the concrete
            // literal union. Apply the receiver's actual parameters first.
            // This proves expressions such as `pair.first` already carry the
            // same exact TS type as `Pair<ClosedDomain>`; no assertion is
            // needed. If substitution cannot recover a literal union, retain
            // the declaration-time cache and its conservative behavior.
            final explicitType = explicitFieldTsType(field);
            if (explicitType != null) {
              explicitType;
            } else if (receiverHasEmittedTypeOverride(receiver)) {
              null;
            } else {
              final sourceParameters = switch cachedReceiverSourceType(receiver) {
                case null: null;
                case source: sourceInstanceParameters(source, cl);
              };
              final effectiveParameters = sourceParameters != null ? sourceParameters : parameters;
              final instantiatedType = effectiveParameters.length == cl.params.length ? field.type.applyTypeParameters(cl.params,
                effectiveParameters) : field.type;
              SignatureCache.enumAbstractLiteralUnionTsType(instantiatedType) ?? SignatureCache.getFieldTsType(cl,
                false, field.name);
            }
          default:
            null;
        }
      case TField(receiver, FAnon(_.get() => field)):
        // Inline abstracts can synthesize an anonymous storage field after the
        // declaration cache was collected. Its typed field still carries the
        // nominal source leaf; use the frozen enum values before falling back
        // to a declaration-position lookup.
        final explicit = explicitFieldTsType(field);
        final anonOwner = receiverAnonOwner(receiver, field.name);
        final cached = SignatureCache.getAnonFieldTsType(field.pos,
          anonOwner != null ? anonOwner.owner : null,
          anonOwner != null ? anonOwner.fieldPath : field.name);
        final direct = SignatureCache.enumAbstractLiteralUnionTsType(field.type);
        if (explicit != null) explicit; else
          if (receiverHasEmittedTypeOverride(receiver)) null; else
            if (expectedTsType == null) cached; else
              if (direct == expectedTsType) direct; else
                if (cached == expectedTsType) cached; else cached ?? direct;
      case TParenthesis(inner) | TMeta(_, inner):
        cachedFieldValueTsType(inner, expectedTsType);
      case TCast(inner, null) if (!shouldPreserveImplicitCast(expr)):
        cachedFieldValueTsType(inner, expectedTsType);
      default:
        null;
    }
  }

  /**
   * Resolves the owning typedef and dot-joined Haxe field path for an
   * anonymous field access chain (`t.a.value` -> owner `T`, fieldPath
   * `"a.value"`; `writer.value` -> owner `Writer`, fieldPath `"value"`), so
   * `SignatureCache.getAnonFieldTsType` looks up the exact copy key
   * (genes-f8vc.14.42). Unwraps nullability-only `TCast(inner, null)` wrappers
   * inserted by Haxe for optional/nullable intermediate structure fields after
   * null checks while preserving explicit cast receiver types on `current.t`.
   */
  static function receiverAnonOwner(receiver: TypedExpr,
      fieldName: String): Null<{
      owner: DefType,
      fieldPath: String
    }> {
    final path = [fieldName];
    var current = receiver;
    var depth = 0;
    while (depth < 32) {
      depth++;
      while (true) {
        switch current.expr {
          case TParenthesis(inner) | TMeta(_, inner):
            current = inner;
          default:
            break;
        }
      }
      final owner = receiverTypedef(current.t);
      if (owner != null) {
        path.reverse();
        return {owner: owner, fieldPath: path.join('.')};
      }
      switch current.expr {
        case TCast(inner, null) if (isNullabilityOnlyCast(current.t, inner.t)):
          current = inner;
        case TField(next, FAnon(_.get() => parentField)):
          path.push(parentField.name);
          current = next;
        default:
          return null;
      }
    }
    return null;
    }

  /**
   * True when an unsafe-form `TCast(inner, null)` only narrows or widens Haxe
   * `Null<...>` wrappers around the same underlying type, including anonymous
   * structures (which `TsBoundaryPlan.compareTypes` intentionally fails closed
   * on).
   */
  static function isNullabilityOnlyCast(target: Type, source: Type,
      depth = 0): Bool {
    if (depth > 32)
      return false;
    if (TsBoundaryPlan.compareTypes(target, source) != Incompatible)
      return true;
    final unwrappedTarget = unwrapNullAndLazy(target);
    final unwrappedSource = unwrapNullAndLazy(source);
    return switch [unwrappedTarget, unwrappedSource] {
      case [TAnonymous(targetRef), TAnonymous(sourceRef)]:
        if (targetRef == sourceRef) true; else {
          final targetFields = targetRef.get().fields;
          final sourceFields = sourceRef.get().fields;
          if (targetFields.length != sourceFields.length)
            false;
          else {
            var same = true;
            for (index in 0...targetFields.length) {
              final left = targetFields[index];
              final right = sourceFields[index];
              if (left.name != right.name) {
                same = false;
                break;
              }
              final leftPos = haxe.macro.Context.getPosInfos(left.pos);
              final rightPos = haxe.macro.Context.getPosInfos(right.pos);
              if (leftPos.file != rightPos.file
                || leftPos.min != rightPos.min
                || leftPos.max != rightPos.max
                || !isNullabilityOnlyCast(left.type, right.type, depth + 1)) {
                same = false;
                break;
              }
            }
            same;
          }
        }
      default:
        false;
    };
  }

  /** Strips outer `TLazy` and `Null<...>` wrappers for structural cast comparisons. */
  static function unwrapNullAndLazy(type: Type, depth = 0): Type {
    if (depth > 32)
      return type;
    return switch type {
      case TLazy(resolve):
        unwrapNullAndLazy(resolve(), depth + 1);
      case TAbstract(_.get() => {pack: [], name: "Null"}, [inner]) |
        TType(_.get() => {pack: [], name: "Null"}, [inner]):
        unwrapNullAndLazy(inner, depth + 1);
      default:
        type;
    };
  }

  /**
   * Returns the typedef of a field access's receiver type (through `Null`,
   * lazy types and aliases, including aliases to `Null<OtherTypedef>`), or
   * `null` when the receiver has no typedef type. Its copy of an anonymous
   * field has its own facts (genes-f8vc.14.31, genes-f8vc.14.42). Example:
   * for `writer.value` with `writer: Writer` and `typedef Writer = {> S<Tone>,
   * w: Int}`, the facts of `Writer`'s copy of `S.value`. An alias (`typedef A
   * = Writer` or `typedef MaybeWriter = Null<Writer>`) leads to the first
   * typedef whose unwrapped body is not another typedef, so `a.value` reads
   * the same facts (review of genes-ts #276).
   */
  static function receiverTypedef(type: Type, depth = 0): Null<DefType> {
    if (depth > 32)
      return null;
    return switch type {
      case TLazy(resolve):
        receiverTypedef(resolve(), depth + 1);
      case TAbstract(_.get() => {pack: [], name: "Null"}, [inner]) |
        TType(_.get() => {pack: [], name: "Null"}, [inner]):
        receiverTypedef(inner, depth + 1);
      case TType(reference, _):
        final definition = reference.get();
        switch definition.type {
          case TAbstract(_.get() => {pack: [], name: "Null"}, [inner]) |
            TType(_.get() => {pack: [], name: "Null"}, [inner]):
            final next = receiverTypedef(inner, depth + 1);
            next == null ? definition : next;
          case TType(_, _) | TLazy(_):
            final next = receiverTypedef(definition.type, depth + 1);
            next == null ? definition : next;
          default:
            definition;
        }
      default:
        null;
    }
  }

  /** Returns a field's authored TS spelling before derived enum provenance. */
  static function explicitFieldTsType(field: ClassField): Null<String> {
    return extractStringMeta(field.meta,
      ':ts.type') ?? extractStringMeta(field.meta, ':genes.type');
  }

  function emitLocalType(type: Type, typeOverride: Null<String>,
      capturedSourceType = false): Void {
    if (typeOverride != null)
      write(typeOverride);
    else if (capturedSourceType)
      TypeEmitter.emitCapturedSourceType(this, type);
    else
      TypeEmitter.emitType(this, type);
  }

  override function emitValueWithExpectedType(expected: Null<Type>,
      expr: TypedExpr) {
    final expectedTsType = expected == null ? null : SignatureCache.enumAbstractLiteralUnionTsType(expected);
    if (expectedTsType != null
      && needsEnumAbstractExpectedAssertion(expectedTsType, expr)) {
      write('(');
      emitValue(expr);
      write(' as ');
      write(expectedTsType);
      write(')');
      return;
    }
    super.emitValueWithExpectedType(expected, expr);
  }

  /**
   * Re-applies closed enum-abstract parameter types after Haxe lowers values to
   * their primitive runtime representation.
   *
   * Haxe can lower `for (id in [A, B]) consume(id)` to locals initialized from
   * primitive string literals. Those locals are still Haxe-typed as the enum
   * abstract at the call boundary, but TS only sees `string`. A tiny TS
   * assertion at the expected-type boundary preserves the source contract
   * without globally narrowing mutable local declarations.
   */
  function needsEnumAbstractExpectedAssertion(expectedTsType: String,
      expr: TypedExpr): Bool {
    var syntaxCur = expr;
    while (syntaxCur != null) {
      switch syntaxCur.expr {
        case TParenthesis(inner) | TMeta(_, inner):
          syntaxCur = inner;
        case TCast(_, null) if (shouldPreserveImplicitCast(syntaxCur)):
          // `emitUncheckedCastBridge` already emits `Register.unsafeCast<T>(...)`
          // with the exact destination type, so an outer `(... as T)` is noise.
          return false;
        default:
          break;
      }
    }
    final unwrapped = unwrapExpr(expr);
    switch unwrapped.expr {
      case TConst(TString(_) | TInt(_) | TFloat(_) | TBool(_) | TNull):
        return false;
      case TSwitch(_) | TTry(_):
        // Lowered via `TsModuleEmitter.asValue`, which emits the explicit
        // return annotation `((): <expectedTsType> => { ... })()` and forwards
        // `expected` to each return leaf instead of silencing branches with `as`.
        return false;
      case TBlock([inner]):
        return needsEnumAbstractExpectedAssertion(expectedTsType, inner);
      case TBlock(el) if (el.length > 1):
        return false;
      case TLocal(v):
        if (localTsTypeOverrides.get(v.id) == expectedTsType)
          return false;
      case TCall(callee, _):
        if (cachedCallableReturnTsType(callee) == expectedTsType)
          return false;
      case TField(_, _):
        if (cachedFieldValueTsType(unwrapped, expectedTsType) == expectedTsType)
          return false;
      case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _):
        return needsEnumAbstractExpectedAssertion(expectedTsType, inner);
      default:
    }
    return true;
  }

  static function typeAllowsNull(t: Type): Bool {
    return NullishContract.forType(t).haxeAllowsNull;
  }

  static function stripNull(t: Type): Type {
    return NullishContract.stripHaxeNull(t);
  }

  static function isNumberLike(t: Type): Bool {
    return TypeUtil.isHaxeNumberLike(t);
  }

  /**
   * Whether an operand of a numeric/relational operator needs a TS-only
   * `Register.unsafeCast<number>(...)` bridge because it is nullable in Haxe
   * and not already proved non-null by `TsNarrowingPlan`.
   */
  function needsNullableNumericOperandCast(expr: TypedExpr): Bool {
    return TypeUtil.isNullableHaxeNumber(expr.t) && !isNarrowedNonNull(expr);
  }

  /** Emits a numeric operand, wrapping it in `Register.unsafeCast<number>` when planned. */
  function emitNullableNumericOperand(expr: TypedExpr, castToNumber: Bool,
      ?op: Binop): Void {
    if (castToNumber) {
      write(runtimeTypeAccessor(TypeUtil.registerType));
      write('.unsafeCast<number>(');
      emitValue(expr);
      write(')');
    } else if (op != null) {
      emitBinopOperand(op, expr);
    } else {
      emitValue(expr);
    }
  }

  /**
   * Whether expanding `lhs op= rhs` to `lhs = Register.unsafeCast<number>(lhs) op rhs`
   * requires parentheses around `rhs` to preserve compound-assignment grouping.
   */
  static function needsAssignOpRhsParens(rhs: TypedExpr): Bool {
    if (TypeUtil.rawSyntaxReceiverNeedsParens(rhs))
      return true;
    return switch rhs.expr {
      case TMeta(_, inner) | TCast(inner, null): needsAssignOpRhsParens(inner);
      case TBinop(_, _, _) | TIf(_, _, _) | TFunction(_): true;
      case TCall({expr: TIdent('__js__')}, _): true;
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      }, _): true;
      default: false;
    };
  }

  /**
   * Emits an un-narrowed nullable numeric local `++`/`--` without triggering
   * TS18047 while preserving JavaScript numeric coercion semantics (`+null === 0`).
   */
  function emitNullableNumericIncrement(expr: TypedExpr, op: Unop,
      postFix: Bool, localTarget: TypedExpr, asValue: Bool): Void {
    final step = op == OpIncrement ? '+' : '-';
    final registerRef = runtimeTypeAccessor(TypeUtil.registerType);
    if (asValue && postFix) {
      final targetName = switch localTarget.expr {
        case TLocal(v): localName(v);
        default: "";
      };
      final registerRoot = registerRef.split('.')[0];
      var prevName = '_v';
      while (prevName == targetName || prevName == registerRoot)
        prevName += '_';
      write('(() => { const ');
      write(prevName);
      write(' = +');
      write(registerRef);
      write('.unsafeCast<number>(');
      emitValue(localTarget);
      write('); ');
      emitAssignmentTargetForOperation(expr, localTarget);
      write(' = ');
      write(prevName);
      write(' ');
      write(step);
      write(' 1; return ');
      write(prevName);
      write('; })()');
      return;
    }
    if (asValue)
      write('(');
    emitAssignmentTargetForOperation(expr, localTarget);
    write(' = ');
    write(registerRef);
    write('.unsafeCast<number>(');
    emitValue(localTarget);
    write(') ');
    write(step);
    write(' 1');
    if (asValue)
      write(')');
  }

  static function isVoidLike(t: Type): Bool {
    return switch haxe.macro.Context.followWithAbstracts(t) {
      case TAbstract(_.get() => {pack: [], name: "Void"}, _):
        true;
      case TInst(_.get() => {module: "js.lib.Promise", name: "Promise"},
        [inner]) |
        TInst(_.get() => {pack: ["js", "lib"], name: "Promise"}, [inner]):
        isVoidLike(inner);
      case TType(_.get() => {module: "js.lib.Promise", name: "Promise"},
        [inner]) |
        TType(_.get() => {pack: ["js", "lib"], name: "Promise"}, [inner]):
        isVoidLike(inner);
      default:
        false;
    }
  }

  /**
   * Why: Haxe's `js.lib.Promise.resolve(null)` can type through the stdlib
   * `ThenableStruct<T>` overload, even though native TypeScript accepts the
   * plain `null` argument and infers the resolved promise type itself.
   *
   * What/How: when the only reason to insert a `Promise.resolve(null)` cast is
   * that Haxe chose one of the stdlib thenable overload shapes
   * (`js.lib.Thenable<T>`, older `ThenableStruct<T>`, or a union containing
   * one), let the argument emit directly in that call's emission context. This
   * keeps generated TS idiomatic (`Promise.resolve(null)`) and avoids leaking
   * an imported helper alias or `PromiseLike<any>` assertion into user modules.
   * Ordinary `Thenable<T>` parameters still keep their strict null assertions.
   */
  static function isPromiseThenableType(t: Type): Bool {
    return TypeUtil.isJsPromiseThenableType(t);
  }

  static function isJsPromiseResolveCallee(callee: TypedExpr): Bool {
    return TypeUtil.isJsPromiseResolveCallee(callee);
  }

  function typeToString(type: Type): String {
    final buf = new StringBuf();
    final noop = function() {};
    final writer = {
      write: (code: String) -> buf.add(code),
      writeNewline: noop,
      emitComment: (_: String) -> {},
      increaseIndent: noop,
      decreaseIndent: noop,
      emitPos: (_: Dynamic) -> {},
      includeType: (_: Type) -> {},
      typeAccessor: ctx.typeAccessor,
      typeParameterName: parameter -> typeParameterName(parameter)
    }
    TypeEmitter.emitType(writer, type);
    return buf.toString();
  }

  override function shouldPreserveImplicitCast(e: TypedExpr): Bool {
    return boundaryPlan != null && boundaryPlan.uncheckedCastBridge(e) != null;
  }

  function emitUncheckedCastBridge(bridge: TsBoundaryPlan.TsValueBridge): Void {
    write(runtimeTypeAccessor(TypeUtil.registerType));
    write('.unsafeCast<');
    if (bridge.capturedSourceTarget)
      TypeEmitter.emitCapturedSourceType(this, bridge.target);
    else
      TypeEmitter.emitType(this, bridge.target);
    write('>(');
    emitValueWithExpectedType(null, bridge.source);
    write(')');
  }

  function addChainedAccessReceiverParens(e: TypedExpr): TypedExpr {
    function loop(e: TypedExpr): TypedExpr
      return switch e.expr {
        case TCast(e1, null) if (!shouldPreserveImplicitCast(e)):
          loop(e1);
        case TMeta(_, e1):
          loop(e1);
        case TConst(TInt(_) | TFloat(_)) | TObjectDecl(_):
          TypeUtil.with(e, TParenthesis(e));
        case _:
          e;
      }
    return loop(e);
  }

  function emitTsFieldAccess(field: FieldAccess) {
    switch field {
      case FStatic(_.get() => c, _):
        emitStaticField(c, TypeUtil.fieldName(field));
      case FEnum(_), FInstance(_), FAnon(_), FDynamic(_), FClosure(_):
        emitField(TypeUtil.fieldName(field));
    }
  }

  function emitChainedAccessReceiver(receiver: TypedExpr, assertNonNull: Bool) {
    final value = addChainedAccessReceiverParens(receiver);
    final wrapRawSyntax = TypeUtil.rawSyntaxReceiverNeedsParens(value);

    if (assertNonNull)
      write('(');
    if (wrapRawSyntax)
      write('(');

    if (assertNonNull) {
      // The following member/index access asserts the receiver is present, so
      // suppress TS-only optional-field `?? null` normalization for this inner
      // value and apply the usual Haxe non-null receiver assertion instead.
      withoutOptionalFieldNullNormalizationFor(value,
        () -> emitValueWithExpectedType(null, value));
    } else {
      emitValue(value);
    }

    if (wrapRawSyntax)
      write(')');
    if (assertNonNull)
      write('!)');
  }

  /**
   * Prints one indexed read from its immutable TypeScript projection.
   *
   * Why: `values[index]` can mean an ordinary read, a nullable Haxe value, an
   * explicit `undefined` boundary, or a generic `T`. Looking only at its type
   * while printing previously made those cases depend on mutable assignment
   * state and could suppress a nested receiver's proof.
   *
   * What/How: `TsIndexedAccessPlan` already classified the exact typed
   * occurrence. This method only spells that decision as direct indexing,
   * `?? null`, `as T`, or a postfix assertion. Receiver presence is emitted
   * independently, and the receiver and index are each evaluated once.
   */
  function emitPlannedArrayAccess(e: TypedExpr, receiver: TypedExpr,
      index: TypedExpr): Void {
    final decision = indexedAccessPlan.readDecision(e);
    switch decision.resultProjection {
      case NormalizeMissingToHaxeNull | AssertExactTypeParameter(_):
        write('(');
      case DirectRead | AssertConcreteSlotPresent:
    }
    emitPlannedIndexedReceiver(receiver, decision.receiverProjection);
    write('[');
    emitValue(index);
    write(']');
    switch decision.resultProjection {
      case DirectRead:
      case NormalizeMissingToHaxeNull:
        write(' ?? null)');
      case AssertExactTypeParameter(type):
        write(' as ');
        TypeEmitter.emitType(this, type);
        write(')');
      case AssertConcreteSlotPresent:
        write('!');
    }
  }

  /** Prints the receiver proof separately from the indexed-slot proof. */
  function emitPlannedIndexedReceiver(receiver: TypedExpr,
      projection: TsIndexedReceiverProjection): Void {
    emitChainedAccessReceiver(receiver, switch projection {
      case AssertOrdinaryHaxeNullableReceiver: true;
      case DirectReceiver | FlowAlreadyProvesPresent |
        BoundaryAlreadyAssertsExactRead: false;
    });
  }

  /**
   * Prints one writable indexed target without routing it through value-read
   * emission.
   *
   * The plan has already proved the exact wrapper-free `TArray` root. Haxe 4.3
   * cannot carry logical/nullish indexed assignments or transparent target
   * wrappers into the generated program, so the plan rejects those
   * classifier-only forms before this method can run. A postfix assertion is
   * emitted only for a proved slot-presence or primitive-coercion decision.
   */
  function emitPlannedIndexedTarget(decision: TsIndexedTargetDecision): Void {
    if (decision.wrappers.length > 0)
      CompilerDiagnostic.fail('[GTS-INDEX-WRAP-001] A classifier-only indexed target wrapper reached TypeScript emission.',
        decision.authoredTarget.pos);
    switch decision.kind {
      case Compound(LogicalAnd | LogicalOr | Nullish):
        CompilerDiagnostic.fail('[GTS-INDEX-PLAN-001] A classifier-only logical or nullish indexed assignment reached TypeScript emission.',
          decision.operation.pos);
      case PlainWrite | Compound(Arithmetic(_)) | Compound(Bitwise(_)) |
        Update(_, _):
    }
    emitExpressionPos(decision.authoredTarget);
    switch decision.coreArray.expr {
      case TArray(receiver, index):
        emitPlannedIndexedReceiver(receiver, decision.receiverProjection);
        write('[');
        emitValue(index);
        write(']');
      default:
        CompilerDiagnostic.fail('[GTS-INDEX-PLAN-002] A planned indexed target lost its TArray root.',
          decision.coreArray.pos);
    }
    switch decision.targetProjection {
      case WriteOnly | DirectNativeReadModifyWrite:
      case AssertSlotPresent | AssertPrimitiveCoercionDomain(_):
        write('!');
    }
  }

  /**
   * Lowers statement-shaped value expressions in TypeScript with a lexical
   * arrow IIFE instead of Classic JS's `(function($this) { var $r0 ... })(this)`.
   *
   * Why: Classic JS introduces an untyped `$this` parameter and an untyped
   * result variable, both of which fail strict TypeScript. A lexical arrow
   * preserves `this` without a parameter and lets TypeScript infer the result
   * type directly from returned value leaves while keeping `throw` leaves as
   * statements. Still queries `TempPlan.loweredValue` so `GTS-TEMP-PLAN-003`
   * remains enforced in both profiles.
   */
  override function asValue(expression: TypedExpr,
      assigner: (assign: TypedExpr->Void)->Void) {
    requireTempPlan().loweredValue(expression);
    final prevInLoop = inLoop;
    final prevReturnType = currentReturnType;
    final prevReturnIsVoidLike = currentReturnIsVoidLike;
    final prevSuppressedOptionalFieldTarget = suppressedOptionalFieldTarget;
    final expected = currentExpectedValueType;
    final returnAnnotation = expected == null ? null : SignatureCache.enumAbstractLiteralUnionTsType(expected,
      true);
    inLoop = false;
    currentReturnType = null;
    currentReturnIsVoidLike = false;
    suppressedOptionalFieldTarget = null;
    currentExpectedValueType = null;
    write(returnAnnotation == null ? '(() => {' : '((): $returnAnnotation => {');
    increaseIndent();
    writeNewline();
    function emitReturnLeaf(value: TypedExpr): Void {
      final thrown = genes.es.ExprEmitter.unwrapThrowingValueLeaf(value);
      if (thrown != null) {
        emitExpr(thrown);
        return;
      }
      switch value.expr {
        case TBlock([]):
          write('return null');
        case TBlock([single]) | TParenthesis(single):
          emitReturnLeaf(single);
        case TCast(single, null) if (!shouldPreserveImplicitCast(value)):
          emitReturnLeaf(single);
        case TBlock(el):
          for (element in el.slice(0, el.length - 1))
            emitBlockElement(element, true);
          emitReturnLeaf(el[el.length - 1]);
        case TSwitch(cond, cases, def):
          emitSwitch(cond, cases, def, emitReturnLeaf, false, true);
        default:
          write('return ');
          emitValueWithExpectedType(expected, value);
      }
    }
    assigner(emitReturnLeaf);
    decreaseIndent();
    writeNewline();
    write('})()');
    inLoop = prevInLoop;
    currentReturnType = prevReturnType;
    currentReturnIsVoidLike = prevReturnIsVoidLike;
    suppressedOptionalFieldTarget = prevSuppressedOptionalFieldTarget;
    currentExpectedValueType = expected;
  }

  override public function emitValue(e: TypedExpr) {
    if (lexicalBindingUsePlan != null && activeBindingExpression != e) {
      final previous = activeBindingExpression;
      activeBindingExpression = e;
      emitValue(e);
      activeBindingExpression = previous;
      return;
    }
    // Emit only the carried value while its exact generic witness is in scope.
    final explicitTypeArgumentCall = ExplicitTypeArguments.callSiteMarker(e);
    if (explicitTypeArgumentCall != null) {
      final previous = currentExplicitTypeArguments;
      currentExplicitTypeArguments = explicitTypeArgumentCall.arguments;
      emitValue(explicitTypeArgumentCall.value);
      currentExplicitTypeArguments = previous;
      return;
    }
    if (emitReactStateProjectedAccess(e))
      return;
    if (inRawSyntaxTemplate) {
      super.emitValue(e);
      return;
    }

    emitExpressionPos(e);
    final privateMethod = privateMethodCall(e);
    if (privateMethod != null) {
      emitPrivateMethodValue(privateMethod);
      return;
    }
    final enumReference = boundaryPlan == null ? null : boundaryPlan.enumReference(e);
    if (enumReference != null) {
      // Haxe used the receiving function type to select the complete generic
      // enum application. Render that immutable plan as a TypeScript
      // instantiation expression (`Choice.Left<A, B>`). This changes no
      // JavaScript value and every printed type was reserved before imports
      // were allocated.
      super.emitValue(e);
      TypeEmitter.emitParams(this, enumReference.parameters, false);
      return;
    }
    final enumPayloadRead = boundaryPlan == null ? null : boundaryPlan.enumPayloadRead(e);
    if (enumPayloadRead != null) {
      // Haxe can erase a match when generic parameters make every constructor
      // except one impossible:
      //
      //   return switch value {
      //     case Reduced(result): result;
      //   }
      //
      // The final typed AST still names `Reduced` and its exact payload slot,
      // but TypeScript sees the emitted enum as the complete union. Project the
      // receiver to that one planned variant before reading its property:
      //
      //   Register.unsafeCast<Reduction.Reduced<A, B, C, R>>(value).result
      //
      // `unsafeCast` is a runtime identity operation: it evaluates `value`
      // once and neither converts nor validates it. Ordinary emitted
      // `_hx_index` switches receive no plan and keep native TS narrowing.
      write(runtimeTypeAccessor(TypeUtil.registerType));
      write('.unsafeCast<');
      write(runtimeTypeAccessor(TEnumDecl(enumPayloadRead.owner)));
      write('.');
      write(enumPayloadRead.constructor.name);
      if (enumPayloadRead.capturedSourceParameters) {
        write('<');
        for (index in 0...enumPayloadRead.parameters.length) {
          if (index > 0)
            write(', ');
          TypeEmitter.emitCapturedSourceType(this,
            enumPayloadRead.parameters[index]);
        }
        write('>');
      } else {
        TypeEmitter.emitParams(this, enumPayloadRead.parameters, false);
      }
      write('>(');
      emitValueWithExpectedType(null, enumPayloadRead.receiver);
      write(')');
      emitField(enumPayloadRead.payloadName);
      return;
    }
    switch e.expr {
      case TLocal(_)
        if (!inTypeQueryEntityName
          && currentAssignmentTarget != e
          && boundaryPlan != null
          && boundaryPlan.localReadNeedsNonNullAssertion(e)):
        // The binding remains honestly nullable. Haxe's checked AST proved
        // only this particular read has the payload type, so preserve that
        // per-read fact as TypeScript's erased non-null assertion (`local!`).
        super.emitValue(e);
        write('!');
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      },
        [{expr: TConst(TString("undefined"))}])
        if (shouldNormalizeUndefinedToNull(e.t)):
        // See `emitExpr` for rationale.
        write('null');
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      }, args) if (emitSyntaxCodeWithArgs(args)):
        null;
      case TCall(callee = {expr: TField(target, f)}, params)
        if (fieldAccessName(f) == "get" && tsIsIMapType(target.t)
          && isNarrowedNonNull(e)):
        emitCall(callee, params, true);
        write('!');
      case TCall(callee = {expr: TField(target, f)}, params)
        if (fieldAccessName(f) == "get" && tsIsIMapType(target.t)
          && nativeMapReadNeedsAssertion(e)):
        // Haxe's non-null-safe type system can place `Null<V>` into a proven or
        // otherwise non-null destination. Preserve that typed-AST decision as
        // a local TS assertion while leaving unconstrained Map.get reads
        // honestly nullable at the public boundary.
        emitCall(callee, params, true);
        write('!');
      case TUnop(op = OpIncrement | OpDecrement, postFix, target)
        if (indexedAccessPlan.targetDecision(e) == null):
        final simpleLocal = TypeUtil.unwrapSimpleNullableNumericLocal(target);
        if (simpleLocal != null && !isNarrowedNonNull(target)) {
          emitNullableNumericIncrement(e, op, postFix, simpleLocal, true);
        } else {
          super.emitExpr(e);
        }
      case TIf(cond, thenExpr, elseExpr):
        final expected = currentExpectedValueType;
        emitRawSyntaxGroupedValueWithExpectedType(null, cond);
        write(' ? ');
        emitRawSyntaxGroupedValueWithExpectedType(expected, thenExpr);
        write(' : ');
        switch elseExpr {
          case null:
            write('null');
          case branch:
            emitRawSyntaxGroupedValueWithExpectedType(expected, branch);
        }
      case TField(_, field)
        if (StdlibTypeOverrides.needsArrayBufferAssertion(e.t, field)):
        // Haxe's 4.3.7 extern guarantees ArrayBuffer here; TS6+ widens an
        // unparameterized typed array's property to ArrayBufferLike.
        write('(');
        super.emitValue(e);
        write(' as ArrayBuffer)');
      case TField(_, f)
        if (!TypeUtil.isSelfCallField(f) && isOptionalField(f)
          && isNarrowedOptionalField(e)):
        emitNarrowedOptionalField(e);
      case TField(_, f)
        if (!inAssignTarget
          && !TypeUtil.isSelfCallField(f)
          && isOptionalField(f)
          && !isSuppressedOptionalFieldTarget(suppressedOptionalFieldTarget, e)
          && shouldNormalizeOptionalFieldRead(e)):
        emitOptionalFieldAsNull(e);
      case TCast(_, null) if (shouldPreserveImplicitCast(e)):
        final bridge = boundaryPlan == null ? null : boundaryPlan.uncheckedCastBridge(e);
        if (bridge != null)
          emitUncheckedCastBridge(bridge);
        else
          super.emitValue(e);
      case TBlock(_):
        super.emitValue(e);
      default:
        super.emitValue(e);
    }
  }

  override public function emitExpr(e: TypedExpr) {
    if (lexicalBindingUsePlan != null && activeBindingExpression != e) {
      final previous = activeBindingExpression;
      activeBindingExpression = e;
      emitExpr(e);
      activeBindingExpression = previous;
      return;
    }
    // Statement-position calls need the same erasure and scoped witness.
    final explicitTypeArgumentCall = ExplicitTypeArguments.callSiteMarker(e);
    if (explicitTypeArgumentCall != null) {
      final previous = currentExplicitTypeArguments;
      currentExplicitTypeArguments = explicitTypeArgumentCall.arguments;
      emitExpr(explicitTypeArgumentCall.value);
      currentExplicitTypeArguments = previous;
      return;
    }
    if (emitReactStateProjectedAccess(e))
      return;
    if (CompilerInternal.isSideEffectImportMarkerCall(e))
      return;
    if (inRawSyntaxTemplate) {
      super.emitExpr(e);
      return;
    }

    emitExpressionPos(e);
    final runtimeByteCacheRead = boundaryPlan == null ? null : boundaryPlan.runtimeByteCacheRead(e);
    if (!inAssignTarget && runtimeByteCacheRead != null) {
      emitRuntimeByteCacheRead(e, runtimeByteCacheRead);
      return;
    }
    switch e.expr {
      case TBlock(el):
        write('{');
        increaseIndent();
        for (element in el)
          emitBlockElement(element);
        decreaseIndent();
        writeNewline();
        write('}');
      case TLocal(v):
        emitLocalVar(v);
      case TObjectDecl(fields):
        emitObjectDeclWithFieldTypes(e, fields);
      case TNew(c, params, values)
        if (boundaryPlan != null && boundaryPlan.constructor(e) != null):
        final decision = boundaryPlan.constructor(e);
        write(switch c.get().constructor {
          case null: 'new ';
          case _.get() => ctor if (ctor.meta.has(':selfCall')): '';
          default: 'new ';
        });
        write(runtimeTypeAccessor(TClassDecl(c)));
        if (params.length > 0 && params.exists(typeUsesTypeParameter))
          TypeEmitter.emitParams(this, params, false);
        write('(');
        for (index in 0...values.length) {
          if (index > 0)
            write(', ');
          final expected = index < decision.argumentTypes.length ? decision.argumentTypes[index] : null;
          final bridge = decision.bridgeAt(index);
          if (bridge == null) {
            emitValueWithExpectedType(expected, values[index]);
          } else {
            write(runtimeTypeAccessor(TypeUtil.registerType));
            write('.unsafeCast<');
            TypeEmitter.emitType(this, bridge.target);
            write('>(');
            emitValueWithExpectedType(null, bridge.source);
            write(')');
          }
        }
        write(')');
      case TNew(c, params, values)
        if (params.length > 0 && params.exists(typeUsesTypeParameter)):
        // Constructor inference cannot recover outer method/class parameters
        // from a polymorphic function argument (`new LazyFunc(Empty.make)` is a
        // common example). The typed AST already contains the exact
        // instantiation, so print it only when it references an in-scope type
        // parameter and inference would otherwise be lossy.
        write(switch c.get().constructor {
          case null: 'new ';
          case _.get() => ctor if (ctor.meta.has(':selfCall')): '';
          default: 'new ';
        });
        write(runtimeTypeAccessor(TClassDecl(c)));
        TypeEmitter.emitParams(this, params, false);
        write('(');
        for (value in join(values, write.bind(', ')))
          emitValue(value);
        write(')');
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      },
        [{expr: TConst(TString("undefined"))}])
        if (shouldNormalizeUndefinedToNull(e.t)):
        // Haxe stdlib sometimes uses `js.Syntax.code("undefined")` in places
        // where `null` is the intended "no value" signal (e.g. `HxOverrides.cca`).
        // Normalize to `null` to keep TS `strictNullChecks` consistent.
        write('null');
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      }, args) if (emitSyntaxCodeWithArgs(args)):
        null;
      case TConst(TNull):
        if (typeAllowsNull(e.t)
          || (suppressPromiseResolveNullThenableCast
            && isPromiseThenableType(e.t))) {
          write('null');
        } else {
          write(runtimeTypeAccessor(TypeUtil.registerType));
          write('.unsafeCast<');
          TypeEmitter.emitType(this, e.t);
          write('>(null)');
        }
      case TCast(e1, null):
        final bridge = boundaryPlan == null ? null : boundaryPlan.uncheckedCastBridge(e);
        if (bridge != null) {
          emitUncheckedCastBridge(bridge);
        } else {
          emitExpr(e1);
        }
      case TBinop(op = OpAssign, lhs, rhs)
        if (boundaryPlan != null && boundaryPlan.hostCallbackBridge(e) != null):
        final bridge = boundaryPlan.hostCallbackBridge(e);
        emitAssignmentTargetForOperation(e, lhs);
        writeSpace();
        writeBinop(op);
        writeSpace();
        write(runtimeTypeAccessor(TypeUtil.registerType));
        write('.unsafeCast<typeof ');
        emitTypeQueryEntityName(bridge.target);
        write('>(');
        emitValueWithExpectedType(null, bridge.source);
        write(')');
      case TBinop(op = OpAssign, lhs = {expr: TField(_, f)}, rhs)
        if (isOverriddenField(f)):
        emitAssignmentTargetForOperation(e, lhs);
        writeSpace();
        writeBinop(op);
        writeSpace();
        final meta = switch f {
          case FInstance(_, _, cf) | FStatic(_, cf) | FAnon(cf): cf.get()
              .meta;
          default: null;
        }
        final typeOverride = extractStringMeta(meta,
          ':ts.type') ?? extractStringMeta(meta, ':genes.type');
        // If the override is `any` or `unknown`, every TypeScript value is
        // directly assignable without a cast.
        if (typeOverride == null || typeOverride == 'any'
          || typeOverride == 'unknown') {
          emitValueWithExpectedType(lhs.t, rhs);
        } else {
          write(runtimeTypeAccessor(TypeUtil.registerType));
          write('.unsafeCast<');
          write(typeOverride);
          write('>(');
          emitValueWithExpectedType(lhs.t, rhs);
          write(')');
        }
      case TBinop(op = OpAssign, lhs, rhs)
        if (boundaryPlan != null && boundaryPlan.assignmentBridge(e) != null):
        final bridge = boundaryPlan.assignmentBridge(e);
        emitAssignmentTargetForOperation(e, lhs);
        writeSpace();
        writeBinop(op);
        writeSpace();
        write(runtimeTypeAccessor(TypeUtil.registerType));
        write('.unsafeCast<');
        TypeEmitter.emitType(this, bridge.target);
        write('>(');
        emitValueWithExpectedType(null, bridge.source);
        write(')');
      case TBinop(op = OpAssignOp(innerOp), lhs, rhs)
        if (TypeUtil.isNumericCoercingBinop(innerOp, e.t)):
        final simpleLocal = TypeUtil.unwrapSimpleNullableNumericLocal(lhs);
        final castLeft = simpleLocal != null && !isNarrowedNonNull(lhs);
        final castRight = needsNullableNumericOperandCast(rhs);
        if (castLeft) {
          emitAssignmentTargetForOperation(e, simpleLocal);
          write(' = ');
          emitNullableNumericOperand(simpleLocal, true);
          writeSpace();
          writeBinop(innerOp);
          writeSpace();
          if (castRight) {
            emitNullableNumericOperand(rhs, true);
          } else {
            final groupRhs = needsAssignOpRhsParens(rhs);
            if (groupRhs)
              write('(');
            emitValueWithExpectedType(lhs.t, rhs);
            if (groupRhs)
              write(')');
          }
        } else if (castRight) {
          emitAssignmentTargetForOperation(e, lhs);
          writeSpace();
          writeBinop(op);
          writeSpace();
          emitNullableNumericOperand(rhs, true);
        } else {
          emitAssignmentTargetForOperation(e, lhs);
          writeSpace();
          writeBinop(op);
          writeSpace();
          emitValueWithExpectedType(lhs.t, rhs);
        }
      case TBinop(op = OpAssign | OpAssignOp(_), lhs, rhs):
        emitAssignmentTargetForOperation(e, lhs);
        writeSpace();
        writeBinop(op);
        writeSpace();
        final emittedGeneric = switch [op, lhs.expr] {
          case [OpAssign, TLocal(v)]: emitGenericLocalValue(v, rhs);
          default: false;
        };
        if (!emittedGeneric) {
          final expected = op == OpAssign ? presentOptionalWriteType(nullishFieldContract(lhs),
            lhs.t, rhs) : lhs.t;
          emitValueWithExpectedType(expected, rhs);
        }
      case TUnop(op = OpIncrement | OpDecrement, postFix, target):
        final decision = indexedAccessPlan.targetDecision(e);
        if (decision == null) {
          final simpleLocal = TypeUtil.unwrapSimpleNullableNumericLocal(target);
          if (simpleLocal != null && !isNarrowedNonNull(target)) {
            emitNullableNumericIncrement(e, op, postFix, simpleLocal, false);
          } else {
            super.emitExpr(e);
          }
        } else if (postFix) {
          emitPlannedIndexedTarget(decision);
          writeUnop(op);
        } else {
          writeUnop(op);
          emitPlannedIndexedTarget(decision);
        }
      case TUnop(op, postFix, operand)
        if (TypeUtil.isNumericCoercingUnop(op, postFix)):
        if (needsNullableNumericOperandCast(operand)) {
          writeUnop(op);
          emitNullableNumericOperand(operand, true);
        } else {
          super.emitExpr(e);
        }
      case TField(x, f) if (TypeUtil.isSelfCallField(f)):
        // `@:selfCall` compiles to a direct invocation of the receiver, never a
        // `.field` property read. Preserve TS non-null assertions for nullable
        // receivers (`(x!)(args)` / `((await load())!)(args)`) without printing
        // the erased method name, and delegate non-nullable / static cases to
        // `super.emitExpr(e)` so field-level `@:jsRequire` and direct module
        // bindings keep their `ExprEmitter` lowering (genes-o0hf).
        if (typeAllowsNull(x.t) && !isNarrowedNonNull(x)) {
          emitChainedAccessReceiver(x, true);
        } else {
          super.emitExpr(e);
        }
      case TField(_, f)
        if (!inAssignTarget && isOptionalField(f) && isNarrowedOptionalField(e)):
        emitNarrowedOptionalField(e);
      case TArray(receiver, index):
        emitPlannedArrayAccess(e, receiver, index);
      case TField(x,
        f) // If the receiver type is nullable in TS (`T | null`), TS does not
        // reliably narrow property accesses across statements (e.g. `this.pos`).
        // Add a non-null assertion to preserve Haxe semantics under `strict`.
        //
        // Note: skip dynamic-iterator special cases handled by the JS emitter.
        if (typeAllowsNull(x.t)
          && !(fieldAccessName(f) == "iterator"
            && genes.util.TypeUtil.isDynamicIterator(x))):
        final normalizeOptionalField = !inAssignTarget
          && !isSuppressedOptionalFieldTarget(suppressedOptionalFieldTarget, e)
          && optionalFieldNeedsNullNormalization(f);
        function skip(e: TypedExpr): TypedExpr
          return switch e.expr {
            case TCast(e1, null) if (!shouldPreserveImplicitCast(e)): skip(e1);
            case TMeta(_, e1): skip(e1);
            case TConst(TInt(_) | TFloat(_)) | TObjectDecl(_): TypeUtil.with(e,
                TParenthesis(e));
            case _: e;
          }
        if (normalizeOptionalField)
          write('(');
        emitChainedAccessReceiver(skip(x), !isNarrowedNonNull(x));
        emitTsFieldAccess(f);
        if (normalizeOptionalField)
          write(' ?? null)');
      case TField(x, f)
        if (TypeUtil.rawSyntaxReceiverNeedsParens(x)
          && !(fieldAccessName(f) == "iterator"
            && genes.util.TypeUtil.isDynamicIterator(x))):
        final normalizeOptionalField = !inAssignTarget
          && !isSuppressedOptionalFieldTarget(suppressedOptionalFieldTarget, e)
          && optionalFieldNeedsNullNormalization(f);
        if (normalizeOptionalField)
          write('(');
        emitChainedAccessReceiver(x, false);
        emitTsFieldAccess(f);
        if (normalizeOptionalField)
          write(' ?? null)');
      case TField(_, f)
        if (!inAssignTarget
          && !isSuppressedOptionalFieldTarget(suppressedOptionalFieldTarget, e)
          && optionalFieldNeedsNullNormalization(f)):
        // Optional anonymous structure fields may be absent at runtime (`undefined`)
        // but Haxe treats access as `null` in most contexts. Normalize to `null`
        // to avoid leaking `undefined` into TS types.
        write('(');
        super.emitExpr(e);
        write(' ?? null)');
      case TReturn(eo):
        switch eo {
          case null:
            write('return');
          case e1:
            final ret = currentReturnType;
            final nativeAsyncReturn = nativeAsyncPlan == null ? null : nativeAsyncPlan.returnValue(e1);
            final unwrapped = unwrapExpr(nativeAsyncReturn ?? e1);
            final isNull = isNullConst(unwrapped)
              || isJsUndefinedConst(unwrapped);
            if (currentReturnIsVoidLike && isNull) {
              // Haxe often uses `null` as the implicit return value for `Void`.
              // In TS, `return null` is not valid for `void` / `Promise<void>`.
              write('return');
            } else {
              write('return ');
              final bridge = boundaryPlan == null ? null : boundaryPlan.returnBridge(e);
              if (bridge != null) {
                write(runtimeTypeAccessor(TypeUtil.registerType));
                write('.unsafeCast<');
                if (bridge.capturedSourceTarget)
                  TypeEmitter.emitCapturedSourceType(this, bridge.target);
                else
                  TypeEmitter.emitType(this, bridge.target);
                write('>(');
                // Preserve the source expression's own null/undefined
                // projection; the planned identity bridge is a later boundary.
                emitValueWithExpectedType(null, bridge.source);
                write(')');
              } else {
                emitValueWithExpectedType(ret, e1);
              }
            }
        }
      case TCall(fn, args) if (TypeUtil.isNativeArrayRemovalCall(fn)):
        // Array#shift/#pop returns `T | undefined` in TS. When the Haxe code
        // guarantees non-emptiness (e.g. checked `.length > 0`), allow calling
        // the returned function under `strict`.
        write('(');
        emitValue(fn);
        write('!)(');
        for (arg in join(args, write.bind(', ')))
          emitValue(arg);
        write(')');
      case TCall(callee = {expr: TField(target, f)}, params)
        if (fieldAccessName(f) == "get" && tsIsIMapType(target.t)
          && isNarrowedNonNull(e)):
        emitCall(callee, params, true);
        if (typeAllowsNull(e.t))
          write('!');
      case TFor(_, _, _):
        final wasInLoop = inLoop;
        inLoop = true;
        final lowered = requireTempPlan().loweredFor(e);
        final v = lowered.variable;
        final itExpr = lowered.iteratorExpression;
        final body = lowered.body;
        var localIt: Null<TVar> = null;
        var tempIt: Null<String> = null;
        switch lowered.iterator {
          case ExistingIterator(iteratorLocal):
            localIt = iteratorLocal;
          case TemporaryIterator(temp):
            tempIt = temp.name;
            write('$declare ' + getLocalIdent(temp.name) + ' = ');
            emitValue(temp.initializer);
            writeNewline();
        }

        function emitIterator() {
          if (localIt != null)
            emitLocalVar(localIt);
          else
            emitLocalIdent(tempIt);
        }

        write('while (');
        emitIterator();
        write('.hasNext()) {');
        increaseIndent();
        writeNewline();
        write('' + localDeclaration(v, true) + ' ');
        emitLocalVar(v);
        write(' = ');
        emitIterator();
        write('.next()');
        writeNewline();
        emitBlockElement(body);
        decreaseIndent();
        writeNewline();
        write('}');
        inLoop = wasInLoop;
      case TIf(cond, thenExpr, elseExpr):
        write('if ');
        emitValue(cond);
        writeSpace();
        emitExpr(TypeUtil.block(thenExpr));
        switch elseExpr {
          case null:
          case branch:
            emitPos(branch.pos);
            write(' else ');
            emitExpr(switch branch.expr {
              case TIf(_, _, _): branch;
              case _: TypeUtil.block(branch);
            });
        }
      case TTry(etry, [{v: v, expr: ecatch}]):
        write('try ');
        emitExpr(etry);
        write('catch (');
        emitLocalVar(v);
        write(') ');
        emitExpr(ecatch);
      case TTry(_):
        throw 'Unhandled try/catch, please report';
      case TFunction(f):
        emitFunctionExpression(e, f);
      case TBinop(op, e1, e2) if (TypeUtil.isNumericCoercingBinop(op, e.t)):
        final castLeft = needsNullableNumericOperandCast(e1);
        final castRight = needsNullableNumericOperandCast(e2);
        if (!castLeft && !castRight) {
          super.emitExpr(e);
        } else {
          // Numeric and relational operators on nullable numbers are allowed
          // in Haxe but rejected by TS `strictNullChecks`. Cast un-narrowed
          // operands to `number` to preserve JS coercion semantics (`null + 2`
          // is `2`, `null > 0` is `false`, etc.) while keeping narrowed locals
          // and string concatenation cast-free.
          emitNullableNumericOperand(e1, castLeft, op);
          writeSpace();
          writeBinop(op);
          writeSpace();
          emitNullableNumericOperand(e2, castRight, op);
        }
      case TBinop(op = OpEq | OpNotEq, e1, e2)
        if (isNullConst(e1) || isNullConst(e2)):
        emitValueWithPlainNull(e1);
        writeSpace();
        writeBinop(op);
        writeSpace();
        emitValueWithPlainNull(e2);
      case TCall({expr: TField(_, f)}, [{expr: TConst(TString(name))}])
        if (switch f {
            case FStatic(cl, cf)
              if (cl.get().module == "genes.Register"
                && cl.get().name == "Register" && cf.get().name == "global"):
              true;
            default:
              false;
          }):
          // Avoid leaking `unknown` from `Register.global()` into user modules for
          // common reflection registries.
          switch name {
            case "$hxEnums":
              write(runtimeTypeAccessor(TypeUtil.registerType));
              write('.hxEnums()');
            case "$hxClasses":
              write(runtimeTypeAccessor(TypeUtil.registerType));
              write('.hxClasses()');
            default:
              super.emitExpr(e);
          }
      default:
        super.emitExpr(e);
    }
  }

  /**
   * Emits one assignment's complete left-hand side without rewriting its root
   * as a value read.
   *
   * Why: a direct local target (`local = value`) must not become `local!`,
   * while the local inside a member target (`local.field = value`) is still a
   * receiver read and may own an exact planned non-null fact.
   *
   * What/How: retain the established broad assignment-target mode for
   * optional-field and indexed-write behavior, and separately remember the
   * exact root node. Nested receiver/index expressions therefore keep their
   * read decisions, while only the root local is suppressed. Restore both
   * scopes so a nested expression cannot leak state into its caller.
   */
  function emitAssignmentTarget(target: TypedExpr): Void {
    final previousInAssignTarget = inAssignTarget;
    final previousAssignmentTarget = currentAssignmentTarget;
    inAssignTarget = true;
    currentAssignmentTarget = target;
    emitValue(target);
    currentAssignmentTarget = previousAssignmentTarget;
    inAssignTarget = previousInAssignTarget;
  }

  /** Uses the indexed plan when this exact operation owns an indexed target. */
  function emitAssignmentTargetForOperation(operation: TypedExpr,
      target: TypedExpr): Void {
    final decision = indexedAccessPlan.targetDecision(operation);
    if (decision == null)
      emitAssignmentTarget(target);
    else
      emitPlannedIndexedTarget(decision);
  }

  /**
   * Emits a host field as a legal TypeScript type-query entity name.
   *
   * Why: `typeof reader.onerror` asks TypeScript for the host declaration's
   * property type without reading the property at runtime. Unlike ordinary
   * value code, that grammar cannot contain a non-null assertion:
   * `typeof reader!.onerror` is invalid TypeScript.
   *
   * What/How: the boundary plan admits only a non-null local declaration, and
   * this separate printer scope prevents any value-use assertion from entering
   * the entity name. Keeping both checks makes the syntax fail closed if either
   * the local-read plan or host-callback plan changes later.
   */
  function emitTypeQueryEntityName(target: TypedExpr): Void {
    final previousInAssignTarget = inAssignTarget;
    final previousAssignmentTarget = currentAssignmentTarget;
    final previousInTypeQueryEntityName = inTypeQueryEntityName;
    inAssignTarget = true;
    currentAssignmentTarget = target;
    inTypeQueryEntityName = true;
    emitValue(target);
    inTypeQueryEntityName = previousInTypeQueryEntityName;
    currentAssignmentTarget = previousAssignmentTarget;
    inAssignTarget = previousInAssignTarget;
  }

  /**
   * Reads the semantic plan instead of inferring control flow while printing.
   *
   * Every current lookup uses an original typed Haxe expression. A focused
   * inventory also covers the default-argument wrappers created later by
   * `getFunctionBody`: those wrappers are emitted, but none is passed to this
   * semantic query. A missing program point is therefore a planning error, not
   * permission to guess. If a future emitter-owned wrapper genuinely needs a
   * lookup, it must carry explicit source provenance before being admitted.
   */
  function isNarrowedNonNull(e: TypedExpr): Bool {
    final plan = narrowingPlan;
    #if genes.ts.narrowing_inventory
    if (plan != null) {
      switch plan.lookupProvenance(e) {
        case PlannedSourceExpression:
          haxe.macro.Context.info("[GTS-NARROW-INVENTORY] planned-source-expression",
            e.pos);
        case MissingSourceProgramPoint:
          haxe.macro.Context.info("[GTS-NARROW-INVENTORY] missing-source-program-point",
            e.pos);
        case EmitterSynthesizedExpression:
          haxe.macro.Context.info("[GTS-NARROW-INVENTORY] emitter-synthesized-expression",
            e.pos);
      }
    }
    #end
    return plan != null && plan.isKnownNonNull(e);
  }

  function isNarrowedOptionalField(e: TypedExpr): Bool {
    return isNarrowedNonNull(e);
  }

  static function tsIsIMapType(t: Type): Bool {
    return TsNarrowingPlan.mapValueType(t) != null;
  }

  static function isOptionalField(f: FieldAccess): Bool {
    final contract = nullishFieldAccessContract(f);
    return contract != null && contract.mayBeOmitted;
  }

  /**
   * Recovers the shared optional-property contract for a typed field access.
   *
   * Why: a bare `@:optional` test is not enough. Ordinary Haxe optionals need
   * `?? null`, while optional `Undefinable<T>` fields must preserve the real
   * JavaScript `undefined` promised by their public type. Keeping this lookup
   * next to access lowering prevents later expression branches from silently
   * reintroducing printer-local nullish policy.
   */
  static function nullishFieldAccessContract(f: FieldAccess): Null<NullishContract> {
    return switch f {
      case FAnon(cf) | FInstance(_, _, cf) | FStatic(_, cf):
        NullishContract.forField(cf.get());
      default:
        null;
    }
  }

  static function nullishFieldContract(e: TypedExpr): Null<NullishContract> {
    return switch unwrapExpr(e).expr {
      case TField(_, f):
        nullishFieldAccessContract(f);
      default:
        null;
    }
  }

  static function optionalFieldNeedsNullNormalization(f: FieldAccess): Bool {
    final contract = nullishFieldAccessContract(f);
    return contract != null && contract.normalizeUndefinedReadToNull;
  }

  function emitNarrowedOptionalField(e: TypedExpr) {
    switch unwrapExpr(e).expr {
      case TField(receiver, f):
        write('(');
        emitChainedAccessReceiver(receiver, false);
        emitTsFieldAccess(f);
        write('!)');
      default:
        emitValue(e);
    }
  }

  function emitOptionalFieldAsNull(e: TypedExpr) {
    // Re-enter TS expression emission so nested receiver rewrites still apply.
    // The base JS emitter would print `record.child.label ?? null` and skip the
    // TS-only non-null receiver handling needed for strict null checks.
    emitExpr(e);
  }

  /**
   * Matches only the exact optional-field read(s) directly occupying a JSX prop
   * or non-null receiver slot, never nested callbacks, calls, or lowered blocks.
   */
  static function isSuppressedOptionalFieldTarget(target: Null<TypedExpr>,
      candidate: TypedExpr): Bool {
    if (target == null)
      return false;
    if (target == candidate)
      return true;
    return switch target.expr {
      case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, null) |
        TBlock([inner]):
        isSuppressedOptionalFieldTarget(inner, candidate);
      case TIf(_, thenExpr, elseExpr): isSuppressedOptionalFieldTarget(thenExpr,
          candidate) || (elseExpr != null
          && isSuppressedOptionalFieldTarget(elseExpr, candidate));
      default:
        false;
    };
  }

  function withoutOptionalFieldNullNormalizationFor(target: TypedExpr,
      emit: Void->Void) {
    final previous = suppressedOptionalFieldTarget;
    suppressedOptionalFieldTarget = target;
    emit();
    suppressedOptionalFieldTarget = previous;
  }

  /**
   * Renders one preplanned Haxe runtime byte-cache read.
   *
   * `unsafeCast` is runtime identity: it returns the exact JavaScript value
   * passed to it. For `hxBytes`, `?? null` first preserves Haxe's missing-value
   * convention, then the planned target explains the cache's exact wrapper
   * type to TypeScript. For an initialized `bufferValue` read, postfix `!`
   * removes only the ambient property's optional `undefined`; it performs no
   * JavaScript check or conversion.
   */
  function emitRuntimeByteCacheRead(expression: TypedExpr,
      decision: TsRuntimeByteCacheRead): Void {
    switch decision.action {
      case NullableWrapper(target):
        write(runtimeTypeAccessor(TypeUtil.registerType));
        write('.unsafeCast<');
        TypeEmitter.emitType(this, target);
        write('>((');
        super.emitExpr(expression);
        write(' ?? null))');
      case InitializedValueAs(target):
        write(runtimeTypeAccessor(TypeUtil.registerType));
        write('.unsafeCast<');
        TypeEmitter.emitType(this, target);
        write('>(');
        super.emitExpr(expression);
        write('!)');
    }
  }

  /**
   * Preserves explicit JavaScript `undefined` inside a shared raw template.
   *
   * The base emitter owns placeholder parsing and resolves every other value
   * through the active target. Only genes-ts needs this override: its ordinary
   * nullable-Haxe path can normalize `undefined` to `null`, while raw syntax is
   * an explicit host-language boundary whose spelling must remain unchanged.
   */
  override public function emitRawSyntaxTemplateValue(value: TypedExpr): Void {
    if (isJsUndefinedConst(value)) {
      // A raw syntax template argument that is explicitly JavaScript
      // `undefined` must stay `undefined`. The ordinary nullable-Haxe
      // normalization to `null` would change nested raw checks such as
      // `js.Syntax.code("({0}) === undefined", Undefinable.absent())`.
      write('undefined');
      return;
    }
    final previous = inRawSyntaxTemplate;
    inRawSyntaxTemplate = false;
    emitValue(value);
    inRawSyntaxTemplate = previous;
  }

  /**
   * Emits object literals while preserving anonymous-field type context.
   *
   * Why: Haxe treats most absent JS values as `null`, so genes-ts normally
   * rewrites `js.Syntax.code("undefined")` to `null` when the expression is
   * nullable. `genes.ts.Undefinable<T>` is the explicit exception: it means the
   * public TypeScript contract is `T | undefined`, not `T | null`.
   *
   * What/How: object-literal fields carry their expected anonymous field type on
   * the enclosing object, not always on the field expression itself. While
   * emitting each field value, record that expected type so the existing
   * undefined-normalization rule can skip Undefinable fields only.
   */
  function emitObjectDeclWithFieldTypes(e: TypedExpr,
      fields: Array<{name: String, expr: TypedExpr}>) {
    write('{');
    final objectType = currentExpectedValueType != null ? currentExpectedValueType : e.t;
    for (field in join(fields, write.bind(', '))) {
      final anonymousField = TypeUtil.anonymousField(objectType, field.name);
      emitPos(field.expr.pos);
      emitString(anonymousField == null ? field.name : TypeUtil.classFieldName(anonymousField));
      write(': ');
      if (inJsxCarrierLiteral) {
        final previousCarrier = inJsxCarrierLiteral;
        inJsxCarrierLiteral = field.name == '__genesJsxPropNext';
        emitObjectDeclFieldValue(anonymousField,
          TypeUtil.anonymousFieldType(objectType, field.name), field.expr);
        if (field.name == '__genesJsxPropValue'
          && isDirectStringLiteral(field.expr) && !typeAllowsNull(field.expr.t)) {
          write(' as const');
        }
        inJsxCarrierLiteral = previousCarrier;
      } else {
        emitObjectDeclFieldValue(anonymousField,
          TypeUtil.anonymousFieldType(objectType, field.name), field.expr);
      }
    }
    write('}');
  }

  function emitObjectDeclFieldValue(field: Null<ClassField>,
      expected: Null<Type>, expr: TypedExpr): Void {
    final nullish = field == null ? null : NullishContract.forField(field);
    if (nullish != null && nullish.normalizeNullWriteToUndefined
      && mayEmitNull(expr)) {
      // `@:ts.optional` keeps Haxe source reads nullable, but the generated TS
      // object-boundary contract is omission/undefined. Normalize only while
      // emitting that marked field so ordinary Haxe optional fields still use
      // null as their source-level missing sentinel.
      write('(');
      final groupOperand = TypeUtil.coalesceLeftOperandNeedsParens(expr);
      if (groupOperand)
        write('(');
      emitValueWithExpectedType(expected, expr);
      if (groupOperand)
        write(')');
      write(' ?? undefined)');
      return;
    }
    if (expected != null
      && !typeAllowsNull(expected)
      && typeAllowsNull(expr.t)
      && !isNarrowedNonNull(expr)) {
      // Haxe is not null-safe by default and can intentionally place a nullable
      // value into a non-null anonymous field. Preserve the runtime value while
      // making that typed-AST decision explicit to strict TypeScript.
      write('(');
      emitValueWithExpectedType(expected, expr);
      write(')!');
      return;
    }
    emitValueWithExpectedType(presentOptionalWriteType(nullish, expected,
      expr), expr);
  }

  /**
   * Returns the expected type of a present value written into a field.
   *
   * Why: Haxe types an optional field `?kind: Kind` as `Null<Kind>`. With
   * `@:ts.optional`, TypeScript declares the property as
   * `kind?: "auto" | "full" | undefined`, so `null` is not a valid value
   * there. An enum-abstract value written into the field can get a small
   * assertion to its expected type (see
   * `needsEnumAbstractExpectedAssertion`). Built from `Null<Kind>`, that
   * assertion was `(kind as "auto" | "full" | null)`, which strict TypeScript
   * rejects for this property.
   *
   * What/How: when `field` is `@:ts.optional` and `value` cannot produce
   * `null`, remove Haxe's synthetic `Null` from `expected`. This is the
   * property's emitted value type (`NullishContract.emittedType`). The
   * assertion, if one is still needed, becomes `"auto" | "full"`, and a value
   * that already has that type needs none. Every other write keeps
   * `expected`. An ordinary Haxe optional field keeps its `T | null`
   * contract. A value that can be `null` is not changed here: an object
   * literal already writes it as `(value ?? undefined)`. Only TypeScript
   * types change; the runtime value is the same.
   *
   * Used by object-literal fields (`emitObjectDeclFieldValue`) and by plain
   * `=` assignments to a field.
   * See `tests/genes-ts/repros/optional-enum-abstract-writes`.
   */
  static function presentOptionalWriteType(field: Null<NullishContract>,
      expected: Null<Type>, value: TypedExpr): Null<Type> {
    if (expected == null
      || field == null
      || !field.normalizeNullWriteToUndefined
      || mayEmitNull(value))
      return expected;
    return stripNull(expected);
  }

  static function typeUsesTypeParameter(type: Type): Bool {
    final used = new Map<String, Bool>();
    collectUsedTypeParamKeys(type, used);
    return used.keys().hasNext();
  }

  static function mayEmitNull(expr: TypedExpr): Bool {
    return switch expr.expr {
      case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, _) |
        TBlock([inner]):
        mayEmitNull(inner);
      case TConst(TNull):
        true;
      case TConst(_):
        false;
      case TObjectDecl(_) | TArrayDecl(_) | TFunction(_) | TNew(_, _, _):
        false;
      case TField(_, FEnum(_, _)):
        false;
      case TCall(callee, _) if (isEnumConstructorCallee(callee)):
        false;
      case TIf(_, thenExpr, elseExpr): mayEmitNull(thenExpr) || elseExpr == null || mayEmitNull(elseExpr);
      default:
        typeAllowsNull(expr.t);
    }
  }

  static function isEnumConstructorCallee(callee: TypedExpr): Bool {
    return switch unwrapExpr(callee).expr {
      case TField(_, FEnum(_, _)):
        true;
      default:
        false;
    }
  }

  override function emitSwitch(cond: TypedExpr,
      cases: Array<{values: Array<TypedExpr>, expr: TypedExpr}>,
      def: Null<TypedExpr>, leaf: TypedExpr->Void,
      ?leafStartsWithNewline: Bool = true, ?isValueSwitch: Bool = false) {
    write('switch ');
    emitValue(cond);
    write(' {');
    increaseIndent();
    writeNewline();
    var hasClause = false;
    // Insert separators before later clauses so the final clause cannot leave
    // eager indentation on a blank line before the closing switch brace.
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
      // TypeScript/JavaScript `case` clauses do not create lexical scopes by
      // themselves. Wrap each body; NamePlan models these exact child scopes so
      // sibling enum-pattern locals may reuse their source spelling safely.
      write(' {');
      increaseIndent();
      if (!leafStartsWithNewline)
        writeNewline();
      final previousDeclare = declare;
      declare = 'let';
      leaf(c.expr);
      declare = previousDeclare;
      writeNewline();
      write('break;');
      decreaseIndent();
      writeNewline();
      write('}');
    }
    switch def {
      case null:
        // When Haxe proves a switch exhaustive, it often omits a `default` case.
        // In TS mode, a missing `default` can cause inferred return types to
        // include `undefined`, breaking assignability for callbacks (e.g. `Next.ofSafe`).
        // If any branch returns, add a default that throws to keep TS happy
        // without changing the successful-path semantics.
        if (isValueSwitch || cases.exists(c -> hasReturnExpr(c.expr))) {
          startClause();
          emitPos(cond.pos);
          write('default: {');
          increaseIndent();
          writeNewline();
          write('throw ');
          emitString('unreachable');
          write(';');
          decreaseIndent();
          writeNewline();
          write('}');
        }
      case e:
        startClause();
        emitPos(e.pos);
        write('default: {');
        increaseIndent();
        if (!leafStartsWithNewline)
          writeNewline();
        leaf(e);
        decreaseIndent();
        writeNewline();
        write('}');
    }
    decreaseIndent();
    writeNewline();
    write('}');
  }

  static function hasReturnExpr(e: TypedExpr): Bool {
    var found = false;
    function visit(e: TypedExpr) {
      if (found)
        return;
      switch e.expr {
        case TReturn(_):
          found = true;
        case TFunction(_):
          // Returns in nested functions do not affect the outer switch.
        default:
          e.iter(visit);
      }
    }
    visit(e);
    return found;
  }

  static function fieldAccessName(field: FieldAccess): Null<String> {
    return switch field {
      case FInstance(_, _, cf) | FStatic(_, cf) | FAnon(cf):
        TypeUtil.classFieldName(cf.get());
      case FDynamic(name): name;
      default: null;
    }
  }

  function privateMethodCall(e: TypedExpr): Null<PrivateMethodCall> {
    return switch unwrapExpr(e).expr {
      case TField(_, FInstance(_, _, _)):
        null;
      case TField(_, FStatic(owner, cf)):
        final ownerType = owner.get();
        final field = cf.get();
        if (!canLowerPrivateStaticClassField(ownerType, field)) null; else {
          owner: ownerType,
          field: field,
          receiver: null
        };
      default:
        null;
    }
  }

  function isCurrentClass(cl: ClassType): Bool {
    return currentClass != null && cl.module == currentClass.module
      && cl.name == currentClass.name;
  }

  static function canLowerPrivateMethods(cl: ClassType): Bool {
    // Keep this opt-in while Genes still supports class-shaped JS output by
    // default. Downstreams that require clean declaration surfaces can opt
    // specific private static source helpers into unexported module functions
    // without changing broad class, stdlib/js support, or extern runtime
    // shapes. Instance helper lowering needs separate accessor/generic/method
    // value coverage before it can be safely enabled.
    return haxe.macro.Context.defined('genes.ts.lower_private_helpers')
      && !cl.isExtern
      && (cl.pack.length == 0 || (cl.pack[0] != 'haxe' && cl.pack[0] != 'js'));
  }

  static function canLowerPrivateStaticGenesField(cl: ClassType,
      field: GenesField): Bool {
    return field.isStatic
      && canLowerPrivateStaticFieldMeta(cl, field.name, field.isPublic,
        field.kind.equals(Method), field.meta);
  }

  static function canLowerPrivateStaticClassField(cl: ClassType,
      field: ClassField): Bool {
    return canLowerPrivateStaticFieldMeta(cl, field.name, field.isPublic,
      field.kind.match(FMethod(_)), field.meta);
  }

  static function canLowerPrivateStaticFieldMeta(cl: ClassType, name: String,
      isPublic: Bool, isMethod: Bool, meta: Null<MetaAccess>): Bool {
    return canLowerPrivateMethods(cl)
      && !isPublic
      && name != 'main'
      && isMethod
      && meta != null
      && (meta.has(':genesLowerPrivateHelper')
        || meta.has('genesLowerPrivateHelper')
        || meta.has(':genes.lowerPrivateHelper')
        || meta.has('genes.lowerPrivateHelper'));
  }

  function emitPrivateMethodCall(call: PrivateMethodCall,
      params: Array<TypedExpr>) {
    if (isCurrentClass(call.owner)) {
      write(privateMethodHelperName(call.owner,
        TypeUtil.classFieldName(call.field)));
      switch call.receiver {
        case null:
          write('(');
          for (param in join(params, write.bind(', ')))
            emitValue(param);
          write(')');
        case receiver:
          write('.call(');
          emitValue(receiver);
          if (params.length > 0)
            write(', ');
          for (param in join(params, write.bind(', ')))
            emitValue(param);
          write(')');
      }
    } else {
      emitPrivateMethodRuntimeAccess(call);
      write('(');
      for (param in join(params, write.bind(', ')))
        emitValue(param);
      write(')');
    }
  }

  function emitPrivateMethodValue(call: PrivateMethodCall) {
    if (isCurrentClass(call.owner)) {
      write(privateMethodHelperName(call.owner,
        TypeUtil.classFieldName(call.field)));
      switch call.receiver {
        case null:
        case receiver:
          write('.bind(');
          emitValue(receiver);
          write(')');
      }
    } else {
      emitPrivateMethodRuntimeAccess(call);
    }
  }

  function emitPrivateMethodRuntimeAccess(call: PrivateMethodCall) {
    write(runtimeTypeAccessor(TypeUtil.registerType));
    write('.unsafeCast<{');
    emitMemberName(TypeUtil.classFieldName(call.field));
    write(': ');
    emitType(call.field.type);
    write('}>(');
    switch call.receiver {
      case null:
        write(runtimeTypeAccessor((call.owner : BaseType)));
      case receiver:
        emitValue(receiver);
    }
    write(')');
    emitField(TypeUtil.classFieldName(call.field));
  }

  static function privateMethodHelperName(cl: ClassType,
      fieldName: String): String {
    return genes.ModuleFunctionPlan.privateHelperName(cl, fieldName);
  }

  static function shouldEmitClassMethod(cl: ClassType,
      field: GenesField): Bool {
    return field.isPublic
      || field.kind.equals(Constructor)
      || !field.isStatic
      || !canLowerPrivateStaticGenesField(cl, field)
      || !canLowerPrivateMethods(cl);
  }

  static function isPrivateStaticMain(field: GenesField): Bool {
    return field.isStatic && field.name == 'main' && field.kind.equals(Method);
  }

  static function moduleFieldName(field: GenesField): String {
    final native = TypeUtil.nativeName(field.meta);
    return native != null ? native : field.name;
  }

  static function isOverriddenField(field: FieldAccess): Bool {
    final meta = switch field {
      case FInstance(_, _, cf) | FStatic(_, cf) | FAnon(cf): cf.get().meta;
      default: null;
    }
    if (meta == null)
      return false;
    return meta.has(':ts.type') || meta.has(':genes.type');
  }

  static inline function isNullConst(e: TypedExpr): Bool
    return switch e.expr {
      case TConst(TNull): true;
      default: false;
    }

  static inline function isJsUndefinedConst(e: TypedExpr): Bool
    return switch unwrapExpr(e).expr {
      case TCall({
        expr: TField(_,
          FStatic(_.get() => {module: 'js.Syntax'}, _.get() => {name: 'code'}))
      }, [{expr: TConst(TString("undefined"))}]): true;
      default: false;
    }

  function emitValueWithPlainNull(e: TypedExpr) {
    switch e.expr {
      case TConst(TNull):
        write('null');
      case _
        if (TypeUtil.nullishOperandNeedsParens(e)
          || TypeUtil.rawSyntaxOperandNeedsParens(e)):
        write('(');
        emitValue(e);
        write(')');
      default:
        emitValue(e);
    }
  }

  override public function emitConstant(c: TConstant)
    switch (c) {
      case TNull:
        write('null');
      default:
        super.emitConstant(c);
    }

  function emitForwardArgs(f: TFunc, field: GenesField) {
    switch field.type {
      case TFun(args, _):
        for (i in 0...args.length) {
          if (i > 0)
            write(', ');
          final arg = args[i];
          if (genes.util.TypeUtil.isRest(arg.t))
            write('...');
          emitLocalVar(f.args[i].v);
        }
      default:
    }
  }

  function emitTypedFunctionArguments(f: TFunc, field: GenesField,
      emitNullDefaults = true) {
    emitTypedFunctionArgumentsWithType(f, field, null, emitNullDefaults);
  }

  function emitTypedFunctionArgumentsWithType(f: TFunc, field: GenesField,
      declaredType: Null<Type>, emitNullDefaults = true) {
    final effectiveType = declaredType != null ? declaredType : field.type;
    final cachedSig = (currentClass != null) ? SignatureCache.getSig(currentClass,
      field.isStatic, field.name) : null;
    switch effectiveType {
      case TFun(args, _):
        final cachedArgs = (cachedSig != null
          && cachedSig.args.length == args.length) ? cachedSig.args : null;
        // Handle Haxe optional argument skipping semantics (same as TypeEmitter.emitArgs).
        var noOptionalUntil = -1;
        for (i in 0...args.length) {
          final optional = cachedArgs != null ? cachedArgs[i].opt : args[i].opt;
          if (!optional && !TypeUtil.isRest(args[i].t))
            noOptionalUntil = i;
        }

        for (i in genes.util.IteratorUtil.joinIt(0...args.length,
          write.bind(', '))) {
          final arg = args[i];
          final cachedSourceType = cachedArgs != null ? cachedArgs[i].sourceType : null;
          final argType = cachedSourceType ?? ((i >= 0 && i < f.args.length) ? f.args[i].v.t : arg.t);
          final opt = cachedArgs != null ? cachedArgs[i].opt : arg.opt;
          if (genes.util.TypeUtil.isRest(arg.t))
            write('...');
          emitLocalVar(f.args[i].v);
          final optional = opt && i > noOptionalUntil;
          final nullish = NullishContract.forParameter(argType, optional);
          final usesNullDefault = optional
            && (cachedArgs != null ? (cachedArgs[i].allowsNull
              && !cachedArgs[i].preservesUndefined) : nullish.usesNullDefault);
          if (nullish.emitOptionalSyntax
            && (!usesNullDefault || !emitNullDefaults))
            write('?');
          write(': ');
          final cachedType = cachedArgs != null ? cachedArgs[i].tsType : null;
          final emittedArgType = emitArgTsType(field, f, i,
            nullish.emittedType, cachedType, cachedSourceType != null);
          rememberEmittedLocalType(f.args[i].v, nullish.emittedType,
            emittedArgType);
          if (usesNullDefault && emitNullDefaults)
            write(' = null');
        }
      default:
        // Fallback: keep old behavior.
        emitFunctionArguments(f);
    }
  }

  function emitCtorImplementationArguments(f: TFunc, field: GenesField) {
    // Avoid TS override checks across the prototype chain:
    // constructors are not overrides in Haxe, but Genes' runtime uses the same
    // `[Register.new]` key for initialization.
    switch field.type {
      case TFun(args, _):
        for (i in genes.util.IteratorUtil.joinIt(0...args.length,
          write.bind(', '))) {
          final arg = args[i];
          if (genes.util.TypeUtil.isRest(arg.t))
            write('...');
          emitLocalVar(f.args[i].v);
          if (!genes.util.TypeUtil.isRest(arg.t))
            write('?');
          write(': ');
          if (genes.util.TypeUtil.isRest(arg.t))
            write('any[]');
          else
            write('any');
        }
      default:
        emitFunctionArguments(f);
    }
  }

  /**
   * Emits one parameter annotation and returns its exact known TS spelling.
   *
   * Why: parameter metadata has priority over the declaration cache. Returning
   * the spelling chosen here prevents later expression emission from claiming
   * that a broad `string` parameter was actually declared as a closed literal
   * union. A `null` result means the ordinary Haxe type emitter owned a shape
   * that this narrow enum-provenance check does not need to remember.
   */
  function emitArgTsType(field: GenesField, f: TFunc, index: Int, type: Type,
      fallbackType: Null<String>, capturedSourceType = false): Null<String> {
    // TS `strict` enables `useUnknownInCatchVariables`, so catch variables are
    // `unknown`. Avoid emitting `Register.unsafeCast<any>(...)` in user modules
    // by making `haxe.Exception.caught` accept `unknown` in TS.
    if (currentClass != null
      && currentClass.module == 'haxe.Exception'
      && currentClass.name == 'Exception'
      && field.name == 'caught'
      && index == 0) {
      write('unknown');
      return 'unknown';
    }

    // haxe.Exception/ValueException are part of the JS runtime surface.
    //
    // In Haxe, `native: Any` can represent arbitrary thrown values. In TS, the
    // closest semantic match is `unknown` (safe top type), not `any`.
    if (currentClass != null) {
      if (currentClass.module == 'haxe.Exception'
        && currentClass.name == 'Exception'
        && field.kind.equals(Constructor)
        && index == 2) {
        write('unknown | null');
        return 'unknown | null';
      }
      if (currentClass.module == 'haxe.Exception'
        && currentClass.name == 'Exception'
        && field.isStatic
        && field.name == 'thrown'
        && index == 0) {
        write('unknown');
        return 'unknown';
      }
      if (currentClass.module == 'haxe.ValueException'
        && currentClass.name == 'ValueException') {
        if (field.kind.equals(Constructor) && index == 0) {
          write('unknown');
          return 'unknown';
        }
        if (field.kind.equals(Constructor) && index == 2) {
          write('unknown | null');
          return 'unknown | null';
        }
      }
    }

    // Param-level override (preferred): @:ts.type / @:genes.type on the argument var meta.
    final argMeta = f.args[index].v.meta;
    final typeOverride = switch argMeta.extract(':ts.type') {
      case [{params: [{expr: EConst(CString(typeOverride))}]}]:
        typeOverride;
      default:
        switch argMeta.extract(':genes.type') {
          case [{params: [{expr: EConst(CString(typeOverride))}]}]:
            typeOverride;
          default:
            null;
        }
    };
    if (typeOverride != null) {
      write(typeOverride);
      return typeOverride;
    }
    if (fallbackType != null) {
      write(fallbackType);
      return fallbackType;
    }
    if (capturedSourceType)
      TypeEmitter.emitCapturedSourceType(this, type);
    else
      emitType(type);
    return SignatureCache.enumAbstractLiteralUnionTsType(type);
  }

  function emitReturnTsType(field: GenesField, f: TFunc,
      declaredType: Null<Type>) {
    final returnOverride = field.meta != null ? (switch extractStringMeta(field.meta,
      ':ts.returnType') {
      case null: extractStringMeta(field.meta, ':genes.returnType');
      case v: v;
    }) : null;
    if (returnOverride != null) {
      write(returnOverride);
      return;
    }
    final cachedSig = (currentClass != null) ? SignatureCache.getSig(currentClass,
      field.isStatic, field.name) : null;
    if (emitCapturedReturnType(cachedSig))
      return;

    if (currentClass != null && currentClass.module == 'haxe.Exception'
      && currentClass.name == 'Exception') {
      if (field.isStatic && field.name == 'thrown') {
        write('unknown');
        return;
      }
      if (!field.isStatic && field.name == 'get_native') {
        write('unknown');
        return;
      }
    }
    emitType(f.t);
  }

  function emitFieldTsType(field: GenesField) {
    final nullish = NullishContract.forProperty(field.type, field.meta);
    if (field.tsType != null) {
      TypeEmitter.emitNullishProjection(this, nullish,
        () -> write(field.tsType), true);
      return;
    }

    final cachedFieldSourceType = currentClass == null ? null : SignatureCache.getFieldSourceType(currentClass,
      field.isStatic, field.name);
    if (cachedFieldSourceType != null) {
      TypeEmitter.emitNullishProjection(this, nullish,
        () -> TypeEmitter.emitCapturedSourceType(this, cachedFieldSourceType),
        true);
      return;
    }

    final cachedFieldType = currentClass == null ? null : SignatureCache.getFieldTsType(currentClass,
      field.isStatic, field.name);
    if (cachedFieldType != null) {
      TypeEmitter.emitNullishProjection(this, nullish,
        () -> write(cachedFieldType), true);
      return;
    }

    if (currentClass != null) {
      if (currentClass.module == 'haxe.Exception'
        && currentClass.name == 'Exception') {
        switch field.name {
          case 'native' | '__nativeException':
            TypeEmitter.emitNullishProjection(this, nullish,
              () -> write('unknown'));
            return;
          default:
        }
      }
      if (currentClass.module == 'haxe.ValueException'
        && currentClass.name == 'ValueException' && field.name == 'value') {
        TypeEmitter.emitNullishProjection(this, nullish,
          () -> write('unknown'));
        return;
      }
    }
    TypeEmitter.emitNullishProjection(this, nullish,
      () -> emitType(nullish.emittedType,
        field.isStatic ? null : field.params));
  }

  function emitTsInterface(cl: ClassType, params: Array<Type>, export = true) {
    final publicSurface = PublicSurface.forClass(cl);
    writeNewline();
    emitComment(cl.doc);
    emitPos(cl.pos);
    // The runtime marker below gives the interface name a value too.
    writeTopLevelExport(TypeUtil.className(cl), false, export, true);
    write('interface ');
    write(TypeUtil.className(cl));
    if (params.length > 0)
      emitTypeParamDecls(params, true);
    final parents = publicSurface.interfacesFor(params);
    if (parents.length > 0) {
      write(' extends ');
      for (parent in join(parents, write.bind(', '))) {
        write(ctx.typeAccessor(parent.type.get()));
        if (parent.arguments.length > 0)
          TypeEmitter.emitParams(this, parent.copyArguments(), true);
      }
    }
    write(' {');
    increaseIndent();
    function emitMember(member: PublicMember): Void {
      for (signature in member.overloads)
        emitMember(signature);
      switch member.kind {
        case FVar(_, _):
          writeNewline();
          emitPos(member.pos);
          emitMemberName(TypeUtil.nativeName(member.meta) ?? member.name);
          final nullish = NullishContract.forProperty(member.type, member.meta);
          if (nullish.emitOptionalSyntax)
            write('?');
          write(': ');
          final typeOverride = extractStringMeta(member.meta,
            ':ts.type') ?? extractStringMeta(member.meta, ':genes.type');
          TypeEmitter.emitNullishProjection(this, nullish, () -> {
            if (typeOverride != null)
              write(typeOverride);
            else
              emitType(nullish.emittedType);
          }, typeOverride != null);
          write(';');
        case FMethod(_):
          writeNewline();
          emitPos(member.pos);
          emitMemberName(TypeUtil.nativeName(member.meta) ?? member.name);
          if (member.parameters.length > 0)
            emitTypeParamDecls([
              for (parameter in member.parameters)
                parameter.t
            ], true);
          write('(');
          emitFunctionTypeArguments(member.type);
          write('): ');
          emitFunctionReturnType(member.type);
          write(';');
      }
    }
    // Unlike classic `.d.ts`, TS implementation source keeps classified Haxe
    // accessor support methods: generated class bodies call `get_*`/`set_*`
    // directly and must structurally satisfy the emitted interface. The shared
    // model records `isCompilerGenerated`; this profile intentionally includes
    // it until accessor lowering can hide the runtime method behind a private
    // structural contract.
    for (member in publicSurface.instanceMembersFor(params))
      emitMember(member);
    decreaseIndent();
    writeNewline();
    write('}');
    writeNewline();

    // Runtime marker (Genes runtime compatibility).
    writeTopLevelExport(TypeUtil.className(cl), false, export, true);
    write('const ');
    write(TypeUtil.className(cl));
    write(' = function() {};');
    writeNewline();
    write(TypeUtil.className(cl));
    write('.__isInterface__ = true;');
    writeNewline();
  }

  function emitFunctionTypeArguments(type: Type, ?captured: CachedSig) {
    switch type {
      case TFun(args, _):
        final cachedArgs = captured != null
          && captured.args.length == args.length ? captured.args : null;
        final noOptionalUntil = TypeUtil.lastRequiredParameterIndex(args);
        for (i in joinIt(0...args.length, write.bind(', '))) {
          final arg = args[i];
          final cached = cachedArgs == null ? null : cachedArgs[i];
          if (genes.util.TypeUtil.isRest(arg.t))
            write('...');
          emitLocalIdent(arg.name != "" ? arg.name : 'arg');
          final sourceType = cached == null ? null : cached.sourceType;
          final nullish = NullishContract.forParameter(sourceType ?? arg.t, arg.opt && i > noOptionalUntil);
          if (nullish.emitOptionalSyntax)
            write('?');
          write(': ');
          if (cached != null && cached.tsType != null)
            write(cached.tsType);
          else if (sourceType != null)
            TypeEmitter.emitCapturedSourceType(this, nullish.emittedType);
          else
            emitType(nullish.emittedType);
        }
      default:
    }
  }

  function emitFunctionReturnType(type: Type) {
    switch type {
      case TFun(_, ret):
        emitType(ret);
      default:
        write('any');
    }
  }

  function emitTsEnum(et: EnumType, export = true, registerRuntimeType = true) {
    final discriminator = haxe.macro.Context.definedValue('genes.enum_discriminator');
    final id = et.pack.concat([et.name]).join('.');
    final enumParams = et.params != null ? et.params.map(p -> p.t) : [];
    writeNewline();
    emitComment(et.doc);
    emitPos(et.pos);

    // Emit TS union types for enums using declaration merging.
    //
    // IMPORTANT: TS does not allow `export const EnumName` to merge with
    // `export declare namespace EnumName` (duplicate identifier). A function
    // works as the runtime enum container while still allowing type namespace
    // merging.
    writeTopLevelExport(et.name, false, export, true);
    write('declare namespace ');
    write(et.name);
    write(' {');
    increaseIndent();
    writeNewline();
    emitPos(et.pos);
    if (ctx.hasFeature('js.Boot.isEnum')) {
      emitPos(et.pos);
      write('export const __ename__: string;');
    }

    for (ctorName in et.names) {
      final c = et.constructs.get(ctorName);
      final capturedConstructor = SignatureCache.getEnumConstructorSourceType(et,
        c);
      final constructorType = capturedConstructor ?? c.type;
      final ctorParams = c.params != null ? c.params.map(p -> p.t) : [];
      writeNewline();
      emitComment(c.doc);
      emitPos(c.pos);
      write('export type ');
      write(ctorName);
      TypeEmitter.emitEnumConstructorTypeParams(this, enumParams, ctorParams);
      write(' = {');
      if (discriminator != null) {
        emitString(discriminator);
        write(': ');
        emitString(ctorName);
        write(', ');
      }
      write('_hx_index: ' + c.index);
      switch constructorType {
        case TFun(args, _):
          for (arg in args) {
            write(', ');
            emitIdent(arg.name);
            write(': ');
            if (capturedConstructor != null)
              TypeEmitter.emitCapturedSourceType(this, arg.t);
            else
              emitType(arg.t);
          }
        default:
      }
      write(', __enum__: ');
      emitString(id);
      write('}');

      writeNewline();
      emitPos(c.pos);
      write('export const ');
      write(ctorName);
      write(': ');
      switch constructorType {
        case TFun(args, ret):
          final allParams = enumParams.concat(c.params.map(p -> p.t));
          final used = new Map<String, Bool>();
          for (a in args)
            collectUsedTypeParamKeys(a.t, used);
          emitTypeParamDeclsUnusedNever(allParams, true, used, false);
          write('(');
          for (arg in join(args, write.bind(', '))) {
            emitIdent(arg.name);
            final nullish = NullishContract.forParameter(arg.t, arg.opt);
            if (nullish.emitOptionalSyntax)
              write('?');
            write(': ');
            if (capturedConstructor != null)
              TypeEmitter.emitCapturedSourceType(this, nullish.emittedType);
            else
              emitType(nullish.emittedType);
          }
          write(') => ');
          emitType(ret);
        default:
          write(ctorName);
          // Nullary constructors should be usable as any instantiation of the
          // enum's type params; emit `<never, ...>` to keep TS assignment-friendly
          // without leaking `any` into user modules.
          if (enumParams.length > 0) {
            write('<');
            for (_ in join(enumParams, write.bind(', ')))
              write('never');
            write('>');
          }
      }
      write(';');
    }
    writeNewline();
    emitPos(et.pos);
    write('export type __Construct = ');
    for (ctorName in join(et.names, write.bind(' | '))) {
      write('typeof ');
      write(ctorName);
    }
    write(';');
    writeNewline();
    emitPos(et.pos);
    write('export const __constructs__: __Construct[];');

    writeNewline();
    emitPos(et.pos);
    write('export type __EmptyConstruct = ');
    final emptyCtorNames = [
      for (name in et.names)
        if (!et.constructs[name].type.match(TFun(_, _))) name
    ];
    if (emptyCtorNames.length == 0) {
      write('never');
    } else {
      for (ctorName in join(emptyCtorNames, write.bind(' | '))) {
        write('typeof ');
        write(ctorName);
      }
    }
    write(';');
    writeNewline();
    emitPos(et.pos);
    write('export const __empty_constructs__: __EmptyConstruct[];');
    decreaseIndent();
    writeNewline();
    write('}');
    writeNewline();

    writeNewline();
    emitComment(et.doc);
    emitPos(et.pos);
    writeTopLevelExport(et.name, false, export, true);
    write('type ');
    write(et.name);
    emitTypeParamDecls(enumParams, true);
    write(' =');
    increaseIndent();
    for (ctorName in et.names) {
      final c = et.constructs.get(ctorName);
      writeNewline();
      emitComment(c.doc);
      write('| ');
      write(et.name);
      write('.');
      emitPos(c.pos);
      write(ctorName);
      TypeEmitter.emitParams(this, enumParams, false);
    }
    decreaseIndent();
    writeNewline();

    emitPos(et.pos);
    writeTopLevelExport(et.name, false, export, true);
    write('function ');
    write(et.name);
    write('() {}');
    writeNewline();
    writeNewline();
    if (registerRuntimeType
      && !haxe.macro.Context.defined('genes.ts.minimal_runtime')) {
      write(runtimeTypeAccessor(TypeUtil.registerType));
      write('.setHxEnum(');
      emitString(id);
      write(', ');
      write(et.name);
      write(');');
      writeNewline();
    }

    writeNewline();
    write(runtimeDirectBinding('Object'));
    write('.assign(');
    write(et.name);
    write(', {');
    increaseIndent();
    writeNewline();
    if (ctx.hasFeature('js.Boot.isEnum')) {
      write('__ename__: ');
      emitString(id);
      write(',');
      writeNewline();
    }
    for (ctorName in join(et.names, () -> {
      write(',');
      writeNewline();
    })) {
      final c = et.constructs.get(ctorName);
      emitComment(c.doc);
      emitPos(c.pos);
      write(ctorName);
      write(': ');
      switch c.type {
        case TFun(args, _):
          write(runtimeDirectBinding('Object'));
          write('.assign(');
          final allParams = enumParams.concat(c.params.map(p -> p.t));
          final used = new Map<String, Bool>();
          for (a in args)
            collectUsedTypeParamKeys(a.t, used);
          emitTypeParamDeclsUnusedNever(allParams, true, used, true);
          write('(');
          for (param in join(args, write.bind(', '))) {
            emitLocalIdent(param.name);
            if (param.opt)
              write('?');
            write(': ');
            emitType(param.t);
          }
          write(') => ({_hx_index: ' + c.index + ', __enum__: ');
          emitString(id);
          write(', ');
          for (param in join(args, write.bind(', '))) {
            emitString(param.name);
            write(': ');
            emitLocalIdent(param.name);
          }
          if (discriminator != null) {
            write(', ');
            emitString(discriminator);
            write(': ');
            emitString(ctorName);
          }
          write('}), {_hx_name: ');
          emitString(ctorName);
          write(', __params__: [');
          for (param in join(args, write.bind(', ')))
            emitString(param.name);
          write(']})');
        default:
          write('{_hx_name: ');
          emitString(ctorName);
          write(', _hx_index: ' + c.index + ', __enum__: ');
          emitString(id);
          if (discriminator != null) {
            write(', ');
            emitString(discriminator);
            write(': ');
            emitString(ctorName);
          }
          write('}');
      }
    }
    decreaseIndent();
    writeNewline();
    write('});');
    writeNewline();

    writeNewline();
    write(runtimeDirectBinding('Object'));
    write('.assign(');
    write(et.name);
    write(', {');
    increaseIndent();
    writeNewline();
    write('__constructs__: [');
    for (ctorName in join(et.names, write.bind(', '))) {
      #if (haxe_ver >= 4.2)
      write(et.name);
      emitField(ctorName);
      #else
      emitString(ctorName);
      #end
    }
    write('],');
    writeNewline();
    write('__empty_constructs__: [');
    final empty = [
      for (name in et.names)
        if (!et.constructs[name].type.match(TFun(_, _))) et.constructs[name]
    ];
    for (c in join(empty, write.bind(', '))) {
      write(et.name);
      emitField(c.name);
    }
    write(']');
    decreaseIndent();
    writeNewline();
    write('});');
    writeNewline();
  }

  function emitTsTypeDefinition(def: DefType, params: Array<Type>,
      export = true) {
    // Prefer TypeScript builtins for well-known JS types to avoid "stringly"
    // typedefs (e.g. `{ status: string, ... }`) and reduce `any` usage.
    if (def.module == 'js.lib.Promise') {
      switch def.name {
        case 'PromiseSettleOutcome' if (params.length == 1):
          writeNewline();
          emitComment(def.doc);
          emitPos(def.pos);
          emitTsTypeDeclarationPrefix(export, def);
          TypeEmitter.emitDeclarationBaseType(this, def, params, true);
          write(' = PromiseSettledResult<');
          emitType(params[0]);
          write('>');
          writeNewline();
          return;
        case 'ThenableStruct' if (params.length == 1):
          writeNewline();
          emitComment(def.doc);
          emitPos(def.pos);
          emitTsTypeDeclarationPrefix(export, def);
          TypeEmitter.emitDeclarationBaseType(this, def, params, true);
          write(' = PromiseLike<');
          emitType(params[0]);
          write('>');
          writeNewline();
          return;
        default:
      }
    }
    // WebIDL-generated DOM iterator typedefs in Haxe std are often `next(): Dynamic`,
    // which becomes `next(): any` in TS output. Replace the entire typedef with the
    // idiomatic TS iterator type when we can provide the correct element type.
    //
    // NOTE: These are purely type-level overrides; runtime values come from the DOM.
    if (def.module == 'js.html.HeadersIterator'
      && def.name == 'HeadersIterator') {
      writeNewline();
      emitComment(def.doc);
      emitPos(def.pos);
      emitTsTypeDeclarationPrefix(export, def);
      TypeEmitter.emitDeclarationBaseType(this, def, params, true);
      write(' = IterableIterator<[string, string]>');
      writeNewline();
      return;
    }
    if (def.module == 'js.html.URLSearchParamsIterator'
      && def.name == 'URLSearchParamsIterator') {
      writeNewline();
      emitComment(def.doc);
      emitPos(def.pos);
      emitTsTypeDeclarationPrefix(export, def);
      TypeEmitter.emitDeclarationBaseType(this, def, params, true);
      write(' = IterableIterator<[string, string]>');
      writeNewline();
      return;
    }
    if (def.module == 'js.html.FormDataIterator'
      && def.name == 'FormDataIterator') {
      writeNewline();
      emitComment(def.doc);
      emitPos(def.pos);
      emitTsTypeDeclarationPrefix(export, def);
      TypeEmitter.emitDeclarationBaseType(this, def, params, true);
      // TS DOM lib provides `FormDataEntryValue = File | string`.
      write(' = IterableIterator<[string, FormDataEntryValue]>');
      writeNewline();
      return;
    }
    if (def.module == 'js.lib.Object') {
      switch def.name {
        case 'ObjectPropertyDescriptor':
          writeNewline();
          emitComment(def.doc);
          emitPos(def.pos);
          emitTsTypeDeclarationPrefix(export, def);
          TypeEmitter.emitDeclarationBaseType(this, def, params, true);
          write(' = PropertyDescriptor');
          writeNewline();
          return;
        default:
      }
    }

    writeNewline();
    emitComment(def.doc);
    emitPos(def.pos);
    emitTsTypeDeclarationPrefix(export, def);
    TypeEmitter.emitDeclarationBaseType(this, def, params, true);
    write(' = ');
    final typeOverride = switch def.meta.extract(':ts.type') {
      case [{params: [{expr: EConst(CString(type))}]}]: type;
      default:
        switch def.meta.extract(':genes.type') {
          case [{params: [{expr: EConst(CString(type))}]}]: type;
          default: null;
        }
    };
    if (typeOverride != null)
      write(typeOverride);
    else {
      // The fields that this typedef copies from another structure print
      // with the facts of the copy (genes-f8vc.14.31).
      SignatureCache.readingTypedefBody(def, () -> {
        final capturedSourceType = SignatureCache.getTypedefSourceType(def,
          params);
        if (capturedSourceType != null)
          TypeEmitter.emitCapturedSourceType(this, capturedSourceType);
        else
          emitType(PublicSurface.forTypedef(def).aliasTypeFor(params));
      });
    }
    writeNewline();
  }

  /** Writes one module-level type alias prefix with projected ESM visibility. */
  function emitTsTypeDeclarationPrefix(export: Bool, def: DefType): Void {
    // `emitDeclarationBaseType` prints the same accessor as the type name.
    writeTopLevelExport(typeAccessor(def), true, export);
    write('type ');
  }

  public function includeType(type: Type) {}

  public function typeAccessor(type: TypeAccessor)
    return ctx.typeAccessor(type);

  /** Resolves exact callable-generic identity inside the active method scope. */
  public function typeParameterName(parameter: ClassType): String {
    if (currentCallableSignature != null) {
      final planned = currentCallableSignature.nameFor(parameter);
      if (planned != null)
        return planned;
    }
    return parameter.name;
  }

  function emitType(type: Type, ?params: Array<TypeParameter>) {
    if (params != null && params.length > 0)
      TypeEmitter.emitParams(this, params.map(p -> p.t), true);
    TypeEmitter.emitType(this, type, params == null);
  }

  static function extractStringMeta(meta: Null<MetaAccess>,
      name: String): Null<String> {
    return TypeUtil.stringMetadata(meta, name);
  }
}
