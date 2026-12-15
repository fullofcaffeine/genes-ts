package genes;

import haxe.ds.ObjectMap;
import haxe.macro.Context;
import haxe.macro.Type;

/**
 * Describes the type parameters that TypeScript must declare on one callable.
 *
 * Why:
 * A Haxe static method's final typed signature can contain a type parameter
 * that the method did not declare. This can be an enclosing class parameter,
 * or a parameter retained while Haxe infers the method through a generic call
 * site. TypeScript has no implicit generic scope for either case. In
 * particular, a generic class parameter belongs to the instance side and is
 * unavailable to a static member.
 *
 * What:
 * The plan finds every free `KTypeParameter` identity in a static callable's
 * signature, closes over parameters needed by their constraints, then appends
 * the method's declared parameters. Referenced owner parameters keep owner
 * declaration order; other inferred parameters keep first-use order. Each
 * entry receives a deterministic collision-safe TypeScript name. Parameter
 * identity is based on the Haxe compiler's declaration and source position,
 * never its source spelling alone.
 *
 * How:
 * `Module.fieldsOf` builds the plan from typed declarations before dependency
 * projection. TypeScript implementation and declaration emitters consume the
 * same immutable order and names. The expression body is deliberately not an
 * input: a parameter visible only in a static body gives callers no way to
 * bind it and requires a different representation or a diagnostic.
 *
 * This is a callable-only projection. Static properties cannot become generic
 * in TypeScript and therefore never receive free parameters from this plan.
 */
class CallableSignaturePlan {
  static final EMPTY = new CallableSignaturePlan([]);

  final parameterValues: Array<TypeParameter>;
  final names = new ObjectMap<ClassType, String>();
  final namesByStableIdentity: Map<String, String> = [];

  final enclosing: Null<CallableSignaturePlan>;
  final usedNames: Map<String, Bool> = [];

  function new(parameters: Array<TypeParameter>,
      ?enclosing: CallableSignaturePlan, ?reserved: Array<String>) {
    this.enclosing = enclosing;
    if (reserved != null)
      for (name in reserved)
        usedNames.set(name, true);
    if (enclosing != null)
      for (name in enclosing.usedNames.keys())
        usedNames.set(name, true);
    parameterValues = parameters.copy();
    if (parameterValues.length == 0)
      return;
    final counts: Map<String, Int> = [];
    for (parameter in parameterValues) {
      final declaration = typeParameterDeclaration(parameter.t);
      if (declaration == null)
        continue;
      final base = declaration.name;
      final count = counts.exists(base) ? counts.get(base) : 0;
      counts.set(base, count + 1);
      var suffix = count;
      var emitted = suffix == 0 ? base : '' + base + '_$suffix';
      while ((enclosing != null || reserved != null)
        && usedNames.exists(emitted)) {
        suffix++;
        emitted = '' + base + '_$suffix';
      }
      usedNames.set(emitted, true);
      names.set(declaration, emitted);
      namesByStableIdentity.set(stableIdentity(declaration), emitted);
    }
  }

  /**
   * Builds a callable projection from the exact typed owner and member facts.
   *
   * Non-static callables retain only their declared method parameters. A
   * static callable first receives referenced free parameters, followed by its
   * method-local parameters. Exact identity deduplication keeps
   * abstract-implementation methods—whose existing field records may already
   * carry owner parameters—from declaring them twice.
   */
  public static function build(owner: ClassType, type: Type,
      declared: Array<TypeParameter>,
      projectFreeParameters: Bool): CallableSignaturePlan {
    if (!projectFreeParameters && declared.length == 0)
      return EMPTY;
    final freeParameters: Array<TypeParameter> = [];
    if (projectFreeParameters) {
      var bound: Null<Map<String, Bool>> = null;
      if (declared.length > 0) {
        bound = new Map();
        for (parameter in declared) {
          final declaration = typeParameterDeclaration(parameter.t);
          if (declaration != null)
            bound.set(stableIdentity(declaration), true);
        }
      }

      collectFreeParameters(type, bound, freeParameters);
      // A selected parameter's constraint can mention another free parameter,
      // so continue walking the growing list until its transitive closure is
      // complete. Exact-identity deduplication bounds the loop.
      var index = 0;
      while (index < freeParameters.length) {
        collectParameterConstraints(freeParameters[index], bound,
          freeParameters);
        index++;
      }
      if (freeParameters.length == 0 && declared.length == 0)
        return EMPTY;
    }

    final parameters: Array<TypeParameter> = [];
    if (freeParameters.length > 0) {
      // Haxe owner declaration order is more stable and readable than whichever
      // part of a compound signature happened to mention an owner parameter
      // first.
      for (ownerParameter in owner.params)
        if (containsParameter(freeParameters, ownerParameter.t))
          parameters.push(ownerParameter);
      for (parameter in freeParameters)
        if (!containsParameter(parameters, parameter.t))
          parameters.push(parameter);
    }
    for (parameter in declared)
      if (!containsParameter(parameters, parameter.t))
        parameters.push(parameter);
    return
      parameters.length == 0 ? EMPTY : new CallableSignaturePlan(parameters);
  }

  /**
   * Combines overload plans for the one TypeScript implementation signature.
   *
   * Overload declarations keep independent generic scopes. Their shared body,
   * however, prints a union of all parameter and result types, so it needs one
   * collision-safe scope containing every exact parameter identity.
   */
  public static function merge(plans: Array<CallableSignaturePlan>): CallableSignaturePlan {
    final parameters: Array<TypeParameter> = [];
    for (plan in plans)
      for (parameter in plan.parameterValues)
        if (!containsParameter(parameters, parameter.t))
          parameters.push(parameter);
    return
      parameters.length == 0 ? EMPTY : new CallableSignaturePlan(parameters);
  }

  /** Keeps local binders distinct from visible class and enclosing function parameters.
   * Haxe owns the declaration list through TVar.extra.params; no free-parameter
   * discovery is needed for a local function. Only these local binders are emitted.
   */
  public static function local(declared: Array<TypeParameter>,
      enclosing: Null<CallableSignaturePlan>,
      ownerParameters: Array<TypeParameter>): CallableSignaturePlan {
    return new CallableSignaturePlan(declared, enclosing,
      ownerParameters.map(p -> p.name));
  }

  /** Returns an immutable-copy view in declaration order. */
  public function parameters(): Array<TypeParameter> {
    return parameterValues.copy();
  }

  /** Returns the exact parameter types consumed by the shared type printer. */
  public function parameterTypes(): Array<Type> {
    return [for (parameter in parameterValues) parameter.t];
  }

  /** Whether this callable needs no TypeScript generic declaration. */
  public inline function isEmpty(): Bool {
    return parameterValues.length == 0;
  }

  /**
   * Resolves one Haxe parameter identity to its planned TypeScript spelling.
   *
   * Haxe can clone `KTypeParameter` refs while specializing a field type. The
   * exact declaration object is preferred; a source-stable
   * module/name/position identity joins those clones without confusing two
   * same-named parameters declared at different positions.
   */
  public function nameFor(parameter: ClassType): Null<String> {
    if (parameterValues.length == 0)
      return enclosing == null ? null : enclosing.nameFor(parameter);
    final exact = names.get(parameter);
    final own = exact != null ? exact : namesByStableIdentity.get(stableIdentity(parameter));
    return
      own != null ? own : enclosing == null ? null : enclosing.nameFor(parameter);
  }

  static function collectParameterConstraints(parameter: TypeParameter,
      bound: Null<Map<String, Bool>>,
      freeParameters: Array<TypeParameter>): Void {
    switch parameter.t {
      case TInst(_.get() => {kind: KTypeParameter(constraints)}, _):
        for (constraint in constraints)
          collectFreeParameters(constraint, bound, freeParameters);
      default:
    }
  }

  static function collectFreeParameters(type: Type,
      bound: Null<Map<String, Bool>>,
      freeParameters: Array<TypeParameter>): Void {
    var seenAnonymous: Null<ObjectMap<Ref<AnonType>, Bool>> = null;
    var activeBound = bound;
    function visit(current: Type, depth: Int): Void {
      if (depth > 64)
        return;
      switch current {
        case TInst(reference, parameters):
          final declaration = reference.get();
          if (declaration.kind.match(KTypeParameter(_))
            && (activeBound == null
              || !activeBound.exists(stableIdentity(declaration)))
            && !containsParameter(freeParameters, current))
            freeParameters.push({
              name: declaration.name,
              t: current
            });
          for (parameter in parameters)
            visit(parameter, depth + 1);
        case TEnum(_, parameters) | TType(_, parameters) |
          TAbstract(_, parameters):
          for (parameter in parameters)
            visit(parameter, depth + 1);
        case TFun(arguments, result):
          for (argument in arguments)
            visit(argument.t, depth + 1);
          visit(result, depth + 1);
        case TAnonymous(reference):
          if (seenAnonymous == null)
            seenAnonymous = new ObjectMap();
          if (seenAnonymous.exists(reference))
            return;
          seenAnonymous.set(reference, true);
          for (field in reference.get().fields) {
            if (field.params.length == 0) {
              visit(field.type, depth + 1);
            } else {
              // Structure fields can declare their own generic parameters
              // (for example `{function sel<U>(item: U): U;}`). Bind those
              // parameters only for this field while still walking their
              // constraints so outer free parameters used in constraints are
              // projected onto the enclosing static callable.
              final added: Array<String> = [];
              if (activeBound == null)
                activeBound = new Map();
              for (parameter in field.params) {
                final declaration = typeParameterDeclaration(parameter.t);
                if (declaration != null) {
                  final key = stableIdentity(declaration);
                  if (!activeBound.exists(key)) {
                    activeBound.set(key, true);
                    added.push(key);
                  }
                }
              }
              for (parameter in field.params)
                switch parameter.t {
                  case TInst(_.get() => {kind: KTypeParameter(constraints)}, _):
                    for (constraint in constraints)
                      visit(constraint, depth + 1);
                  default:
                }
              visit(field.type, depth + 1);
              for (key in added)
                activeBound.remove(key);
            }
          }
        case TDynamic(inner):
          if (inner != null)
            visit(inner, depth + 1);
        case TMono(reference):
          final inner = reference.get();
          if (inner != null)
            visit(inner, depth + 1);
        case TLazy(resolve):
          visit(resolve(), depth + 1);
      }
    }
    visit(type, 0);
  }

  static function containsParameter(parameters: Array<TypeParameter>,
      type: Type): Bool {
    final declaration = typeParameterDeclaration(type);
    return declaration != null
      && Lambda.exists(parameters,
        parameter -> switch typeParameterDeclaration(parameter.t) {
          case null: false;
          case candidate: candidate == declaration || stableIdentity(candidate) == stableIdentity(declaration);
        });
  }

  static function typeParameterDeclaration(type: Type): Null<ClassType> {
    return switch type {
      case TInst(reference, _):
        final declaration = reference.get();
        declaration.kind.match(KTypeParameter(_)) ? declaration : null;
      default:
        null;
    }
  }

  /**
   * Identifies cloned compiler declarations without falling back to a name.
   *
   * A generic class parameter `T` and a method-local parameter `T` have
   * different declaration positions, so they remain separate planned
   * parameters even when their readable names match.
   */
  public static function stableIdentity(parameter: ClassType): String {
    final position = Context.getPosInfos(parameter.pos);
    return ''
      + parameter.module
      + '|'
      + parameter.name
      + '|'
      + position.file
      + '|'
      + position.min
      + '|'
      + position.max;
  }
}
