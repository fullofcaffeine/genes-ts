package genes;

#if macro
import haxe.ds.ObjectMap;
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.Expr.Position;
import haxe.macro.Type;
import genes.dts.TypeEmitter;
import genes.util.TypeUtil;

using StringTools;
using haxe.macro.TypeTools;

private typedef IncludeType = (type: ModuleType, rule: String,
  pos: Position) -> Void;

private typedef ObserveTypeOverride = (template: String, rule: String,
  pos: Position) -> Void;

/**
 * Extracts importable declarations from a target type projection.
 *
 * Why: `Module.typeDependencies` historically discovered reachability by
 * running `TypeEmitter` against a writer that discarded all text. Besides
 * coupling DCE to printer order, that provided no typed edge or provenance for
 * validation. This collector expresses the same projection decisions as typed
 * traversal: built-in TS spellings do not create Haxe imports, raw type
 * overrides traverse only referenced `$N` parameters, and ordinary named types
 * retain their original `ModuleType`.
 *
 * What: callers receive only declarations that the TS/declaration projection
 * can name, plus a stable rule suffix and source position. Runtime expression
 * dependencies are intentionally handled by `DependencyPlanBuilder` because
 * they follow value semantics rather than type spelling.
 *
 * How: the switch mirrors the semantic branches of `TypeEmitter.emitType`, but
 * never writes target text or allocates aliases. A recursion stack protects
 * pathological abstract cycles. Focused dependency-plan fixtures and existing
 * generated-output snapshots guard parity whenever a new type projection is
 * added to the printer.
 */
class TypeReferenceCollector {
  final includeType: IncludeType;
  final observeTypeOverride: Null<ObserveTypeOverride>;
  final stack = new Map<String, Bool>();
  final anonStack = new ObjectMap<AnonType, Bool>();

  public function new(includeType: IncludeType,
      ?observeTypeOverride: ObserveTypeOverride) {
    this.includeType = includeType;
    this.observeTypeOverride = observeTypeOverride;
  }

  /** Collects applied parameters and, when requested, generic constraints. */
  public function collectParams(params: Array<Type>, withConstraints: Bool,
      rule: String, pos: Position, depth = 0): Void {
    for (param in params) {
      collect(param, '$rule.parameter', pos, depth);
      if (withConstraints)
        switch param {
          case TInst(_.get() => {kind: KTypeParameter(constraints)}, _):
            for (constraint in constraints)
              collect(constraint, '$rule.constraint', pos, depth);
          default:
        }
    }
  }

  /** Collects every named declaration required to render one Haxe type. */
  public function collect(type: Type, rule: String, pos: Position,
      depth = 0): Void {
    if (type == null || depth > 64)
      return;
    // Unwrap non-cyclic `Null<T>` and `EitherType<L, R>` chains iteratively so
    // deep union chains (e.g. 70-arg `React.deps(...)`) preserve exact DFS
    // order without consuming recursion stack or cycle-safety `depth`.
    var pending: Null<Array<{type: Type, rule: String, pos: Position}>> = null;
    var currentType = type;
    var currentRule = rule;
    var currentPos = pos;
    while (true) {
      var unwrapped = false;
      switch currentType {
        case TAbstract(ref, [underlying]) if (ref.toString() == 'Null'):
          currentType = underlying;
          currentRule = '$currentRule.abstract-value';
          unwrapped = true;
        case TAbstract(ref, [left, right])
          if (ref.toString() == 'haxe.extern.EitherType'):
          if (pending == null)
            pending = [];
          pending.push({
            type: right,
            rule: '$currentRule.union-right',
            pos: currentPos
          });
          currentType = left;
          currentRule = '$currentRule.union-left';
          unwrapped = true;
        default:
      }
      if (unwrapped)
        continue;
      collectSingle(currentType, currentRule, currentPos, depth);
      if (pending == null || pending.length == 0)
        return;
      final next = pending.pop();
      currentType = next.type;
      currentRule = next.rule;
      currentPos = next.pos;
    }
  }

  function collectSingle(type: Type, rule: String, pos: Position,
      depth: Int): Void {
    final stackKey: Null<String> = switch type {
      case TAbstract(ref, []):
        final path = ref.toString();
        if (path == 'Int'
          || path == 'Float'
          || path == 'Bool'
          || path == 'Void'
          || path == 'js.lib.Symbol')
          return;
        'A:' + path;
      case TInst(ref, []):
        'C:' + ref.toString();
      case TEnum(ref, []):
        'E:' + ref.toString();
      case TType(ref, []):
        'T:' + ref.toString();
      case TDynamic(null):
        return;
      case TMono(ref) if (ref.get() == null):
        return;
      case TAnonymous(_) | TFun(_, _) | TDynamic(_) | TInst(_, _) |
        TEnum(_, _) | TMono(_) | TLazy(_):
        null;
      default:
        type.toString();
    };
    if (stackKey != null) {
      if (stack.exists(stackKey))
        return;
      stack.set(stackKey, true);
      collectInner(type, rule, pos, depth);
      stack.remove(stackKey);
    } else {
      collectInner(type, rule, pos, depth);
    }
  }

  function collectInner(type: Type, rule: String, pos: Position,
      depth: Int): Void {
    switch type {
      case TInst(ref, params):
        // One copy of the class for every check: `ref.get()` copies the
        // complete declaration, and the separate patterns that read it
        // before made three copies for each class type.
        collectClass(ref, ref.get(), params, rule, pos, depth);

      case TAbstract(ref, params):
        final abstractType = ref.get();
        if (hasTypeOverride(abstractType.meta)) {
          collectOverride(abstractType.meta, params, '$rule.type-override',
            pos, depth);
          return;
        }
        if (Context.defined('genes.ts')
          && abstractType.meta.has(':enum')
          && (genes.ts.SignatureCache.getEnumAbstractTsType(abstractType) != null
            || TypeEmitter.enumAbstractLiteralUnion(abstractType) != null))
          return;
        switch [abstractType, params] {
          case [{module: "js.lib.Symbol", name: "Symbol"}, _] |
            [{pack: [], name: "Int" | "Float" | "Bool" | "Void"}, _]:
          case [{pack: [], name: "Null"}, [underlying]] |
            [{pack: ["haxe", "extern"] | ["haxe"], name: "Rest"}, [underlying]]:
            collect(underlying, '$rule.abstract-value', abstractType.pos,
              depth + 1);
          case [{pack: ["haxe", "extern"], name: "EitherType"}, [left, right]]:
            collect(left, '$rule.union-left', abstractType.pos, depth);
            collect(right, '$rule.union-right', abstractType.pos, depth);
          default:
            if (!abstractType.meta.has(':coreType'))
              collect(abstractType.type.applyTypeParameters(abstractType.params,
                params),
              '$rule.abstract-underlying', abstractType.pos, depth
              + 1);
        }

      case TAnonymous(anonRef):
        final anonymous = anonRef.get();
        if (anonStack.exists(anonymous))
          return;
        var hasRuntimeFields = false;
        for (field in anonymous.fields)
          if (field.name.startsWith('__') || field.name.startsWith('_hx_')) {
            hasRuntimeFields = true;
            break;
          }
        if (hasRuntimeFields)
          return;
        anonStack.set(anonymous, true);
        for (field in anonymous.fields) {
          final fieldRule = '$rule.anonymous-field';
          genes.ts.SignatureCache.readingAnonField(field.name,
            () -> collectParams([for (parameter in field.params) parameter.t],
              true, '$fieldRule.parameters', field.pos, depth + 1));
          if (hasTypeOverride(field.meta)) {
            collectOverride(field.meta,
              [for (parameter in field.params) parameter.t],
              '$fieldRule.type-override', field.pos, depth + 1);
            continue;
          }
          final cachedFieldType = Context.defined('genes.ts') ? genes.ts.SignatureCache.getAnonFieldTsType(field.pos,
            null, field.name) : null;
          if (cachedFieldType == null) {
            final fieldType = field.meta.has(':optional') ? NullishContract.forField(field)
              .emittedType : field.type;
            genes.ts.SignatureCache.readingAnonField(field.name,
              () -> collect(fieldType, '$fieldRule.value', field.pos,
                depth + 1));
          }
        }
        anonStack.remove(anonymous);

      case TType(ref = _.get() => definition, params):
        if (CompilerInternal.isType(definition.meta)
          && CompilerInternal.isSemanticOnlyType(definition.meta)) {
          // Keep dependency planning identical to the type printer: the alias
          // itself has no output identity, so only its applied value can own
          // imported/native dependencies. As the printer, read the facts of
          // the fields that the alias copies under its own name
          // (genes-f8vc.14.31, review of genes-ts #276).
          final body = definition.type.applyTypeParameters(definition.params,
            params);
          genes.ts.SignatureCache.readingTypedefBody(definition,
            () -> collect(body, '$rule.semantic-only-typedef', definition.pos,
              depth + 1));
        } else
          switch [definition, params] {
            case [
              {
                pack: ["haxe", "extern"] | ["haxe"],
                name: "Rest"
              },
              [element]
            ] | [{module: "js.lib.Iterator", name: "Iterator"}, [element]] |
              [{module: "js.lib.Iterator", name: "AsyncIterator"}, [element]] |
              [{module: "js.lib.Iterator", name: "IteratorStep"}, [element]] |
              [{pack: [], name: "Null"}, [element]]:
              collect(element, '$rule.typedef-value', definition.pos,
                depth + 1);
            case [{module: "js.node.Fs", name: "FsPath"}, _] |
              [{name: "RegExpMatch"}, _]:
            case [{name: name}, _] if (name.indexOf('<') > -1):
            case [{module: moduleName}, _]
              if (moduleName != null && moduleName.startsWith('haxe.macro')):
            default:
              switch definition.type {
                case TInst(_.get() => {isExtern: true}, _):
                  collect(definition.type.applyTypeParameters(definition.params,
                    params),
                    '$rule.extern-typedef', definition.pos, depth
                    + 1);
                case TAbstract(abstractRef = _.get() => {
                  pack: ["haxe", "extern"],
                  name: "EitherType"
                }, arguments) if (arguments.length == params.length):
                  collect(TAbstract(abstractRef, params),
                    '$rule.either-typedef', definition.pos, depth);
                default:
                  includeType(TTypeDecl(ref), '$rule.named-typedef',
                    definition.pos);
                  collectParams(params, false, '$rule.typedef-arguments',
                    definition.pos, depth + 1);
              }
          }

      case TFun(arguments, result):
        final noOptionalUntil = TypeUtil.lastRequiredParameterIndex(arguments);
        for (index in 0...arguments.length) {
          final argument = arguments[index];
          final nullish = NullishContract.forParameter(argument.t, argument.opt && index > noOptionalUntil);
          collect(nullish.emittedType, '$rule.function-argument', pos,
            depth + 1);
        }
        collect(result, '$rule.function-result', pos, depth + 1);

      case TDynamic(element) if (element != null):
        collect(element, '$rule.dynamic-value', pos, depth + 1);

      case TEnum(ref = _.get() => enumType, params):
        if (enumType.module == null
          || !enumType.module.startsWith('haxe.macro')) {
          includeType(TEnumDecl(ref), '$rule.named-enum', enumType.pos);
          collectParams(params, false, '$rule.enum-arguments', enumType.pos,
            depth + 1);
        }

      default:
        // Monomorphs, lazies, untyped Dynamic, and unsupported target types
        // currently project to `any` and therefore carry no named dependency.
    }
  }

  /**
   * Collects the declarations named by one class type. `cl` is the one copy
   * of the class that `collectInner` read; the checks keep their old order.
   */
  function collectClass(ref: Ref<ClassType>, cl: ClassType,
      params: Array<Type>, rule: String, pos: Position, depth: Int): Void {
    ExternTypeContract.validateBuiltInNativeType(cl);
    if (ExternTypeContract.usesImportedInstanceType(cl)) {
      // Haxe can rewrite an extern whose native JavaScript name is
      // `String` or `RegExp` to look like that built-in later in code
      // generation. The explicit instance-type contract still means the
      // public API names the package constructor, so retain its typed import
      // before the built-in spelling rules below can discard it.
      ExternTypeContract.validateImportedInstanceType(cl, params);
      includeType(TClassDecl(ref), '$rule.imported-instance', cl.pos);
    } else if (hasTypeOverride(cl.meta))
      collectOverride(cl.meta, params, '$rule.type-override', pos, depth + 1);
    else
      switch [cl, params] {
        case [{module: "js.node.Fs", name: "FsPath"}, _] |
          [{name: "RegExpMatch"}, _] | [{pack: [], name: "String"}, _] |
          [{module: "js.lib.Symbol", name: "Symbol"}, _]:
          // Projected to a target/global type with no Haxe import.
        case [host, arguments] if (TypeAccessor.hostGlobalName(host) != null):
          // Host constructors are already available through `globalThis`;
          // only their generic arguments can contribute dependencies.
          collectParams(arguments, false, '$rule.host-global-arguments',
            host.pos, depth + 1);
        case [{name: name}, _] if (name.indexOf('<') > -1):
        case [{kind: KTypeParameter(_)}, _]:
        case [{module: moduleName}, _]
          if (moduleName != null && moduleName.startsWith('haxe.macro')):
        case [{meta: meta}, _] if (isGlobalBuffer(meta)):
        case [{meta: meta}, _] if (isNativeRegExp(meta)):
        case [{module: "js.lib.Set", name: "Set"}, [element]] |
          [{module: "js.lib.Iterator", name: "Iterator"}, [element]] |
          [{module: "js.lib.Iterator", name: "AsyncIterator"}, [element]] |
          [{pack: [], name: "Array"}, [element]]:
          collect(element, '$rule.element', cl.pos, depth + 1);
        case [{module: "js.lib.Map", name: "Map"}, [key, value]]:
          collect(key, '$rule.key', cl.pos, depth + 1);
          collect(value, '$rule.value', cl.pos, depth + 1);
        default:
          includeType(TClassDecl(ref), '$rule.named-class', cl.pos);
          collectParams(params, false, '$rule.class-arguments', cl.pos,
            depth + 1);
      }
  }

  static function hasTypeOverride(meta: MetaAccess): Bool {
    return meta.has(':ts.type') || meta.has(':genes.type');
  }

  static function typeOverride(meta: MetaAccess): Null<String> {
    final ts = switch meta.extract(':ts.type') {
      case [{params: [{expr: EConst(CString(value))}]}]: value;
      default: null;
    };
    if (ts != null)
      return ts;
    return switch meta.extract(':genes.type') {
      case [{params: [{expr: EConst(CString(value))}]}]: value;
      default: null;
    };
  }

  /** Records an already-extracted raw type spelling without rendering it. */
  public function observeOverrideTemplate(template: String, rule: String,
      pos: Position): Void {
    if (observeTypeOverride != null)
      observeTypeOverride(template, rule, pos);
  }

  /** Records a metadata-owned type spelling when the declaration has one. */
  public function observeOverrideMeta(meta: MetaAccess, rule: String,
      pos: Position): Void {
    if (!hasTypeOverride(meta))
      return;
    final template = typeOverride(meta);
    if (template == null) {
      CompilerDiagnostic.fail('@:ts.type/@:genes.type needs a string expression',
        pos);
      return;
    }
    observeOverrideTemplate(template, rule, pos);
  }

  /**
   * Reports whether a raw type contract names one qualified namespace.
   *
   * This inspects the authored `@:ts.type` contract before emission. It never
   * searches generated TypeScript, so import planning remains deterministic
   * and does not depend on printer output.
   */
  public static function overrideReferencesNamespace(template: String,
      namespace: String): Bool {
    final needle = '$namespace.';
    var from = 0;
    while (from < template.length) {
      final index = template.indexOf(needle, from);
      if (index == -1)
        return false;
      if (index == 0 || !isIdentifierPart(template.charCodeAt(index - 1)))
        return true;
      from = index + needle.length;
    }
    return false;
  }

  static function isIdentifierPart(code: Int): Bool {
    return (code >= 'a'.code && code <= 'z'.code)
      || (code >= 'A'.code && code <= 'Z'.code)
      || (code >= '0'.code && code <= '9'.code)
      || code == '_'.code
      || code == '$'.code;
  }

  /** Traverses only `$0`, `$1`, ... arguments interpolated by a raw override. */
  function collectOverride(meta: MetaAccess, params: Array<Type>,
      rule: String, pos: Position, depth = 0): Void {
    final template = typeOverride(meta);
    if (template == null) {
      CompilerDiagnostic.fail('@:ts.type/@:genes.type needs a string expression',
        pos);
      return;
    }
    observeOverrideTemplate(template, rule, pos);
    var index = 0;
    while (index < template.length) {
      final marker = template.indexOf('$', index);
      if (marker == -1)
        return;
      if (marker + 1 < template.length && template.charAt(marker + 1) == '$') {
        index = marker + 2;
        continue;
      }
      var end = marker + 1;
      while (end < template.length) {
        final character = template.charCodeAt(end);
        if (character < '0'.code || character > '9'.code)
          break;
        end++;
      }
      if (end == marker + 1) {
        index = marker + 1;
        continue;
      }
      final parameterIndex = Std.parseInt(template.substr(marker + 1,
        end - marker - 1));
      if (parameterIndex != null && parameterIndex >= 0
        && parameterIndex < params.length)
        collect(params[parameterIndex], '$rule.parameter-$parameterIndex',
          pos, depth + 1);
      index = end;
    }
  }

  static function isGlobalBuffer(meta: MetaAccess): Bool {
    if (!meta.has(':jsRequire'))
      return false;
    return switch meta.extract(':jsRequire') {
      case [
        {
          params: [{expr: EConst(CString("buffer"))}, {expr: EConst(CString("Buffer"))}]
        }
      ]: true;
      default: false;
    }
  }

  static function isNativeRegExp(meta: MetaAccess): Bool {
    if (!meta.has(':native'))
      return false;
    return switch meta.extract(':native') {
      case [{params: [{expr: EConst(CString("RegExp"))}]}]: true;
      default: false;
    }
  }
}
#end
