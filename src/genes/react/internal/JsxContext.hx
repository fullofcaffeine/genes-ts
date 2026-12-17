package genes.react.internal;

#if macro
import genes.util.NamePositions;
import genes.util.TypeUtil;
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.Expr.ComplexType;
import haxe.macro.Expr.TypeParam;
import haxe.macro.Expr.TypePath;
import haxe.macro.Type;
import haxe.macro.TypeTools;

typedef JsxContextProp = {
  var index: Int;
  var name: String;
  var value: Expr;
}

/** One prop that a props type declares. */
typedef JsxPropsField = {
  /**
   * The Haxe name of the field. It differs from the name written in markup
   * when the field has `@:native`.
   */
  final name: String;

  /** The field's type, with the type arguments of the props type applied. */
  final type: Type;
}

/**
 * The props contract of one tag: the props type and the props it declares.
 *
 * Both `JsxContext.contextualize` and editor requests on a prop name
 * (`HxxDisplay.propName`) read it, so the tag is typed only once.
 */
typedef JsxPropsContract = {
  /**
   * The props type as Haxe gives it: typedef names are kept, and for a
   * generic component its type parameters are monomorphs that
   * `contextualize` can bind from the prop values.
   */
  final type: Type;

  /** The declared props, by the name written in markup. */
  final fields: Map<String, JsxPropsField>;
}

/**
 * The shared answer for one intrinsic tag in one compilation
 * (`JsxContext.intrinsicContracts`).
 */
private typedef IntrinsicContract = {
  /** The props contract of the tag, or `null` when it has none. */
  final contract: Null<JsxPropsContract>;

  /** The provider paths that the first lookup asked Haxe for, in order. */
  final providers: Array<String>;
}

private typedef JsxContextFunction = {
  var type: Type;
  var argumentsOnly: Bool;
}

/**
 * Gives inline HXX callbacks their expected Haxe argument types.
 *
 * Why: Haxe sees `event -> event.preventDefault()` before the later JSX
 * checker runs. Without an expected callback type, `event` is unresolved and
 * useful editor/compiler feedback is lost.
 *
 * What: the inline-markup macro asks this helper for the property contract,
 * including inherited interface fields, closed union arms, and generic
 * substitutions. Plain function properties receive an `ECheckType`. A
 * function inside a union receives only argument annotations, leaving its
 * result inferred for the later union-aware checker. Runtime expressions and
 * evaluation order are unchanged.
 *
 * How: safe property expressions may be typed once to bind a component's
 * generic parameters. Function bodies are then typed against the substituted
 * callback contract. Calls and other macro-sensitive expressions are never
 * probed merely to improve contextual typing; `JsxTypeChecker` still validates
 * every value and fails closed.
 */
class JsxContext {
  static final DEFAULT_INTRINSIC_PROVIDER = 'genes.react.IntrinsicElements';

  /**
   * The property contract of each intrinsic tag that this compilation has
   * looked up, by tag name, with the provider paths that the lookup read.
   *
   * Why: every intrinsic element of every markup literal asked for its
   * contract again. Each lookup copied all static fields of the provider
   * class and the metadata of each one, and then the fields of the props
   * type with its parent interfaces. On a warm Caffeine edit the two typed
   * modules have 373 intrinsic elements (genes-gz0l).
   *
   * Why the answer can be shared: it depends only on the tag name, the
   * `genes.react.jsx_intrinsic_providers` define and the extern provider
   * classes, and none of them changes during one compilation. Callers only
   * read the map.
   *
   * The lookup also has an effect that cannot be shared: `Context.getType`
   * of a provider path makes the module that Haxe is typing depend on the
   * provider's module. A compilation server types that module again when
   * the provider changes. So a module that finds the tag here still calls
   * `Context.getType` for each path in `providers`, the paths that the
   * first lookup read, in the same order. Without that call, a second
   * module that uses the same tag kept its old typed callback after an
   * edit of the provider (row "an edit of an intrinsic provider that two
   * modules use" of `yarn test:compiler-server`).
   *
   * Lifetime: the map holds compiler-owned `Type` values, so it must not
   * outlive one compilation. It is an ordinary static, not `@:persistent`:
   * Haxe makes it empty again at the start of each compilation, also on a
   * compilation server.
   */
  static var intrinsicContracts: Map<String, IntrinsicContract> = new Map();

  /**
   * Returns the props contract of the tag `tagName`, or `null` when HXX
   * knows no props type for it.
   *
   * `tagType` is the component tag's type when the caller has already typed
   * the tag (`HxxComponentTag.resolve`). Otherwise the tag is typed here, once,
   * with `Context.typeExpr`, and an unknown name fails with Haxe's own error.
   * An intrinsic tag reads its provider (see `intrinsicContracts`).
   */
  public static function propsContract(tagName: String, tag: Expr,
      tagType: Null<Type>, intrinsic: Bool): Null<JsxPropsContract> {
    if (intrinsic)
      return intrinsicContract(tagName);
    return
      contractOf(componentPropsType(tagType != null ? tagType : Context.typeExpr(tag)
      .t));
  }

  /**
   * Returns contextually typed replacements for function-valued props, by
   * prop index, for a tag with the props contract `contract`.
   *
   * For a generic component this also binds the type parameters of
   * `contract.type` from prop values that are safe to type here, so a later
   * reader of the contract (an editor request on a prop name) sees the bound
   * types.
   */
  public static function contextualize(contract: Null<JsxPropsContract>,
      props: Array<JsxContextProp>): Map<Int, Expr> {
    if (contract == null)
      return [];
    final fields = contract.fields;

    final bindings: Map<String, Type> = [];
    for (prop in props) {
      if (functionArity(prop.value) != null)
        continue;
      final expected = fields.get(prop.name);
      if (expected == null || !canProbe(prop.value))
        continue;
      bindTypeParameters(Context.typeExpr(prop.value).t, expected.type,
        bindings, 0);
    }

    final out: Map<Int, Expr> = [];
    for (prop in props) {
      if (!isContextualFunction(prop.value))
        continue;
      final field = fields.get(prop.name);
      if (field == null)
        continue;
      final contextual = unwrapNullable(substitute(field.type, bindings, 0));
      if (containsTypeParameter(contextual, 0))
        continue;
      final arity = functionArity(prop.value);
      if (arity == null)
        continue;
      final callback = contextualFunction(contextual, arity, false, 0);
      if (callback == null)
        continue;
      if (callback.argumentsOnly) {
        final rewritten = annotateFunctionArguments(prop.value, callback.type);
        if (rewritten != null)
          out.set(prop.index, rewritten);
      } else {
        final complex = contextualComplexType(callback.type);
        if (complex != null)
          out.set(prop.index, {
            expr: ECheckType(prop.value, complex),
            pos: prop.value.pos
          });
      }
    }
    return out;
  }

  /**
   * Projects focused React event facades to Haxe's complete DOM externs.
   *
   * Haxe gives the library's intrinsic schema a stable, target-neutral facade,
   * but an inline callback should still see the complete browser API. Loading
   * the standard module first and then using the compiler-reported source or
   * native identity also avoids Haxe's order-sensitive lookup of `@:native`
   * main module types: both an already-used DOM type and a context-first HXX
   * callback resolve to the same class identity.
   */
  static function contextualComplexType(type: Type): Null<ComplexType> {
    final complex = TypeTools.toComplexType(type);
    return complex == null ? null : projectBrowserFacades(complex);
  }

  static function projectBrowserFacades(type: ComplexType): ComplexType {
    return switch type {
      case TPath(path):
        final projected = projectTypePath(path);
        TPath(projected);
      case TFunction(arguments, result):
        TFunction([
          for (argument in arguments)
            projectBrowserFacades(argument)
        ], projectBrowserFacades(result));
      case TParent(inner):
        TParent(projectBrowserFacades(inner));
      case TOptional(inner):
        TOptional(projectBrowserFacades(inner));
      case TNamed(name, inner):
        TNamed(name, projectBrowserFacades(inner));
      case TIntersection(types):
        TIntersection([
          for (member in types)
            projectBrowserFacades(member)
        ]);
      case TAnonymous(_) | TExtend(_, _):
        // This projection is applied only to a function property's contextual
        // type. Anonymous structures cannot contain the function's argument
        // path without first appearing in one of the recursive forms above.
        type;
    };
  }

  static function projectTypePath(path: TypePath): TypePath {
    final qualified = path.pack.concat([path.name]).join('.');
    if (path.sub == null && qualified == 'genes.react.AnchorElement')
      return standardDomTypePath('js.html.AnchorElement', 'HTMLAnchorElement');
    if (path.sub == null && qualified == 'genes.react.ButtonElement')
      return standardDomTypePath('js.html.ButtonElement', 'HTMLButtonElement');
    if (path.sub == null && qualified == 'genes.react.DialogElement')
      return standardDomTypePath('js.html.DialogElement', 'HTMLDialogElement');
    if (path.sub == null && qualified == 'genes.react.InputElement')
      return standardDomTypePath('js.html.InputElement', 'HTMLInputElement');
    if (path.sub == null && qualified == 'genes.react.SvgElement')
      return standardDomTypePath('js.html.svg.Element', 'SVGElement');
    return {
      pack: path.pack.copy(),
      name: path.name,
      params: path.params == null ? null : [
        for (parameter in path.params)
          switch parameter {
            case TPType(parameterType):
              TPType(projectBrowserFacades(parameterType));
            case TPExpr(expression):
              TPExpr(expression);
          }
      ],
      sub: path.sub
    };
  }

  static function standardDomTypePath(modulePath: String,
      nativeName: String): TypePath {
    final segments = modulePath.split('.');
    final moduleName = segments[segments.length - 1];
    segments.pop();
    var resolvedName: Null<String> = null;
    for (candidate in Context.getModule(modulePath)) {
      switch candidate {
        case TInst(classRef, _):
          final owner = classRef.get();
          if (owner.module == modulePath
            && (owner.name == moduleName || owner.name == nativeName))
            resolvedName = owner.name;
        default:
      }
    }
    if (resolvedName == null)
      Context.error('Genes HXX could not resolve the standard DOM type '
        + '$modulePath.$nativeName',
        Context.currentPos());
    return {
      pack: segments,
      name: moduleName,
      sub: resolvedName == nativeName ? nativeName : null
    };
  }

  static function componentPropsType(type: Type): Null<Type> {
    final resolved = resolveAliases(type);
    return switch resolved {
      case TFun(arguments, _) if (arguments.length == 1): arguments[0].t;
      case TFun(arguments, _) if (arguments.length == 0):
        null;
      case TInst(classRef, parameters)
        if (hasMeta(classRef.get().meta, 'genes.jsxComponentProps')):
        metadataPropsType(classRef.get(), parameters);
      case TInst(classRef, [TInst(componentRef, parameters)])
        if (classRef.get().pack.length == 0
          && classRef.get().name == 'Class'
          && hasMeta(componentRef.get().meta, 'genes.jsxComponentProps')):
        metadataPropsType(componentRef.get(), parameters);
      case TAbstract(classRef, [TInst(componentRef, parameters)])
        if (classRef.get().pack.length == 0
          && classRef.get().name == 'Class'
          && hasMeta(componentRef.get().meta, 'genes.jsxComponentProps')):
        metadataPropsType(componentRef.get(), parameters);
      case TAbstract(abstractRef, parameters)
        if (hasMeta(abstractRef.get().meta, 'genes.jsxComponentProps')):
        metadataPropsType(abstractRef.get(), parameters);
      case TAnonymous(anonymous):
        switch anonymous.get().status {
          case AClassStatics(componentRef)
            if (hasMeta(componentRef.get().meta, 'genes.jsxComponentProps')):
            metadataPropsType(componentRef.get(), []);
          default: null;
        }
      default: null;
    }
  }

  static function metadataPropsType(base: BaseType,
      parameters: Array<Type>): Null<Type> {
    final entries = metadata(base.meta, 'genes.jsxComponentProps');
    return switch entries {
      case [{params: [{expr: EConst(CInt(value, _))}]}]: final parsed = Std.parseInt(value); parsed == null || parsed < 0 || parsed >= parameters.length ? null : parameters[parsed];
      case [{params: [{expr: EConst(CString(path, _))}]}]
        if (StringTools.trim(path).length > 0):
        Context.getType(path);
      default: null;
    }
  }

  /** Returns the contract of a props type, or `null` when it has no fields. */
  static function contractOf(propsType: Null<Type>): Null<JsxPropsContract> {
    if (propsType == null)
      return null;
    final fields = propertyFields(propsType);
    return fields == null ? null : {type: propsType, fields: fields};
  }

  /**
   * Returns the property contract of the intrinsic tag `name`, from
   * `intrinsicContracts` after the first lookup in this compilation. A
   * shared answer still asks Haxe for each provider that the first lookup
   * read, so that the current module depends on it (see
   * `intrinsicContracts`).
   */
  static function intrinsicContract(name: String): Null<JsxPropsContract> {
    final known = intrinsicContracts.get(name);
    if (known != null) {
      for (path in known.providers)
        Context.getType(path);
      return known.contract;
    }
    final providers: Array<String> = [];
    final contract = contractOf(intrinsicPropsType(name, providers));
    intrinsicContracts.set(name, {contract: contract, providers: providers});
    return contract;
  }

  /**
   * Returns the props type that a provider declares for the intrinsic tag
   * `name`, or `null`. Adds each provider path that it asks Haxe for to
   * `consulted`, in order.
   */
  static function intrinsicPropsType(name: String,
      consulted: Array<String>): Null<Type> {
    final configured = Context.definedValue('genes.react.jsx_intrinsic_providers');
    final paths = configured == null
      || StringTools.trim(configured)
        .length == 0 ? [DEFAULT_INTRINSIC_PROVIDER] : [for (path in configured.split(',')) StringTools.trim(path)];
    for (path in paths) {
      consulted.push(path);
      final provider = resolveAliases(Context.getType(path));
      final classType = switch provider {
        case TInst(classRef, _): classRef.get();
        default: continue;
      };
      for (field in classType.statics.get()) {
        final declared = metadataString(field.meta, 'genes.jsxIntrinsic');
        if (declared == name)
          return field.type;
      }
    }
    return null;
  }

  static function propertyFields(type: Type): Null<Map<String, JsxPropsField>> {
    return switch resolveAliases(type) {
      case TAnonymous(anonymous):
        [
          for (field in anonymous.get().fields)
            TypeUtil.classFieldName(field) => {
              name: field.name,
              type: field.type
            }
        ];
      case TInst(classRef, parameters):
        final classType = classRef.get();
        if (!classType.isExtern && !classType.isInterface) null; else
          classPropertyFields(classType, parameters, 0);
      default: null;
    }
  }

  /** Mirrors Haxe's inherited extern/interface property surface. */
  static function classPropertyFields(classType: ClassType,
      parameters: Array<Type>, depth: Int): Map<String, JsxPropsField> {
    if (depth > 64)
      return [];
    final out: Map<String, JsxPropsField> = [];
    if (classType.superClass != null) {
      final relation = classType.superClass;
      final inherited = classPropertyFields(relation.t.get(), [
        for (parameter in relation.params)
          TypeTools.applyTypeParameters(parameter, classType.params, parameters)
      ], depth + 1);
      for (name => field in inherited)
        out.set(name, field);
    }
    for (relation in classType.interfaces) {
      final inherited = classPropertyFields(relation.t.get(), [
        for (parameter in relation.params)
          TypeTools.applyTypeParameters(parameter, classType.params, parameters)
      ], depth + 1);
      for (name => field in inherited)
        out.set(name, field);
    }
    for (field in classType.fields.get())
      if (field.isPublic)
        out.set(TypeUtil.classFieldName(field), {
          name: field.name,
          type: TypeTools.applyTypeParameters(field.type, classType.params,
            parameters)
        });
    return out;
  }

  /**
   * Returns whether a typedef or abstract can hold no type parameter.
   *
   * Its declaration cannot name one that is not its own, so its arguments
   * decide: `CSSProperties` and `Null<CSSProperties>` are closed. This saves a
   * visit to more than 800 fields for each style object that a component passes
   * on. `false` means only that the search must look inside the type.
   */
  static function isClosed(type: Type): Bool {
    return switch type {
      case TMono(reference) if (reference.get() != null):
        isClosed(reference.get());
      case TLazy(resolve):
        isClosed(resolve());
      case TType(_, parameters) | TAbstract(_, parameters):
        !Lambda.exists(parameters, parameter -> !isClosed(parameter));
      default: false;
    }
  }

  static function bindTypeParameters(actual: Type, expected: Type,
      bindings: Map<String, Type>, depth: Int): Void {
    if (depth > 64)
      return;
    if (isClosed(expected))
      return;
    final target = unwrapNullable(resolveAliases(expected));
    switch target {
      case TMono(reference) if (reference.get() == null):
        Context.unify(actual, target);
        return;
      case TInst(parameterRef, _)
        if (parameterRef.get().kind.match(KTypeParameter(_))):
        final key = typeParameterKey(parameterRef.get());
        if (!bindings.exists(key))
          bindings.set(key, actual);
        return;
      default:
    }

    final source = unwrapNullable(resolveAliases(actual));
    switch [source, target] {
      case [TInst(actualRef,
        actualParameters), TInst(expectedRef, expectedParameters)]
        if (sameBase(actualRef.get(), expectedRef.get())
          && actualParameters.length == expectedParameters.length):
        for (index in 0...actualParameters.length)
          bindTypeParameters(actualParameters[index],
            expectedParameters[index], bindings, depth + 1);
      case [
        TAbstract(actualRef, actualParameters),
        TAbstract(expectedRef, expectedParameters)
      ]
        if (sameBase(actualRef.get(), expectedRef.get())
          && actualParameters.length == expectedParameters.length):
        for (index in 0...actualParameters.length)
          bindTypeParameters(actualParameters[index],
            expectedParameters[index], bindings, depth + 1);
      case [TAnonymous(actualRef), TAnonymous(expectedRef)]:
        final actualFields = [
          for (field in actualRef.get().fields)
            field.name => field.type
        ];
        for (field in expectedRef.get().fields) {
          final found = actualFields.get(field.name);
          if (found != null)
            bindTypeParameters(found, field.type, bindings, depth + 1);
        }
      default:
    }
  }

  static function substitute(type: Type, bindings: Map<String, Type>,
      depth: Int): Type {
    if (depth > 64)
      return type;
    return switch type {
      case TInst(parameterRef, _)
        if (parameterRef.get().kind.match(KTypeParameter(_))
          && bindings.exists(typeParameterKey(parameterRef.get()))):
        bindings.get(typeParameterKey(parameterRef.get()));
      default:
        TypeTools.map(type, child -> substitute(child, bindings, depth + 1));
    }
  }

  static function containsTypeParameter(type: Type, depth: Int): Bool {
    if (depth > 64)
      return true;
    return switch resolveAliases(type) {
      case TMono(reference) if (reference.get() == null): true;
      case TInst(classRef, _) if (classRef.get().kind.match(KTypeParameter(_))):
        true;
      case compound:
        var found = false;
        TypeTools.iter(compound, child -> {
          if (!found && containsTypeParameter(child, depth + 1))
            found = true;
        });
        found;
    }
  }

  static function canProbe(expression: Expr): Bool {
    return switch expression.expr {
      case EConst(_): true;
      case EArray(owner, index): canProbe(owner) && canProbe(index);
      case EField(owner, _): canProbe(owner);
      case EArrayDecl(values): allProbeSafe(values);
      case EObjectDecl(fields): allProbeSafe([for (field in fields) field.expr]);
      case EBinop(_, left, right): canProbe(left) && canProbe(right);
      case EUnop(_, _, value): canProbe(value);
      case EParenthesis(inner) | ECheckType(inner, _): canProbe(inner);
      case EMeta(_, inner): canProbe(inner);
      default: false;
    }
  }

  static function allProbeSafe(expressions: Array<Expr>): Bool {
    for (expression in expressions)
      if (!canProbe(expression))
        return false;
    return true;
  }

  /**
   * Contextual typing is only needed for lambdas whose parameter types are
   * wholly implicit. An explicit annotation is the author's contract and must
   * reach `JsxTypeChecker` unchanged. Likewise, zero-argument callbacks are a
   * valid JavaScript/TypeScript way to ignore a supplied event; wrapping them
   * in Haxe's exact function type would reject that sound callback early.
   *
   * An editor request may have wrapped the lambda in `EDisplay` (see
   * `HxxDisplay`). This check, `functionArity`, and
   * `annotateFunctionArguments` look through that wrapper, so the editor's
   * answer sees the same callback types as a normal build.
   */
  static function isContextualFunction(expression: Expr): Bool {
    return switch expression.expr {
      case EFunction(_, fn): fn.args.length > 0 && fn.ret == null && !Lambda.exists(fn.args,
          argument -> argument.type != null);
      case EParenthesis(inner) | EMeta(_, inner) | ECheckType(inner, _) |
        EDisplay(inner, _):
        isContextualFunction(inner);
      default: false;
    }
  }

  /**
   * Selects the one callback arm that can contextually type a Haxe lambda.
   *
   * A closed property union such as `String | FormAction` has one callable
   * member. Its arguments are safe to project into the lambda, but its return
   * union must stay inferred: Haxe cannot use a host-style `Void | Promise`
   * class as a whole-function type hint. The later `JsxTypeChecker` still
   * validates the complete inferred function against every union arm.
   */
  static function contextualFunction(type: Type, arity: Int,
      insideUnion: Bool, depth: Int): Null<JsxContextFunction> {
    if (depth > 64)
      return null;
    final resolved = resolveAliases(type);
    return switch resolved {
      case TFun(arguments, _) if (arguments.length == arity): {
          type: resolved,
          argumentsOnly: insideUnion
        };
      default:
        final members = unionMembers(resolved);
        if (members == null) null; else {
          final matches: Array<JsxContextFunction> = [];
          for (member in members) {
            final found = contextualFunction(member, arity, true, depth + 1);
            if (found != null)
              matches.push(found);
          }
          matches.length == 1 ? matches[0] : null;
        }
    };
  }

  /** Adds expected parameter types without constraining an inferred result. */
  static function annotateFunctionArguments(expression: Expr,
      expected: Type): Null<Expr> {
    final arguments = switch resolveAliases(expected) {
      case TFun(found, _): found;
      default: return null;
    };
    return switch expression.expr {
      case EFunction(kind, fn) if (fn.args.length == arguments.length):
        final rewritten: Array<FunctionArg> = [];
        for (index in 0...fn.args.length) {
          final argument = fn.args[index];
          final complex = contextualComplexType(arguments[index].t);
          if (complex == null)
            return null;
          // A copy keeps the argument's name position, so editors still find
          // the declaration of `event` in `onClick={event -> ...}`.
          rewritten.push(NamePositions.argWithType(argument, complex));
        }
        {
          expr: EFunction(kind, {
            args: rewritten,
            ret: fn.ret,
            expr: fn.expr,
            params: fn.params
          }),
          pos: expression.pos
        };
      case EParenthesis(inner):
        final rewritten = annotateFunctionArguments(inner, expected);
        rewritten == null ? null : {
          expr: EParenthesis(rewritten),
          pos: expression.pos
        };
      case EMeta(meta, inner):
        final rewritten = annotateFunctionArguments(inner, expected);
        rewritten == null ? null : {
          expr: EMeta(meta, rewritten),
          pos: expression.pos
        };
      case ECheckType(inner, checked):
        final rewritten = annotateFunctionArguments(inner, expected);
        rewritten == null ? null : {
          expr: ECheckType(rewritten, checked),
          pos: expression.pos
        };
      case EDisplay(inner, kind):
        final rewritten = annotateFunctionArguments(inner, expected);
        rewritten == null ? null : {
          expr: EDisplay(rewritten, kind),
          pos: expression.pos
        };
      default: null;
    };
  }

  static function functionArity(expression: Expr): Null<Int> {
    return switch expression.expr {
      case EFunction(_, fn): fn.args.length;
      case EParenthesis(inner) | EMeta(_, inner) | ECheckType(inner, _) |
        EDisplay(inner, _):
        functionArity(inner);
      default: null;
    }
  }

  static function unwrapNullable(type: Type): Type {
    return switch resolveAliases(type) {
      case TAbstract(abstractRef, [inner])
        if (abstractRef.get().pack.length == 0
          && abstractRef.get().name == 'Null'):
        unwrapNullable(inner);
      case TAbstract(abstractRef, [inner])
        if (abstractRef.get().module == 'genes.ts.Undefinable'
          && abstractRef.get().name == 'Undefinable'):
        // `undefined` and `null` are non-callable alternatives around the ref
        // callback. Remove only those absence wrappers while choosing a
        // contextual function arm; the later HXX checker still validates the
        // complete property union and keeps explicit null distinct.
        unwrapNullable(inner);
      case resolved: resolved;
    }
  }

  /** Closed HXX unions share the checker contract used by `JsxTypeChecker`. */
  static function unionMembers(type: Type): Null<Array<Type>> {
    return switch resolveAliases(type) {
      case TInst(classRef, parameters)
        if (hasMeta(classRef.get().meta, 'genes.jsxUnion')):
        parameters;
      case TAbstract(abstractRef, parameters)
        if (abstractRef.get().pack.join('.') == 'haxe.extern'
          && abstractRef.get().name == 'EitherType'):
        parameters;
      default: null;
    }
  }

  static function resolveAliases(type: Type): Type {
    return switch type {
      case TType(_, _) | TLazy(_): resolveAliases(Context.follow(type));
      case TMono(reference) if (reference.get() != null):
        resolveAliases(reference.get());
      default: type;
    }
  }

  static function sameBase(left: BaseType, right: BaseType): Bool {
    return left.module == right.module && left.name == right.name;
  }

  static function typeParameterKey(type: ClassType): String {
    final info = Context.getPosInfos(type.pos);
    return ''
      + type.module
      + ':'
      + type.name
      + ':'
      + info.file
      + ':'
      + info.min;
  }

  static function metadataString(meta: MetaAccess, name: String): Null<String> {
    for (entry in metadata(meta, name))
      switch entry.params {
        case [{expr: EConst(CString(value, _))}]:
          return value;
        default:
      }
    return null;
  }

  static function hasMeta(meta: MetaAccess, name: String): Bool {
    return metadata(meta, name).length > 0;
  }

  static function metadata(meta: MetaAccess,
      name: String): Array<MetadataEntry> {
    if (meta == null)
      return [];
    final colon = StringTools.startsWith(name, ':') ? name : ':$name';
    final direct = StringTools.startsWith(name, ':') ? name.substr(1) : name;
    return meta.extract(colon).concat(meta.extract(direct));
  }
}
#end
