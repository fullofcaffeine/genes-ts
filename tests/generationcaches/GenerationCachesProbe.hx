package tests.generationcaches;

#if macro
import genes.ExplicitTypeArguments.ExplicitTypeArgumentDeclarations;
import genes.JsonTypeSupport;
import genes.JsonTypeSupport.JsonTypeDefinitionAnswers;
import genes.TypedModuleInventory;
import genes.util.TypeUtil;
import haxe.macro.Context;
import haxe.macro.Type;
#end

/**
 * Checks two answers that Genes keeps for one generation against the
 * computation that they replace.
 *
 * Why at macro time: both owners exist only in the macro interpreter, and a
 * wrong kept answer shows in generated code only for unusual programs. This
 * probe compares the kept answers directly, on the declarations as they are
 * after Haxe's filter step, where generation reads them.
 *
 * What it checks:
 *
 * - `TypeUtil.baseTypeName`: for every declaration of this test program, the
 *   answer after `TypeUtil.startGenerationNames()` (first call and call from
 *   the kept answers) equals the answer of the search without kept answers,
 *   and each kept answer is stored under its module path and its name.
 * - `ExplicitTypeArgumentDeclarations`: `NativeTwins` declares two extern
 *   classes that Haxe renames to one name, and two whose native names differ
 *   only in the package. After the rename each pair has one module and one
 *   name. Each class must still get its own annotated fields, in both read
 *   orders, and from the catalog itself (not from the fallback that reads
 *   the field list again). A type parameter gets no catalog answer.
 * - `JsonTypeDefinitionAnswers`: answers that one generation shares between
 *   modules must equal new searches. The check uses the typedefs of
 *   `JsonCycle`, which name each other, and asks for them in both orders
 *   with one shared set of answers. In the order inner, then outer, a set
 *   that also kept an incomplete "no" gives the wrong answer for the outer
 *   typedef. `JsonBeside` checks the other error: a "yes" for a typedef that
 *   the search only saw on its way. The check also asks for every declaration
 *   of the test program, in both orders.
 * - The same answers, for types that refer to each other. One search that
 *   finds nothing must keep "no" for every type of `LinkedTypes`. If it keeps
 *   only the first answer, later searches follow every path through such types
 *   again, and with 20 types of four fields each the compiler does not finish.
 *   A chain of 1,500 typedefs must not need a deep stack, and each typedef on
 *   the way to a helper must keep "yes".
 *
 * `test.hxml` installs this probe, so `yarn test` fails when a case fails.
 */
@:access(genes.util.TypeUtil)
@:access(genes.TypedModuleInventory)
@:access(genes.ExplicitTypeArgumentDeclarations)
class GenerationCachesProbe {
  #if macro
  static inline final TWINS = 'tests.generationcaches.NativeTwins';
  static inline final JSON_CYCLE = 'tests.generationcaches.JsonCycle';
  static inline final LINKED = 'tests.generationcaches.LinkedTypes';

  /**
   * More than the 1,000 calls inside each other that Haxe's macro interpreter
   * allows, so a search that calls itself for each type fails.
   */
  static inline final CHAIN_LENGTH = 1500;

  /** Installs the check. `test.hxml` calls it with `--macro`. */
  public static function install(): Void {
    // `-D genes.disable` runs the standard Haxe generator without Genes.
    if (Context.defined('genes.disable'))
      return;
    // Haxe renames a `@:native` class after the `onGenerate` callbacks and
    // before the generator runs. The check therefore runs after generation,
    // on the declarations as the generator saw them.
    var generated: Array<Type> = [];
    Context.onGenerate(types -> generated = types);
    Context.onAfterGenerate(() -> {
      checkBaseTypeNames(generated);
      checkCatalog(generated);
      checkJsonAnswers(generated);
    });
  }

  static function checkJsonAnswers(types: Array<Type>): Void {
    // Typed here, after generation, so that the fixture emits nothing.
    final outer = Context.getType('$JSON_CYCLE.JsonCycleOuter');
    final inner = Context.getType('$JSON_CYCLE.JsonCycleInner');
    require(JsonTypeSupport.typeUsesJsonTypes(outer)
      && JsonTypeSupport.typeUsesJsonTypes(inner),
      'Probe setup: both JsonCycle typedefs reach JsonValue in a new search');
    final beside = Context.getType('$JSON_CYCLE.JsonBeside');
    final plain = Context.getType('$JSON_CYCLE.JsonPlain');
    require(JsonTypeSupport.typeUsesJsonTypes(beside)
      && !JsonTypeSupport.typeUsesJsonTypes(plain),
      'Probe setup: JsonBeside reaches JsonValue and JsonPlain does not');
    for (order in [
      [inner, outer],
      [outer, inner],
      [beside, plain],
      types.concat([outer, inner]),
      [outer, inner].concat(types)
    ]) {
      final shared = new JsonTypeDefinitionAnswers();
      for (type in order) {
        final kept = JsonTypeSupport.typeUsesJsonTypes(type, shared);
        final searched = JsonTypeSupport.typeUsesJsonTypes(type);
        require(kept == searched,
          'JSON answer for ${haxe.macro.TypeTools.toString(type)}: shared ' +
          'answers gave $kept, a new search gives $searched');
      }
    }

    final answers = new JsonTypeDefinitionAnswers();
    require(!JsonTypeSupport.typeUsesJsonTypes(Context.getType('$LINKED.LinkedPerson'),
      answers),
      'Probe setup: LinkedPerson does not reach JsonValue');
    require(answers.typedefs.get('tests.generationcaches.LinkedPerson') == false
      && answers.typedefs.get('tests.generationcaches.LinkedTeam') == false
      && answers.abstracts.get('tests.generationcaches.LinkedCompany') == false,
      'One search without a match must keep "no" for each type that it visited');

    // Two chains of typedefs, with and without a helper at the end.
    final template = switch Context.getType('$LINKED.LinkedPerson') {
      case TType(_.get() => definition, _): definition;
      default: null;
    }
    require(template != null, 'Probe setup: LinkedPerson is a typedef');
    for (reachesJson in [true, false]) {
      final kept = new JsonTypeDefinitionAnswers();
      final end = reachesJson ? inner : Context.getType('Int');
      final first = chain(template, CHAIN_LENGTH, end);
      require(JsonTypeSupport.typeUsesJsonTypes(first, kept) == reachesJson,
        'Wrong JSON answer for the first type of a long chain');
      for (index in 0...CHAIN_LENGTH)
        require(kept.typedefs.get(chainPath(index)) == reachesJson,
          'One search must keep the answer for each type of a chain');
    }
  }

  /** Returns a typedef that names the next one, and so on until `end`. */
  static function chain(template: DefType, length: Int, end: Type): Type {
    var type = end;
    for (index in 0...length) {
      final definition = Reflect.copy(template);
      require(definition != null, 'Probe setup: the typedef can be copied');
      definition.type = type;
      final path = chainPath(index);
      type = TType({get: () -> definition, toString: () -> path}, []);
    }
    return type;
  }

  static function chainPath(index: Int): String {
    return 'tests.generationcaches.Chain' + index;
  }

  static function checkBaseTypeNames(types: Array<Type>): Void {
    // Drop the answers of the generation that just ended, so that the first
    // pass below searches.
    TypeUtil.generationBaseTypeNames = null;
    TypeUtil.generationPrefixes = null;
    final bases: Array<BaseType> = [];
    for (type in types) {
      final base = TypeUtil.typeToBaseType(type);
      if (base != null)
        bases.push(base);
    }
    require(bases.length > 100,
      'Probe setup: expected the declarations of the test program');
    final searched = [for (base in bases) TypeUtil.baseTypeName(base)];
    TypeUtil.startGenerationNames();
    for (index in 0...bases.length) {
      final base = bases[index];
      final first = TypeUtil.baseTypeName(base);
      final kept = TypeUtil.baseTypeName(base);
      require(first == searched[index] && kept == searched[index],
        'baseTypeName of ${base.module}.${base.name}: searched "${searched[index]}", ' +
        'first kept call "$first", second kept call "$kept"');
    }
    // The kept answers are stored by module path, then by name. A store
    // that ignored the module would pass the comparison above for every
    // program in which no two modules give one name two answers.
    final kept = TypeUtil.generationBaseTypeNames;
    require(kept != null, 'startGenerationNames did not start the answers');
    for (index in 0...bases.length) {
      final base = bases[index];
      final ofModule = kept.get(base.module);
      require(ofModule != null && ofModule.get(base.name) == searched[index],
        'The kept answer of ${base.module}.${base.name} is not stored under its ' +
        'module path and its name');
    }
    checkBaseTypeNamePrefixContracts();
    // Generation is over; the next request starts without kept answers.
    TypeUtil.generationBaseTypeNames = null;
    TypeUtil.generationPrefixes = null;
  }

  /**
   * Verifies `TypeUtil.generationPrefixes` invariants (`genes-f8vc.14.9`):
   * forward/reverse lookup parity on `@:native` twins and enum-abstract
   * declarations, earliest-offset preservation for native collisions, per-asker
   * dependency witness recording, abstract-implementation fallback when direct
   * implementation entries are absent, and clean pass resets.
   */
  static function checkBaseTypeNamePrefixContracts(): Void {
    final all = TypedModuleInventory.allModules();
    require(all != null,
      'Probe setup: TypedModuleInventory.allModules() missing');
    final aliases = 'tests.signaturecache.EnumAbstractAnswers';
    final duplicates = all.get(TWINS);
    final original = all.get(aliases);
    require(duplicates != null && original != null,
      'Probe setup: expected $TWINS and $aliases in TypedModuleInventory');
    final twinBases = [for (t in duplicates) TypeUtil.typeToBaseType(t)];
    final aliasBases = [for (t in original) TypeUtil.typeToBaseType(t)];
    final combined: Array<BaseType> = twinBases.concat(aliasBases);

    function compareOrder(label: String, list: Array<BaseType>): Void {
      TypeUtil.generationBaseTypeNames = null;
      TypeUtil.generationPrefixes = null;
      final reference = [for (base in list) TypeUtil.baseTypeName(base)];
      TypeUtil.startGenerationNames();
      final prefixes = TypeUtil.generationPrefixes;
      require(prefixes != null && !prefixes.keys().hasNext(),
        '$label: startGenerationNames must reset generationPrefixes');
      TypedModuleInventory.startRecording();
      final asked = new Map<String, Bool>();
      for (index in 0...list.length) {
        final base = list[index];
        final asker = 'prefixReader$index';
        final key = base.module + '/' + base.name;
        final wasAsked = asked.exists(key);
        TypedModuleInventory.setAsker(asker);
        final value = TypeUtil.baseTypeName(base);
        require(value == reference[index],
          '$label: mismatch for $key (got "$value", expected "${reference[index]}")');
        final observed = TypedModuleInventory.witnessesOf(asker).join(',');
        final expectedWitness = wasAsked ? '' : base.module;
        require(observed == expectedWitness,
          '$label: witness for $key was "$observed", expected "$expectedWitness"');
        asked.set(key, true);
        TypedModuleInventory.setAsker('prefixRepeat$index');
        require(TypeUtil.baseTypeName(base) == reference[index],
          '$label: repeat mismatch for $key');
        require(TypedModuleInventory.witnessesOf('prefixRepeat$index')
          .length == 0,
          '$label: cached repeat call for $key must not record an extra witness');
      }
      require(TypedModuleInventory.fallbackLookups().length == 0,
        '$label: unexpected TypedModuleInventory fallback lookup');
      TypedModuleInventory.stopRecording();
    }

    compareOrder('forward', combined);
    final reversed = combined.copy();
    reversed.reverse();
    compareOrder('reverse', reversed);

    // Asking for a later name first must remember the earliest offset (0) of
    // a collided `@:native` declaration rather than overwriting it.
    TypeUtil.startGenerationNames();
    final first = twinBases[0].name;
    final others = [for (b in twinBases) if (b.name != first) b];
    require(others.length > 0,
      'Probe setup: expected distinct names in $TWINS');
    TypeUtil.baseTypeName(others[0]);
    final twinPrefix = TypeUtil.generationPrefixes == null ? null : TypeUtil.generationPrefixes.get(TWINS);
    require(twinPrefix != null,
      'Expected generationPrefixes entry for multi-declaration module $TWINS');
    require(twinPrefix.earlier.get(first) == 0,
      'Earliest native twin offset must remain 0 after scanning past it');
    require(TypeUtil.baseTypeName(twinBases[0]) == first,
      'Looking up remembered earlier native twin must return "$first"');

    // Exercise abstract-implementation fallback when the inventory omits the
    // direct implementation class entry.
    final authored: Array<Type> = [];
    final implementations: Array<BaseType> = [];
    for (t in original) {
      switch t {
        case TAbstract(ref, _):
          authored.push(t);
          final impl = ref.get().impl;
          if (impl != null && impl.get().module == aliases)
            implementations.push(impl.get());
        case TType(_, _):
          authored.push(t);
        default:
      }
    }
    require(implementations.length > 0 && authored.length > 1,
      'Probe setup: expected abstract implementation fallback fixture in $aliases');
    final saved = TypedModuleInventory.modules;
    TypedModuleInventory.modules = [aliases => authored];
    try {
      final fallbackLookup: Array<BaseType> = implementations.concat([
        for (t in authored)
          TypeUtil.typeToBaseType(t)
      ]);
      compareOrder('abstract-fallback', fallbackLookup);
      require(TypeUtil.baseTypeName(implementations[0]) != implementations[0].name,
        'Abstract implementation fallback must keep authored abstract spelling');
    } catch (e) {
      TypedModuleInventory.modules = saved;
      throw e;
    }
    TypedModuleInventory.modules = saved;
    TypeUtil.startGenerationNames();
    final resetPrefixes = TypeUtil.generationPrefixes;
    require(resetPrefixes != null && !resetPrefixes.keys().hasNext(),
      'startGenerationNames must clear generationPrefixes after fallback check');
  }

  static function checkCatalog(types: Array<Type>): Void {
    final twins: Array<ClassType> = [];
    var ordinary: Null<ClassType> = null;
    for (type in types) {
      switch type {
        case TInst(_.get() => cl, _):
          if (cl.module == TWINS)
            twins.push(cl);
          else if (cl.module == 'tests.Run' && cl.name == 'Run')
            ordinary = cl;
        default:
      }
    }
    require(twins.length == 4,
      'Probe setup: expected the 4 classes of $TWINS, found ${twins.length}');
    final plain = twinWith(twins, 'ProbeTwin', false);
    final annotated = twinWith(twins, 'ProbeTwin', true);
    final factoryPlain = twinWith(twins, 'Factory', false);
    final factoryAnnotated = twinWith(twins, 'Factory', true);

    for (order in [[plain, annotated], [annotated, plain]]) {
      final catalog = new ExplicitTypeArgumentDeclarations();
      for (owner in order) {
        final fields = catalog.fieldsOf(owner, true);
        require(fields != null,
          'The catalog gave no answer for a renamed class with @:realPath');
        final names = [for (field in fields) field.name].join(',');
        final expected = owner == annotated ? 'make,over' : '';
        require(names == expected,
          'Annotated fields of a native twin: "$names", expected "$expected" ' +
          '(first read: ${order[0] == annotated ? "annotated" : "plain"} class)');
      }
    }
    for (order in [[factoryPlain, factoryAnnotated], [factoryAnnotated, factoryPlain]]) {
      final catalog = new ExplicitTypeArgumentDeclarations();
      for (owner in order) {
        final fields = catalog.fieldsOf(owner, true);
        require(fields != null,
          'The catalog gave no answer for a renamed class with @:realPath');
        final names = [for (field in fields) field.name].join(',');
        final expected = owner == factoryAnnotated ? 'build' : '';
        require(names == expected,
          'Annotated fields of a package twin: "$names", expected "$expected"');
      }
    }

    final identities = [
      for (owner in twins)
        ExplicitTypeArgumentDeclarations.declarationIdentity(owner)
    ];
    for (left in 0...identities.length)
      for (right in left + 1...identities.length)
        require(identities[left] != null
          && identities[left] != identities[right],
          'Two classes of $TWINS share the catalog text "${identities[left]}"');

    // A type parameter is a class for Haxe; two can share a module and a name.
    final parameter = switch plain.statics.get()[0].params[0].t {
      case TInst(_.get() => cl, _): cl;
      default: null;
    }
    require(parameter != null && parameter.kind.match(KTypeParameter(_)),
      'Probe setup: expected the type parameter of TwinPlain.make');
    require(ExplicitTypeArgumentDeclarations.declarationIdentity(parameter) == null
      && new ExplicitTypeArgumentDeclarations().fieldsOf(parameter,
        true) == null,
      'A type parameter got a catalog answer');

    // A class without @:native has a text of its own kind.
    require(ordinary != null, 'Probe setup: tests.Run was not typed');
    final text = ExplicitTypeArgumentDeclarations.declarationIdentity(ordinary);
    require(text != null && identities.indexOf(text) == -1,
      'A class without @:native shares a catalog text with a renamed class');
  }

  /**
   * Returns the class of `NativeTwins` that Haxe renamed to `name` and that
   * has (or has not) an annotated field. Fails when the rename did not
   * happen: the probe would then not test the shared-name case.
   */
  static function twinWith(twins: Array<ClassType>, name: String,
      annotated: Bool): ClassType {
    for (twin in twins) {
      if (twin.name != name)
        continue;
      var has = false;
      for (field in twin.statics.get())
        if (field.meta.has(':ts.explicitTypeArguments'))
          has = true;
      if (has == annotated)
        return twin;
    }
    return
      Context.fatalError('GenerationCaches probe setup: no class of $TWINS has the name '
      + '$name after Haxe\'s filter step (annotated: $annotated)',
      Context.currentPos());
  }

  static function require(condition: Bool, message: String): Void {
    if (!condition)
      Context.fatalError('GenerationCaches probe failed: ' + message,
        Context.currentPos());
  }
  #end
}
