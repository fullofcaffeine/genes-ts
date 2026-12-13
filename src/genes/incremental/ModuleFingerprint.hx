package genes.incremental;

#if macro
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.Expr.MetadataEntry;
import haxe.macro.Printer;
import haxe.macro.Type;
import genes.util.TypeUtil;

/**
 * One already-unwrapped declaration from the generator's list, so callers that
 * already read each `Ref` once (`IncrementalShadow.inventory`) do not copy the
 * compiler record again inside `ModuleFingerprint.ofDeclarations`.
 */
enum UnwrappedDeclaration {
  UDClass(cls: ClassType);
  UDEnum(enm: EnumType);
  UDTypedef(def: DefType);
  UDAbstract(abs: AbstractType);
  UDOther;
}

/**
 * The fields of one class, read once (`ModuleFingerprint.classParts`), so
 * that the metadata comparison of `GenerationChangeSet` and the walk of
 * `AfterTypingPasses` share one copy.
 */
typedef ClassParts = {
  final fields: Array<ClassField>;
  final statics: Array<ClassField>;
  final constructor: Null<ClassField>;
}

/**
 * Builds the shallow fingerprint of one module: the facts that can change
 * the module's output although Haxe did not type the module again.
 *
 * Why: dead-code elimination is a whole-program step. When an edit in module
 * `A` starts to use `B.helper`, the field survives and `B`'s output changes,
 * but Haxe did not type `B` again, so its epochs are equal. The fingerprint
 * sees such a change.
 *
 * What, for each declaration of the module in the generator's list (after
 * dead-code elimination), in list order, except that the declarations that
 * are never printed come sorted at the end (see "Order" below):
 *
 * - the declaration key;
 * - a class: parent class and interface names, `extern`, `interface`, whether
 *   `__init__` exists, the constructor with its metadata, and for each kept
 *   field its name, its full kind (read access, write access, method kind;
 *   dead-code elimination changes the access kind of a property when it
 *   removes an accessor), whether it is public, its metadata, and the
 *   metadata of each overload signature;
 * - an enum: `extern`, the constructor names in order, each with its metadata;
 * - a typedef or abstract: the key;
 * - the metadata of the declaration;
 * - the field metadata of each anonymous structure that the declaration
 *   writes inline: in a typedef body, the type behind an abstract, or the
 *   type of a field, constructor, overload signature or enum constructor,
 *   and in the type arguments of a parent class or interface
 *   (`anonymousText`);
 * - the metadata of each type parameter and the same structure metadata
 *   for each structure in its constraints, where a class, field,
 *   constructor, overload signature, typedef, abstract, enum, enum
 *   constructor or field of an anonymous structure declares type
 *   parameters (`constraintText`). A type parameter that only a typed body
 *   declares, such as one of a local function, is not in a fingerprint; the
 *   replay checks it as a recorded answer (S3 of the review of genes-ts
 *   #246, genes-f8vc.9.27; see the end of this comment).
 *
 * Metadata always means every entry with its arguments (`metaText`): a
 * sorted set of `@name(arguments)` texts, printed without positions, with
 * duplicates collapsed. Only `EXCLUDED_META` is left out.
 *
 * Why metadata with arguments (review of #244, round 2, N1): a macro of
 * another module can add metadata to a declaration that Haxe does not type
 * again. Example: an expression macro called from `inc.Leaf2` adds
 * `@:ts.returnType("string | null")` to `inc.MetaTarget.value`; the
 * TypeScript return type follows it. An init macro that reads the program
 * after typing can do the same in every request. Field metadata is read by
 * the emitters under many names (`:ts.*`, `:genes.*`, `:native`, `:keep`,
 * `:expose` and others), so the fingerprint holds all of it rather than a
 * hand-kept list that can miss a reader.
 *
 * The caller adds the module directives and the module's part of the
 * `@:expose` list.
 *
 * A module of extern classes only gets `ofExtern`, a shorter text with the
 * same metadata.
 *
 * Every other declaration of every module that Haxe typed, such as a class
 * or enum that dead-code elimination removed, gets the same text through
 * `unlisted`, as one digest for each module (genes-f8vc.9.27). A printer
 * can read such a declaration without adding it as a member, for example
 * the `@:ts.type` of a removed class at a use site
 * (`TypeReferenceCollector`): limit M2a of the review of genes-ts #246. So
 * each piece of metadata that a printer can reach after dead-code
 * elimination, on a declaration, its fields, its constructors, its type
 * parameters or the structures of its declared types, is in some
 * fingerprint, whichever printer reads it. The walk of reachability can
 * also add a removed declaration to a module; `members` then holds its
 * text too.
 *
 * Metadata that a pass after typing reads before dead-code elimination,
 * and keeps, is compared there: `GenerationChangeSet.compareMetadata`
 * reads the text of `addDeclaration` for every declaration (M2b: the
 * `:value` metadata of the statics of an enum abstract, which dead-code
 * elimination removes, and from which `SignatureCache` keeps a literal
 * union).
 *
 * Not in the fingerprint: field types (except the metadata of their
 * anonymous structures), bodies and positions. They change only when Haxe
 * types the module again, and the epochs guard that. Whether a
 * field has a body is also left out: reading it copies the complete typed
 * body in the macro interpreter, and only a new typing changes it. A macro
 * can still change metadata that only a typed body holds (S3 of the review
 * of genes-ts #246). No fingerprint holds it; the replay checks it as
 * recorded answers instead (genes-f8vc.9.27, `genes.ts.SignatureCache
 * .localTypeParameters` and `localDeclaredType`): the type parameters of a
 * local function and the structures of the declared type of a local
 * variable or argument. Two body holders stay out: the metadata of a local
 * variable itself, and a structure that only the type of an expression
 * names (see "Body metadata" in `docs/INCREMENTAL_AFTER_TYPING.md`).
 *
 * Order (genes-zt9w): `of` keeps the list order of each declaration that
 * can be a member of the module's output (a class, an enum or a typedef
 * that is not extern). It sorts the declarations that can never be members
 * by their own text (`sortedText`) and puts them after the others: an
 * abstract, an extern class or an extern enum. `Generator.typesPerModule`
 * drops these, and the walk of reachability never adds one, so Genes never
 * prints them; their place in the list cannot change output.
 *
 * Why: Haxe 4.3.7 builds the generator's list with
 * `Finalization.sort_types`. It visits the modules by path, and before a
 * class it adds the parent class, the interfaces and the types that its
 * static initializers reach. So a declaration can move within its module's
 * part of the list when another module changes. Example from Caffeine: on
 * the first warm request after a cold build, the interface
 * `haxe.Constraints.IMap` came before the abstracts of its module instead
 * of after them. With every declaration in list order, `of` changed and
 * every module fell back to a full generation once, although no output
 * changed. Now the abstracts are sorted, and `IMap` is the only declaration
 * in list order, so the text is the same.
 *
 * The order of the other declarations can reach output in two ways:
 *
 * - `Module.addTypes` adds members in list order, and the emitters print
 *   them in that order. `members` holds that list in order too.
 * - `Module.addTypes` keeps only the first of two declarations with the
 *   same emitted name, for example two classes of one module with
 *   `@:native("X")`. Their lines in `members` are equal, so only this
 *   text shows which one is printed (review of genes-ts #262). After
 *   `@:native`, both texts start with the same name; they still differ
 *   because Haxe adds `@:realPath("<old name>")` when it applies
 *   `@:native`, and `metaText` holds it. So `:realPath` must never be in
 *   `EXCLUDED_META`.
 */
class ModuleFingerprint {
  /**
   * The metadata names that the fingerprint leaves out, each with the reason.
   * Each one changes between requests without a change of the module's
   * output on the TypeScript path, which is the only path of incremental
   * generation. `CleanRuleProbe` checks that no Genes source outside the
   * incremental owner reads one of them, except the readers that the
   * reason names.
   */
  public static final EXCLUDED_META: Map<String,
    String> = [':genes.generate' =>
    'the request stamp `(N, nonce, key)` of `Generator.use()` '
    + '(`onGenerate`); read only by `Generator.needsGen`, which the classic '
    + 'profile uses and the TypeScript profile does not, and by '
    + '`WarmFeatureGuard` (`moduleStampKey`, `hasValidGenerationStamp`) as a '
    +
    'cache-validity key for `__define_feature__` scans (never alters emitted output)',
    GenerationChangeSet.EPOCH_META => 'the declaration stamp of '
      + '`GenerationChangeSet`; the epochs compare it already, and '
      + '`WarmFeatureGuard.typeParamMaskCache` and `moduleStampKey` read the '
      +
      '`sameObject`-proven stamp through `GenerationChangeSet.provenDeclarationStamp`',
    GenerationChangeSet.SAME_OBJECT_META =>
      'a token that the same-object test ' +
      'adds and removes within one call',
    ':used' =>
    'a mark of dead-code elimination; it changes when other modules ' +
    'change, and only `WarmFeatureGuard.onGenerateTypes` removes stale ' +
    'marks on `KTypeParameter` classes before DCE (no emitter or planner reads it)',
    ':directlyUsed' =>
    'a mark of dead-code elimination; it changes when other ' +
    'modules change, and no Genes source reads it',
    ':maybeUsed' => 'a mark of dead-code elimination; it changes when other ' +
    'modules change, and no Genes source reads it'
  ];

  /**
   * The metadata names that `addDeclaration` also leaves out, each with the
   * reason. That text is read before the passes after typing run
   * (`GenerationChangeSet.compareMetadata`), so metadata that Genes itself
   * adds later in the same callback would look like a change in the next
   * request.
   *
   * `:keep` is one case of a general one: any metadata that is added after
   * that comparison and before Haxe saves the class state comes back,
   * restored, in the next request. Examples: an `onGenerate` macro, or
   * `-D analyzer-optimize`, which adds `@:pure(inferredPure)`. The module
   * then looks changed, and that request drops every kept record and
   * generates in full, once each time Haxe types the module. That is safe,
   * only slower. Only `:keep` is listed here, because Genes adds it in every
   * build; taking the baseline after generation instead is a follow-up.
   */
  public static final BEFORE_DCE_EXCLUDED_META: Map<String,
    String> = [':keep' =>
    '`PublicSurface` and `LibraryProfile` add it after the '
    + 'comparison in the first request, and it stays on a field that Haxe '
    + 'keeps. It only steers dead-code elimination, whose result the '
    + 'fingerprints after dead-code elimination (`of`, `members`) compare; '
    + 'no Genes pass derives a value from it'];

  /** True while `addDeclaration` reads a declaration (see `BEFORE_DCE_EXCLUDED_META`). */
  static var readingBeforeDce = false;

  /** Shared fallback printer for complex metadata argument expressions. */
  static final sharedPrinter = new Printer();

  /**
   * Returns the fingerprint text of one module's declarations: the text of
   * each declaration that can be a member, in list order, then the text of
   * each declaration that can never be one, in `sortedText` order, then the
   * module directives and the exposed names as the caller gives them.
   *
   * Example: `[IMap, Function]` and `[Function, IMap]` of
   * `haxe.Constraints` give one text, because the abstract `Function` is
   * never printed. `[OrderPairA, OrderPairB]` and `[OrderPairB, OrderPairA]`
   * give two texts, because the printed order differs (see "Order" in the
   * class comment).
   */
  public static function of(types: Array<Type>, directives: Array<String>,
      exposed: Array<String>): String {
    return ofDeclarations(unwrapTypes(types), directives, exposed);
  }

  /**
   * Same fingerprint text as `of`, using already-unwrapped declarations so
   * callers that already called `ref.get()` once do not copy compiler records
   * a second time.
   */
  public static function ofDeclarations(declarations: Array<UnwrappedDeclaration>,
    directives: Array<String>,
      exposed: Array<String>,
      ?classNamesByRef: Map<String, Null<String>>): String {
    final buffer = new StringBuf();
    final neverPrinted = [];
    for (decl in declarations) {
      switch decl {
        case UDClass(cls):
          if (cls.isExtern) {
            final text = new StringBuf();
            addClass(text, cls, null, null, classNamesByRef);
            text.add('\n');
            neverPrinted.push(text.toString());
          } else {
            addClass(buffer, cls, null, null, classNamesByRef);
            buffer.add('\n');
          }
        case UDEnum(enm):
          if (enm.isExtern) {
            final text = new StringBuf();
            addEnum(text, enm);
            text.add('\n');
            neverPrinted.push(text.toString());
          } else {
            addEnum(buffer, enm);
            buffer.add('\n');
          }
        case UDTypedef(def):
          addTypedef(buffer, def);
          buffer.add('\n');
        case UDAbstract(abs):
          final text = new StringBuf();
          addAbstract(text, abs);
          text.add('\n');
          neverPrinted.push(text.toString());
        case UDOther:
          buffer.add('other\n');
      }
    }
    if (neverPrinted.length > 0)
      buffer.add(sortedText(neverPrinted));
    buffer.add('directives ');
    buffer.add(directives.join('\x01'));
    buffer.add('\nexpose ');
    buffer.add(exposed.join(','));
    buffer.add('\n');
    return buffer.toString();
  }

  /**
   * Returns declaration texts joined in a canonical order: sorted as
   * strings. Each text names its declaration first and ends with a line
   * end, so the result does not depend on the order of Haxe's list.
   *
   * Use it only for declarations whose order cannot reach output: those
   * that are never printed (`of`), those in no generator list (`unlisted`),
   * and the classes of an extern-only module (`ofExtern`). Two equal texts
   * are the same declaration fact, so their order among themselves does
   * not matter.
   */
  static function sortedText(texts: Array<String>): String {
    if (texts.length == 0)
      return '';
    if (texts.length == 1)
      return texts[0];
    final sorted = texts.copy();
    sorted.sort(compareStrings);
    return sorted.join('');
  }

  /**
   * Builds a `ref.toString() -> baseTypeFullName` lookup from already-unwrapped
   * `ModuleType` declarations so `addClass` can resolve superclass/interface
   * names without calling `ref.get()`. Any colliding `ref.toString()` key is
   * mapped to `null` so `addClass` falls back to `ref.get()`.
   */
  public static function buildClassNamesByModuleTypes(types: Array<ModuleType>,
      unwrapped: Array<UnwrappedDeclaration>): Map<String, Null<String>> {
    final map = new Map<String, Null<String>>();
    for (index => decl in unwrapped) {
      switch [types[index], decl] {
        case [TClassDecl(ref), UDClass(cls)]:
          recordClassRefName(map, ref.toString(),
            TypeUtil.baseTypeFullName(cls));
        default:
      }
    }
    return map;
  }

  /**
   * Adds `ref.toString() -> baseTypeFullName` entries for already-unwrapped
   * `Type` declarations into `map`, marking colliding keys as `null`.
   */
  public static function addClassNamesByTypes(map: Map<String, Null<String>>,
      types: Array<Type>, unwrapped: Array<UnwrappedDeclaration>): Void {
    for (index => decl in unwrapped) {
      switch [types[index], decl] {
        case [TInst(ref, _), UDClass(cls)]:
          recordClassRefName(map, ref.toString(),
            TypeUtil.baseTypeFullName(cls));
        default:
      }
    }
  }

  /** Records one `ref.toString() -> fullName` entry, setting `null` on collision. */
  public static function recordClassRefName(map: Map<String, Null<String>>,
      refKey: String, fullName: String): Void {
    if (!map.exists(refKey))
      map.set(refKey, fullName);
    else if (map.get(refKey) != fullName)
      map.set(refKey, null);
  }

  static function classRefFullName(ref: Ref<ClassType>,
      classNamesByRef: Null<Map<String, Null<String>>>): String {
    if (classNamesByRef != null) {
      final known = classNamesByRef.get(ref.toString());
      if (known != null)
        return known;
    }
    return TypeUtil.baseTypeFullName(ref.get());
  }

  /** Adds the text of one class, as `of` describes it. */
  static function addClass(buffer: StringBuf, cls: ClassType,
      ?parts: ClassParts, ?precomputedMeta: Null<String>,
      ?classNamesByRef: Map<String, Null<String>>): Void {
    addClassImpl(buffer, cls, parts, precomputedMeta, classNamesByRef, false);
  }

  static function addClassImpl(buffer: StringBuf, cls: ClassType,
      parts: Null<ClassParts>, precomputedMeta: Null<String>,
      classNamesByRef: Null<Map<String, Null<String>>>,
      computeMask: Bool): Int {
    var mask = 0;
    buffer.add('class ');
    buffer.add(TypeUtil.baseTypeFullName(cls));
    final parent = cls.superClass;
    if (parent != null) {
      buffer.add(' extends ');
      buffer.add(classRefFullName(parent.t, classNamesByRef));
      // One walk over all type arguments, so the structure numbers
      // are unique within the list.
      if (parent.params.length > 0)
        addAnonymousParams(buffer, parent.params);
    }
    for (item in cls.interfaces) {
      buffer.add(' implements ');
      buffer.add(classRefFullName(item.t, classNamesByRef));
      if (item.params.length > 0)
        addAnonymousParams(buffer, item.params);
    }
    if (cls.isExtern)
      buffer.add(' extern');
    if (cls.isInterface)
      buffer.add(' interface');
    if (cls.init != null)
      buffer.add(' init');
    final read = parts != null ? parts : classParts(cls);
    final made = read.constructor;
    if (made != null) {
      buffer.add(' new');
      addMeta(buffer, made.meta);
      addConstraintText(buffer, made.params);
      addAnonymousText(buffer, made.type);
      if (computeMask) {
        if (made.params.length > 0)
          mask |= 1;
        for (ov in made.overloads.get())
          if (ov.params.length > 0) {
            mask |= 1 | 8;
            break;
          }
      }
    }
    if (precomputedMeta != null)
      buffer.add(precomputedMeta);
    else
      addMeta(buffer, cls.meta);
    addConstraintText(buffer, cls.params);
    for (field in read.fields) {
      final fm = addField(buffer, 'field', field);
      if (computeMask && fm != 0) {
        if ((fm & 1) != 0)
          mask |= 4;
        if ((fm & 2) != 0)
          mask |= 4 | 8;
      }
    }
    for (field in read.statics) {
      final fm = addField(buffer, 'static', field);
      if (computeMask && fm != 0) {
        if ((fm & 1) != 0)
          mask |= 2;
        if ((fm & 2) != 0)
          mask |= 2 | 8;
      }
    }
    return mask;
  }

  /**
   * Reads the instance fields, the static fields and the constructor of
   * `cls` once. Each `get()` copies the fields in the macro interpreter, so
   * a caller that needs them twice passes the result on.
   */
  public static function classParts(cls: ClassType): ClassParts {
    final constructor = cls.constructor;
    return {
      fields: cls.fields.get(),
      statics: cls.statics.get(),
      constructor: constructor == null ? null : constructor.get()
    };
  }

  /**
   * Adds the text of one enum, as `of` describes it.
   *
   * `enm.isExtern` is recorded only after dead-code elimination (`!readingBeforeDce`,
   * in `of` and `unlisted`): an after-typing macro registered to run after
   * Genes's passes can call `exclude()` after `GenerationChangeSet.compareMetadata`
   * already ran, and Haxe keeps `isExtern = true` in its server cache on the next
   * request. No after-typing pass derives kept values from `enm.isExtern`, so
   * excluding it from `addDeclaration` avoids a spurious session-key bump on the
   * following no-edit request while Rule 6 catches every early or late `exclude()`
   * before the walk (genes-rhz0).
   */
  static function addEnum(buffer: StringBuf, enm: EnumType,
      ?precomputedMeta: Null<String>): Int {
    var mask = 0;
    buffer.add('enum ');
    buffer.add(TypeUtil.baseTypeFullName(enm));
    if (!readingBeforeDce && enm.isExtern)
      buffer.add(' extern');
    if (precomputedMeta != null)
      buffer.add(precomputedMeta);
    else
      addMeta(buffer, enm.meta);
    addConstraintText(buffer, enm.params);
    for (name in enm.names) {
      final construct = enm.constructs.get(name);
      buffer.add('\n  constructor ');
      buffer.add(name);
      if (construct != null) {
        if (construct.params.length > 0)
          mask = 1;
        addMeta(buffer, construct.meta);
        addConstraintText(buffer, construct.params);
        addAnonymousText(buffer, construct.type);
      }
    }
    return mask;
  }

  /** Adds the text of one abstract, as `of` describes it. */
  static function addAbstract(buffer: StringBuf, abs: AbstractType,
      ?precomputedMeta: Null<String>): Void {
    buffer.add('abstract ');
    buffer.add(TypeUtil.baseTypeFullName(abs));
    if (precomputedMeta != null)
      buffer.add(precomputedMeta);
    else
      addMeta(buffer, abs.meta);
    addConstraintText(buffer, abs.params);
    addAnonymousText(buffer, abs.type);
  }

  /** Unwraps each named declaration in `types` once (`ref.get()`). */
  public static function unwrapTypes(types: Array<Type>): Array<UnwrappedDeclaration> {
    return [
      for (type in types)
        switch type {
          case TInst(ref, _):
            UDClass(ref.get());
          case TEnum(ref, _):
            UDEnum(ref.get());
          case TType(ref, _):
            UDTypedef(ref.get());
          case TAbstract(ref, _):
            UDAbstract(ref.get());
          default:
            UDOther;
        }
    ];
  }

  /** Unwraps each `ModuleType` in `types` once (`ref.get()`). */
  public static function unwrapModuleTypes(types: Array<ModuleType>): Array<UnwrappedDeclaration> {
    return [
      for (type in types)
        switch type {
          case TClassDecl(ref):
            UDClass(ref.get());
          case TEnumDecl(ref):
            UDEnum(ref.get());
          case TTypeDecl(ref):
            UDTypedef(ref.get());
          case TAbstract(ref):
            UDAbstract(ref.get());
        }
    ];
  }

  /**
   * Returns the fingerprint part for the declarations of one module that
   * are in no generator list, or an empty text when there is none: one line,
   * `unlisted <digest>`, where the digest is `Context.signature` of the
   * text that `of` gives each of these declarations, in `sortedText` order.
   * Their order reaches no output: none of them is a member, and the walk
   * adds a late member by the reference of another module, not by this
   * order.
   *
   * Why (genes-f8vc.9.27): a printer can read the metadata of a declaration
   * that dead-code elimination removed, without adding it as a member.
   * Example from the review of genes-ts #246 (M2a): the `@:ts.type` of a
   * removed class, which `TypeReferenceCollector` and `TypeEmitter` print
   * where a type names the class. A macro of another module can change that
   * metadata, and Haxe does not type the owning module again. Fixing each such reader would not end: any printer
   * can read any metadata. So the fingerprint holds every declaration that
   * Haxe typed. A declaration in a generator list gets the text of `of`; each
   * other declaration gets the same text here, with every field that it
   * still lists (a printer that walks the fields sees the same list). Rule 6
   * of `GenerationCache` then falls back when one of them changes.
   *
   * `types` is the complete declaration list of the module
   * (`TypedModuleInventory.allModules`), and `listed` says whether a
   * declaration is in the generator's list. The digest keeps the cache
   * small: removed declarations include large parts of the standard library.
   *
   * Not in this text: metadata that only a typed body holds (S3 of the
   * review of genes-ts #246). Reading it here would mean reading every
   * typed body in every request; the replay checks the body holders that
   * a module printed as recorded answers instead (genes-f8vc.9.27,
   * `genes.ts.SignatureCache.localTypeParameters` and `localDeclaredType`).
   */
  public static function unlisted(types: Array<Type>,
      listed: BaseType->Bool): String {
    return unlistedDeclarations(unwrapTypes(types), listed);
  }

  /**
   * Same fingerprint part as `unlisted`, using already-unwrapped declarations
   * so callers that already called `ref.get()` once do not copy compiler
   * records a second time.
   */
  public static function unlistedDeclarations(declarations: Array<UnwrappedDeclaration>,
    listed: BaseType->Bool,
      ?classNamesByRef: Map<String, Null<String>>): String {
    final texts = [];
    for (decl in declarations) {
      switch decl {
        case UDClass(cls):
          if (listed(cls))
            continue;
          final buffer = new StringBuf();
          addClass(buffer, cls, null, null, classNamesByRef);
          buffer.add('\n');
          texts.push(buffer.toString());
        case UDEnum(enm):
          if (listed(enm))
            continue;
          final buffer = new StringBuf();
          addEnum(buffer, enm);
          buffer.add('\n');
          texts.push(buffer.toString());
        case UDTypedef(def):
          if (listed(def))
            continue;
          final buffer = new StringBuf();
          addTypedef(buffer, def);
          buffer.add('\n');
          texts.push(buffer.toString());
        case UDAbstract(abs):
          if (listed(abs))
            continue;
          final buffer = new StringBuf();
          addAbstract(buffer, abs);
          buffer.add('\n');
          texts.push(buffer.toString());
        case UDOther:
      }
    }
    final text = sortedText(texts);
    return text.length == 0 ? '' : 'unlisted ' + Context.signature(text) + '\n';
  }

  /**
   * Adds the text that `of` gives one declaration, read from a
   * `ModuleType` (as Haxe gives it to `onAfterTyping`), and a line end.
   * The first line names the declaration; each field and enum constructor
   * has a line of its own that starts with two spaces, and no metadata
   * argument adds a line end.
   * `record` is the class record and `parts` its fields when the caller
   * already read them, so that the class is not copied twice.
   * `GenerationChangeSet.compareMetadata` builds the metadata text of each
   * module from it.
   */
  public static function addDeclaration(buffer: StringBuf, type: ModuleType,
      ?record: ClassType, ?parts: ClassParts): Void {
    switch type {
      case TClassDecl(ref):
        addClassDeclaration(buffer, record != null ? record : ref.get(), parts);
      case TEnumDecl(ref):
        addEnumDeclaration(buffer, ref.get());
      case TTypeDecl(ref):
        addTypedefDeclaration(buffer, ref.get());
      case TAbstract(ref):
        addAbstractDeclaration(buffer, ref.get());
    }
  }

  /** Pre-DCE declaration text for an already-unwrapped `ClassType`. */
  public static function addClassDeclaration(buffer: StringBuf,
      cls: ClassType, ?parts: ClassParts, ?precomputedMeta: Null<String>,
      ?classNamesByRef: Map<String, Null<String>>): Void {
    readingBeforeDce = true;
    try {
      addClassImpl(buffer, cls, parts, precomputedMeta, classNamesByRef, false);
    } catch (error:haxe.Exception) {
      readingBeforeDce = false;
      throw error;
    }
    readingBeforeDce = false;
    buffer.add('\n');
  }

  /**
   * Same pre-DCE text as `addClassDeclaration`, and returns the 4-bit member
   * type-parameter presence mask (`1` = ctor, `2` = statics, `4` = fields,
   * `8` = overloads) for `WarmFeatureGuard.clearTypeParamUsed`.
   */
  public static function addClassDeclarationWithMask(buffer: StringBuf,
      cls: ClassType, ?parts: ClassParts, ?precomputedMeta: Null<String>,
      ?classNamesByRef: Map<String, Null<String>>): Int {
    readingBeforeDce = true;
    final mask = try {
      addClassImpl(buffer, cls, parts, precomputedMeta, classNamesByRef, true);
    } catch (error:haxe.Exception) {
      readingBeforeDce = false;
      throw error;
    }
    readingBeforeDce = false;
    buffer.add('\n');
    return mask;
  }

  /** Pre-DCE declaration text for an already-unwrapped `EnumType`. */
  public static function addEnumDeclaration(buffer: StringBuf, enm: EnumType,
      ?precomputedMeta: Null<String>): Void {
    addEnumDeclarationWithMask(buffer, enm, precomputedMeta);
  }

  /**
   * Same pre-DCE text as `addEnumDeclaration`, and returns `1` when any enum
   * constructor declares type parameters, else `0`.
   */
  public static function addEnumDeclarationWithMask(buffer: StringBuf,
      enm: EnumType, ?precomputedMeta: Null<String>): Int {
    readingBeforeDce = true;
    final mask = try {
      addEnum(buffer, enm, precomputedMeta);
    } catch (error:haxe.Exception) {
      readingBeforeDce = false;
      throw error;
    }
    readingBeforeDce = false;
    buffer.add('\n');
    return mask;
  }

  /** Pre-DCE declaration text for an already-unwrapped `DefType`. */
  public static function addTypedefDeclaration(buffer: StringBuf,
      def: DefType, ?precomputedMeta: Null<String>): Void {
    addTypedefDeclarationWithMask(buffer, def, precomputedMeta);
  }

  /**
   * Same pre-DCE text as `addTypedefDeclaration`, and returns `1` when `def.type`
   * is an anonymous structure with any field declaring type parameters (or a
   * statics structure that `walkAnonymous` skips), else `0`.
   */
  public static function addTypedefDeclarationWithMask(buffer: StringBuf,
      def: DefType, ?precomputedMeta: Null<String>): Int {
    readingBeforeDce = true;
    final mask = try {
      addTypedef(buffer, def, precomputedMeta);
    } catch (error:haxe.Exception) {
      readingBeforeDce = false;
      throw error;
    }
    readingBeforeDce = false;
    buffer.add('\n');
    return mask;
  }

  /** Pre-DCE declaration text for an already-unwrapped `AbstractType`. */
  public static function addAbstractDeclaration(buffer: StringBuf,
      abs: AbstractType, ?precomputedMeta: Null<String>): Void {
    readingBeforeDce = true;
    try {
      addAbstract(buffer, abs, precomputedMeta);
    } catch (error:haxe.Exception) {
      readingBeforeDce = false;
      throw error;
    }
    readingBeforeDce = false;
    buffer.add('\n');
  }

  /** Adds the text of one typedef, as `of` describes it. */
  static function addTypedef(buffer: StringBuf, def: DefType,
      ?precomputedMeta: Null<String>): Int {
    buffer.add('typedef ');
    buffer.add(TypeUtil.baseTypeFullName(def));
    if (precomputedMeta != null)
      buffer.add(precomputedMeta);
    else
      addMeta(buffer, def.meta);
    addConstraintText(buffer, def.params);
    return switch def.type {
      case TAnonymous(ref):
        walkAnonymousRoot(ref, buffer);
      default:
        addAnonymousText(buffer, def.type);
        0;
    };
  }

  /**
   * Returns the final member list of one module after the walk of
   * reachability, as one text: one line for each member, in order. The
   * emitters print the members in this order. Two declarations with the
   * same emitted name give equal lines here; `of` keeps their list order
   * (see "Order" in the class comment).
   *
   * Why: the walk can add a declaration to a module because another module
   * refers to it (`Module.addTypes`), and the order of such additions is part
   * of the output. A typedef member also depends on the set of concrete type
   * names of the whole program. The fingerprint reads only the generator's
   * list, so a replay compares this text too, before any module is printed.
   *
   * What: the kind and full name of each member, the number of its type
   * arguments, and for a class each emitted field in order with its static
   * flag and whether it keeps a native getter or setter (dead-code
   * elimination can remove an accessor). Example line:
   * `class inc.Box 0 s:make i:item`.
   *
   * A member that is not in the generator's list (`listed` returns false)
   * also gets ` late` and the text that `of` gives a declaration: its
   * metadata, the metadata of its constructors and fields, its
   * type-parameter constraints and the metadata of its anonymous structures
   * (L6 of the review of genes-ts #245). Dead-code elimination removed such
   * a class or enum, so no fingerprint holds it, but a macro of another
   * module can still write metadata on it. Example: the walk adds
   * `enum inc.LateEnum { Item(data: {q: Int}); }` because a typedef field
   * names it, and an after-typing macro adds `@:ts.type("string")` to `q`.
   * Only this text shows that change; the check of
   * `IncrementalShadow.planReplay` then falls back. A listed member leaves
   * that part out, because its module's fingerprint holds it, and the cache
   * stays small.
   */
  public static function members(members: Array<genes.Module.Member>,
      listed: BaseType->Bool): String {
    final buffer = new StringBuf();
    for (member in members) {
      switch member {
        case MClass(type, params, fields):
          buffer.add('class '
            + TypeUtil.baseTypeFullName(type)
            + ' '
            + params.length);
          for (field in fields)
            buffer.add(' '
              + (field.isStatic ? 's' : 'i')
              + ':'
              + field.name
              + (field.getter ? '+get' : '')
              + (field.setter ? '+set' : ''));
          if (!listed(type)) {
            buffer.add(' late ');
            addClass(buffer, type);
          }
        case MEnum(type, params):
          buffer.add('enum '
            + TypeUtil.baseTypeFullName(type)
            + ' '
            + params.length);
          if (!listed(type)) {
            buffer.add(' late ');
            addEnum(buffer, type);
          }
        case MType(type, params):
          buffer.add('typedef '
            + TypeUtil.baseTypeFullName(type)
            + ' '
            + params.length);
          if (!listed(type)) {
            buffer.add(' late ');
            addTypedef(buffer, type);
          }
        case MMain(_):
          buffer.add('main');
      }
      buffer.add('\n');
    }
    return buffer.toString();
  }

  static function addField(buffer: StringBuf, label: String,
      field: ClassField): Int {
    var mask = field.params.length > 0 ? 1 : 0;
    buffer.add('\n  ');
    buffer.add(label);
    buffer.add(' ');
    buffer.add(field.name);
    buffer.add(' ');
    // Exact equivalent of `Std.string(field.kind)` without dynamic reflection.
    addFieldKind(buffer, field.kind);
    if (field.isPublic)
      buffer.add(' public');
    addMeta(buffer, field.meta);
    addConstraintText(buffer, field.params);
    addAnonymousText(buffer, field.type);
    switch field.kind {
      case FMethod(_):
        for (signature in field.overloads.get()) {
          if (signature.params.length > 0)
            mask |= 2;
          buffer.add(' overload');
          addMeta(buffer, signature.meta);
          addConstraintText(buffer, signature.params);
          addAnonymousText(buffer, signature.type);
        }
      case FVar(_, _):
    }
    return mask;
  }

  static function addFieldKind(buffer: StringBuf, kind: FieldKind): Void {
    switch kind {
      case FVar(read, write):
        buffer.add('FVar(');
        addVarAccess(buffer, read);
        buffer.add(',');
        addVarAccess(buffer, write);
        buffer.add(')');
      case FMethod(MethNormal):
        buffer.add('FMethod(MethNormal)');
      case FMethod(MethInline):
        buffer.add('FMethod(MethInline)');
      case FMethod(MethDynamic):
        buffer.add('FMethod(MethDynamic)');
      case FMethod(MethMacro):
        buffer.add('FMethod(MethMacro)');
    }
  }

  static function addVarAccess(buffer: StringBuf, access: VarAccess): Void {
    switch access {
      case AccNormal:
        buffer.add('AccNormal');
      case AccNo:
        buffer.add('AccNo');
      case AccNever:
        buffer.add('AccNever');
      case AccResolve:
        buffer.add('AccResolve');
      case AccCall:
        buffer.add('AccCall');
      case AccInline:
        buffer.add('AccInline');
      case AccRequire(r, msg):
        buffer.add('AccRequire(');
        buffer.add(r);
        buffer.add(',');
        buffer.add(msg == null ? 'null' : msg);
        buffer.add(')');
      case AccCtor:
        buffer.add('AccCtor');
    }
  }

  /**
   * Returns the metadata of each type parameter in `params` and the field
   * metadata of each anonymous structure in their constraints, as one text,
   * or an empty text when there is no such metadata.
   *
   * Why (L5 of the review of genes-ts #245): the TypeScript output prints a
   * constraint, for example `pick<T extends {v: number}>`. A macro of
   * another module can add `@:ts.type("string")` to `v`, and the printed
   * constraint follows it. Haxe does not type the owning module again, and
   * `anonymousText` does not enter constraints.
   *
   * The same holds for metadata on the type parameter itself (M1 of the
   * review of genes-ts #246): `TypeEmitter.emitType` prints the
   * `@:ts.type` of `T`'s own class wherever `T` is used, so a macro that
   * adds `@:ts.type("string")` to `T` of `tag<T>` changes `tag<T>` into
   * `tag<string>`.
   *
   * What: for a parameter `T` with metadata, ` <T` and its `metaText`; then
   * for constraint number `n` of `T` whose `anonymousText` is not empty,
   * ` <T.n` and that text. Example: ` <T @:ts.type("string")` or
   * ` <T.0 0.v @:ts.type("string")`.
   *
   * The constraints are read here, where a declaration or a structure
   * field lists its type parameters, never from a use of a type parameter
   * inside the walk of `anonymousText`. So a
   * constraint that names its own parameter (`T: Ordered<T>` or
   * `T: {r: Int, ?next: T}`) cannot make the walk go round: the walk meets
   * `T` again as a type without arguments and stops there.
   */
  public static function constraintText(params: Array<TypeParameter>): String {
    if (params.length == 0)
      return '';
    final buffer = new StringBuf();
    addConstraintText(buffer, params);
    return buffer.toString();
  }

  static function addConstraintText(buffer: StringBuf,
      params: Array<TypeParameter>): Void {
    if (params.length == 0)
      return;
    for (param in params)
      switch param.t {
        case TInst(ref, _):
          final declaration = ref.get();
          final own = metaText(declaration.meta);
          if (own.length > 0) {
            buffer.add(' <');
            buffer.add(param.name);
            buffer.add(own);
          }
          switch declaration.kind {
            case KTypeParameter(constraints):
              for (index in 0...constraints.length) {
                final text = anonymousText(constraints[index]);
                if (text.length > 0) {
                  buffer.add(' <');
                  buffer.add(param.name);
                  buffer.add('.');
                  buffer.add(index);
                  buffer.add(text);
                }
              }
            default:
          }
        default:
      }
  }

  /**
   * Returns the field metadata of each anonymous structure that `type`
   * writes inline, as one text, or an empty text when no such field has
   * metadata.
   *
   * Why (L2 of the round-3 review of #244): an anonymous structure belongs to
   * the declaration whose type writes it, not to a module of its own. A
   * macro of another module can add metadata to one of its fields, for
   * example `@:ts.type("string")` on the field `x` of
   * `typedef ChainB = {final x: Int;}`, and the printed type follows it.
   * Haxe does not type the owning module again, so only the fingerprint of
   * that module can show the change. The same holds for a structure in the
   * type of a class field: a variable type, an argument, a result, or a type
   * argument such as `Array<{w: Int}>`.
   *
   * What: the walk numbers each structure that it meets, from 0. For each
   * field of a structure (sorted by name) that has metadata, it adds
   * ` <number>.<name>` and the field's `metaText`. Example:
   * ` 0.x @:ts.type("string")`. The number makes metadata that moves from
   * one structure to another change the text. A field can also declare
   * type parameters of its own, as in `{function pick<T>(item: T): T;}`
   * (M3 of the cross-model review of genes-ts #246). TypeScript prints
   * them, with their metadata and constraints, so the walk adds
   * ` <number>.<name>` and the field's `constraintText` too. Example:
   * ` 0.pick <T @:ts.type("string")`.
   *
   * The walk enters the fields of a structure, the type arguments of named
   * types, the arguments and result of functions, bound monomorphs and lazy
   * types. It does not enter the body of a named type: that body belongs to
   * the module of its declaration, whose own fingerprint holds it (rule 6
   * falls back for every module when one of them changes). For the same
   * reason it skips the structure that holds the statics of a class, enum or
   * abstract. It does not enter the constraints of a type parameter from a
   * use of that parameter either: `constraintText` reads them where they
   * are declared, which for a structure field is this walk.
   */
  public static function anonymousText(type: Null<Type>): String {
    if (!hasAnyAnonymous(type))
      return '';
    final buffer = new StringBuf();
    walkAnonymous(type, buffer, 0);
    return buffer.toString();
  }

  static function hasAnyAnonymous(type: Null<Type>): Bool {
    if (type == null)
      return false;
    return switch type {
      case TAnonymous(_): true;
      case TInst(_, params) | TEnum(_, params) | TType(_, params) |
        TAbstract(_, params):
        for (param in params)
          if (hasAnyAnonymous(param))
            return true;
        false;
      case TFun(args, result):
        for (arg in args)
          if (hasAnyAnonymous(arg.t))
            return true;
        hasAnyAnonymous(result);
      case TDynamic(inner):
        hasAnyAnonymous(inner);
      case TMono(ref):
        hasAnyAnonymous(ref.get());
      case TLazy(get):
        hasAnyAnonymous(get());
    };
  }

  static inline function addAnonymousText(buffer: StringBuf,
      type: Null<Type>): Void {
    if (type != null)
      walkAnonymous(type, buffer, 0);
  }

  static function addAnonymousParams(buffer: StringBuf,
      params: Array<Type>): Void {
    var count = 0;
    for (param in params)
      count = walkAnonymous(param, buffer, count);
  }

  static function walkAnonymousRoot(ref: Ref<AnonType>,
      buffer: StringBuf): Int {
    final anon = ref.get();
    switch anon.status {
      case AClassStatics(_) | AEnumStatics(_) | AAbstractStatics(_):
        // Conservatively report `1` because `walkAnonymous` skips statics
        // structures while `WarmFeatureGuard.clearTypedef` inspects them.
        return 1;
      default:
    }
    var mask = 0;
    var count = 1;
    final fields = if (anon.fields.length <= 1) anon.fields else {
      final copy = anon.fields.copy();
      copy.sort(compareClassFields);
      copy;
    };
    for (field in fields) {
      if (field.params.length > 0)
        mask = 1;
      final meta = metaText(field.meta);
      if (meta.length > 0) {
        buffer.add(' 0.');
        buffer.add(field.name);
        buffer.add(meta);
      }
      final declared = constraintText(field.params);
      if (declared.length > 0) {
        buffer.add(' 0.');
        buffer.add(field.name);
        buffer.add(declared);
      }
      count = walkAnonymous(field.type, buffer, count);
    }
    return mask;
  }

  static function walkAnonymous(type: Null<Type>, buffer: StringBuf,
      count: Int): Int {
    if (type == null)
      return count;
    switch type {
      case TAnonymous(ref):
        final anon = ref.get();
        switch anon.status {
          case AClassStatics(_) | AEnumStatics(_) | AAbstractStatics(_):
            return count;
          default:
        }
        final index = count;
        count++;
        final fields = if (anon.fields.length <= 1) anon.fields else {
          final copy = anon.fields.copy();
          copy.sort(compareClassFields);
          copy;
        };
        for (field in fields) {
          final meta = metaText(field.meta);
          if (meta.length > 0) {
            buffer.add(' ');
            buffer.add(index);
            buffer.add('.');
            buffer.add(field.name);
            buffer.add(meta);
          }
          final declared = constraintText(field.params);
          if (declared.length > 0) {
            buffer.add(' ');
            buffer.add(index);
            buffer.add('.');
            buffer.add(field.name);
            buffer.add(declared);
          }
          count = walkAnonymous(field.type, buffer, count);
        }
        return count;
      case TInst(_, params) | TEnum(_, params) | TType(_, params) |
        TAbstract(_, params):
        for (param in params)
          count = walkAnonymous(param, buffer, count);
        return count;
      case TFun(args, result):
        for (arg in args)
          count = walkAnonymous(arg.t, buffer, count);
        return walkAnonymous(result, buffer, count);
      case TDynamic(inner):
        return walkAnonymous(inner, buffer, count);
      case TMono(ref):
        return walkAnonymous(ref.get(), buffer, count);
      case TLazy(get):
        return walkAnonymous(get(), buffer, count);
    }
  }

  /**
   * Returns true when `type` writes at least one anonymous structure, so
   * that a macro can give one of its fields metadata. It reads no
   * declaration and no structure, so it is cheap enough for every local
   * variable of a typed body.
   *
   * Why: `genes.ts.SignatureCache` keeps the declared type of a local
   * variable or argument only when it holds a structure (genes-f8vc.9.27).
   * An empty `anonymousText` is not enough: a structure without metadata
   * gives an empty text, and a macro can add metadata to it later.
   *
   * Example: `Null<{bv: Int}>` gives true; `Array<Int>` and a type parameter
   * `L` give false (the metadata of `L` is in the `constraintText` of the
   * local function that declares it). A structure that holds the statics of
   * a class also gives true, although `anonymousText` skips it; that only
   * keeps one more type.
   */
  public static function holdsStructure(type: Null<Type>): Bool {
    function walk(type: Null<Type>, depth: Int): Bool {
      if (type == null || depth > 64)
        return false;
      return switch type {
        case TAnonymous(_):
          true;
        case TInst(_, params) | TEnum(_, params) | TType(_, params) |
          TAbstract(_, params):
          Lambda.exists(params, param -> walk(param, depth + 1));
        case TFun(args, result): Lambda.exists(args,
            arg -> walk(arg.t, depth + 1)) || walk(result, depth + 1);
        case TDynamic(inner):
          walk(inner, depth + 1);
        case TMono(ref):
          walk(ref.get(), depth + 1);
        case TLazy(get):
          walk(get(), depth + 1);
      }
    }
    return walk(type, 0);
  }

  /**
   * Returns the fingerprint of a module whose declarations are all extern
   * classes: the key and the metadata of each class, then the metadata of
   * its constructor, fields, statics and overload signatures, and the
   * anonymous structures of their types (`anonymousText`).
   *
   * Why: such a module gets no output file, but other modules print what its
   * metadata says, and a macro of another module can change that without
   * typing it again. Class example: `@:jsRequire`, `@:native`. Field example
   * (L1 of the round-3 review of #244): an after-typing macro adds
   * `@:native("parseFloat")` to `inc.ExtApi.parseInt`, and the module that
   * calls it must print `globalThis.parseFloat`.
   *
   * What it leaves out, unlike `of`: the kind and access of each field, and
   * the metadata and constraints of the type parameters that the class and
   * its fields declare. Dead-code elimination keeps every extern
   * class whole, except `Math` and `Array` on JavaScript (`keep_whole_class`
   * in Haxe's `dce.ml`). In those two it removes the fields that nothing
   * uses, but it changes the kind of no field that it keeps: neither class
   * has a property with an accessor method. An extern class gets no output
   * file, and no Genes printer of another module was found that prints the
   * constraint or the metadata of a type parameter that an extern
   * declaration declares. (A type parameter of a structure field in the
   * type of an extern field is in `anonymousText`, so it is in.)
   * A field without metadata and without metadata in a structure of its
   * type adds nothing. The field part of a
   * class is stored as a digest (`Context.signature`), so the large `js.*`
   * externs add about 40 characters each to the cache, not their full
   * metadata text. Example line:
   * `extern inc.ExtApi @:native("globalThis") fields 0f3c...`.
   *
   * The caller passes the classes that it read to find that the module holds
   * extern classes only, so each class is read once. The lines are in
   * `sortedText` order, so the order of the classes does not change the
   * text (genes-zt9w): an extern class is never printed.
   *
   * Cost: Haxe copies every field of every extern class into the macro
   * interpreter to give this text. On the shadow fixture (318 extern-only
   * `js.*` modules) that is most of the added time. A lazy form that reads
   * only the externs that other modules use would need a complete list of
   * the extern classes that each module's typed expressions and types name.
   * No Genes walk gives that list today (a field read through a value of an
   * extern type adds no dependency edge), and a missed extern would be a
   * stale replay, so every extern-only module is read.
   */
  public static function ofExtern(classes: Array<ClassType>): String {
    final texts = [];
    for (cls in classes) {
      final buffer = new StringBuf();
      buffer.add('extern ');
      buffer.add(TypeUtil.baseTypeFullName(cls));
      addMeta(buffer, cls.meta);
      final fields = new StringBuf();
      final constructor = cls.constructor;
      if (constructor != null)
        addExternField(fields, 'new', constructor.get());
      for (field in cls.fields.get())
        addExternField(fields, 'i', field);
      for (field in cls.statics.get())
        addExternField(fields, 's', field);
      final text = fields.toString();
      if (text.length > 0) {
        buffer.add(' fields ');
        buffer.add(Context.signature(text));
      }
      buffer.add('\n');
      texts.push(buffer.toString());
    }
    return sortedText(texts);
  }

  /**
   * Adds ` <label>:<name>` with the metadata and structures of one extern
   * field, then ` <n>` with those of its overload signature number `n`. A
   * part without metadata adds nothing, so that the large `js.*` externs
   * add little text.
   */
  static function addExternField(buffer: StringBuf, label: String,
      field: ClassField): Void {
    final ownMeta = metaText(field.meta);
    final ownAnon = anonymousText(field.type);
    final overloadList = switch field.kind {
      case FMethod(_): field.overloads.get();
      case FVar(_, _): null;
    };
    if (overloadList == null || overloadList.length == 0) {
      if (ownMeta.length == 0 && ownAnon.length == 0)
        return;
      buffer.add(' ');
      buffer.add(label);
      buffer.add(':');
      buffer.add(field.name);
      buffer.add(ownMeta);
      buffer.add(ownAnon);
      return;
    }
    var inner: Null<StringBuf> = null;
    var index = 0;
    for (signature in overloadList) {
      final sigMeta = metaText(signature.meta);
      final sigAnon = anonymousText(signature.type);
      if (sigMeta.length > 0 || sigAnon.length > 0) {
        if (inner == null)
          inner = new StringBuf();
        inner.add(' ');
        inner.add(index);
        inner.add(sigMeta);
        inner.add(sigAnon);
      }
      index++;
    }
    if (ownMeta.length > 0 || ownAnon.length > 0 || inner != null) {
      buffer.add(' ');
      buffer.add(label);
      buffer.add(':');
      buffer.add(field.name);
      buffer.add(ownMeta);
      buffer.add(ownAnon);
      if (inner != null)
        buffer.add(inner.toString());
    }
  }

  static function addMeta(buffer: StringBuf, meta: MetaAccess,
      beforeDce = false): Void {
    final all = meta.get();
    if (all.length == 0)
      return;
    final skipBeforeDce = beforeDce || readingBeforeDce;
    var first: Null<String> = null;
    var list: Null<Array<String>> = null;
    for (entry in all) {
      if (EXCLUDED_META.exists(entry.name)
        || (skipBeforeDce && BEFORE_DCE_EXCLUDED_META.exists(entry.name)))
        continue;
      final text = metaEntryText(entry);
      if (first == null) {
        first = text;
      } else if (list == null) {
        if (text != first)
          list = [first, text];
      } else {
        list.push(text);
      }
    }
    if (first == null)
      return;
    if (list == null) {
      buffer.add(' ');
      buffer.add(first);
      return;
    }
    list.sort(compareStrings);
    var prev: Null<String> = null;
    for (text in list)
      if (text != prev) {
        buffer.add(' ');
        buffer.add(text);
        prev = text;
      }
  }

  /**
   * Returns the metadata of one declaration, field or enum constructor as
   * one text: ` @name(arguments)` for each entry that `EXCLUDED_META` does
   * not name, sorted, with duplicates collapsed. Empty without such entries.
   *
   * The arguments are printed by `ExprTools.toString`, which prints no
   * position. The set form keeps the text stable when Haxe adds an entry
   * twice or in another order between requests (for example `@:keep`).
   * When `beforeDce` is true (or while `addDeclaration` runs), entries in
   * `BEFORE_DCE_EXCLUDED_META` (currently `:keep`) are also omitted so
   * pre-DCE comparisons ignore `@:keep` added after the first `onAfterTyping`.
   * Example: ` @:keep @:ts.returnType("string | null")`.
   */
  public static function metaText(meta: MetaAccess, beforeDce = false): String {
    final all = meta.get();
    if (all.length == 0)
      return '';
    final skipBeforeDce = beforeDce || readingBeforeDce;
    var first: Null<String> = null;
    var list: Null<Array<String>> = null;
    for (entry in all) {
      if (EXCLUDED_META.exists(entry.name)
        || (skipBeforeDce && BEFORE_DCE_EXCLUDED_META.exists(entry.name)))
        continue;
      final text = metaEntryText(entry);
      if (first == null) {
        first = text;
      } else if (list == null) {
        if (text != first)
          list = [first, text];
      } else {
        list.push(text);
      }
    }
    if (first == null)
      return '';
    if (list == null)
      return ' ' + first;
    list.sort(compareStrings);
    final buffer = new StringBuf();
    var prev: Null<String> = null;
    for (text in list)
      if (text != prev) {
        buffer.add(' ');
        buffer.add(text);
        prev = text;
      }
    return buffer.toString();
  }

  /**
   * Computes both `metaText(meta, false)` (full, with `:keep` and raw newlines,
   * as `WalkTarget.*InputsText` prints) and the pre-DCE declaration metadata
   * text (omitting `BEFORE_DCE_EXCLUDED_META` and escaping `\n` as `\\n`, as
   * `add*Declaration` prints) from a single `meta.get()` read.
   *
   * Used by `ModuleRequest.afterSave` so `WalkTarget.*InputsText` and
   * `ModuleFingerprint.add*Declaration` share one OCaml metadata copy per
   * declaration.
   */
  public static function metaTextPair(meta: MetaAccess): {
    full: String,
    beforeDce: String
  } {
    final all = meta.get();
    if (all.length == 0)
      return {full: '', beforeDce: ''};
    var hasDiff = false;
    for (entry in all) {
      if (BEFORE_DCE_EXCLUDED_META.exists(entry.name)) {
        hasDiff = true;
        break;
      }
    }
    if (!hasDiff) {
      var first: Null<String> = null;
      var list: Null<Array<String>> = null;
      var hasNewline = false;
      for (entry in all) {
        if (EXCLUDED_META.exists(entry.name))
          continue;
        final text = metaEntryTextWithEscape(entry, false);
        if (text.indexOf('\n') >= 0)
          hasNewline = true;
        if (first == null) {
          first = text;
        } else if (list == null) {
          if (text != first)
            list = [first, text];
        } else {
          list.push(text);
        }
      }
      if (first == null)
        return {full: '', beforeDce: ''};
      if (!hasNewline) {
        final single = formatMetaList(first, list);
        return {full: single, beforeDce: single};
      }
      final full = formatMetaList(first, list);
      final beforeDce = formatMetaFromEntries(all, true, true);
      return {full: full, beforeDce: beforeDce};
    }
    var fullFirst: Null<String> = null;
    var fullList: Null<Array<String>> = null;
    var beforeFirst: Null<String> = null;
    var beforeList: Null<Array<String>> = null;
    for (entry in all) {
      if (EXCLUDED_META.exists(entry.name))
        continue;
      final fullText = metaEntryTextWithEscape(entry, false);
      if (fullFirst == null) {
        fullFirst = fullText;
      } else if (fullList == null) {
        if (fullText != fullFirst)
          fullList = [fullFirst, fullText];
      } else {
        fullList.push(fullText);
      }
      if (BEFORE_DCE_EXCLUDED_META.exists(entry.name))
        continue;
      final beforeText = fullText.indexOf('\n') >= 0 ? StringTools.replace(fullText,
        '\n', '\\n') : fullText;
      if (beforeFirst == null) {
        beforeFirst = beforeText;
      } else if (beforeList == null) {
        if (beforeText != beforeFirst)
          beforeList = [beforeFirst, beforeText];
      } else {
        beforeList.push(beforeText);
      }
    }
    return {
      full: fullFirst == null ? '' : formatMetaList(fullFirst, fullList),
      beforeDce: beforeFirst == null ? '' : formatMetaList(beforeFirst,
        beforeList)
    };
  }

  /**
   * Formats pre-DCE declaration metadata text (omitting
   * `BEFORE_DCE_EXCLUDED_META` and escaping `\n` as `\\n`, matching
   * `add*Declaration`) from an already-read `MetadataEntry` array.
   */
  public static function beforeDceMetaText(all: Array<MetadataEntry>): String {
    return all.length == 0 ? '' : formatMetaFromEntries(all, true, true);
  }

  static function formatMetaFromEntries(all: Array<MetadataEntry>,
      skipBeforeDce: Bool, escapeNewlines: Bool): String {
    var first: Null<String> = null;
    var list: Null<Array<String>> = null;
    for (entry in all) {
      if (EXCLUDED_META.exists(entry.name)
        || (skipBeforeDce && BEFORE_DCE_EXCLUDED_META.exists(entry.name)))
        continue;
      final text = metaEntryTextWithEscape(entry, escapeNewlines);
      if (first == null) {
        first = text;
      } else if (list == null) {
        if (text != first)
          list = [first, text];
      } else {
        list.push(text);
      }
    }
    if (first == null)
      return '';
    return formatMetaList(first, list);
  }

  static function formatMetaList(first: String,
      list: Null<Array<String>>): String {
    if (list == null)
      return ' ' + first;
    list.sort(compareStrings);
    final buffer = new StringBuf();
    var prev: Null<String> = null;
    for (text in list)
      if (text != prev) {
        buffer.add(' ');
        buffer.add(text);
        prev = text;
      }
    return buffer.toString();
  }

  static function metaEntryText(entry: MetadataEntry): String {
    return metaEntryTextWithEscape(entry, readingBeforeDce);
  }

  static function metaEntryTextWithEscape(entry: MetadataEntry,
      escapeNewlines: Bool): String {
    final params = entry.params;
    if (params == null || params.length == 0)
      return '@' + entry.name;
    final text = if (params.length == 1) '@'
      + entry.name
      + '('
      + fastPrintExpr(params[0])
      + ')' else {
      final buf = new StringBuf();
      buf.add('@');
      buf.add(entry.name);
      buf.add('(');
      for (i in 0...params.length) {
        if (i > 0)
          buf.add(', ');
        buf.add(fastPrintExpr(params[i]));
      }
      buf.add(')');
      buf.toString();
    };
    // `GenerationChangeSet.compareMetadata` compares the text line by line,
    // so an argument that prints on several lines must stay on one.
    return escapeNewlines
      && text.indexOf('\n') >= 0 ? StringTools.replace(text, '\n',
        '\\n') : text;
  }

  /**
   * Exact fast-path equivalent of `ExprTools.toString(expr)` for the common
   * metadata argument shapes (`@:build(a.b.c())`, `@:native("...")`,
   * `@:value(cast "...")`, identifiers, numbers, dotted paths), falling back
   * to a shared `haxe.macro.Printer` for arbitrary expressions.
   */
  static function fastPrintExpr(expr: Null<Expr>): String {
    if (expr == null)
      return '#NULL';
    final simple = tryFastSimpleExpr(expr);
    if (simple != null)
      return simple;
    return switch expr.expr {
      case ECall(target, args) if (args.length == 0):
        final path = tryFastDottedExpr(target);
        path != null ? path + '()' : sharedPrinter.printExpr(expr);
      case ECast(inner, null):
        final printed = tryFastSimpleExpr(inner);
        printed != null ? 'cast ' + printed : sharedPrinter.printExpr(expr);
      default:
        sharedPrinter.printExpr(expr);
    };
  }

  static function tryFastSimpleExpr(expr: Null<Expr>): Null<String> {
    if (expr == null)
      return '#NULL';
    return switch expr.expr {
      case EConst(CIdent(s)): s;
      case EConst(CInt(s, null)) | EConst(CFloat(s, null)): s;
      case EConst(CInt(s, suffix)) | EConst(CFloat(s, suffix)): s + suffix;
      case EConst(CString(s, kind)):
        if (isPlainPrintableString(s)) kind == SingleQuotes ? "'"
          + s
          + "'" : '"'
          + s
          + '"' else null;
      case EField(_, _, _):
        tryFastDottedExpr(expr);
      default:
        null;
    };
  }

  static function tryFastDottedExpr(expr: Null<Expr>): Null<String> {
    if (expr == null)
      return null;
    return switch expr.expr {
      case EConst(CIdent(s)): s;
      case EField(base, name, kind):
        final prefix = tryFastDottedExpr(base);
        prefix == null ? null : (kind == Safe ? prefix + '?.' + name : prefix
          + '.'
          + name);
      default:
        null;
    };
  }

  static inline function isPlainPrintableString(s: String): Bool {
    return s.indexOf('\\') < 0 && s.indexOf('"') < 0 && s.indexOf("'") < 0
      && s.indexOf('\n') < 0 && s.indexOf('\r') < 0 && s.indexOf('\t') < 0
      && s.indexOf('\x00') < 0;
  }

  static function compareStrings(left: String, right: String): Int {
    return left < right ? -1 : left > right ? 1 : 0;
  }

  static function compareClassFields(left: ClassField, right: ClassField): Int {
    return left.name < right.name ? -1 : left.name > right.name ? 1 : 0;
  }
}
#end
