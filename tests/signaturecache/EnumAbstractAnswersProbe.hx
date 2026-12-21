package tests.signaturecache;

#if macro
import genes.ts.SignatureCache;
import genes.ts.SignatureFacts;
import haxe.macro.Context;
import haxe.macro.Type;
#end

/**
 * Checks that `genes.ts.SignatureCache` gives the same "contains an enum
 * abstract" answer when it reuses what it learned about a declaration.
 *
 * Why at macro time: the answer is a compiler-owned `Type` that the cache
 * keeps or drops. Generated code shows it only indirectly, and only for some
 * shapes. This probe reads the kept types directly.
 *
 * What it checks: `SignatureCache` asks, for each field of
 * `EnumAbstractAnswers`, whether the field type contains an enum abstract.
 * Since it remembers the answer for a declaration during one request, three
 * shortcuts would be wrong, and each has one field that catches it:
 *
 * - `cycleEarly` and `cycleLate`: while the walk of `CycleA` is active, a
 *   neighbour looks empty, because its only field points back to `CycleA`.
 *   That "no" must not be remembered: both neighbours do reach `AnswerPhase`.
 * - `phaseBox`: `AnswerBox<String>` answered "no" for the body of `AnswerBox`.
 *   The type argument of a later use must still be checked.
 * - `plainSameEarly` and `plainSameLate`: inside `AnswerLoop`, the walk of an
 *   alias applied to `AnswerLoop` finds the phase, but only through that one
 *   type argument. That "yes" must not be remembered for the same alias
 *   applied to `String`.
 *
 * It checks that the copied fields which the capture leaves out have no fact;
 * see `checkCopiedFields`.
 *
 * It also checks the literal spelling (`"low" | "high"`) that the cache keeps
 * beside an answer; see `checkLiteralSpellings`.
 */
class EnumAbstractAnswersProbe {
  #if macro
  /** Installs the check. `test.hxml` calls it with `--macro`. */
  public static function install(): Void {
    // `-D genes.disable` runs the standard Haxe generator without the cache.
    if (Context.defined('genes.disable'))
      return;
    Context.onGenerate(types -> {
      checkCopiedFields(types);
      for (type in types) {
        switch type {
          case TInst(_.get() => cl, _)
            if (cl.module == 'tests.signaturecache.EnumAbstractAnswers'
              && cl.name == 'EnumAbstractAnswers'):
            check(cl);
            return;
          default:
        }
      }
      Context.error('tests.signaturecache.EnumAbstractAnswers was not typed',
        Context.currentPos());
    });
  }

  static function check(cl: ClassType): Void {
    final expected = [
      'cycleFirst' => true,
      'cycleEarly' => true,
      'cycleLate' => true,
      'plainBox' => false,
      'phaseBox' => true,
      'loop' => true,
      'plainSameEarly' => false,
      'plainSameLate' => false,
      'plainText' => false
    ];
    for (field => containsEnumAbstract in expected) {
      final kept = SignatureCache.getFieldSourceType(cl, false, field) != null;
      if (kept != containsEnumAbstract)
        Context.error('SignatureCache answered $kept for EnumAbstractAnswers.$field; expected $containsEnumAbstract',
          cl.pos);
    }
    checkLiteralSpellings(cl);
  }

  /**
   * Checks each typedef of the program: the capture, which leaves out copied
   * fields without an enum abstract, stores the same facts as a capture that
   * reads all fields.
   *
   * The typedefs `Copy...` of `EnumAbstractAnswers` are the cases where a wrong
   * rule would lose a fact. Their number of field facts is written here, so the
   * check cannot pass because both captures find nothing.
   */
  @:access(genes.ts.SignatureCache)
  static function checkCopiedFields(types: Array<Type>): Void {
    final expected = [
      'CopyClean' => 0,
      'CopyOwnPhase' => 1,
      'CopyArgument' => 1,
      'CopyAlias' => 1,
      'CopyBody' => 1,
      'CopyTwoParents' => 2,
      'CopyNested' => 2,
      'CopySameFirst' => 1,
      'CopySameSecond' => 1
    ];
    final kept = SignatureCache.facts;
    for (type in types)
      switch type {
        case TType(ref, _):
          final definition = ref.get();
          final all = captured(() -> {
            final source = SignatureCache.sourceTypeWithEnumAbstract(definition.type);
            if (source != null)
              SignatureCache.put(TypedefSourceType(SignatureCache.typedefKey(definition),
                source));
            SignatureCache.captureAnonFieldTypes(definition.type,
              SignatureCache.ownerOf(definition));
          });
          final answer = captured(() ->
            SignatureCache.readDeclaration(TTypeDecl(ref)));
          if (all.join('\n') != answer.join('\n'))
            Context.error('The capture of ${definition.name} stored $answer; reading all fields gives $all',
              definition.pos);
          if (definition.module == 'tests.signaturecache.EnumAbstractAnswers') {
            final count = expected.get(definition.name);
            final fields = answer.filter(fact -> StringTools.startsWith(fact,
              'source'));
            if (count != null && fields.length != count)
              Context.error('${definition.name} has ${fields.length} field facts; expected $count: $answer',
                definition.pos);
            expected.remove(definition.name);
          }
        default:
      }
    SignatureCache.facts = kept;
    for (name in expected.keys())
      Context.error('tests.signaturecache.EnumAbstractAnswers.$name was not typed',
        Context.currentPos());
  }

  /** Runs one capture with empty facts and returns what it stored, sorted. */
  @:access(genes.ts.SignatureCache)
  static function captured(capture: () -> Void): Array<String> {
    SignatureCache.facts = new SignatureFacts();
    capture();
    final facts = SignatureCache.facts;
    final lines = [
      for (key => type in facts.anonFieldSourceTypes)
        'source $key ' + haxe.macro.TypeTools.toString(type)
    ].concat([
      for (key => text in facts.anonFieldTsTypes)
        'text $key $text'
    ]).concat([
      for (key => type in facts.typedefSourceTypes)
        'typedef $key'
    ]);
    lines.sort(Reflect.compare);
    return lines;
  }

  /**
   * Checks that the capture keeps the same literal spelling as the direct
   * question `enumAbstractLiteralUnionTsType`.
   *
   * Why: the capture asks that question only when its walk found an enum
   * abstract in the type. The walk stops after 64 levels and then answers
   * "no" for a type that does have a spelling. The capture must notice the
   * stop and ask the direct question.
   *
   * What it checks: `AnswerLevel` alone, and below 1, 64 and 65 levels of
   * `Null`. The walk reaches the level through 64 `Null` and stops at 65.
   * Haxe source cannot name the deep types through a typedef, because the
   * walk follows a typedef and its `Null` in one step. So the probe builds
   * them from the `Null<AnswerLevel>` type of `nullableLevel`. A record and
   * `String` have no spelling before or after.
   */
  @:access(genes.ts.SignatureCache)
  static function checkLiteralSpellings(cl: ClassType): Void {
    var checkedLevels = false;
    for (field in cl.fields.get()) {
      switch [field.name, field.type] {
        case ['nullableLevel', TAbstract(nullReference, [level])]:
          checkedLevels = true;
          function below(levels: Int): Type {
            var type = level;
            for (_ in 0...levels)
              type = TAbstract(nullReference, [type]);
            return type;
          }
          expectSameSpelling(cl, 'AnswerLevel', level, true);
          expectSameSpelling(cl, 'AnswerLevel below 1 Null', below(1), true);
          expectSameSpelling(cl, 'AnswerLevel below 64 Null', below(64), true);
          expectSameSpelling(cl, 'AnswerLevel below 65 Null', below(65), true);
          if (SignatureCache.sourceTypeWithEnumAbstract(below(64)) == null
            || SignatureCache.sourceTypeWithEnumAbstract(below(65)) != null)
            Context.error('The walk limit moved: the probe needs one type that the walk reaches and one that it does not',
              cl.pos);
        case ['phaseBox' | 'plainText', type]:
          expectSameSpelling(cl, field.name, type, false);
        default:
      }
    }
    if (!checkedLevels)
      Context.error('EnumAbstractAnswers.nullableLevel is not Null<AnswerLevel>; the probe builds its deep types from it',
        cl.pos);
  }

  @:access(genes.ts.SignatureCache)
  static function expectSameSpelling(cl: ClassType, label: String, type: Type,
      hasSpelling: Bool): Void {
    final direct = SignatureCache.enumAbstractLiteralUnionTsType(type);
    final captured = SignatureCache.literalUnionAfterWalk(type,
      SignatureCache.sourceTypeWithEnumAbstract(type));
    if ((direct != null) != hasSpelling)
      Context.error('The direct question answered $direct for $label; the probe expects ${hasSpelling ? "a spelling" : "none"}',
        cl.pos);
    if (captured != direct)
      Context.error('SignatureCache kept the spelling $captured for $label; the direct question answers $direct',
        cl.pos);
  }
  #end
}
