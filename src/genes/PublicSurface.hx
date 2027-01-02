package genes;

#if macro
import genes.AfterTypingPasses.AfterTypingClass;
import genes.AfterTypingPasses.AfterTypingDeclarations;
import genes.incremental.GenerationChangeSet;
import genes.incremental.GenerationChangeSet.StampedDeclaration;
import genes.incremental.IncrementalRequest;
import genes.incremental.KeptBuckets;
import genes.incremental.ModuleRequest;
import haxe.ds.ReadOnlyArray;
import haxe.macro.Context;
import haxe.macro.Expr.Position;
import haxe.macro.Type;

using haxe.macro.TypeTools;

/** Identifies the source declaration represented by a public surface. */
enum abstract PublicSurfaceKind(Int) {
  var Class;
  var Interface;
  var Typedef;
}

/**
 * Classifies the source ownership of a public member independently of runtime
 * storage.
 *
 * Why: Haxe lowers every abstract member into a static field on a synthetic
 * `KAbstractImpl` class. Treating that storage detail as source-level ownership
 * either leaks an abstract owner's type parameters onto true static methods or
 * omits them from receiver helpers, producing weak or illegal TypeScript.
 *
 * What: ordinary instance/static members remain distinct, while abstract
 * receiver helpers and abstract constructors retain their erased-runtime
 * identity. All four forms may still print as static implementation methods;
 * this fact controls generic ownership rather than target spelling.
 *
 * How: `PublicSurface.ownershipFor` recognizes the synthetic `_new` helper and
 * the leading `this` argument Haxe adds to abstract instance methods. The fact
 * is captured before DCE and reused by TS source plus classic declarations.
 */
enum abstract PublicMemberOwnership(Int) {
  var Instance;
  var Static;
  var AbstractInstance;
  var AbstractInstanceProperty;
  var AbstractConstructor;
}

/**
 * An immutable use of a parent class or interface in a public declaration.
 *
 * Why: inheritance is part of the exported type contract, and its applied type
 * arguments must be shared by TS implementation interfaces, classic `.d.ts`,
 * and dependency planning. Reading `ClassType.interfaces` independently in
 * each printer invites target drift and loses the point at which owner generic
 * parameters must be substituted.
 *
 * What/How: the referenced Haxe type and a private copy of its arguments are
 * captured before DCE. `substitute` applies the owning declaration's concrete
 * parameters and returns a new value; callers cannot mutate the stored array.
 */
class PublicTypeUse {
  public final type: Ref<ClassType>;

  final argumentValues: Array<Type>;

  public var arguments(get, never): ReadOnlyArray<Type>;

  function get_arguments(): ReadOnlyArray<Type> {
    return argumentValues;
  }

  public function new(type: Ref<ClassType>, arguments: Array<Type>) {
    this.type = type;
    this.argumentValues = arguments.copy();
  }

  public function substitute(ownerParameters: Array<TypeParameter>,
      concreteTypes: Array<Type>): PublicTypeUse {
    return new PublicTypeUse(type, [
      for (argument in argumentValues)
        argument.applyTypeParameters(ownerParameters, concreteTypes)
    ]);
  }

  /** Returns a defensive copy for APIs that require a mutable `Array<Type>`. */
  public function copyArguments(): Array<Type> {
    return argumentValues.copy();
  }
}

/**
 * One immutable, declared member of a Haxe public type surface.
 *
 * Why: a `ClassField` belongs to mutable compiler state: DCE can remove it from
 * the owning field array, and overloads are otherwise easy for a printer to
 * overlook. Declaration consumers need a stable source-level fact instead of
 * reconstructing visibility and signatures from post-DCE runtime members.
 *
 * What: this value snapshots the facts shared by declaration-like emitters,
 * including source position, metadata, method generics, property access, and
 * every overload. Only public fields are admitted by `PublicSurface`. The
 * `isCompilerGenerated` fact is recorded instead of filtered here: generated
 * TS implementation interfaces may need a Haxe accessor method that emitted
 * class bodies call directly, while classic consumer declarations expose only
 * the property. That is profile policy, not a collection-time distinction.
 *
 * How: arrays are copied and exposed as `ReadOnlyArray`; Haxe `Type`,
 * `MetaAccess`, and `TypedExpr` values remain compiler-owned typed facts rather
 * than being rendered into target strings. Generic substitution creates a new
 * member tree, leaving the captured declaration unchanged.
 */
class PublicMember {
  public final name: String;
  public final type: Type;
  public final kind: FieldKind;
  public final meta: MetaAccess;

  /**
   * The typed body of the member, or `null` when it has none.
   *
   * Genes reads it from Haxe the first time a caller asks, not when the
   * surface is captured, and then keeps it. Example: a warm Caffeine request
   * captures the surfaces of about 1,300 classes and reads none of their
   * bodies; before genes-gz0l these copies took about 2 s of every request.
   *
   * Consumers: classic declarations (`DefinitionEmitter`) read it for the
   * `@:ts.type` of a method argument, which is metadata on the argument
   * variable of the body. The TypeScript profile reads no body of a
   * captured surface: its consumers (`DependencyPlanBuilder`,
   * `TsModuleEmitter.emitTsInterface`, `LibraryProfile`) read only types,
   * metadata and names.
   *
   * Why the late read keeps warm output equal to cold output: the body is
   * the one that Haxe holds when the caller asks, in a cold and in a warm
   * request alike. The earlier eager read was not: it saw the body before
   * Haxe's filters in a cold build, and the already filtered body of a class
   * that a warm server kept.
   */
  public var expr(get, never): Null<TypedExpr>;

  public final pos: Position;
  public final doc: Null<String>;
  public final isStatic: Bool;
  public final isConstructor: Bool;
  public final ownership: PublicMemberOwnership;
  public final isFinal: Bool;
  public final isCompilerGenerated: Bool;
  #if (haxe_ver >= 4.2)
  public final isAbstract: Bool;
  #end

  final parameterValues: Array<TypeParameter>;
  final overloadValues: Array<PublicMember>;

  /** The body, once it is read. */
  var exprValue: Null<TypedExpr> = null;

  /** Reads the body from Haxe; `null` after the first read. */
  var readExpr: Null<Void->Null<TypedExpr>>;

  public var parameters(get, never): ReadOnlyArray<TypeParameter>;
  public var overloads(get, never): ReadOnlyArray<PublicMember>;

  function get_parameters(): ReadOnlyArray<TypeParameter> {
    return parameterValues;
  }

  function get_overloads(): ReadOnlyArray<PublicMember> {
    return overloadValues;
  }

  function get_expr(): Null<TypedExpr> {
    final read = readExpr;
    if (read != null) {
      readExpr = null;
      exprValue = read();
    }
    return exprValue;
  }

  /**
   * Makes one member. `readExpr` returns the typed body; it runs at most
   * once, on the first access of `expr`.
   */
  public function new(name: String, type: Type, kind: FieldKind,
      meta: MetaAccess, readExpr: Void->Null<TypedExpr>, pos: Position,
      doc: Null<String>, isStatic: Bool, isConstructor: Bool, isFinal: Bool,
      isCompilerGenerated: Bool, ownership: PublicMemberOwnership,
      #if (haxe_ver >= 4.2) isAbstract: Bool, #end
      parameters: Array<TypeParameter>, overloads: Array<PublicMember>) {
    this.name = name;
    this.type = type;
    this.kind = kind;
    this.meta = meta;
    this.readExpr = readExpr;
    this.pos = pos;
    this.doc = doc;
    this.isStatic = isStatic;
    this.isConstructor = isConstructor;
    this.ownership = ownership;
    this.isFinal = isFinal;
    this.isCompilerGenerated = isCompilerGenerated;
    #if (haxe_ver >= 4.2)
    this.isAbstract = isAbstract;
    #end
    this.parameterValues = parameters.copy();
    this.overloadValues = overloads.copy();
  }

  /**
   * Copies the declared facts of one field.
   *
   * The typed body is not copied here: `expr` reads it from `field` on first
   * use (see `expr`). Overload signatures share the name of their field, so
   * each one reads its own body in the same way.
   */
  public static function capture(field: ClassField, isStatic: Bool,
      isConstructor = false, captureOverloads = true,
      ?ownership: PublicMemberOwnership): PublicMember {
    final resolvedOwnership = ownership == null ? (isStatic ? Static : Instance) : ownership;
    final capturedOverloads = captureOverloads ? [
      for (signature in field.overloads.get())
        capture(signature, isStatic, isConstructor, false, resolvedOwnership)
    ] : [];
    return new PublicMember(field.name, field.type, field.kind, field.meta,
      field.expr, field.pos, field.doc, isStatic, isConstructor,
      field.isFinal, field.meta.has(':compilerGenerated'), resolvedOwnership,
      #if (haxe_ver >= 4.2) field.isAbstract, #end field.params,
      capturedOverloads);
  }

  public function substitute(ownerParameters: Array<TypeParameter>,
      concreteTypes: Array<Type>): PublicMember {
    // The copy shares this member's body: it reads it through `expr`, so
    // the body is read at most once for all copies.
    return new PublicMember(name,
      type.applyTypeParameters(ownerParameters, concreteTypes), kind, meta,
      () -> expr, pos, doc, isStatic, isConstructor, isFinal,
      isCompilerGenerated, ownership, #if (haxe_ver >= 4.2) isAbstract, #end
      parameterValues, [
        for (signature in overloadValues)
          signature.substitute(ownerParameters, concreteTypes)
      ]);
  }

  /** Returns method parameters as a defensive mutable-array copy. */
  public function copyParameters(): Array<TypeParameter> {
    return parameterValues.copy();
  }

  /** Returns overload values as a defensive mutable-array copy. */
  public function copyOverloads(): Array<PublicMember> {
    return overloadValues.copy();
  }
}

/**
 * Immutable source-level API facts shared by genes-ts and classic declarations.
 *
 * Why: Haxe DCE is runtime-oriented. A consumer-visible member may disappear
 * from `ClassType.fields` even though it must remain in a TypeScript interface
 * or `.d.ts`; conversely, private accessors retained for runtime behavior must
 * not leak into public declarations. Target-local collection previously made
 * those two mistakes possible and coupled reachability to printer behavior.
 *
 * What: each class, interface, and typedef is captured after typing and before
 * DCE as declared public members, overload sets, parent applications, generic
 * parameters, and (for typedefs) the aliased type. Runtime markers and method
 * bodies remain outside this model: this is an API plan, not a universal IR.
 * Compiler-generated support members remain classified facts so each emission
 * profile can include or suppress them without maintaining another collector.
 *
 * How: `install` adds one deterministic capture to the `onAfterTyping` walk
 * that `AfterTypingPasses` shares between the pre-DCE passes. Captured
 * arrays stay private and every concrete instantiation returns new values with
 * owner parameters substituted through `TypeTools.applyTypeParameters`.
 * TypeScript mode separately retains interface implementations for runtime.
 * Classic application DCE is never broadened by this declaration model; the
 * explicit reusable-library profile may consume it to retain selected APIs.
 */
class PublicSurface {
  /** Pass name reported by `AfterTypingPasses` and `KeptRecords`. */
  public static inline final PASS = 'publicSurface';

  /**
   * Kept surfaces across warm compilation-server requests on the incremental
   * path (`-D genes.dev_incremental`). Every typed value kept across requests
   * lives inside this single `KeptBuckets` store under the keep rule of
   * `GenerationChangeSet`.
   */
  @:persistent static var keptBuckets: Null<KeptBuckets<PublicSurface>> = null;

  static var installed = false;
  static var surfaces: Map<String, PublicSurface> = new Map();
  static var usedBuckets = false;
  static var comparison: Null<PublicSurfaceComparison> = null;
  static var pendingInterfaceRetain: Array<ClassType> = [];

  public final kind: PublicSurfaceKind;
  public final ownerKey: String;
  public final module: String;
  public final name: String;
  public final isPrivate: Bool;
  public final pos: Position;

  final parameterValues: Array<TypeParameter>;
  final instanceValues: Array<PublicMember>;
  final staticValues: Array<PublicMember>;
  final interfaceValues: Array<PublicTypeUse>;
  final constructorValue: Null<PublicMember>;
  final superClassValue: Null<PublicTypeUse>;
  final aliasTypeValue: Null<Type>;

  public var parameters(get, never): ReadOnlyArray<TypeParameter>;
  public var declaredInstanceMembers(get, never): ReadOnlyArray<PublicMember>;
  public var declaredStaticMembers(get, never): ReadOnlyArray<PublicMember>;
  public var declaredInterfaces(get, never): ReadOnlyArray<PublicTypeUse>;
  public var constructor(get, never): Null<PublicMember>;
  public var superClass(get, never): Null<PublicTypeUse>;
  public var aliasType(get, never): Null<Type>;

  function get_parameters(): ReadOnlyArray<TypeParameter> {
    return parameterValues;
  }

  function get_declaredInstanceMembers(): ReadOnlyArray<PublicMember> {
    return instanceValues;
  }

  function get_declaredStaticMembers(): ReadOnlyArray<PublicMember> {
    return staticValues;
  }

  function get_declaredInterfaces(): ReadOnlyArray<PublicTypeUse> {
    return interfaceValues;
  }

  function get_constructor(): Null<PublicMember> {
    return constructorValue;
  }

  function get_superClass(): Null<PublicTypeUse> {
    return superClassValue;
  }

  function get_aliasType(): Null<Type> {
    return aliasTypeValue;
  }

  function new(kind: PublicSurfaceKind, base: BaseType,
      instanceMembers: Array<PublicMember>,
      staticMembers: Array<PublicMember>, constructor: Null<PublicMember>,
      superClass: Null<PublicTypeUse>, interfaces: Array<PublicTypeUse>,
      aliasType: Null<Type>) {
    this.kind = kind;
    this.ownerKey = fullName(base);
    this.module = base.module;
    this.name = base.name;
    this.isPrivate = base.isPrivate;
    this.pos = base.pos;
    this.parameterValues = base.params.copy();
    this.instanceValues = instanceMembers.copy();
    this.staticValues = staticMembers.copy();
    this.constructorValue = constructor;
    this.superClassValue = superClass;
    this.interfaceValues = interfaces.copy();
    this.aliasTypeValue = aliasType;
  }

  static inline function fullName(base: BaseType): String {
    final declaredPath = base.pack.concat([base.name]).join('.');
    return (declaredPath == base.module) ? declaredPath : (base.module
      + '.'
      + base.name);
  }

  /**
   * Captures the declared public members of one class.
   *
   * `afterTyping` is non-null only for the `onAfterTyping` capture. The field
   * lists and bodies then come from the view that the other after-typing
   * passes share. A later capture reads the class as it is at that time.
   */
  static function captureClass(cl: ClassType,
      ?afterTyping: AfterTypingClass): PublicSurface {
    final constructorField = afterTyping != null ? afterTyping.constructor() : switch cl.constructor {
      case null: null;
      case ctor: ctor.get();
    };
    final constructor = constructorField != null
      && constructorField.isPublic ? PublicMember.capture(constructorField,
        false, true, true, Instance) : null;
    final fields = afterTyping != null ? afterTyping.fields() : cl.fields.get();
    final statics = afterTyping != null ? afterTyping.statics() : genes.Module.orderedClassStatics(cl,
      null, fields.length == 0);
    return new PublicSurface(cl.isInterface ? Interface : Class, cl, [
      for (field in fields)
        if (field.isPublic && !CompilerInternal.isField(field.meta))
          PublicMember.capture(field, false, false, true, ownershipFor(cl,
            field, false))
    ], [
      for (field in statics)
        if (field.isPublic && !CompilerInternal.isField(field.meta))
          PublicMember.capture(field, true, false, true, ownershipFor(cl,
            field, true, statics))
    ], constructor, switch cl.superClass {
      case null: null;
      case parent: new PublicTypeUse(parent.t, parent.params);
    }, [
      for (parent in cl.interfaces)
        new PublicTypeUse(parent.t, parent.params)
    ], null);
  }

  static function captureTypedef(def: DefType): PublicSurface {
    return new PublicSurface(Typedef, def, [], [], null, null, [], def.type);
  }

  /**
   * Recovers source ownership from Haxe's typed abstract implementation shape.
   *
   * A normal static remains `Static`. On `KAbstractImpl`, `_new` represents the
   * abstract constructor and a leading argument named `this` represents the
   * erased receiver of an abstract instance member. Haxe 4.3.7 does not mark
   * the storage-shaped `FVar` for an abstract property as compiler-generated,
   * so an `AccCall` property is classified through its exact typed accessor:
   * the corresponding helper must itself own an abstract receiver.
   *
   * Target emitters consume the resulting ownership fact. They never infer
   * abstract properties from generated TypeScript names or arbitrary methods
   * that merely happen to start with `get_` or `set_`.
   */
  public static function ownershipFor(cl: ClassType, field: ClassField,
      isStatic: Bool, ?statics: Array<ClassField>): PublicMemberOwnership {
    if (!isStatic)
      return Instance;
    return switch cl.kind {
      case KAbstractImpl(_):
        if (field.name == '_new') AbstractConstructor; else switch field.kind {
          case FVar(read, write):
            final accessorNames = [];
            if (read == AccCall)
              accessorNames.push('get_' + field.name);
            if (write == AccCall)
              accessorNames.push('set_' + field.name);
            if (accessorNames.length == 0) Static; else
              Lambda.exists(statics != null ? statics : cl.statics.get(),
              candidate -> accessorNames.indexOf(candidate.name) != -1
                && switch candidate.type {
                  case TFun(arguments, _)
                    if (arguments.length > 0
                      && (arguments[0].name == 'this'
                        || arguments[0].name == '$' + 'this')):
                    true;
                  default:
                    false;
                }) ? AbstractInstanceProperty : Static;
          case FMethod(_):
            switch field.type {
              case TFun(arguments, _)
                if (arguments.length > 0
                  && (arguments[0].name == 'this'
                    || arguments[0].name == '$' + 'this')):
                AbstractInstance;
              default:
                Static;
            }
        }
      default:
        Static;
    };
  }

  /** Returns the bucket store of this pass; creates it on first use. */
  static function buckets(): KeptBuckets<PublicSurface> {
    final known = keptBuckets;
    if (known != null)
      return known;
    final created = new KeptBuckets(PASS);
    keptBuckets = created;
    return created;
  }

  /** The member list of a declaration that is not a class: none. */
  static function noMembers(): Null<String> {
    return null;
  }

  /**
   * Captures one declaration on the incremental path (`-D genes.dev_incremental`)
   * or replays its kept `PublicSurface` bucket.
   *
   * - `reuse`: when the bucket passes the keep rule, its surface is placed back
   *   in `surfaces` and `capture` does not run.
   * - `measure`: `capture` always runs; a bucket is written only when none was
   *   kept, preserving the first-read bucket.
   * - `compare`: as `measure`, and the surface `reuse` would supply is stored
   *   in `PublicSurfaceComparison` so every consumer lookup is checked.
   */
  static function visit(stamp: StampedDeclaration, declaration: ModuleType,
      members: Void->Null<String>,
      capture: Void->PublicSurface): PublicSurface {
    final store = buckets();
    final counts = store.counts();
    usedBuckets = true;
    final mode = GenerationChangeSet.reuse();
    if (mode == Compare && comparison == null) {
      comparison = new PublicSurfaceComparison(counts);
      Context.onAfterGenerate(reportComparison);
    }
    final check = comparison;
    final found = store.kept(stamp, declaration, members);
    final started = haxe.Timer.stamp();
    if (found != null) {
      if (mode == Reuse) {
        surfaces.set(found.value.ownerKey, found.value);
        counts.countSkipped();
        counts.countReplay(haxe.Timer.stamp() - started);
        return found.value;
      }
      final fresh = capture();
      surfaces.set(fresh.ownerKey, fresh);
      counts.countWorked(haxe.Timer.stamp() - started);
      if (check != null)
        check.replay(found.value);
      return fresh;
    }
    final fresh = capture();
    surfaces.set(fresh.ownerKey, fresh);
    counts.countWorked(haxe.Timer.stamp() - started);
    store.write(stamp, declaration, members(), fresh);
    if (check != null)
      check.replay(fresh);
    return fresh;
  }

  /**
   * Compare mode: rewrites the after-typing report after generation with the
   * compared surface count and warns when any kept bucket differed.
   */
  static function reportComparison(): Void {
    if (comparison == null || IncrementalRequest.descriptor() == null)
      return;
    final failures = buckets().counts().compareFailureTotal();
    GenerationChangeSet.writeReport();
    if (failures > 0)
      Context.warning('[GENES-INCREMENTAL-COMPARE-001] $failures answers of '
        + 'kept PublicSurface buckets differ from a new capture. The '
        + 'output of this request uses the new capture. See '
        + '"compareFailures" in the after-typing report.',
        Context.currentPos());
  }

  static inline function noteInterfaceRetain(cl: ClassType,
      surface: PublicSurface): Void {
    if (surface.kind != Interface && surface.declaredInterfaces.length > 0)
      pendingInterfaceRetain.push(cl);
  }

  /** Captures one class for the `onAfterTyping` walk. */
  static function captureAfterTyping(current: AfterTypingClass): Void {
    final stamp = current.stamp;
    final declaration = current.declaration;
    final surface = if (stamp == null || declaration == null) {
      final fresh = captureClass(current.type, current);
      surfaces.set(current.ownerKey, fresh);
      fresh;
    } else {
      visit(stamp, declaration, current.memberList,
        () -> captureClass(current.type, current));
    };
    noteInterfaceRetain(current.type, surface);
  }

  /** Captures the typedefs of the `onAfterTyping` declaration list. */
  static function captureTypedefs(declarations: AfterTypingDeclarations): Void {
    final stamps = declarations.stamps;
    final unwrapped = declarations.unwrapped;
    for (index => type in declarations.types) {
      switch type {
        case TTypeDecl(ref):
          final def = if (unwrapped != null) switch unwrapped[index] {
            case UDTypedef(resolved): resolved;
            default: ref.get();
          } else ref.get();
          final stamp = stamps == null ? null : stamps[index];
          if (stamp == null) {
            surfaces.set(fullName(def), captureTypedef(def));
          } else {
            visit(stamp, type, noMembers, () -> captureTypedef(def));
          }
        default:
      }
    }
  }

  static inline function keepField(field: ClassField): Void {
    if (!field.meta.has(':keep'))
      field.meta.add(':keep', [], field.pos);
  }

  static function collectInterfaceFieldNames(iface: ClassType,
      names: Map<String, Bool>, seen: Map<String, Bool>): Void {
    final key = fullName(iface);
    if (seen.exists(key))
      return;
    seen.set(key, true);
    final surface = forClass(iface);
    for (member in surface.declaredInstanceMembers) {
      names.set(member.name, true);
      switch member.kind {
        case FVar(read, write):
          if (read.match(AccCall))
            names.set('get_' + member.name, true);
          if (write.match(AccCall))
            names.set('set_' + member.name, true);
        case FMethod(_):
      }
    }
    for (parent in surface.declaredInterfaces)
      collectInterfaceFieldNames(parent.type.get(), names, seen);
  }

  /**
   * Tests whether a post-DCE class hierarchy still implements an interface.
   *
   * Why: application DCE is allowed to remove public Haxe methods that no
   * compiled code calls. A classic `.d.ts` must describe that compact runtime,
   * so retaining `implements SomeInterface` after one of its methods vanished
   * is both a TypeScript declaration error and a false promise to consumers.
   * The opt-in `genes.library` profile remains the way to retain a complete
   * externally callable surface.
   *
   * What: every instance member required by the interface and its parents must
   * still exist on the class or one of its emitted superclasses. Property
   * accessors count as runtime requirements when Haxe lowers the contract
   * through `get_`/`set_` methods.
   *
   * How: this runs after Haxe DCE, over compiler-owned `ClassType.fields`, and
   * compares Haxe declaration identities rather than target strings. It is a
   * conservative semantic gate: when completeness cannot be proven, classic
   * declarations omit only the interface clause; runtime metadata and compact
   * JavaScript remain unchanged.
   */
  public static function runtimeSatisfiesInterface(cl: ClassType,
      iface: ClassType): Bool {
    final required = new Map<String, Bool>();
    collectInterfaceFieldNames(iface, required, new Map());

    final available = new Map<String, Bool>();
    var current: Null<ClassType> = cl;
    while (current != null) {
      for (field in current.fields.get())
        available.set(field.name, true);
      current = switch current.superClass {
        case null: null;
        case parent: parent.t.get();
      };
    }

    for (name => _ in required)
      if (!available.exists(name))
        return false;
    return true;
  }

  /**
   * Retains the runtime methods required by a closed interface contract.
   *
   * Why: generated TS interfaces remain complete after DCE, so their concrete
   * implementations must still contain the matching runtime methods. Keeping
   * every public class field would defeat DCE and change classic JS output.
   *
   * What/How: only fields named by implemented interfaces (including inherited
   * interfaces) receive `@:keep`, on the class or superclass that owns them.
   * Private generated accessors may satisfy a public Haxe property and are
   * therefore retained for runtime, but they never enter `PublicSurface`.
   */
  static function retainInterfaceContract(cl: ClassType): Void {
    if (cl.isInterface || cl.interfaces.length == 0)
      return;

    final names = new Map<String, Bool>();
    final seen = new Map<String, Bool>();
    for (iface in cl.interfaces)
      collectInterfaceFieldNames(iface.t.get(), names, seen);

    var current: Null<ClassType> = cl;
    while (current != null) {
      for (field in current.fields.get()) {
        if (names.exists(field.name))
          keepField(field);
      }
      current = switch current.superClass {
        case null: null;
        case parent: parent.t.get();
      };
    }
  }

  /** Installs pre-DCE capture once per compiler invocation. */
  public static function install(): Void {
    if (installed)
      return;
    installed = true;
    surfaces = new Map();
    usedBuckets = false;
    comparison = null;
    pendingInterfaceRetain = [];
    // The class walk is shared with the other after-typing passes. The
    // second function runs after every class has a surface.
    AfterTypingPasses.add(PASS, captureAfterTyping, declarations -> {
      final types = declarations.types;
      final incrementalActive = declarations.stamps != null
        && IncrementalRequest.descriptor() != null;
      if (!incrementalActive)
        comparison = null;
      captureTypedefs(declarations);
      // Module requests skip kept classes outside the requested module and its
      // parents, so do not age out skipped buckets during a module request.
      if (incrementalActive && usedBuckets && ModuleRequest.target() == null)
        buckets().endRequest();
      LibraryProfile.retain(types);
      if (Context.defined('genes.ts')) {
        if (ModuleRequest.target() == null) {
          for (cl in pendingInterfaceRetain)
            retainInterfaceContract(cl);
        } else {
          final unwrapped = declarations.unwrapped;
          if (unwrapped != null && unwrapped.length == types.length) {
            for (decl in unwrapped)
              switch decl {
                case UDClass(cl): retainInterfaceContract(cl);
                default:
              }
          } else {
            for (type in types) {
              switch type {
                case TClassDecl(ref): retainInterfaceContract(ref.get());
                default:
              }
            }
          }
        }
      }
      pendingInterfaceRetain = [];
    });
  }

  /**
   * Installs the capture for JavaScript output without declarations.
   *
   * Only the HXX checker reads surfaces there, for the props interfaces of
   * components. So this captures interfaces alone, and it retains no member.
   */
  public static function installInterfaces(): Void {
    if (installed)
      return;
    installed = true;
    surfaces = new Map();
    AfterTypingPasses.add(PASS, current -> {
      if (current.type.isInterface)
        captureAfterTyping(current);
    });
  }

  /** Returns the captured class/interface surface, with a post-DCE fallback. */
  public static function forClass(cl: ClassType): PublicSurface {
    final key = fullName(cl);
    final found = surfaces.get(key);
    final check = comparison;
    if (check != null)
      check.compare(key, check.kept.get(key), found);
    if (found != null)
      return found;
    // Post-DCE fallback is strictly request-local and never written to keptBuckets.
    final fallback = captureClass(cl);
    surfaces.set(key, fallback);
    return fallback;
  }

  /** Returns the captured typedef surface, with a post-DCE fallback. */
  public static function forTypedef(def: DefType): PublicSurface {
    final key = fullName(def);
    final found = surfaces.get(key);
    final check = comparison;
    if (check != null)
      check.compare(key, check.kept.get(key), found);
    if (found != null)
      return found;
    // Post-DCE fallback is strictly request-local and never written to keptBuckets.
    final fallback = captureTypedef(def);
    surfaces.set(key, fallback);
    return fallback;
  }

  function validateConcreteTypes(concreteTypes: Array<Type>): Void {
    if (parameterValues.length != concreteTypes.length) {
      CompilerDiagnostic.fail('PublicSurface generic arity mismatch for $module.$name: expected '
        + parameterValues.length
        + ', received '
        + concreteTypes.length,
        pos);
    }
  }

  /** Returns declared instance members with owner generics substituted. */
  public function instanceMembersFor(concreteTypes: Array<Type>): Array<PublicMember> {
    validateConcreteTypes(concreteTypes);
    return [
      for (member in instanceValues)
        member.substitute(parameterValues, concreteTypes)
    ];
  }

  /** Returns declared static members with owner generics substituted. */
  public function staticMembersFor(concreteTypes: Array<Type>): Array<PublicMember> {
    validateConcreteTypes(concreteTypes);
    return [
      for (member in staticValues)
        member.substitute(parameterValues, concreteTypes)
    ];
  }

  /** Returns the public constructor with owner generics substituted. */
  public function constructorFor(concreteTypes: Array<Type>): Null<PublicMember> {
    validateConcreteTypes(concreteTypes);
    return
      constructorValue == null ? null : constructorValue.substitute(parameterValues,
        concreteTypes);
  }

  /** Returns the applied superclass with owner generics substituted. */
  public function superClassFor(concreteTypes: Array<Type>): Null<PublicTypeUse> {
    validateConcreteTypes(concreteTypes);
    return
      superClassValue == null ? null : superClassValue.substitute(parameterValues,
        concreteTypes);
  }

  /** Returns applied interfaces with owner generics substituted. */
  public function interfacesFor(concreteTypes: Array<Type>): Array<PublicTypeUse> {
    validateConcreteTypes(concreteTypes);
    return [
      for (parent in interfaceValues)
        parent.substitute(parameterValues, concreteTypes)
    ];
  }

  /** Returns the typedef body with owner generics substituted. */
  public function aliasTypeFor(concreteTypes: Array<Type>): Type {
    validateConcreteTypes(concreteTypes);
    if (aliasTypeValue == null) {
      return
        CompilerDiagnostic.fail('PublicSurface $module.$name is not a typedef',
          pos);
    }
    return aliasTypeValue.applyTypeParameters(parameterValues, concreteTypes);
  }
}
#end
