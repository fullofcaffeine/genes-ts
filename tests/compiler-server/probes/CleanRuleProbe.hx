import genes.incremental.GenerationCache;
import genes.incremental.GenerationChangeSet;
import genes.incremental.IncrementalRequest;
import haxe.macro.Context;

/**
 * Checks rules of incremental generation on their own, with made-up inputs:
 * the output lines of the session key, the clean rule for a module without a
 * declaration stamp, the refusal of `"generation": "compare"` and `"reuse"`
 * without `"afterTyping": "reuse"`, and the rules that slice S1 added before
 * any replay (the items of the review of #243): same-object proofs (item 1),
 * "left the program" from the current request (item 3), sources inside the
 * folder where output paths part (item 4), rule 6 for modules without an
 * output file (item 6), and no replay from a cache of afterTyping
 * `"measure"` (item 7).
 *
 * Why: these are the three changes that the G2 design review requires
 * before stored output may be replayed. A request sequence shows only the
 * cases that Haxe can produce today. Haxe 4.3.7 gives every declaration to
 * the after-typing callback, also a type that a macro defines there, so no
 * real request has a generated module with an empty epoch list. The rule
 * must still hold if that changes, so this probe calls
 * `GenerationCache.decide` directly. Each case differs from a clean case in
 * one input.
 *
 * What: `check()` is an init macro. It reports a fatal error for the first
 * case with a wrong answer. When all cases pass it prints one line,
 * `clean-rule-probe:ok (<n> cases)`, which `yarn test:compiler-server:shadow`
 * requires. It changes the generation cache of its own compiler process
 * only; run it with `--no-output` in a new process.
 */
/** Optional inputs of `CleanRuleProbe.store`. */
private typedef StoreOptions = {
  final ?answers: Array<String>;
  final ?mapSources: Array<String>;
  final ?outputFolder: String;
  final ?underReuse: Bool;
}

/** Optional inputs of `CleanRuleProbe.facts`. */
private typedef FactOptions = {
  final ?absent: Array<String>;
  final ?proofs: Map<String, Null<String>>;
  final ?failures: Array<String>;
  final ?outputFolder: String;
}

class CleanRuleProbe {
  static inline final OUTPUT = '/p/cand/rev-3/output';
  static inline final KEY = 'probe session key';
  static inline final DIGEST = 'probe reserved names';
  static var cases = 0;

  public static function check(): Void {
    checkOutputLines();
    checkUnstamped();
    checkRefusal();
    checkReplayRules();
    checkEmissionFeatures();
    checkExcludedMetadata();
    checkMetadataHolders();
    checkBodyHolderReads();
    checkMetadataFingerprint();
    checkDeclarationOrder();
    checkS3Helpers();
    checkStepInputs();
    checkWarmGuardStamps();
    checkSlice6Caching();
    checkSlice7();
    checkSlice8();
    Sys.println('clean-rule-probe:ok ($cases cases)');
  }

  /** Required change 1: no absolute output path in the session key. */
  static function checkOutputLines(): Void {
    final root = '/p';
    final first = GenerationChangeSet.outputKeyLines('/p/.genes/dev/candidates/revision-3-ab/output/index.tsx',
      root);
    expectText('candidate folder',
      'output-root ../../../../..\noutput-file index.tsx\n', first);
    expectText('sibling candidate folder keeps the lines', first,
      GenerationChangeSet.outputKeyLines('/p/.genes/dev/candidates/revision-4-cd/output/index.tsx',
        root));
    expectDifferent('folder at another depth', first,
      GenerationChangeSet.outputKeyLines('/p/.genes/dev/candidates/revision-4-cd/index.tsx',
        root));
    expectDifferent('other extension', first,
      GenerationChangeSet.outputKeyLines('/p/.genes/dev/candidates/revision-3-ab/output/index.ts',
        root));
    expectDifferent('other file name', first,
      GenerationChangeSet.outputKeyLines('/p/.genes/dev/candidates/revision-3-ab/output/main.tsx',
        root));
    expectText('output folder is the project root',
      'output-root .\noutput-file index.tsx\n',
      GenerationChangeSet.outputKeyLines('/p/index.tsx', root));
    expectText('output outside the project root names the way back',
      'output-root ../../p\noutput-file index.tsx\n',
      GenerationChangeSet.outputKeyLines('/q/out/index.tsx', root));
    expectText('sibling folders outside the project root',
      GenerationChangeSet.outputKeyLines('/q/out/index.tsx', root),
      GenerationChangeSet.outputKeyLines('/q/out2/index.tsx', root));
    // 3-arg source-map anchor (genes-f8vc.16): output-root follows the
    // published anchor while output-file keeps the emitted filename.
    final anchored = GenerationChangeSet.outputKeyLines('/p/.genes/dev/candidates/revision-3-ab/output/index.tsx',
      root,
      '/p/src-gen/index.tsx');
    expectText('published source-map anchor',
      'output-root ..\noutput-file index.tsx\n', anchored);
    expectText('same published anchor across different candidate depths',
      anchored,
      GenerationChangeSet.outputKeyLines('/p/.genes/dev/deep/nested/revision-4-cd/output/index.tsx',
        root,
        '/p/src-gen/index.tsx'));
    expectDifferent('published anchor at another depth changes output-root',
      anchored,
      GenerationChangeSet.outputKeyLines('/p/.genes/dev/candidates/revision-3-ab/output/index.tsx',
        root,
        '/p/out/src-gen/index.tsx'));
    final withAlias = GenerationChangeSet.outputKeyLines('/p/.genes/dev/candidates/revision-3-ab/output/index.tsx',
      root,
      '/p/src-gen/index.tsx', [
        'private-root-present 1',
        'source-alias generated-haxe/Card.hx -> /p/generated-haxe/Card.hx'
      ]);
    expectDifferent('source alias key line enters session key', anchored,
      withAlias);
    expectText('same relative source alias stays stable across revisions',
      withAlias,
      GenerationChangeSet.outputKeyLines('/p/.genes/dev/candidates/revision-4-cd/output/index.tsx',
        root,
        '/p/src-gen/index.tsx', [
          'private-root-present 1',
          'source-alias generated-haxe/Card.hx -> /p/generated-haxe/Card.hx'
        ]));
  }

  /** Required change 2: a module with no observed declaration stamp is never clean. */
  static function checkUnstamped(): Void {
    final epochs = [
      'app.Clean' => 'class:app.Clean@n:1',
      'app.Unstamped' => '',
      'app.Reader' => 'class:app.Reader@n:1',
      'app.Index' => 'class:app.Index@n:1'
    ];
    final fingerprints = [
      'app.Clean' => 'f-clean',
      'app.Unstamped' => 'f-unstamped',
      'app.Reader' => 'f-reader',
      'app.Index' => 'f-index'
    ];
    store(epochs, fingerprints, [], ['app.Reader' => ['app.Unstamped']]);
    final decision = GenerationCache.decide(facts(epochs, fingerprints));
    switch decision {
      case Rules(clean, dirty):
        expectState('stamped module with equal epochs', true, clean, dirty,
          'app.Clean', null);
        // Both epoch lists are empty, so their texts are equal. Before the
        // rule, this module was clean.
        expectState('module with no declaration stamp, both lists empty',
          false, clean, dirty, 'app.Unstamped', 'no declaration stamp');
        expectState('module that read an unstamped module by name', false,
          clean, dirty, 'app.Reader',
          'read app.Unstamped by name, and it changed or has no declaration stamp');
      default:
        fail('unstamped module', 'Rules', Std.string(decision));
    }
    // An unstamped module whose fingerprint changed: nothing says that Haxe
    // did not type it again, so rule 6 falls back as for a kept module.
    final changed = fingerprints.copy();
    changed.set('app.Unstamped', 'f-unstamped-2');
    switch GenerationCache.decide(facts(epochs, changed)) {
      case Fallback(_):
        cases++;
      case other:
        fail('unstamped module with a changed fingerprint', 'Fallback',
          Std.string(other));
    }
    // A module that had a stamp, has none now and is absent from the
    // generator list left the program (the last use of a type, a deleted
    // module). It is dirty, and its changed fingerprint must not make the
    // whole request fall back (item 3: decided from this request).
    final stored = epochs.copy();
    stored.set('app.Gone', 'class:app.Gone@n:1');
    final storedFingerprints = fingerprints.copy();
    storedFingerprints.set('app.Gone', 'f-gone');
    store(stored, storedFingerprints, [], []);
    switch GenerationCache.decide(facts(epochs, fingerprints)) {
      case Rules(clean, dirty):
        expectState('module that left the program', false, clean, dirty,
          'app.Gone', 'left the program');
      case other:
        fail('module that left the program', 'Rules', Std.string(other));
    }
    // A read outside any module, of a module without a stamp.
    store(epochs, fingerprints, ['app.Unstamped'], []);
    switch GenerationCache.decide(facts(epochs, fingerprints)) {
      case Fallback(_):
        cases++;
      case other:
        fail('read outside any module of an unstamped module', 'Fallback',
          Std.string(other));
    }
    GenerationCache.drop();
  }

  /** Required change 3: compare needs `afterTyping: "reuse"`. */
  static function checkRefusal(): Void {
    expectRefusal('compare with reuse', null, CompareClean, Reuse);
    expectRefusal('compare with measure', 'compare-needs-after-typing-reuse',
      CompareClean, Measure);
    expectRefusal('compare with compare', 'compare-needs-after-typing-reuse',
      CompareClean, Compare);
    expectRefusal('measure with measure', null, MeasureClean, Measure);
    expectRefusal('no generation value', null, Regenerate, Measure);
    expectRefusal('reuse with reuse', null, ReuseClean, Reuse);
    expectRefusal('reuse with measure', 'reuse-needs-after-typing-reuse',
      ReuseClean, Measure);
    expectRefusal('reuse with compare', 'reuse-needs-after-typing-reuse',
      ReuseClean, Compare);
  }

  /**
   * Every feature that a Genes emitter adds with a literal name
   * (`addFeature("...")`) must be in `GenerationCache.EMISSION_FEATURES`.
   *
   * Why: the checks before emission compare a clean module's feature
   * answers with the answers before the first module is printed. That is
   * exact only for features that no printing adds; a module that asked for
   * one of the others is never clean (rule 10). A new `addFeature` call that
   * is missing from the list would make that check unsound, so this case
   * reads the sources under `src/genes` and fails for it.
   */
  static function checkEmissionFeatures(): Void {
    final generator = Context.resolvePath('genes/Generator.hx');
    final root = haxe.io.Path.directory(sys.FileSystem.absolutePath(generator));
    final call = ~/addFeature\(\s*["']([^"']+)["']\s*\)/;
    var found = 0;
    for (file in haxeFiles(root)) {
      var text = sys.io.File.getContent(file);
      while (call.match(text)) {
        final feature = call.matched(1);
        found++;
        if (GenerationCache.EMISSION_FEATURES.indexOf(feature) < 0)
          fail('emission feature list',
            'addFeature("$feature") in $file to be ' +
            'in GenerationCache.EMISSION_FEATURES',
            'it is missing');
        text = call.matchedRight();
      }
    }
    cases++;
    if (found == 0)
      fail('emission feature list',
        'at least one addFeature call under $root', 'none');
  }

  /**
   * The metadata names that the fingerprint leaves out
   * (`ModuleFingerprint.EXCLUDED_META`) must not be read by any Genes source
   * outside `genes.incremental`, except by the readers that the reason
   * names: `Generator.needsGen` (classic profile), `WarmFeatureGuard`
   * (`:genes.generate` as a cache-validity stamp and `:used` only to clear
   * Haxe 4.3.7's stale `KTypeParameter` DCE marks before DCE runs).
   *
   * Why: a left-out name that an emitter reads would let a module's output
   * change without a fingerprint change (review of #244, round 2, N1).
   */
  static function checkExcludedMetadata(): Void {
    final allowed = [
      ':genes.generate' => ['Generator.hx', 'WarmFeatureGuard.hx'],
      ':used' => ['WarmFeatureGuard.hx']
    ];
    final generator = Context.resolvePath('genes/Generator.hx');
    final root = haxe.io.Path.directory(sys.FileSystem.absolutePath(generator));
    for (name => reason in genes.incremental.ModuleFingerprint.EXCLUDED_META) {
      cases++;
      if (reason.length == 0)
        fail('excluded metadata $name', 'a reason', 'none');
      final readers = allowed.exists(name) ? allowed.get(name) : [];
      for (file in haxeFiles(root)) {
        if (file.indexOf('/incremental/') >= 0
          || readers.indexOf(haxe.io.Path.withoutDirectory(file)) >= 0)
          continue;
        final text = sys.io.File.getContent(file);
        if (text.indexOf("'" + name + "'") >= 0
          || text.indexOf('"' + name + '"') >= 0)
          fail('excluded metadata $name',
            'no reader outside genes.incremental', 'a reader in $file');
      }
    }
  }

  /**
   * The macro API of the running Haxe has exactly four kinds of metadata
   * holder, `ClassField`, `EnumField`, `BaseType` and `TVar`, and one more
   * writer after typing, `BaseType.exclude()` (genes-f8vc.9.27).
   *
   * Why: the replay is sound for macro writes only if each holder kind has
   * a check. Declarations, their fields, constructors, type parameters and
   * declared structures are compared by `GenerationChangeSet
   * .compareMetadata` and the fingerprints (#249); `exclude()` by the
   * fingerprints and the stored walk; the holders that only a typed body
   * declares or names by the recorded answers of `SignatureCache` (local
   * function type parameters, structures of the declared types of locals);
   * the metadata of a `TVar` itself is a documented limit. A Haxe version
   * with another holder or writer must fail here first, so that someone
   * gives it a check.
   */
  static function checkMetadataHolders(): Void {
    final source = sys.io.File.getContent(Context.resolvePath('haxe/macro/Type.hx'));
    final owners = [];
    var owner = '';
    final declaration = ~/^\s*typedef\s+(\w+)/;
    final holder = ~/\bmeta\b[^;]*:\s*(Null<)?MetaAccess\b/;
    final writer = ~/\bfunction\s+exclude\s*\(/;
    for (line in source.split('\n')) {
      if (declaration.match(line))
        owner = declaration.matched(1);
      if (holder.match(line))
        owners.push(owner);
      if (writer.match(line))
        owners.push('$owner.exclude');
    }
    cases++;
    expectText('metadata holders and writers of the macro API',
      'ClassField EnumField BaseType BaseType.exclude TVar', owners.join(' '));
  }

  /**
   * The type parameters that a local function declares (`TVar.extra`) are
   * read only through `SignatureCache.localTypeParameters`, which records
   * their metadata for the replay; and the readers of a local variable's
   * own metadata (`TVar.meta`), which the replay cannot ask again, are the
   * listed ones (genes-f8vc.9.27).
   *
   * Why: a read of `.extra` beside the accessor could print metadata that no
   * answer records, so a clean module could replay stale output. Haxe 4.3.7
   * gives the metadata of a `TVar` only as a copy made when a typed body is
   * decoded; asking it again would read every body, so it stays a limit
   * ("Body metadata" in `docs/INCREMENTAL_AFTER_TYPING.md`). A new reader of
   * it must update that limit and this list. The scan reads the sources
   * under `src/genes` without their comments, by the variable names that
   * Genes uses for a `TVar` (`v`, `variable`, `local`, `tvar`, `<...>.v`).
   *
   * It also checks `ModuleFingerprint.holdsStructure`, which decides which
   * declared types `SignatureCache` keeps.
   */
  static function checkBodyHolderReads(): Void {
    final generator = Context.resolvePath('genes/Generator.hx');
    final root = haxe.io.Path.directory(sys.FileSystem.absolutePath(generator));
    final extra = ~/\.extra\b/;
    final localMeta = ~/(\b(v|variable|local|tvar)|\.v)\.meta\b/;
    final allowedMeta = [
      'DependencyPlanBuilder.hx' => 2,
      'TsBoundaryPlan.hx' => 2,
      'TsModuleEmitter.hx' => 4,
      'TsNarrowingPlan.hx' => 10,
      'DefinitionEmitter.hx' => 1
    ];
    final comment = ~/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g;
    for (file in haxeFiles(root)) {
      final name = haxe.io.Path.withoutDirectory(file);
      final text = comment.replace(sys.io.File.getContent(file), '');
      if (name != 'SignatureCache.hx' && extra.match(text))
        fail('local function type parameters',
          'no read of .extra outside SignatureCache', 'one in $file');
      var count = 0;
      var rest = text;
      while (localMeta.match(rest)) {
        count++;
        rest = localMeta.matchedRight();
      }
      final allowed = allowedMeta.exists(name) ? allowedMeta.get(name) : 0;
      if (count != allowed)
        fail('readers of local variable metadata in $name', '$allowed',
          '$count');
    }
    cases += 2;
    final pos = Context.currentPos();
    final holds = (text: String) ->
      genes.incremental.ModuleFingerprint.holdsStructure(Context.typeof(Context.parse('(null : $text)',
        pos)));
    expectBool('a structure in Null<...> is a body holder', true,
      holds('Null<{bv: Int}>'));
    expectBool('a structure in a function result is a body holder', true,
      holds('Int -> {av: Int}'));
    expectBool('Array<Int> holds no structure', false, holds('Array<Int>'));
  }

  /**
   * genes-zt9w: the fingerprint of a module does not depend on where Haxe
   * lists a declaration that can never be a member, but keeps the list
   * order of every declaration that can be one.
   *
   * Why: Haxe 4.3.7 can list the declarations of a module that it did not
   * type again in another order. In Caffeine, the first warm request after
   * a cold build moved `haxe.Constraints.IMap` from last to first, and the
   * whole program fell back to a full generation. An abstract, an extern
   * class or an extern enum is never printed, so its place does not count.
   * The order of the other declarations can reach output because the member
   * list follows it (duplicate emitted names in one module are rejected by
   * `Module.addTypes` with `GENES-DUPLICATE-EMITTED-NAME-001`, genes-802d).
   *
   * Cases: `of` with the declarations of `haxe.Constraints` in the cold and
   * the warm order of that request, and with the declarations of
   * `inc.OrderM` (the shadow rows `ORDER`), gives one text; `of` with the
   * two classes of `inc.OrderPair` in both orders
   * gives two texts; `unlisted` and `ofExtern` with two declarations in
   * both orders give one text; `of` still sees a missing declaration;
   * `members` with two members in both orders gives two texts.
   */
  static function checkDeclarationOrder(): Void {
    final imap = Context.getType('haxe.Constraints.IMap');
    final callable = Context.getType('haxe.Constraints.Function');
    final flat = Context.getType('haxe.Constraints.FlatEnum');
    final notVoid = Context.getType('haxe.Constraints.NotVoid');
    final constructible = Context.getType('haxe.Constraints.Constructible');
    final cold = [callable, flat, notVoid, constructible, imap];
    final warm = [imap, callable, flat, notVoid, constructible];
    final of = (types: Array<haxe.macro.Type>) ->
      genes.incremental.ModuleFingerprint.of(types, [], []);
    expectText('declaration order: haxe.Constraints, cold and warm order',
      of(cold), of(warm));
    expectDifferent('declaration order: a missing declaration still counts',
      of(cold), of([callable, flat, notVoid, constructible]));
    final orderM = Context.getType('inc.OrderM');
    final native = Context.getType('inc.OrderM.OrderMNative');
    expectText('declaration order: inc.OrderM, source and moved order',
      of([native, orderM]), of([orderM, native]));
    final pairA = Context.getType('inc.OrderPair.OrderPairA');
    final pairB = Context.getType('inc.OrderPair.OrderPairB');
    expectDifferent('declaration order: two members swap', of([pairA, pairB]),
      of([pairB, pairA]));
    final unlisted = (types: Array<haxe.macro.Type>) ->
      genes.incremental.ModuleFingerprint.unlisted(types, _ -> false);
    expectText('declaration order: unlisted declarations',
      unlisted([callable, imap]), unlisted([imap, callable]));
    function classOf(type: haxe.macro.Type): haxe.macro.Type.ClassType {
      return switch type {
        case TInst(ref, _): ref.get();
        default: throw 'not a class: $type';
      }
    }
    final orderZ = Context.getType('inc.OrderZ');
    expectText('declaration order: an extern-only module',
      genes.incremental.ModuleFingerprint.ofExtern([classOf(native), classOf(imap)]),
      genes.incremental.ModuleFingerprint.ofExtern([classOf(imap), classOf(native)]));
    final first: genes.Module.Member = MClass(classOf(orderM), [], []);
    final second: genes.Module.Member = MClass(classOf(orderZ), [], []);
    expectDifferent('declaration order: the member list keeps its order',
      genes.incremental.ModuleFingerprint.members([first, second], _ -> true),
      genes.incremental.ModuleFingerprint.members([second, first], _ -> true));
  }

  /**
   * Stage 3, slice S3: cycle checks without building clean `Module` values
   * (`Module.reachesAtRuntime`) and deterministic plain-data entry text for
   * `CachedInitialModule` and `reactRefreshComponents`.
   */
  static function checkS3Helpers(): Void {
    final graph: Map<String,
      Array<String>> = ['a.A' => ['a.B'], 'a.B' => ['a.C'], 'a.C' => ['a.A'], 'a.Leaf' => []];
    final lookup = (name: String) -> graph.get(name);
    expectBool('S3 cycle: 3-hop cycle reaches asker', true,
      genes.Module.reachesAtRuntime('a.A', 'a.B', lookup));
    expectBool('S3 cycle: acyclic leaf does not reach asker', false,
      genes.Module.reachesAtRuntime('a.A', 'a.Leaf', lookup));
    expectBool('S3 cycle: unknown module does not reach asker', false,
      genes.Module.reachesAtRuntime('a.A', 'a.Missing', lookup));
    final initial: genes.incremental.GenerationCache.CachedInitialModule = {
      members: 'class a.A 0',
      memberKeys: ['class:a.A'],
      concreteChecks: ['a.Base=1'],
      hasNonType: true,
      emits: true,
      hasPublicModuleFunction: false
    };
    final modules = new Map<String, CachedModule>();
    modules.set('a.A', {
      epochs: 'class:a.A@1',
      fingerprint: 'fp',
      witnesses: [],
      usedHaxePrinter: false,
      files: [],
      warnings: [],
      proofs: proofOf('a.A'),
      members: 'class a.A 0',
      rootFlags: 'root=1 exposed=0 exports=0 implementation=1',
      answers: [],
      additions: [],
      publicEntries: [],
      mapSources: [],
      visits: [],
      runtimeRequests: ['a.B'],
      initial: initial,
      reactRefreshComponents: ['Panel']
    });
    GenerationCache.commit(KEY, DIGEST, [], modules, new Map(), OUTPUT, true);
    final text = GenerationCache.entryText('a.A');
    expectBool('S3 entryText holds initial members', true,
      text.indexOf('  initial-members class a.A 0\n') >= 0);
    expectBool('S3 entryText holds initial concrete checks', true,
      text.indexOf('  initial-concrete a.Base=1\n') >= 0);
    expectBool('S3 entryText holds react refresh components', true,
      text.indexOf('  react-refresh Panel\n') >= 0);
    GenerationCache.drop();
  }

  /**
   * Stage 3, slice S2 (must fix of the review of genes-ts #247): the text of
   * `WalkTarget.inputsOf`, which each stored walk step records and
   * `IncrementalShadow.checkStoredTarget` compares, changes when the
   * target's metadata changes and when `exclude()` makes it extern; and
   * `WalkTarget.takesStep` stops taking a step to it once it is extern. It
   * runs last, because `exclude()` cannot be undone in this process.
   */
  static function checkStepInputs(): Void {
    final pos = Context.currentPos();
    final declaration: haxe.macro.Type.ModuleType = switch Context.getType('inc.ExclOwner.ExclEarly') {
      case TEnum(ref, _): TEnumDecl(ref);
      default:
        Context.fatalError('clean-rule-probe: inc.ExclOwner.ExclEarly is not an enum',
          pos);
    }
    final enm = switch declaration {
      case TEnumDecl(ref): ref.get();
      default: Context.fatalError('clean-rule-probe: no enum', pos);
    }
    final text = () ->
      genes.WalkTarget.inputsText(genes.WalkTarget.inputsOf(declaration));
    final before = text();
    expectBool('step inputs: a plain enum takes a step', true,
      genes.WalkTarget.takesStep(genes.WalkTarget.inputsOf(declaration)));
    enm.meta.add(':probe.mark', [], pos);
    expectDifferent('step inputs: metadata added', before, text());
    enm.meta.remove(':probe.mark');
    expectText('step inputs: metadata removed again', before, text());
    final enmType = switch declaration {
      case TEnumDecl(ref): haxe.macro.Type.TEnum(ref, []);
      default: Context.fatalError('clean-rule-probe: no enum', pos);
    }
    final fingerprintBefore = genes.incremental.ModuleFingerprint.of([enmType],
      [], []);
    final unlistedBefore = genes.incremental.ModuleFingerprint.unlisted([enmType],
      _ -> false);
    final declBeforeBuf = new StringBuf();
    genes.incremental.ModuleFingerprint.addDeclaration(declBeforeBuf,
      declaration);
    enm.exclude();
    expectDifferent('step inputs: exclude() makes the enum extern', before,
      text());
    expectBool('step inputs: an extern enum takes no step', false,
      genes.WalkTarget.takesStep(genes.WalkTarget.inputsOf(declaration)));
    expectDifferent('fingerprint: exclude() on a lone enum changes of()',
      fingerprintBefore,
      genes.incremental.ModuleFingerprint.of([enmType], [], []));
    expectDifferent('fingerprint: exclude() on a lone enum changes unlisted()',
      unlistedBefore,
      genes.incremental.ModuleFingerprint.unlisted([enmType], _ -> false));
    final declAfterBuf = new StringBuf();
    genes.incremental.ModuleFingerprint.addDeclaration(declAfterBuf,
      declaration);
    expectText('fingerprint: addDeclaration() ignores enm.isExtern before DCE',
      declBeforeBuf.toString(), declAfterBuf.toString());
  }

  /**
   * Metadata with its arguments is part of the fingerprint
   * (`ModuleFingerprint.metaText`), as a set: each change of a name or an
   * argument on a field, a class, an enum constructor, an abstract or a
   * typedef changes the text; an entry added twice, in another order, or a
   * left-out name does not. The same holds for the fields of an extern-only
   * module (`ModuleFingerprint.ofExtern`, L1 of genes-f8vc.9.24) and for the
   * fields of anonymous structures in a typedef body and in class field
   * types (`ModuleFingerprint.anonymousText`, L2), for the fields of
   * anonymous structures in type-parameter constraints
   * and for the metadata of a type parameter itself, also one that a
   * structure field declares (M3 of the cross-model review of #246)
   * (`ModuleFingerprint.constraintText`, L5 of genes-f8vc.9.26 and M1 of
   * the review of #246), and for a
   * member that the walk adds late, in the final member list
   * (`ModuleFingerprint.members`, L6). The cases change the
   * metadata of fixture types
   * in this compiler process only (the probe runs with `--no-output`) and
   * remove it again.
   */
  static function checkMetadataFingerprint(): Void {
    final pos = Context.currentPos();
    final arg = (text: String) -> [
      {
        expr: haxe.macro.Expr.ExprDef.EConst(CString(text, DoubleQuotes)),
        pos: pos
      }
    ];
    function cycleText(name: String, print: () -> String,
        meta: haxe.macro.Type.MetaAccess): Void {
      final before = print();
      meta.add(':probe.mark', arg('a'), pos);
      final marked = print();
      expectDifferent('$name: metadata added', before, marked);
      meta.add(':probe.mark', arg('a'), pos);
      expectText('$name: the same entry twice', marked, print());
      meta.remove(':probe.mark');
      meta.add(':probe.mark', arg('b'), pos);
      expectDifferent('$name: another argument', marked, print());
      meta.remove(':probe.mark');
      meta.add(':used', [], pos);
      expectText('$name: a left-out name', before, print());
      meta.remove(':used');
      expectText('$name: metadata removed again', before, print());
    }
    function cycle(name: String, type: haxe.macro.Type,
        meta: haxe.macro.Type.MetaAccess, ?externOnly: Bool): Void {
      cycleText(name,
        () ->
          externOnly == true ? genes.incremental.ModuleFingerprint.ofExtern([
          switch type {
            case TInst(ref, _):
              ref.get();
            default:
              throw 'an extern-only module holds classes only';
          }
        ]) : genes.incremental.ModuleFingerprint.of([type], [], []), meta);
    }
    final target = Context.getType('inc.MetaTarget');
    switch target {
      case TInst(ref, _):
        cycle('class', target, ref.get().meta);
        for (field in ref.get().statics.get())
          if (field.name == 'value')
            cycle('static field', target, field.meta);
      default:
        fail('metadata fingerprint', 'class inc.MetaTarget',
          Std.string(target));
    }
    final shape = Context.getType('inc.Shape');
    switch shape {
      case TEnum(ref, _):
        cycle('enum', shape, ref.get().meta);
        final circle = ref.get().constructs.get('Circle');
        if (circle == null)
          fail('metadata fingerprint', 'constructor inc.Shape.Circle', 'none');
        else
          cycle('enum constructor', shape, circle.meta);
      default:
        fail('metadata fingerprint', 'enum inc.Shape', Std.string(shape));
    }
    final color = Context.getType('inc.Color');
    switch color {
      case TAbstract(ref, _):
        cycle('abstract', color, ref.get().meta);
      default:
        fail('metadata fingerprint', 'abstract inc.Color', Std.string(color));
    }
    final bag = Context.getType('inc.Env.Bag');
    switch bag {
      case TType(ref, _):
        cycle('typedef', bag, ref.get().meta);
      default:
        fail('metadata fingerprint', 'typedef inc.Env.Bag', Std.string(bag));
    }
    // genes-f8vc.9.24, L1: the fields of an extern-only module.
    final api = Context.getType('inc.ExtApi');
    switch api {
      case TInst(ref, _):
        cycle('extern class', api, ref.get().meta, true);
        for (field in ref.get().statics.get())
          if (field.name == 'parseInt')
            cycle('extern static field', api, field.meta, true);
      default:
        fail('metadata fingerprint', 'extern class inc.ExtApi',
          Std.string(api));
    }
    // genes-f8vc.9.24, L2: the fields of anonymous structures, in a typedef
    // body and in each place of a class field type.
    function anonymousField(owner: String, type: haxe.macro.Type,
        name: String): Null<haxe.macro.Type.ClassField> {
      return switch type {
        case TAnonymous(ref):
          var found: Null<haxe.macro.Type.ClassField> = null;
          for (field in ref.get().fields)
            if (field.name == name)
              found = field;
          found;
        case TInst(_, [param]): anonymousField(owner, param, name);
        case TFun(args, result):
          var found = anonymousField(owner, result, name);
          for (arg in args)
            if (found == null)
              found = anonymousField(owner, arg.t, name);
          found;
        case TLazy(get): anonymousField(owner, get(), name);
        default: null;
      }
    }
    function anonymousCycle(label: String, owner: haxe.macro.Type,
        type: haxe.macro.Type, name: String): Void {
      final field = anonymousField(label, type, name);
      if (field == null)
        fail('metadata fingerprint', '$label: anonymous field $name', 'none');
      else
        cycle(label, owner, field.meta);
    }
    final chain = Context.getType('inc.Chain.ChainB');
    switch chain {
      case TType(ref, _):
        anonymousCycle('typedef anonymous field', chain, ref.get().type, 'x');
      default:
        fail('metadata fingerprint', 'typedef inc.Chain.ChainB',
          Std.string(chain));
    }
    final anonSig = Context.getType('inc.AnonSig');
    switch anonSig {
      case TInst(ref, _):
        for (field in ref.get().statics.get())
          switch field.name {
            case 'point':
              anonymousCycle('anonymous field in a variable type', anonSig,
                field.type, 'x');
            case 'take':
              anonymousCycle('anonymous field in an argument', anonSig,
                field.type, 'y');
            case 'make':
              anonymousCycle('anonymous field in a result', anonSig,
                field.type, 'z');
            case 'rows':
              anonymousCycle('anonymous field in a type argument', anonSig,
                field.type, 'w');
            default:
          }
      default:
        fail('metadata fingerprint', 'class inc.AnonSig', Std.string(anonSig));
    }
    // genes-f8vc.9.26, L5: the fields of anonymous structures in
    // type-parameter constraints, at each place that declares type
    // parameters. `rank` and `order` name their own parameter in the
    // constraint; each `print` must end.
    function constraintField(params: Array<haxe.macro.Type.TypeParameter>,
        name: String): Null<haxe.macro.Type.ClassField> {
      var found: Null<haxe.macro.Type.ClassField> = null;
      for (param in params)
        switch param.t {
          case TInst(ref, _):
            switch ref.get().kind {
              case KTypeParameter(constraints):
                for (constraint in constraints)
                  if (found == null)
                    found = anonymousField('constraint', constraint, name);
              default:
            }
          default:
        }
      return found;
    }
    function constraintCycle(label: String, print: () -> String,
        params: Array<haxe.macro.Type.TypeParameter>, name: String): Void {
      final field = constraintField(params, name);
      if (field == null)
        fail('metadata fingerprint', '$label: constraint field $name', 'none');
      else
        cycleText(label, print, field.meta);
    }
    // Round 2 of the review of #246, M1: metadata on a type parameter
    // itself (`@:ts.type` on `T`), which the TypeScript printer reads where
    // `T` is used.
    function parameterCycle(label: String, print: () -> String,
        params: Array<haxe.macro.Type.TypeParameter>): Void {
      if (params.length == 0)
        fail('metadata fingerprint', '$label: a type parameter', 'none');
      else
        switch params[0].t {
          case TInst(ref, _):
            cycleText(label, print, ref.get().meta);
          default:
            fail('metadata fingerprint', '$label: a type parameter',
              Std.string(params[0].t));
        }
    }
    function ofType(type: haxe.macro.Type): () -> String
      return () -> genes.incremental.ModuleFingerprint.of([type], [], []);
    final constrained = Context.getType('inc.Constrained');
    switch constrained {
      case TInst(ref, _):
        for (field in ref.get().statics.get())
          switch field.name {
            case 'pick':
              constraintCycle('constraint of a method type parameter',
                ofType(constrained), field.params, 'v');
            case 'rank':
              constraintCycle('constraint that names its own parameter',
                ofType(constrained), field.params, 'r');
            case 'tag':
              parameterCycle('metadata of a method type parameter',
                ofType(constrained), field.params);
            default:
          }
      default:
        fail('metadata fingerprint', 'class inc.Constrained',
          Std.string(constrained));
    }
    final box = Context.getType('inc.Constrained.ConstrainedBox');
    switch box {
      case TInst(ref, _):
        constraintCycle('constraint of a class type parameter', ofType(box),
          ref.get().params, 'c');
        parameterCycle('metadata of a class type parameter', ofType(box),
          ref.get().params);
      default:
        fail('metadata fingerprint', 'class inc.Constrained.ConstrainedBox',
          Std.string(box));
    }
    final def = Context.getType('inc.Constrained.ConstrainedDef');
    switch def {
      case TType(ref, _):
        constraintCycle('constraint of a typedef type parameter', ofType(def),
          ref.get().params, 'd');
        parameterCycle('metadata of a typedef type parameter', ofType(def),
          ref.get().params);
      default:
        fail('metadata fingerprint', 'typedef inc.Constrained.ConstrainedDef',
          Std.string(def));
    }
    final abs = Context.getType('inc.Constrained.ConstrainedAbs');
    switch abs {
      case TAbstract(ref, _):
        constraintCycle('constraint of an abstract type parameter',
          ofType(abs), ref.get().params, 'a');
        parameterCycle('metadata of an abstract type parameter', ofType(abs),
          ref.get().params);
      default:
        fail('metadata fingerprint',
          'abstract inc.Constrained.ConstrainedAbs', Std.string(abs));
    }
    final held = Context.getType('inc.Constrained.ConstrainedEnum');
    switch held {
      case TEnum(ref, _):
        final hold = ref.get().constructs.get('Hold');
        if (hold == null)
          fail('metadata fingerprint', 'constructor ConstrainedEnum.Hold',
            'none');
        else {
          constraintCycle('constraint of an enum constructor type parameter',
            ofType(held), hold.params, 'e');
          parameterCycle('metadata of an enum constructor type parameter',
            ofType(held), hold.params);
        }
      default:
        fail('metadata fingerprint', 'enum inc.Constrained.ConstrainedEnum',
          Std.string(held));
    }
    final paramEnum = Context.getType('inc.Constrained.ParamEnum');
    switch paramEnum {
      case TEnum(ref, _):
        parameterCycle('metadata of an enum type parameter',
          ofType(paramEnum), ref.get().params);
      default:
        fail('metadata fingerprint', 'enum inc.Constrained.ParamEnum',
          Std.string(paramEnum));
    }
    // M3 of the cross-model review of #246: the type parameters that a
    // structure field declares (`{function pick<T>(item: T): T;}`), with
    // their metadata and the structures in their constraints.
    function structureField(label: String, type: haxe.macro.Type,
        name: String): Null<haxe.macro.Type.ClassField> {
      final field = anonymousField(label, type, name);
      if (field == null)
        fail('metadata fingerprint', '$label: structure field $name', 'none');
      return field;
    }
    final fableApi = Context.getType('inc.FableProbe.FableApi');
    switch fableApi {
      case TType(ref, _):
        final pick = structureField('typedef structure field', ref.get().type,
          'pick');
        if (pick != null)
          parameterCycle('metadata of a type parameter of a typedef structure field',
            ofType(fableApi), pick.params);
      default:
        fail('metadata fingerprint', 'typedef inc.FableProbe.FableApi',
          Std.string(fableApi));
    }
    final fable = Context.getType('inc.FableProbe');
    switch fable {
      case TInst(ref, _):
        for (field in ref.get().statics.get())
          switch field.name {
            case 'call':
              final sel = structureField('structure in an argument',
                field.type, 'sel');
              if (sel != null)
                parameterCycle('metadata of a type parameter of a structure field in an argument',
                ofType(fable), sel.params);
            case 'wide':
              final sel = structureField('structure in an argument',
                field.type, 'sel');
              if (sel != null)
                constraintCycle('constraint of a type parameter of a structure field',
                ofType(fable), sel.params, 'w');
            default:
          }
      default:
        fail('metadata fingerprint', 'class inc.FableProbe', Std.string(fable));
    }
    // genes-f8vc.9.26, L6: a member that the walk adds late (not in the
    // generator's list) carries its declaration text in the final member
    // list; a listed member does not, because its fingerprint holds it.
    function lateCycle(label: String, member: genes.Module.Member,
        meta: haxe.macro.Type.MetaAccess): Void {
      cycleText('late $label',
        () -> genes.incremental.ModuleFingerprint.members([member], _ -> false),
        meta);
      final listed = () ->
        genes.incremental.ModuleFingerprint.members([member], _ -> true);
      final before = listed();
      meta.add(':probe.mark', arg('a'), pos);
      expectText('listed $label: no declaration text', before, listed());
      meta.remove(':probe.mark');
    }
    final late = Context.getType('inc.LateEnum');
    switch late {
      case TEnum(ref, _):
        final enm = ref.get();
        lateCycle('enum', genes.Module.Member.MEnum(enm, []), enm.meta);
        final item = enm.constructs.get('Item');
        if (item == null)
          fail('metadata fingerprint', 'constructor inc.LateEnum.Item', 'none');
        else {
          lateCycle('enum constructor', genes.Module.Member.MEnum(enm, []),
            item.meta);
          final field = anonymousField('late enum', item.type, 'q');
          if (field == null)
            fail('metadata fingerprint', 'late enum: anonymous field q',
              'none');
          else
            lateCycle('enum anonymous field',
              genes.Module.Member.MEnum(enm, []), field.meta);
        }
      default:
        fail('metadata fingerprint', 'enum inc.LateEnum', Std.string(late));
    }
    final lateBox = Context.getType('inc.LateEnum.LateBox');
    switch lateBox {
      case TInst(ref, _):
        final cls = ref.get();
        lateCycle('class', genes.Module.Member.MClass(cls, [], []), cls.meta);
        final field = constraintField(cls.params, 'lb');
        if (field == null)
          fail('metadata fingerprint', 'late class: constraint field lb',
            'none');
        else
          lateCycle('class constraint field',
            genes.Module.Member.MClass(cls, [], []), field.meta);
        if (cls.params.length == 0)
          fail('metadata fingerprint', 'late class: a type parameter', 'none');
        else
          switch cls.params[0].t {
            case TInst(param, _):
              lateCycle('class type parameter metadata',
                genes.Module.Member.MClass(cls, [], []), param.get().meta);
            default:
              fail('metadata fingerprint', 'late class: a type parameter',
                Std.string(cls.params[0].t));
          }
      default:
        fail('metadata fingerprint', 'class inc.LateEnum.LateBox',
          Std.string(lateBox));
    }
    // genes-f8vc.9.27: every declaration that Haxe typed is in a metadata
    // text, whichever printer reads it. After dead-code elimination,
    // `ModuleFingerprint.unlisted` holds each declaration that is in no
    // generator list (M2a: the `@:ts.type` of a removed class; M2b: the
    // `:value` metadata of a removed static of an enum abstract), and adds
    // nothing for a listed one. Before the passes after typing,
    // `ModuleFingerprint.addDeclaration` gives the text whose digest
    // `GenerationChangeSet.compareMetadata` compares between requests.
    function moduleTypeOf(type: haxe.macro.Type): haxe.macro.Type.ModuleType {
      return switch type {
        case TInst(ref, _): TClassDecl(ref);
        case TEnum(ref, _): TEnumDecl(ref);
        case TType(ref, _): TTypeDecl(ref);
        case TAbstract(ref, _): TAbstract(ref);
        default: throw 'not a declaration: $type';
      }
    }
    function unlistedOf(type: haxe.macro.Type): () -> String
      return () -> genes.incremental.ModuleFingerprint.unlisted([type],
        _ -> false);
    function digestOf(type: haxe.macro.Type): () -> String
      return () -> {
        final buffer = new StringBuf();
        genes.incremental.ModuleFingerprint.addDeclaration(buffer,
          moduleTypeOf(type));
        buffer.toString();
      };
    final tsTyped = Context.getType('inc.TsTyped');
    switch tsTyped {
      case TInst(ref, _):
        cycleText('unlisted class', unlistedOf(tsTyped), ref.get().meta);
        cycleText('metadata digest of a class', digestOf(tsTyped),
          ref.get().meta);
        final listedText = genes.incremental.ModuleFingerprint.unlisted([tsTyped],
          _ -> true);
        expectText('a listed declaration adds no unlisted text', '',
          listedText);
      default:
        fail('metadata fingerprint', 'class inc.TsTyped', Std.string(tsTyped));
    }
    final shade = Context.getType('inc.Shade');
    switch shade {
      case TAbstract(ref, _):
        final impl = ref.get().impl;
        if (impl == null)
          fail('metadata fingerprint', 'inc.Shade: an implementation class',
            'none');
        else {
          final implType = haxe.macro.Type.TInst(impl, []);
          var light: Null<haxe.macro.Type.ClassField> = null;
          for (field in impl.get().statics.get())
            if (field.name == 'Light')
              light = field;
          if (light == null)
            fail('metadata fingerprint', 'inc.Shade: the static Light', 'none');
          else {
            cycleText('unlisted static of an enum abstract',
              unlistedOf(implType), light.meta);
            cycleText('metadata digest of a static of an enum abstract',
              digestOf(implType), light.meta);
          }
        }
      default:
        fail('metadata fingerprint', 'abstract inc.Shade', Std.string(shade));
    }
    switch Context.getType('inc.Shape') {
      case TEnum(ref, _):
        final circle = ref.get().constructs.get('Circle');
        if (circle == null)
          fail('metadata fingerprint', 'constructor inc.Shape.Circle', 'none');
        else
          cycleText('metadata digest of an enum constructor',
            digestOf(Context.getType('inc.Shape')), circle.meta);
      default:
        fail('metadata fingerprint', 'enum inc.Shape', 'another type');
    }
    switch chain {
      case TType(ref, _):
        final field = anonymousField('digest', ref.get().type, 'x');
        if (field == null)
          fail('metadata fingerprint', 'digest: anonymous field x', 'none');
        else
          cycleText('metadata digest of a structure field', digestOf(chain),
            field.meta);
      default:
    }
    switch lateBox {
      case TInst(ref, _):
        parameterCycle('metadata digest of a type parameter',
          digestOf(lateBox), ref.get().params);
        constraintCycle('metadata digest of a constraint structure field',
          digestOf(lateBox), ref.get().params, 'lb');
      default:
    }
    // `:keep` is left out of the digest only: Genes adds it after the
    // comparison (`BEFORE_DCE_EXCLUDED_META`), and `of` still holds it.
    switch target {
      case TInst(ref, _):
        final cls = ref.get();
        final digestBefore = digestOf(target)();
        final ofBefore = ofType(target)();
        ref.get().meta.add(':keep', [], pos);
        expectText('metadata digest leaves out :keep', digestBefore,
          digestOf(target)());
        expectDifferent('fingerprint holds :keep', ofBefore, ofType(target)());
        // Verify `metaTextPair` + precomputed `addClassDeclaration` +
        // `ofDeclarations` stay byte-identical across `:keep`, multiline block
        // expressions, quote-escaped strings, int suffixes, safe field chains,
        // casts, and dotted-call metadata arguments, and lock `fastPrintExpr`
        // parity against `ExprTools.toString`.
        final multiExpr = Context.parse('{ var a = 1; a; }', pos);
        final quoteExpr: haxe.macro.Expr = {
          expr: EConst(CString('"low" | \'high\'', SingleQuotes)),
          pos: pos
        };
        final suffixExpr: haxe.macro.Expr = {
          expr: EConst(CInt('42', 'i64')),
          pos: pos
        };
        final safeFieldExpr: haxe.macro.Expr = {
          expr: EField({expr: EConst(CIdent('a')), pos: pos}, 'b', Safe),
          pos: pos
        };
        final castExpr: haxe.macro.Expr = {
          expr: ECast({expr: EConst(CString('auto', DoubleQuotes)), pos: pos},
            null),
          pos: pos
        };
        final callExpr = Context.parse('genes.js.Async.build()', pos);
        final added: Array<{name: String, expr: haxe.macro.Expr}> = [
          {name: ':probeMulti', expr: multiExpr},
          {name: ':probeQuote', expr: quoteExpr},
          {name: ':probeSuffix', expr: suffixExpr},
          {name: ':probeSafeField', expr: safeFieldExpr},
          {name: ':probeCast', expr: castExpr},
          {name: ':probeCall', expr: callExpr}
        ];
        for (item in added)
          cls.meta.add(item.name, [item.expr], pos);
        final pair = genes.incremental.ModuleFingerprint.metaTextPair(cls.meta);
        expectText('metaTextPair.full matches metaText',
          genes.incremental.ModuleFingerprint.metaText(cls.meta), pair.full);
        for (item in added) {
          final expectedEntry = '@${item.name}(${haxe.macro.ExprTools.toString(item.expr)})';
          if (pair.full.indexOf(expectedEntry) < 0)
            fail('fastPrintExpr parity (${item.name})', expectedEntry,
              pair.full);
        }
        final directBuf = new StringBuf();
        genes.incremental.ModuleFingerprint.addClassDeclaration(directBuf, cls);
        final precomputedBuf = new StringBuf();
        genes.incremental.ModuleFingerprint.addClassDeclaration(precomputedBuf,
          cls, null, pair.beforeDce);
        expectText('addClassDeclaration with metaTextPair.beforeDce matches direct',
          directBuf.toString(), precomputedBuf.toString());
        expectText('ofDeclarations matches of',
          genes.incremental.ModuleFingerprint.of([target], ['d1'], ['e1']),
          genes.incremental.ModuleFingerprint.ofDeclarations([UDClass(cls)],
            ['d1'], ['e1']));
        // Verify `metaTextPair` newline-escaping branch when `:keep` is absent.
        cls.meta.remove(':keep');
        final pairNoKeep = genes.incremental.ModuleFingerprint.metaTextPair(cls.meta);
        expectText('metaTextPair.full (no :keep) matches metaText',
          genes.incremental.ModuleFingerprint.metaText(cls.meta),
          pairNoKeep.full);
        if (pairNoKeep.full.indexOf('\n') < 0)
          fail('multiline probe precondition', 'raw newline in full metaText',
            pairNoKeep.full);
        if (pairNoKeep.beforeDce.indexOf('\n') >= 0
          || pairNoKeep.beforeDce.indexOf('\\n') < 0)
          fail('metaTextPair.beforeDce escapes newlines',
            'escaped \\n without raw newline', pairNoKeep.beforeDce);
        final directNoKeep = new StringBuf();
        genes.incremental.ModuleFingerprint.addClassDeclaration(directNoKeep,
          cls);
        final preNoKeep = new StringBuf();
        genes.incremental.ModuleFingerprint.addClassDeclaration(preNoKeep,
          cls, null, pairNoKeep.beforeDce);
        expectText('addClassDeclaration (no :keep, multiline) matches direct',
          directNoKeep.toString(), preNoKeep.toString());
        for (item in added)
          cls.meta.remove(item.name);
      default:
    }
  }

  /** Returns every `.hx` file below `folder`, sorted. */
  static function haxeFiles(folder: String): Array<String> {
    final result = [];
    final entries = sys.FileSystem.readDirectory(folder);
    entries.sort((left, right) -> left < right ? -1 : left > right ? 1 : 0);
    for (entry in entries) {
      final path = haxe.io.Path.join([folder, entry]);
      if (sys.FileSystem.isDirectory(path))
        for (file in haxeFiles(path))
          result.push(file);
      else if (StringTools.endsWith(entry, '.hx'))
        result.push(path);
    }
    return result;
  }

  /** The rules that slice S1 added before any replay (items of the review of #243). */
  static function checkReplayRules(): Void {
    final epochs = [
      'app.Clean' => 'class:app.Clean@n:1',
      'app.Index' => 'class:app.Index@n:1',
      'app.Types' => 'typedef:app.Types@n:1'
    ];
    final fingerprints = ['app.Clean' => 'f-clean', 'app.Index' => 'f-index', 'app.Types' => 'f-types'];
    // Item 1: a failed same-object test anywhere falls back.
    store(epochs, fingerprints, [], []);
    expectFallback('a failed same-object test',
      GenerationCache.decide(facts(epochs, fingerprints, {
        failures: ['class:app.Other']
      })));
    // Item 1: a declaration without a proof, or with another proof, is dirty.
    expectDecision('a declaration without a same-object proof',
      GenerationCache.decide(facts(epochs, fingerprints, {
        proofs: ['app.Clean' => null]
      })), 'app.Clean',
      'a declaration has no same-object proof');
    expectDecision('a bucket written after the stored output',
      GenerationCache.decide(facts(epochs, fingerprints,
        {
          proofs: ['app.Clean' => 'class:app.Clean@7']
        })),
      'app.Clean',
      'a declaration object differs from the one that printed the stored output');
    expectDecision('equal proofs',
      GenerationCache.decide(facts(epochs, fingerprints)), 'app.Clean', null);
    // Item 3: no stamp, but present in the generator list with a changed
    // fingerprint: nothing shows that Haxe kept it, so the request falls back.
    final unstamped = epochs.copy();
    unstamped.set('app.Clean', '');
    final changed = fingerprints.copy();
    changed.set('app.Clean', 'f-clean-2');
    expectFallback('no stamp, present, changed fingerprint',
      GenerationCache.decide(facts(unstamped, changed)));
    expectDecision('no stamp, absent, changed fingerprint',
      GenerationCache.decide(facts(unstamped, changed, {
        absent: ['app.Clean']
      })), 'app.Clean', 'left the program');
    // Item 6: a module without an output file is in rule 6 too.
    store(epochs, fingerprints, [], [], ['app.Types']);
    final typesChanged = fingerprints.copy();
    typesChanged.set('app.Types', 'f-types-2');
    expectFallback('a module without an output file changed its fingerprint',
      GenerationCache.decide(facts(epochs, typesChanged)));
    // Item 4: a stored map source inside the folder where the paths part.
    store(epochs, fingerprints, [], [], null,
      {mapSources: ['/p/cand/rev-3/gen/app/Clean.hx']});
    expectDecision('a map source inside the stored parting folder',
      GenerationCache.decide(facts(epochs, fingerprints,
        {
          outputFolder: '/p/cand/rev-4/output'
        })),
      'app.Clean',
      'a source of its source maps is inside the folder where the output paths ' +
      'part: /p/cand/rev-3/gen/app/Clean.hx');
    expectDecision('the same output folder',
      GenerationCache.decide(facts(epochs, fingerprints)), 'app.Clean', null);
    store(epochs, fingerprints, [], [], null,
      {mapSources: ['/p/src/app/Clean.hx']});
    expectDecision('a map source outside the parting folders',
      GenerationCache.decide(facts(epochs, fingerprints, {
        outputFolder: '/p/cand/rev-4/output'
      })), 'app.Clean', null);
    expectText('parting folders', '/p/cand/rev-3,/p/cand/rev-4',
      GenerationCache.partingFolders('/p/cand/rev-3/output',
        '/p/cand/rev-4/output')
        .join(','));
    // Rule 10: a module that asked for a feature that emission adds.
    store(epochs, fingerprints, [], [], null, {
      answers: [GenerationCache.answerLine('feature', 'use.' + '$' + 'bind',
        '0')]
    });
    expectDecision('asked for a feature that emission adds',
      GenerationCache.decide(facts(epochs, fingerprints)), 'app.Clean',
      'asked for the feature use.' + '$' + 'bind, which emission can add');
    // Rule 11 (review of genes-ts #258): a module that recorded a question
    // that no later request can ask again is dirty, and the request still
    // applies the rules to every other module instead of falling back.
    store(epochs, fingerprints, [], [], null, {
      answers: [
        GenerationCache.answerLine('bodyParams', 'app.Clean#7',
          GenerationCache.UNKNOWN_ANSWER)
      ]
    });
    expectDecision('recorded a question that no later request can ask',
      GenerationCache.decide(facts(epochs, fingerprints)), 'app.Clean',
      'recorded the question bodyParams app.Clean#7, which no later request ' +
      'can ask again');
    // Item 7: compare and reuse do not use a cache of afterTyping measure.
    store(epochs, fingerprints, [], [], null, {underReuse: false});
    switch GenerationCache.decide(facts(epochs, fingerprints)) {
      case NoCache(_):
        cases++;
      case other:
        fail('a cache written with afterTyping measure', 'NoCache',
          Std.string(other));
    }
    GenerationCache.drop();
  }

  static function expectFallback(name: String, decision: CacheDecision): Void {
    switch decision {
      case Fallback(_):
        cases++;
      default:
        fail(name, 'Fallback', Std.string(decision));
    }
  }

  static function expectDecision(name: String, decision: CacheDecision,
      module: String, wantReason: Null<String>): Void {
    switch decision {
      case Rules(clean, dirty):
        expectState(name, wantReason == null, clean, dirty, module, wantReason);
      default:
        fail(name, 'Rules', Std.string(decision));
    }
  }

  static function store(epochs: Map<String, String>,
      fingerprints: Map<String, String>, globalReads: Array<String>,
      reads: Map<String, Array<String>>, ?inventoryOnly: Array<String>,
      ?options: StoreOptions): Void {
    final modules = new Map<String, CachedModule>();
    final others = new Map<String, CachedInventoryModule>();
    final skip = inventoryOnly == null ? [] : inventoryOnly;
    for (module => text in epochs) {
      if (skip.indexOf(module) >= 0) {
        others.set(module,
          {epochs: text, fingerprint: fingerprints.get(module)});
        continue;
      }
      final read = reads.get(module);
      modules.set(module, {
        epochs: text,
        fingerprint: fingerprints.get(module),
        witnesses: read == null ? [] : [
          for (name in read)
            {module: name, epochs: epochs.get(name)}
        ],
        usedHaxePrinter: false,
        files: [],
        warnings: [],
        proofs: proofOf(module),
        members: '',
        rootFlags: '',
        answers: options != null
        && options.answers != null ? options.answers : [],
        additions: [],
        publicEntries: [],
        mapSources: options != null
        && options.mapSources != null ? options.mapSources : [],
        visits: [],
        runtimeRequests: null,
        initial: null,
        reactRefreshComponents: null
      });
    }
    GenerationCache.commit(KEY, DIGEST, [
      for (name in globalReads)
        {module: name, epochs: epochs.get(name)}
    ],
      modules,
      others, options != null && options.outputFolder != null ? options.outputFolder : OUTPUT, options == null
      || options.underReuse != false);
  }

  /** The made-up same-object proof text of one module. */
  static function proofOf(module: String): String {
    return 'class:$module@1';
  }

  static function facts(epochs: Map<String, String>,
      fingerprints: Map<String, String>,
      ?options: FactOptions): CacheRequestFacts {
    final absent = options != null
      && options.absent != null ? options.absent : [];
    final proofs = options != null
      && options.proofs != null ? options.proofs : new Map();
    return {
      present: module -> epochs.exists(module) && absent.indexOf(module) < 0,
      proofs: module ->
        proofs.exists(module) ? proofs.get(module) : proofOf(module),
      sameObjectFailures: options != null
      && options.failures != null ? options.failures : [],
      outputFolder: options != null
      && options.outputFolder != null ? options.outputFolder : OUTPUT,
      needsReuseCache: true,
      sessionKey: KEY,
      reservedNameDigest: DIGEST,
      rootModule: 'app.Index',
      fingerprint: module -> {
        final known = fingerprints.get(module);
        known == null ? '' : known;
      },
      epochs: module -> {
        final known = epochs.get(module);
        known == null ? '' : known;
      }
    };
  }

  static function expectState(name: String, wantClean: Bool,
      clean: Map<String, Bool>, dirty: Map<String, String>, module: String,
      wantReason: Null<String>): Void {
    cases++;
    final isClean = clean.exists(module);
    final reason = dirty.get(module);
    if (isClean != wantClean || reason != wantReason)
      fail(name, wantClean ? 'clean' : 'dirty ($wantReason)',
        isClean ? 'clean' : 'dirty ($reason)');
  }

  static function expectRefusal(name: String, wanted: Null<String>,
      generation: GenerationReuse, afterTyping: AfterTypingReuse): Void {
    cases++;
    final refusal = IncrementalRequest.generationRefusal({
      path: '/probe/request.json',
      programDigest: 'probe',
      kind: Full,
      afterTyping: afterTyping,
      generation: generation
    });
    final code = refusal == null ? null : IncrementalRequest.refusalCode(refusal);
    if (code != wanted)
      fail(name, Std.string(wanted), Std.string(code));
  }

  static function expectText(name: String, wanted: String,
      actual: String): Void {
    cases++;
    if (actual != wanted)
      fail(name, wanted, actual);
  }

  static function expectBool(name: String, wanted: Bool, actual: Bool): Void {
    cases++;
    if (actual != wanted)
      fail(name, Std.string(wanted), Std.string(actual));
  }

  static function expectDifferent(name: String, other: String,
      actual: String): Void {
    cases++;
    if (actual == other)
      fail(name, 'a text other than ${other}', actual);
  }

  /**
   * Verifies that `WarmFeatureGuard`'s `:genes.generate(N, nonce, key)`
   * validator rejects copied foreign-declaration stamps and old
   * macro-interpreter nonces, picks the oldest valid stamp regardless of
   * prepend order, and that `GenerationChangeSet.provenDeclarationStamp`
   * rejects `Twin`-style same-object failures, duplicate keys, and `@:rtti`
   * aborts.
   */
  static function checkWarmGuardStamps(): Void {
    final pos = Context.currentPos();
    function makeMeta(entries: Array<haxe.macro.Expr.MetadataEntry>): haxe.macro.Type.MetaAccess {
      return {
        get: () -> entries,
        extract: name -> [for (e in entries) if (e.name == name) e],
        add: (_, _, _) -> {},
        remove: _ -> {},
        has: name -> {
          for (e in entries)
            if (e.name == name)
              return true;
          false;
        }
      };
    }
    function genEntry(gen: Int, nonce: String,
        key: String): haxe.macro.Expr.MetadataEntry {
      return {
        name: ':genes.generate',
        params: [
          {expr: EConst(CInt(Std.string(gen))), pos: pos},
          {expr: EConst(CString(nonce, DoubleQuotes)), pos: pos},
          {expr: EConst(CString(key, DoubleQuotes)), pos: pos}
        ],
        pos: pos
      };
    }
    final legacyOnly = makeMeta([
      {
        name: ':genes.generate',
        params: [{expr: EConst(CInt('3')), pos: pos}],
        pos: pos
      }
    ]);
    expectBool('legacy 1-arg stamp is rejected', false,
      genes.WarmFeatureGuard.hasValidGenerationStamp(legacyOnly, 'nonce-new',
        'class:app.Clone'));
    final copiedFromOwner = makeMeta([genEntry(1, 'nonce-new',
      'class:app.Owner')]);
    expectBool('foreign declKey stamp (Clone pattern) is rejected', false,
      genes.WarmFeatureGuard.hasValidGenerationStamp(copiedFromOwner,
        'nonce-new', 'class:app.Clone'));
    final oldInterpreter = makeMeta([genEntry(3, 'nonce-old', 'class:app.A')]);
    expectBool('old interpreter nonce collision at same generation is rejected',
      false,
      genes.WarmFeatureGuard.hasValidGenerationStamp(oldInterpreter,
        'nonce-new', 'class:app.A'));
    final mixedAndPrepended = makeMeta([
      genEntry(5, 'nonce-new', 'class:app.A'),
      genEntry(1, 'nonce-old', 'class:app.A'),
      genEntry(2, 'nonce-new', 'class:app.Other'),
      genEntry(3, 'nonce-new', 'class:app.A')
    ]);
    expectBool('valid current-nonce matching-key stamp is accepted', true,
      genes.WarmFeatureGuard.hasValidGenerationStamp(mixedAndPrepended,
        'nonce-new', 'class:app.A'));
    expectText('oldest valid stamp selects minimum generation ignoring foreign/old',
      'nonce-new:3', @:privateAccess
      genes.WarmFeatureGuard.oldestGenerationStamp(mixedAndPrepended,
        'nonce-new', 'class:app.A') ?? 'null');

    final prevRequest = @:privateAccess GenerationChangeSet.requestNumber;
    final prevRtti = @:privateAccess GenerationChangeSet.rttiAborted;
    final prevStamps = @:privateAccess GenerationChangeSet.declarationStamps;
    final prevDups = @:privateAccess GenerationChangeSet.duplicateDeclarationKeys;
    final prevProofs = @:privateAccess GenerationChangeSet.objectProofs;
    final prevFailures = @:privateAccess GenerationChangeSet.objectFailures;
    try {
      @:privateAccess GenerationChangeSet.requestNumber = 2;
      @:privateAccess GenerationChangeSet.rttiAborted = false;
      @:privateAccess GenerationChangeSet.declarationStamps = ['class:app.Twin' => 'n:1'];
      @:privateAccess GenerationChangeSet.duplicateDeclarationKeys = new Map();
      @:privateAccess GenerationChangeSet.objectProofs = ['class:app.Twin' => '1'];
      @:privateAccess GenerationChangeSet.objectFailures = new Map();
      expectText('provenDeclarationStamp returns epoch@proof when proven',
        'n:1@1',
        GenerationChangeSet.provenDeclarationStamp('class:app.Twin') ?? 'null');
      GenerationChangeSet.recordSameObject('class:app.Twin', false, 1);
      expectText('provenDeclarationStamp rejects Twin sameObject failure',
        'null',
        GenerationChangeSet.provenDeclarationStamp('class:app.Twin') ?? 'null');
      @:privateAccess GenerationChangeSet.objectProofs = ['class:app.Twin' => '1'];
      @:privateAccess GenerationChangeSet.objectFailures = new Map();
      @:privateAccess GenerationChangeSet.duplicateDeclarationKeys = ['class:app.Twin' => true];
      expectText('provenDeclarationStamp rejects duplicate key', 'null',
        GenerationChangeSet.provenDeclarationStamp('class:app.Twin') ?? 'null');
      @:privateAccess GenerationChangeSet.duplicateDeclarationKeys = new Map();
      @:privateAccess GenerationChangeSet.rttiAborted = true;
      expectText('provenDeclarationStamp rejects after wave-2 @:rtti abort',
        'null',
        GenerationChangeSet.provenDeclarationStamp('class:app.Twin') ?? 'null');
    } catch (error:haxe.Exception) {
      @:privateAccess GenerationChangeSet.requestNumber = prevRequest;
      @:privateAccess GenerationChangeSet.rttiAborted = prevRtti;
      @:privateAccess GenerationChangeSet.declarationStamps = prevStamps;
      @:privateAccess GenerationChangeSet.duplicateDeclarationKeys = prevDups;
      @:privateAccess GenerationChangeSet.objectProofs = prevProofs;
      @:privateAccess GenerationChangeSet.objectFailures = prevFailures;
      throw error;
    }
    @:privateAccess GenerationChangeSet.requestNumber = prevRequest;
    @:privateAccess GenerationChangeSet.rttiAborted = prevRtti;
    @:privateAccess GenerationChangeSet.declarationStamps = prevStamps;
    @:privateAccess GenerationChangeSet.duplicateDeclarationKeys = prevDups;
    @:privateAccess GenerationChangeSet.objectProofs = prevProofs;
    @:privateAccess GenerationChangeSet.objectFailures = prevFailures;
  }

  /**
   * Regression tests for Slice 6 caching helpers:
   * - `ModuleFingerprint.recordClassRefName` preserves unique `ref.toString()`
   *   mappings and marks colliding keys as `null` so `addClass` falls back to
   *   `ref.get()`.
   * - `OutputTransaction.safeScope` and `Generator.sentinelKeyFor` preserve
   *   exact SHA-256 outputs across cache miss and cache hit.
   */
  static function checkSlice6Caching(): Void {
    final map = new Map<String, Null<String>>();
    genes.incremental.ModuleFingerprint.recordClassRefName(map, 'app.Box',
      'app.Box.Box');
    expectText('recordClassRefName stores unique mapping', 'app.Box.Box',
      map.get('app.Box') ?? 'null');
    genes.incremental.ModuleFingerprint.recordClassRefName(map, 'app.Box',
      'app.Box.Box');
    expectText('recordClassRefName is idempotent for same fullName',
      'app.Box.Box', map.get('app.Box') ?? 'null');
    genes.incremental.ModuleFingerprint.recordClassRefName(map, 'app.Box',
      'app.Other.Box');
    expectText('recordClassRefName marks collision as null', 'null',
      map.get('app.Box') ?? 'null');
    genes.incremental.ModuleFingerprint.recordClassRefName(map, 'app.Box',
      'app.Box.Box');
    expectText('recordClassRefName keeps collision poisoned as null', 'null',
      map.get('app.Box') ?? 'null');

    final expectedScope = 'index.tsx-' + haxe.crypto.Sha256.encode('index.tsx');
    final scopeMiss = @:privateAccess genes.OutputTransaction.safeScope('index.tsx');
    final scopeHit = @:privateAccess genes.OutputTransaction.safeScope('index.tsx');
    expectText('OutputTransaction.safeScope exact SHA-256 on miss',
      expectedScope, scopeMiss);
    expectText('OutputTransaction.safeScope exact SHA-256 on hit',
      expectedScope, scopeHit);

    final samplePath = '/tmp/genes-slice6-sentinel/out/index.tsx';
    final expectedSentinel = haxe.crypto.Sha256.encode(samplePath)
      .substr(0, 20);
    final sentinelMiss = @:privateAccess genes.Generator.sentinelKeyFor(samplePath);
    final sentinelHit = @:privateAccess genes.Generator.sentinelKeyFor(samplePath);
    expectText('Generator.sentinelKeyFor exact SHA-256 on miss',
      expectedSentinel, sentinelMiss);
    expectText('Generator.sentinelKeyFor exact SHA-256 on hit',
      expectedSentinel, sentinelHit);

    // Exercise bounded 64-entry cache reset on both SHA-256 memos without
    // altering outputs after rollover.
    for (i in 0...70) {
      @:privateAccess genes.OutputTransaction.safeScope('roll-$i.ts');
      @:privateAccess genes.Generator.sentinelKeyFor('/tmp/genes-s6-roll-$i/out.ts');
    }
    expectText('OutputTransaction.safeScope exact SHA-256 after cap reset',
      expectedScope,
      @:privateAccess genes.OutputTransaction.safeScope('index.tsx'));
    expectText('Generator.sentinelKeyFor exact SHA-256 after cap reset',
      expectedSentinel,
      @:privateAccess genes.Generator.sentinelKeyFor(samplePath));
  }

  /**
   * Regression tests for Slice 7 optimizations:
   * - Direct typed `ModuleRequest.encodeCacheFactsPayload` JSON serializer
   *   matches `haxe.Json.stringify` and round-trips through `decodeCacheFacts`
   *   for plain paths, Windows backslashes, quotes, control chars, UTF-8,
   *   and non-finite floats.
   * - `ModuleRequest.importFilesOf` deduplicates same-directory sources
   *   without altering the sorted `import.hx` result.
   * - `AfterTypingPasses` wave unwrap bracket shares one unwrap inside the
   *   bracket, re-unwraps on length mismatch, and resets outside the bracket.
   * - `ProgramRoots.hasBeginListed` / `declarationless` fast-return empty.
   */
  static function checkSlice7(): Void {
    final digests = new Map<String,
      genes.incremental.ModuleRequest.SourceContent>();
    digests.set('/proj/src/mr/Button.hx', {
      digest: 'abc123',
      stat: {
        size: 412,
        mtime: 1763190000123.5,
        ctime: 1763190000456.0,
        ino: 987654,
        readAt: 1763190001000.25
      }
    });
    digests.set('C:\\work\\café\\"q"\n\r\t\x08\x0c\x01\\A.hx', {
      digest: 'missing',
      stat: null
    });
    final alone = ['/proj/src/mr/Alone.hx'];
    final roots = ['mr.Button'];
    final deferred = ['/proj/src/mr/Def"1.hx'];
    final encoded = genes.incremental.ModuleRequest.encodeCacheFactsPayload(2,
      'def-key', 'proc-token', digests, alone, roots, deferred);
    final decoded = @:privateAccess genes.incremental.ModuleRequest.decodeCacheFacts(encoded);
    if (decoded == null) {
      fail('encodeCacheFactsPayload round-trip', 'non-null CacheFacts', 'null');
    } else {
      expectText('encodeCacheFactsPayload defines', 'def-key', decoded.defines);
      expectText('encodeCacheFactsPayload process', 'proc-token',
        decoded.process);
      expectText('encodeCacheFactsPayload typed count', '2',
        Std.string(decoded.typed.length));
      expectText('encodeCacheFactsPayload sorted key 0',
        '/proj/src/mr/Button.hx', decoded.typed[0].file);
      expectText('encodeCacheFactsPayload sorted key 1 (escaped)',
        'C:\\work\\café\\"q"\n\r\t\x08\x0c\x01\\A.hx', decoded.typed[1].file);
      expectText('encodeCacheFactsPayload stat size', '412',
        decoded.typed[0].content.stat == null ? 'null' : Std.string(decoded.typed[0].content.stat.size));
      expectText('encodeCacheFactsPayload deferred escaped',
        '/proj/src/mr/Def"1.hx', decoded.deferred.join(','));
    }
    final expectedJson = haxe.Json.stringify({
      format: 2,
      defines: 'def-key',
      process: 'proc-token',
      typed: ([
        [
          '/proj/src/mr/Button.hx',
          'abc123',
          412,
          1763190000123.5,
          1763190000456.0,
          987654,
          1763190001000.25
        ],
        ['C:\\work\\café\\"q"\n\r\t\x08\x0c\x01\\A.hx', 'missing']
      ] : Array<Array<Dynamic>>),
      typedAlone: alone,
      leftoverRoots: roots,
      deferred: deferred
    }) + '\n';
    expectText('encodeCacheFactsPayload matches Json.stringify parsed value',
      haxe.Json.stringify(haxe.Json.parse(expectedJson)),
      haxe.Json.stringify(haxe.Json.parse(encoded)));

    final nonFiniteDigests = new Map<String,
      genes.incremental.ModuleRequest.SourceContent>();
    nonFiniteDigests.set('/proj/src/BadFloat.hx', {
      digest: 'f1',
      stat: {
        size: 1,
        mtime: Math.NaN,
        ctime: Math.POSITIVE_INFINITY,
        ino: 2,
        readAt: Math.NEGATIVE_INFINITY
      }
    });
    nonFiniteDigests.set('/proj/src/Zero🚀\x00"q".hx', {
      digest: 'z0',
      stat: {
        size: 0,
        mtime: 0.0,
        ctime: 0.0,
        ino: 0,
        readAt: 0.0
      }
    });
    final nonFiniteEncoded = genes.incremental.ModuleRequest.encodeCacheFactsPayload(2,
      'k', 'p', nonFiniteDigests, [], [], []);
    final parsedNonFinite: Dynamic = haxe.Json.parse(nonFiniteEncoded);
    final typedRows: Array<Dynamic> = Reflect.field(parsedNonFinite, 'typed');
    final badRow: Array<Dynamic> = typedRows[0];
    final zeroRow: Array<Dynamic> = typedRows[1];
    expectText('encodeCacheFactsPayload encodes NaN as null', 'null',
      Std.string(badRow[3]));
    expectText('encodeCacheFactsPayload encodes +Inf as null', 'null',
      Std.string(badRow[4]));
    expectText('encodeCacheFactsPayload encodes -Inf as null', 'null',
      Std.string(badRow[6]));
    expectText('encodeCacheFactsPayload preserves 4-byte UTF-8 and NUL',
      '/proj/src/Zero🚀\x00"q".hx', Std.string(zeroRow[0]));
    expectText('encodeCacheFactsPayload encodes 0.0 cleanly', '0',
      Std.string(zeroRow[3]));
    final emptyEncoded = genes.incremental.ModuleRequest.encodeCacheFactsPayload(2,
      '', '', new Map(), [], [], []);
    expectText('encodeCacheFactsPayload empty digests',
      '{"format":2,"defines":"","process":"","typed":[],"typedAlone":[],"leftoverRoots":[],"deferred":[]}\n',
      emptyEncoded);

    // `ModuleRequest.importFilesOf` deduplication parity.
    expectText('importFilesOf empty list', '',
      genes.incremental.ModuleRequest.importFilesOf([]).join(','));
    final sampleA = 'src/genes/Generator.hx';
    final sampleB = 'src/genes/Module.hx';
    final sampleSub = 'src/genes/incremental/ModuleRequest.hx';
    final singleImports = genes.incremental.ModuleRequest.importFilesOf([sampleA]);
    final dupImports = genes.incremental.ModuleRequest.importFilesOf([sampleA, sampleB]);
    expectText('importFilesOf dedupes same-directory sources',
      singleImports.join('\n'), dupImports.join('\n'));
    final dotEdgeImports = genes.incremental.ModuleRequest.importFilesOf(['src/genes/.', sampleA]);
    expectText('importFilesOf does not skip file after trailing dot segment',
      singleImports.join('\n'), dotEdgeImports.join('\n'));
    final nestedImports = genes.incremental.ModuleRequest.importFilesOf([sampleA, sampleSub, sampleB]);
    final nestedDirect = genes.incremental.ModuleRequest.importFilesOf([sampleSub]);
    expectText('importFilesOf nested directory includes parent imports',
      nestedDirect.join('\n'), nestedImports.join('\n'));

    // `AfterTypingPasses` wave unwrap bracket lifecycle.
    final typeOne: Array<haxe.macro.Type.ModuleType> = switch Context.getType('inc.TsTyped') {
      case TInst(ref, _): [TClassDecl(ref)];
      default: [];
    };
    final typeTwo: Array<haxe.macro.Type.ModuleType> = switch Context.getType('inc.Shade') {
      case TAbstract(ref, _): typeOne.concat([TAbstract(ref)]);
      default: typeOne;
    };
    genes.AfterTypingPasses.endWaveUnwrap();
    final outside1 = genes.AfterTypingPasses.unwrapWave(typeOne);
    final outside2 = genes.AfterTypingPasses.unwrapWave(typeOne);
    expectText('unwrapWave outside bracket returns fresh array', 'true',
      Std.string(outside1 != outside2));
    genes.AfterTypingPasses.beginWaveUnwrap();
    final inside1 = genes.AfterTypingPasses.unwrapWave(typeOne);
    final inside2 = genes.AfterTypingPasses.unwrapWave(typeOne);
    expectText('unwrapWave inside bracket reuses cached array', 'true',
      Std.string(inside1 == inside2));
    final insideDifferentLen = genes.AfterTypingPasses.unwrapWave(typeTwo);
    expectText('unwrapWave re-unwraps on length mismatch',
      Std.string(typeTwo.length), Std.string(insideDifferentLen.length));
    genes.AfterTypingPasses.endWaveUnwrap();
    final afterEnd = genes.AfterTypingPasses.unwrapWave(typeOne);
    expectText('unwrapWave after endWaveUnwrap returns fresh array', 'true',
      Std.string(afterEnd != inside1));

    // `ProgramRoots.hasBeginListed` / `declarationless` empty fast path.
    final prevBeginListed = @:privateAccess genes.incremental.ProgramRoots.beginListed;
    try {
      @:privateAccess genes.incremental.ProgramRoots.beginListed = new Map();
      expectText('ProgramRoots.hasBeginListed false when empty', 'false',
        Std.string(genes.incremental.ProgramRoots.hasBeginListed()));
      expectText('ProgramRoots.declarationless empty fast path', '0',
        Std.string(genes.incremental.ProgramRoots.declarationless(['inc.TsTyped'])
          .length));
    } catch (error:haxe.Exception) {
      @:privateAccess genes.incremental.ProgramRoots.beginListed = prevBeginListed;
      throw error;
    }
    @:privateAccess genes.incremental.ProgramRoots.beginListed = prevBeginListed;
  }

  /**
   * Regression tests for Slice 8 (`genes-f8vc.14.34`):
   * - `JsonWriter` typed report encoders match `haxe.Json.stringify` for
   *   `AfterTypingReport`, `ShadowReport`, `ModuleRequestReport`, and
   *   `ModuleRecordsReport` (populated, empty, nullable, indentation depths,
   *   trailing newlines, raw RFC-8259 escapes, and non-finite floats).
   * - `GenerationChangeSet.requestTypeParamMask` lifecycle guards and
   *   `WarmFeatureGuard.clearTypeParamUsed` `:realPath` non-aliasing.
   * - `ModuleFingerprint.add*DeclarationWithMask` text parity and exact
   *   bitmasks, plus `metaTextPair` single-pass parity with `:keep`,
   *   `EXCLUDED_META`, and multiline/deduplicated metadata.
   * - `CallableSignaturePlan.build`/`merge`/`local` `EMPTY` and sibling
   *   `TAnonymous` free-parameter traversal.
   * - `ModuleRequest.importFilesOf` bare `.` / `..` handling.
   */
  static function checkSlice8(): Void {
    final work: genes.incremental.RequestMeasure.RequestWorkCounts = {
      afterTypingDeclarations: 10,
      generateDeclarations: 20,
      bodyReads: 3,
      bodyFunctions: 2,
      printerNodes: 40,
      plannerNodes: 50,
      factNodes: 60,
      recordsRead: 7,
      recordsWritten: 8
    };
    final measure: genes.incremental.RequestMeasure.RequestMeasureReport = {
      format: 1,
      cpuMs: 12.34,
      words: 1234567.0,
      minorCollections: 5,
      processCpuStartMs: 1.5,
      processCpuEndMs: 13.84,
      unnamedCpuMs: 0.25,
      work: work,
      phases: [
        {
          name: 'genes.init',
          calls: 1,
          cpuMs: 1.25,
          words: 50000.0,
          work: work
        },
        {
          name: 'genes.emit."quoted"\nline',
          calls: 2,
          cpuMs: Math.NaN,
          words: Math.POSITIVE_INFINITY,
          work: work
        }
      ]
    };
    final emptyPhasesMeasure: genes.incremental.RequestMeasure.RequestMeasureReport = {
      format: 1,
      cpuMs: 0.0,
      words: Math.NEGATIVE_INFINITY,
      minorCollections: 0,
      processCpuStartMs: 0.0,
      processCpuEndMs: 0.0,
      unnamedCpuMs: 0.0,
      work: work,
      phases: []
    };

    // 1. AfterTypingReport (1-space indent: populated + empty/null/escapes).
    final afterTyping: genes.incremental.GenerationChangeSet.AfterTypingReport = {
      format: 3,
      request: 4,
      nonce: 'abc"123\\x\x08\x0c\r\t\n\x01',
      mode: 'reuse',
      reason: null,
      session: 'same',
      droppedRecords: 0,
      declarations: 100,
      classes: 50,
      typedAgain: 2,
      arrivedStamped: 98,
      foreignStamps: 0,
      typedAgainModules: ['mr.Button', 'mr."Quoted"'],
      typedAgainModuleCount: 2,
      stampMs: 1.23,
      sessionKeyMs: 2.34,
      memberListMs: 0.45,
      walkMs: 3.56,
      keptBodyReads: 0,
      passTimes: [
        {
          pass: 'publicSurface',
          classMs: 0.5,
          declarationsMs: 0.25
        }
      ],
      passesComplete: true,
      passes: [
        {
          pass: 'publicSurface',
          records: 10,
          kept: 9,
          rejected: 1,
          rejectedByReason: {
            noRecord: 0,
            typedAgain: 1,
            stampNamesOtherDeclaration: 0,
            stampDiffers: 0,
            otherObject: 0,
            membersChanged: 0
          },
          rejectExamples: [{key: 'class:mr.Button', reason: 'typedAgain'}],
          skipped: 9,
          worked: 1,
          written: 1,
          compareFailures: [],
          compareFailureCount: 0,
          compareQueries: 0,
          compareExplained: 1,
          compareExplainedExamples: ['ok\tline'],
          sameObjectTested: 9,
          sameObjectMs: 0.12,
          agedOut: 0,
          uncommitted: 0,
          replayMs: 0.34,
          fullWork: null,
          decisionMs: 0.56,
          workMs: 0.78
        }
      ]
    };
    final encodedAT = genes.incremental.JsonWriter.encodeAfterTypingReport(afterTyping);
    expectText('JsonWriter.encodeAfterTypingReport matches Json.stringify',
      haxe.Json.stringify(haxe.Json.parse(haxe.Json.stringify(afterTyping,
        null, ' ')
        + '\n')),
      haxe.Json.stringify(haxe.Json.parse(encodedAT)));
    expectText('JsonWriter.encodeAfterTypingReport uses 1-space indent',
      'true',
      Std.string(StringTools.startsWith(encodedAT, '{\n "format": 3,')));
    expectText('JsonWriter.encodeAfterTypingReport ends with newline', 'true',
      Std.string(StringTools.endsWith(encodedAT, '\n}\n')));
    expectText('JsonWriter.encodeAfterTypingReport nested indent depth 2..5',
      'true',
      Std.string(encodedAT.indexOf('\n  {\n   "pass": "publicSurface",') >= 0
        && encodedAT.indexOf('\n   "rejectedByReason": {\n    "noRecord": 0,') >= 0
        && encodedAT.indexOf('\n    {\n     "key": "class:mr.Button",') >= 0));
    expectText('JsonWriter.encodeAfterTypingReport raw RFC-8259 escapes',
      'true',
      Std.string(encodedAT.indexOf('abc\\"123\\\\x\\b\\f\\r\\t\\n\\u0001') >= 0));

    final emptyAT: genes.incremental.GenerationChangeSet.AfterTypingReport = {
      format: 3,
      request: 0,
      nonce: '',
      mode: 'off',
      reason: 'off\x00',
      session: 'none',
      droppedRecords: 0,
      declarations: 0,
      classes: 0,
      typedAgain: 0,
      arrivedStamped: 0,
      foreignStamps: 0,
      typedAgainModules: [],
      typedAgainModuleCount: 0,
      stampMs: Math.NEGATIVE_INFINITY,
      sessionKeyMs: 0.0,
      memberListMs: 0.0,
      walkMs: 0.0,
      keptBodyReads: 0,
      passTimes: [],
      passesComplete: false,
      passes: []
    };
    final encodedEmptyAT = genes.incremental.JsonWriter.encodeAfterTypingReport(emptyAT);
    expectText('JsonWriter.encodeAfterTypingReport empty matches Json.stringify',
      haxe.Json.stringify(haxe.Json.parse(haxe.Json.stringify(emptyAT, null,
        ' ')
        + '\n')),
      haxe.Json.stringify(haxe.Json.parse(encodedEmptyAT)));
    expectText('JsonWriter.encodeAfterTypingReport empty arrays and -Inf/NUL',
      'true',
      Std.string(encodedEmptyAT.indexOf('\n "typedAgainModules": [],') >= 0
        && encodedEmptyAT.indexOf('\n "passTimes": [],') >= 0
        && encodedEmptyAT.indexOf('\n "passes": []\n}\n') >= 0
        && encodedEmptyAT.indexOf('\n "stampMs": null,') >= 0
        && encodedEmptyAT.indexOf('"off\\u0000"') >= 0));

    // 2. ShadowReport (2-space indent: populated + empty/null measure).
    final shadow: genes.incremental.IncrementalShadow.ShadowReport = {
      format: 7,
      request: 2,
      mode: 'reuse',
      result: 'incremental',
      reason: 'ok\n"line"',
      refusal: null,
      committed: true,
      typedAgain: 1,
      typedAgainModules: ['inc.Leaf'],
      emitted: 12,
      clean: 11,
      dirty: 1,
      replayable: 11,
      replayed: 11,
      replayedFiles: 22,
      replayedBodyReads: 0,
      skippedCleanModules: 10,
      replayedModulesBuilt: 1,
      planFallback: null,
      sameObjectFailures: 0,
      dirtyReasons: ['typed-again: 1'],
      mismatches: [
        {
          module: 'inc.Leaf',
          path: 'inc/Leaf.tsx',
          kind: 'content',
          line: 4,
          stored: 'a',
          staged: 'b'
        }
      ],
      fallbackLookups: 0,
      fallbackLookupModules: [],
      unattributedReads: [],
      reservedNamesChanged: false,
      printWarnings: 0,
      haxePrinterModules: 0,
      haxePrinterModuleNames: [],
      generationMs: 10.5,
      cleanPlanMs: 1.2,
      cleanEmitMs: 2.3,
      replayMs: 0.4,
      projectedGenerationMs: 7.0,
      cacheBytes: 4096,
      cacheAnswerBytes: 512,
      cacheEntries: 12,
      cacheStored: true,
      stages: [
        {
          stage: 'inventory',
          cleanMs: 0.1,
          dirtyMs: 0.2,
          notEmittedMs: 0.0
        }
      ],
      overhead: {
        changeSetMs: 1.0,
        fingerprintMs: 2.0,
        decideMs: 0.5,
        planMs: 0.3,
        recordMs: 0.2,
        compareMs: 0.0,
        cacheWriteMs: 0.1,
        totalMs: 4.1
      },
      walk: {
        pass: 'stored',
        verdict: 'on-path',
        left: null,
        storedVisits: 11,
        liveVisits: 1,
        checkedVisits: 0,
        missing: 0,
        differs: 0,
        stale: 0,
        walksDiffer: null,
        storedMs: 0.5,
        liveMs: 0.2
      },
      audit: {
        modules: 1,
        seed: 7,
        audited: ['inc.Box'],
        mismatches: [],
        ms: 0.3,
        cacheDropped: false
      },
      modules: [
        {
          module: 'inc.Leaf',
          state: 'dirty',
          planMs: 0.4,
          emitMs: 0.6,
          usedHaxePrinter: false
        }
      ],
      measure: measure
    };
    final encodedShadow = genes.incremental.JsonWriter.encodeShadowReport(shadow);
    expectText('JsonWriter.encodeShadowReport matches Json.stringify',
      haxe.Json.stringify(haxe.Json.parse(haxe.Json.stringify(shadow, null,
        '  ')
        + '\n')),
      haxe.Json.stringify(haxe.Json.parse(encodedShadow)));
    expectText('JsonWriter.encodeShadowReport uses 2-space indent & newline',
      'true',
      Std.string(StringTools.startsWith(encodedShadow, '{\n  "format": 7,')
        && StringTools.endsWith(encodedShadow, '\n}\n')));
    expectText('JsonWriter.encodeShadowReport nested indent depth 2..5',
      'true',
      Std.string(encodedShadow.indexOf('\n    {\n      "stage": "inventory",') >= 0
        && encodedShadow.indexOf('\n    "work": {\n      "afterTypingDeclarations": 10,') >= 0
        && encodedShadow.indexOf('\n      {\n        "name": "genes.init",') >= 0));

    final emptyShadow: genes.incremental.IncrementalShadow.ShadowReport = {
      format: 7,
      request: 1,
      mode: 'none',
      result: 'off',
      reason: null,
      refusal: 'compare-needs-after-typing-reuse',
      committed: false,
      typedAgain: 0,
      typedAgainModules: [],
      emitted: 0,
      clean: 0,
      dirty: 0,
      replayable: 0,
      replayed: 0,
      replayedFiles: 0,
      replayedBodyReads: 0,
      skippedCleanModules: 0,
      replayedModulesBuilt: 0,
      planFallback: 'none',
      sameObjectFailures: 0,
      dirtyReasons: [],
      mismatches: [],
      fallbackLookups: 0,
      fallbackLookupModules: [],
      unattributedReads: [],
      reservedNamesChanged: false,
      printWarnings: 0,
      haxePrinterModules: 0,
      haxePrinterModuleNames: [],
      generationMs: 0.0,
      cleanPlanMs: 0.0,
      cleanEmitMs: 0.0,
      replayMs: 0.0,
      projectedGenerationMs: 0.0,
      cacheBytes: 0,
      cacheAnswerBytes: 0,
      cacheEntries: 0,
      cacheStored: false,
      stages: [],
      overhead: shadow.overhead,
      walk: shadow.walk,
      audit: {
        modules: 0,
        seed: 0,
        audited: [],
        mismatches: [],
        ms: 0.0,
        cacheDropped: false
      },
      modules: [],
      measure: null
    };
    final encodedEmptyShadow = genes.incremental.JsonWriter.encodeShadowReport(emptyShadow);
    expectText('JsonWriter.encodeShadowReport null-measure matches Json.stringify',
      haxe.Json.stringify(haxe.Json.parse(haxe.Json.stringify(emptyShadow,
        null, '  ')
        + '\n')),
      haxe.Json.stringify(haxe.Json.parse(encodedEmptyShadow)));
    expectText('JsonWriter.encodeShadowReport empty arrays and null measure',
      'true',
      Std.string(encodedEmptyShadow.indexOf('\n  "stages": [],') >= 0
        && encodedEmptyShadow.indexOf('\n  "modules": [],') >= 0
        && encodedEmptyShadow.indexOf('\n  "measure": null\n}\n') >= 0));

    // 3. ModuleRequestReport (with populated measure and null measure).
    final modReq: genes.incremental.ModuleRequest.ModuleRequestReport = {
      format: 3,
      kind: 'module',
      module: 'mr.Button',
      result: 'preview',
      refusal: null,
      reason: null,
      typedAgainModules: ['mr.Button'],
      files: ['mr/Button.tsx'],
      kept: 5,
      generationMs: 4.2,
      checkMs: 0.5,
      rootMs: 0.3,
      profileMs: 0.2,
      dependencyListMs: 0.1,
      newMacroStateModules: 0,
      digestMs: 0.05,
      hashedSources: [],
      trustedSources: 18,
      trustedIncludes: 1,
      walkedIncludes: 0,
      records: 'advanced',
      measure: measure
    };
    final encodedModReq = genes.incremental.JsonWriter.encodeModuleRequestReport(modReq);
    expectText('JsonWriter.encodeModuleRequestReport matches Json.stringify',
      haxe.Json.stringify(haxe.Json.parse(haxe.Json.stringify(modReq, null,
        '  ')
        + '\n')),
      haxe.Json.stringify(haxe.Json.parse(encodedModReq)));
    expectText('JsonWriter.encodeModuleRequestReport 2-space indent & newline',
      'true',
      Std.string(StringTools.startsWith(encodedModReq, '{\n  "format": 3,')
        && encodedModReq.indexOf('\n  "measure": {\n    "format": 1,') >= 0
        && StringTools.endsWith(encodedModReq, '\n}\n')));

    final modReqNull: genes.incremental.ModuleRequest.ModuleRequestReport = {
      format: 3,
      kind: 'module',
      module: 'mr.Button',
      result: 'refused',
      refusal: 'bad\\refusal\r\x08\x0c',
      reason: 'why',
      typedAgainModules: [],
      files: [],
      kept: 0,
      generationMs: 0.0,
      checkMs: 0.0,
      rootMs: 0.0,
      profileMs: 0.0,
      dependencyListMs: 0.0,
      newMacroStateModules: 0,
      digestMs: 0.0,
      hashedSources: [],
      trustedSources: 0,
      trustedIncludes: 0,
      walkedIncludes: 0,
      records: 'kept',
      measure: null
    };
    final encodedModReqNull = genes.incremental.JsonWriter.encodeModuleRequestReport(modReqNull);
    expectText('JsonWriter.encodeModuleRequestReport null-measure matches',
      haxe.Json.stringify(haxe.Json.parse(haxe.Json.stringify(modReqNull,
        null, '  ')
        + '\n')),
      haxe.Json.stringify(haxe.Json.parse(encodedModReqNull)));
    expectText('JsonWriter.encodeModuleRequestReport null measure & escapes',
      'true',
      Std.string(encodedModReqNull.indexOf('"bad\\\\refusal\\r\\b\\f"') >= 0
        && encodedModReqNull.indexOf('\n  "files": [],') >= 0
        && encodedModReqNull.indexOf('\n  "measure": null\n}\n') >= 0));

    // 4. ModuleRecordsReport (null measure + populated measure with empty phases).
    final modRec: genes.incremental.ModuleRequest.ModuleRecordsReport = {
      format: 3,
      stored: true,
      reason: 'ok🚀\x00',
      modules: 40,
      walked: 1,
      shapes: 1,
      shapeMs: 0.4,
      recordMs: 1.5,
      digestMs: 0.2,
      factsMs: 0.8,
      profileMs: 0.3,
      dependencyListMs: 0.1,
      newMacroStateModules: 0,
      advanced: 1,
      advancedCheck: 'equal',
      measure: null
    };
    final encodedModRec = genes.incremental.JsonWriter.encodeModuleRecordsReport(modRec);
    expectText('JsonWriter.encodeModuleRecordsReport matches Json.stringify',
      haxe.Json.stringify(haxe.Json.parse(haxe.Json.stringify(modRec, null,
        '  ')
        + '\n')),
      haxe.Json.stringify(haxe.Json.parse(encodedModRec)));
    expectText('JsonWriter.encodeModuleRecordsReport 2-space indent, NUL & newline',
      'true',
      Std.string(StringTools.startsWith(encodedModRec, '{\n  "format": 3,')
        && encodedModRec.indexOf('"ok🚀\\u0000"') >= 0
        && encodedModRec.indexOf('\n  "measure": null\n}\n') >= 0));

    final modRecMeasured: genes.incremental.ModuleRequest.ModuleRecordsReport = {
      format: 3,
      stored: false,
      reason: null,
      modules: 0,
      walked: 0,
      shapes: 0,
      shapeMs: 0.0,
      recordMs: 0.0,
      digestMs: 0.0,
      factsMs: 0.0,
      profileMs: 0.0,
      dependencyListMs: 0.0,
      newMacroStateModules: 0,
      advanced: 0,
      advancedCheck: 'none',
      measure: emptyPhasesMeasure
    };
    final encodedModRecMeasured = genes.incremental.JsonWriter.encodeModuleRecordsReport(modRecMeasured);
    expectText('JsonWriter.encodeModuleRecordsReport empty phases & -Inf',
      'true',
      Std.string(encodedModRecMeasured.indexOf('\n    "words": null,') >= 0
        && encodedModRecMeasured.indexOf('\n    "phases": []\n  }\n}\n') >= 0));

    // 5. `GenerationChangeSet.requestTypeParamMask` lifecycle invariants and
    //    `WarmFeatureGuard.clearTypeParamUsed` `:realPath` non-aliasing.
    final prevReqNum = @:privateAccess GenerationChangeSet.requestNumber;
    final prevRtti = @:privateAccess GenerationChangeSet.rttiAborted;
    final prevDups = @:privateAccess GenerationChangeSet.duplicateDeclarationKeys;
    final prevMasks = @:privateAccess GenerationChangeSet.requestTypeParamMasks;
    try {
      final probeKey = 'class:inc.Constrained.Constrained';
      @:privateAccess GenerationChangeSet.requestTypeParamMasks = [probeKey => 2, 'class:inc.Probe.Zero' => 0];
      @:privateAccess GenerationChangeSet.duplicateDeclarationKeys = new Map();
      @:privateAccess GenerationChangeSet.rttiAborted = false;
      @:privateAccess GenerationChangeSet.requestNumber = 0;
      expectText('requestTypeParamMask null when requestNumber == 0', 'null',
        Std.string(GenerationChangeSet.requestTypeParamMask(probeKey)));

      @:privateAccess GenerationChangeSet.requestNumber = 5;
      expectText('requestTypeParamMask returns stored mask when active', '2',
        Std.string(GenerationChangeSet.requestTypeParamMask(probeKey)));
      expectText('requestTypeParamMask null for wave-2 unseen key', 'null',
        Std.string(GenerationChangeSet.requestTypeParamMask('class:inc.Wave2.New')));

      @:privateAccess GenerationChangeSet.duplicateDeclarationKeys.set(probeKey,
        true);
      expectText('requestTypeParamMask null for duplicate/foreign key',
        'null', Std.string(GenerationChangeSet.requestTypeParamMask(probeKey)));
      @:privateAccess GenerationChangeSet.duplicateDeclarationKeys.remove(probeKey);

      @:privateAccess GenerationChangeSet.rttiAborted = true;
      expectText('requestTypeParamMask null when rttiAborted', 'null',
        Std.string(GenerationChangeSet.requestTypeParamMask(probeKey)));
      @:privateAccess GenerationChangeSet.rttiAborted = false;

      // Verify `@:realPath` bypasses both `requestTypeParamMask` and
      // `typeParamMaskCache` even when pointing at a `mask == 0` key.
      switch Context.getType('inc.Constrained') {
        case TInst(ref, _):
          final cls = ref.get();
          var targetTpRef: Null<haxe.macro.Type.Ref<haxe.macro.Type.ClassType>> = null;
          for (field in cls.statics.get())
            if (field.name == 'measureConstraint' && field.params.length > 0) {
              switch field.params[0].t {
                case TInst(tpRef, _): targetTpRef = tpRef;
                default:
              }
            }
          if (targetTpRef == null) {
            fail('inc.Constrained.measureConstraint type param', 'ClassType',
              'null');
          } else {
            @:privateAccess GenerationChangeSet.requestTypeParamMasks.set(probeKey,
              0);
            final hadNative = cls.meta.has(':native');
            final hadRealPath = cls.meta.has(':realPath');
            if (!hadNative)
              cls.meta.add(':native',
                [{expr: EConst(CString('Alias', DoubleQuotes)), pos: cls.pos}],
                cls.pos);
            if (!hadRealPath)
              cls.meta.add(':realPath', [
                {
                  expr: EConst(CString('inc.Constrained.Constrained',
                    DoubleQuotes)),
                  pos: cls.pos
                }
              ], cls.pos);
            targetTpRef.get().meta.add(':used', [], cls.pos);
            expectText('WarmFeatureGuard probe pre-check :used set', 'true',
              Std.string(targetTpRef.get().meta.has(':used')));
            @:privateAccess genes.WarmFeatureGuard.clearTypeParamUsed([TInst(ref,
              [])]);
            expectText('WarmFeatureGuard :realPath bypasses 0 mask and clears :used',
              'false', Std.string(targetTpRef.get().meta.has(':used')));
            if (!hadRealPath)
              cls.meta.remove(':realPath');
            if (!hadNative)
              cls.meta.remove(':native');

            // Without `:realPath`, real mask `2` also clears `:used` on static generic.
            @:privateAccess GenerationChangeSet.requestTypeParamMasks.set(probeKey,
              2);
            targetTpRef.get().meta.add(':used', [], cls.pos);
            @:privateAccess genes.WarmFeatureGuard.clearTypeParamUsed([TInst(ref,
              [])]);
            expectText('WarmFeatureGuard active mask 2 clears static :used',
              'false', Std.string(targetTpRef.get().meta.has(':used')));
          }
        default:
          fail('inc.Constrained lookup for WarmFeatureGuard', 'TInst', 'other');
      }
    } catch (error:haxe.Exception) {
      @:privateAccess GenerationChangeSet.requestNumber = prevReqNum;
      @:privateAccess GenerationChangeSet.rttiAborted = prevRtti;
      @:privateAccess GenerationChangeSet.duplicateDeclarationKeys = prevDups;
      @:privateAccess GenerationChangeSet.requestTypeParamMasks = prevMasks;
      throw error;
    }
    @:privateAccess GenerationChangeSet.requestNumber = prevReqNum;
    @:privateAccess GenerationChangeSet.rttiAborted = prevRtti;
    @:privateAccess GenerationChangeSet.duplicateDeclarationKeys = prevDups;
    @:privateAccess GenerationChangeSet.requestTypeParamMasks = prevMasks;

    // 6. `ModuleFingerprint.add*DeclarationWithMask` parity and exact bitmasks.
    switch Context.getType('inc.Constrained') {
      case TInst(ref, _):
        final cls = ref.get();
        final plainBuf = new StringBuf();
        final maskBuf = new StringBuf();
        genes.incremental.ModuleFingerprint.addClassDeclaration(plainBuf, cls);
        final mask = genes.incremental.ModuleFingerprint.addClassDeclarationWithMask(maskBuf,
          cls);
        expectText('addClassDeclarationWithMask text parity',
          plainBuf.toString(), maskBuf.toString());
        expectText('addClassDeclarationWithMask exact static mask (bit 2)',
          '2', Std.string(mask));
      default:
        fail('inc.Constrained lookup', 'TInst', 'other');
    }
    switch Context.getType('Array') {
      case TInst(ref, _):
        final cls = ref.get();
        final plainBuf = new StringBuf();
        final maskBuf = new StringBuf();
        genes.incremental.ModuleFingerprint.addClassDeclaration(plainBuf, cls);
        final mask = genes.incremental.ModuleFingerprint.addClassDeclarationWithMask(maskBuf,
          cls);
        expectText('addClassDeclarationWithMask Array text parity',
          plainBuf.toString(), maskBuf.toString());
        expectText('addClassDeclarationWithMask detects instance method bit 4',
          'true',
          Std.string((mask & 4) != 0));
      default:
        fail('Array lookup', 'TInst', 'other');
    }
    switch Context.getType('inc.TsTyped') {
      case TInst(ref, _):
        final cls = ref.get();
        final plainBuf = new StringBuf();
        final maskBuf = new StringBuf();
        genes.incremental.ModuleFingerprint.addClassDeclaration(plainBuf, cls);
        final mask = genes.incremental.ModuleFingerprint.addClassDeclarationWithMask(maskBuf,
          cls);
        expectText('addClassDeclarationWithMask non-generic text parity',
          plainBuf.toString(), maskBuf.toString());
        expectText('addClassDeclarationWithMask non-generic mask is 0', '0',
          Std.string(mask));
        // `CallableSignaturePlan` EMPTY singleton, merge, local delegation, sibling TAnonymous.
        final planA = genes.CallableSignaturePlan.build(cls, TInst(ref, []),
          [], false);
        final planB = genes.CallableSignaturePlan.build(cls, TInst(ref, []),
          [], false);
        final planStaticEmpty = genes.CallableSignaturePlan.build(cls,
          TInst(ref, []), [], true);
        final planMergedEmpty = genes.CallableSignaturePlan.merge([planA, planB]);
        expectText('CallableSignaturePlan.build non-generic reuses EMPTY',
          'true', Std.string(planA == planB && planA.isEmpty()));
        expectText('CallableSignaturePlan.build static non-generic reuses EMPTY',
          'true', Std.string(planStaticEmpty == planA));
        expectText('CallableSignaturePlan.merge empty plans reuses EMPTY',
          'true', Std.string(planMergedEmpty == planA));
        expectText('CallableSignaturePlan EMPTY nameFor returns null', 'null',
          Std.string(planA.nameFor(cls)));
        switch Context.getType('inc.Constrained.ConstrainedBox') {
          case TInst(boxRef, _):
            final boxCls = boxRef.get();
            final tp = boxCls.params[0];
            final enclosing = genes.CallableSignaturePlan.build(boxCls,
              TInst(boxRef, [tp.t]), [tp], false);
            final localEmpty = genes.CallableSignaturePlan.local([],
              enclosing, []);
            switch tp.t {
              case TInst(tpRef, _):
                expectText('CallableSignaturePlan local empty delegates to enclosing',
                  'T', Std.string(localEmpty.nameFor(tpRef.get())));
              default:
            }
          default:
        }
        // Sibling `TAnonymous` branches share one `seenAnonymous` map cleanly.
        switch Context.getType('inc.Constrained.Ranked') {
          case TType(rankedRef, _):
            final anonType = rankedRef.get().type;
            final siblingPlan = genes.CallableSignaturePlan.build(cls, TFun([
              {name: 'a', opt: false, t: anonType},
              {
                name: 'b',
                opt: false,
                t: anonType
              }
            ], anonType), [], true);
            expectText('CallableSignaturePlan sibling TAnonymous without free params is EMPTY',
              'true', Std.string(siblingPlan == planA));
          default:
        }
      default:
        fail('inc.TsTyped lookup', 'TInst', 'other');
    }
    switch Context.getType('inc.Constrained.ConstrainedEnum') {
      case TEnum(ref, _):
        final enm = ref.get();
        final plainBuf = new StringBuf();
        final maskBuf = new StringBuf();
        genes.incremental.ModuleFingerprint.addEnumDeclaration(plainBuf, enm);
        final mask = genes.incremental.ModuleFingerprint.addEnumDeclarationWithMask(maskBuf,
          enm);
        expectText('addEnumDeclarationWithMask text parity (generic ctor)',
          plainBuf.toString(), maskBuf.toString());
        expectText('addEnumDeclarationWithMask mask is 1 when ctor has params',
          '1',
          Std.string(mask));
      default:
        fail('inc.Constrained.ConstrainedEnum lookup', 'TEnum', 'other');
    }
    switch Context.getType('inc.Constrained.ParamEnum') {
      case TEnum(ref, _):
        final enm = ref.get();
        final plainBuf = new StringBuf();
        final maskBuf = new StringBuf();
        genes.incremental.ModuleFingerprint.addEnumDeclaration(plainBuf, enm);
        final mask = genes.incremental.ModuleFingerprint.addEnumDeclarationWithMask(maskBuf,
          enm);
        expectText('addEnumDeclarationWithMask text parity (non-generic ctor)',
          plainBuf.toString(), maskBuf.toString());
        expectText('addEnumDeclarationWithMask mask is 0 when ctors have no params',
          '0', Std.string(mask));
      default:
        fail('inc.Constrained.ParamEnum lookup', 'TEnum', 'other');
    }
    switch Context.getType('inc.Constrained.Ranked') {
      case TType(ref, _):
        final def = ref.get();
        final plainBuf = new StringBuf();
        final maskBuf = new StringBuf();
        genes.incremental.ModuleFingerprint.addTypedefDeclaration(plainBuf,
          def);
        final mask = genes.incremental.ModuleFingerprint.addTypedefDeclarationWithMask(maskBuf,
          def);
        expectText('addTypedefDeclarationWithMask text parity (plain anon)',
          plainBuf.toString(), maskBuf.toString());
        expectText('addTypedefDeclarationWithMask mask is 0 for plain anon typedef',
          '0', Std.string(mask));
      default:
        fail('inc.Constrained.Ranked lookup', 'TType', 'other');
    }
    switch Context.getType('inc.FableProbe.FableApi') {
      case TType(ref, _):
        final def = ref.get();
        final plainBuf = new StringBuf();
        final maskBuf = new StringBuf();
        genes.incremental.ModuleFingerprint.addTypedefDeclaration(plainBuf,
          def);
        final mask = genes.incremental.ModuleFingerprint.addTypedefDeclarationWithMask(maskBuf,
          def);
        expectText('addTypedefDeclarationWithMask text parity (generic field)',
          plainBuf.toString(), maskBuf.toString());
        expectText('addTypedefDeclarationWithMask mask is 1 for generic anon field',
          '1', Std.string(mask));
      default:
        fail('inc.FableProbe.FableApi lookup', 'TType', 'other');
    }

    // 7. `metaTextPair` single-pass parity when `:keep` is present alongside
    //    `EXCLUDED_META`, multiline args, and `:keep`-only metadata.
    switch Context.getType('inc.TsTyped') {
      case TInst(ref, _):
        final cls = ref.get();
        final hadKeep = cls.meta.has(':keep');
        final hadUsed = cls.meta.has(':used');
        if (!hadKeep)
          cls.meta.add(':keep', [], cls.pos);
        if (!hadUsed)
          cls.meta.add(':used', [], cls.pos);
        cls.meta.add(':probeMulti',
          [{expr: EConst(CString('a\nb', DoubleQuotes)), pos: cls.pos}],
          cls.pos);
        cls.meta.add(':probeMulti',
          [{expr: EConst(CString('a\\nb', DoubleQuotes)), pos: cls.pos}],
          cls.pos);
        final pair = genes.incremental.ModuleFingerprint.metaTextPair(cls.meta);
        expectText('metaTextPair full matches metaText(false) with :keep/multiline',
          genes.incremental.ModuleFingerprint.metaText(cls.meta, false),
          pair.full);
        expectText('metaTextPair beforeDce matches beforeDceMetaText with :keep/multiline',
          genes.incremental.ModuleFingerprint.beforeDceMetaText(cls.meta.get()),
          pair.beforeDce);
        cls.meta.remove(':probeMulti');
        if (!hadUsed)
          cls.meta.remove(':used');
        if (!hadKeep)
          cls.meta.remove(':keep');
      default:
    }
    switch Context.getType('inc.Constrained.ParamEnum') {
      case TEnum(ref, _):
        final enm = ref.get();
        final ctor = enm.constructs.get('Wrap');
        if (ctor == null) {
          fail('inc.Constrained.ParamEnum.Wrap lookup', 'EnumField', 'null');
        } else {
          final hadKeep = ctor.meta.has(':keep');
          if (!hadKeep)
            ctor.meta.add(':keep', [], ctor.pos);
          final pair = genes.incremental.ModuleFingerprint.metaTextPair(ctor.meta);
          expectText('metaTextPair :keep-only full matches metaText(false)',
            genes.incremental.ModuleFingerprint.metaText(ctor.meta, false),
            pair.full);
          expectText('metaTextPair :keep-only beforeDce matches beforeDceMetaText',
            genes.incremental.ModuleFingerprint.beforeDceMetaText(ctor.meta.get()),
            pair.beforeDce);
          expectText('metaTextPair :keep-only has non-empty full and empty beforeDce',
            'true', Std.string(pair.full == ' @:keep' && pair.beforeDce == ''));
          if (!hadKeep)
            ctor.meta.remove(':keep');
        }
      default:
    }

    // 8. `importFilesOf` with bare `.` and `..` does not poison `seenSourceDirs`.
    final sampleA = 'src/genes/Generator.hx';
    final bareDotImports = genes.incremental.ModuleRequest.importFilesOf(['.', '..', sampleA]);
    final singleImports = genes.incremental.ModuleRequest.importFilesOf([sampleA]);
    for (imp in singleImports) {
      expectText('importFilesOf bare dot preserves $imp', 'true',
        Std.string(bareDotImports.indexOf(imp) >= 0));
    }
  }

  static function fail(name: String, wanted: String, actual: String): Void {
    Context.fatalError('clean-rule-probe: "$name": expected $wanted, got $actual',
      Context.currentPos());
  }
}
