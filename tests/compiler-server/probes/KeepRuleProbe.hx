import genes.PublicSurface;
import genes.PublicSurfaceComparison;
import genes.incremental.GenerationChangeSet;
import genes.incremental.GenerationChangeSet.DeclarationArrival;
import genes.incremental.GenerationChangeSet.KeepDecision;
import genes.incremental.GenerationChangeSet.StampedDeclaration;
import genes.incremental.KeptRecords;
import genes.ts.SignatureComparison;
import genes.ts.SignatureFacts.SignatureFact;
import haxe.macro.Context;

/**
 * Checks each condition of the keep rule on its own, with made-up inputs.
 *
 * Why: in a real request two conditions often reject the same record. A
 * declaration that Haxe typed again arrives without a stamp (condition 3),
 * and its new stamp also differs from the stamp in the record (condition 4).
 * A request sequence therefore cannot show that condition 4 works when
 * condition 3 is silent: every input that gives a kept declaration another
 * stamp than its record also changes the session key, which drops the record
 * first. This probe calls `GenerationChangeSet.keep` directly, so that each
 * case differs from the kept case in exactly one input.
 *
 * What: `check()` is an init macro. It reports a fatal error for the first
 * case with a wrong answer. When all cases pass it prints one line,
 * `keep-rule-probe:ok (<n> cases)`, which the gate
 * `yarn test:compiler-server:after-typing` requires.
 *
 * It also checks which differences the compare mode of `SignatureCache`
 * counts as explained (`SignatureComparison.locals`): only "kept none, new
 * answer" for a bucket that is a first read. Each other shape must count as
 * a failure, for example kept `T1` and new `T2`. A request sequence reaches
 * only the explained shape, so these cases call the comparison directly.
 *
 * It keeps nothing between requests: the keep rule is tested on plain text,
 * `SignatureComparison` on made-up types, `PublicSurfaceComparison` on
 * standard-library `String`, `Array`, and `haxe.PosInfos` surfaces, and
 * `GenerationChangeSet.waveForKey`/`sameObjectCached` outside an active
 * `observe` wave on `String` and `Array`.
 */
class KeepRuleProbe {
  static inline final STAMP = 'ab12:3';
  static inline final MEMBERS = 'S:make,plain|I:|C:0|N:0';

  static var cases = 0;

  public static function check(): Void {
    // The kept case: one stamp that names the declaration, equal to the
    // record, and the same member list.
    expect('everything equal', Keep,
      GenerationChangeSet.keep(declaration(Kept, STAMP), STAMP, MEMBERS,
        () -> MEMBERS));
    expect('no record', Reject(NoRecord),
      GenerationChangeSet.keep(declaration(Kept, STAMP), null, null,
        () -> MEMBERS));
    // Condition 3 alone: the record and the member list agree with the
    // declaration, but the declaration arrived without a stamp.
    expect('typed again, all else equal', Reject(TypedAgain),
      GenerationChangeSet.keep(declaration(TypedAgain, STAMP), STAMP, MEMBERS,
        () -> MEMBERS));
    expect('stamp of another declaration, all else equal',
      Reject(StampNamesOtherDeclaration),
      GenerationChangeSet.keep(declaration(ForeignStamp, STAMP), STAMP,
        MEMBERS, () -> MEMBERS));
    // Condition 4 alone: the declaration is kept and names itself, but the
    // record was written for another stamp.
    expect('other stamp in the record, all else equal', Reject(StampDiffers),
      GenerationChangeSet.keep(declaration(Kept, STAMP), 'ab12:2', MEMBERS,
        () -> MEMBERS));
    expect('stamp of another interpreter in the record', Reject(StampDiffers),
      GenerationChangeSet.keep(declaration(Kept, STAMP), 'cd34:3', MEMBERS,
        () -> MEMBERS));
    // Condition 5 alone: a bucket with typed values, whose reference
    // addresses another declaration object. Everything else is equal.
    expect('other object, all else equal', Reject(OtherObject),
      GenerationChangeSet.keep(declaration(Kept, STAMP), STAMP, MEMBERS,
        () -> MEMBERS, () -> false));
    expect('same object, all else equal', Keep,
      GenerationChangeSet.keep(declaration(Kept, STAMP), STAMP, MEMBERS,
        () -> MEMBERS, () -> true));
    // Condition 6 alone: only the member list differs.
    expect('other member list, all else equal', Reject(MembersChanged),
      GenerationChangeSet.keep(declaration(Kept, STAMP), STAMP, MEMBERS,
        () -> 'S:make_Int,make,plain|I:|C:0|N:0'));
    // A declaration that is not a class has no member list on either side.
    expect('not a class', Keep,
      GenerationChangeSet.keep(declaration(Kept, STAMP), STAMP, null,
        () -> null));
    // The member list is read only when the stamps agree.
    var reads = 0;
    GenerationChangeSet.keep(declaration(Kept, STAMP), 'ab12:2', MEMBERS,
      () -> {
        reads++;
        MEMBERS;
      });
    if (reads != 0)
      Context.fatalError('KeepRuleProbe: the member list was read for a record '
        + 'with another stamp',
        Context.currentPos());
    cases++;
    // The same-object test writes metadata, so it must run only when the
    // stamps agree, and never for a declaration that Haxe typed again.
    var tests = 0;
    final counted = () -> {
      tests++;
      true;
    };
    GenerationChangeSet.keep(declaration(Kept, STAMP), 'ab12:2', MEMBERS,
      () -> MEMBERS, counted);
    GenerationChangeSet.keep(declaration(TypedAgain, STAMP), STAMP, MEMBERS,
      () -> MEMBERS, counted);
    GenerationChangeSet.keep(declaration(ForeignStamp, STAMP), STAMP, MEMBERS,
      () -> MEMBERS, counted);
    if (tests != 0)
      Context.fatalError('KeepRuleProbe: the same-object test ran for a '
        + 'bucket that the stamps already reject',
        Context.currentPos());
    cases++;
    checkComparison();
    checkPublicSurfaceComparison();
    checkSameObjectCached();
    Sys.println('keep-rule-probe:ok ($cases cases)');
  }

  /**
   * Checks `GenerationChangeSet.waveForKey` and `sameObjectCached` outside an
   * active `observe` wave: `waveForKey` returns `0` and `sameObjectCached`
   * bypasses the wave cache so calling it twice with the same `(key,
   * writtenWave)` still distinguishes identical vs different declarations.
   */
  static function checkSameObjectCached(): Void {
    final stringDecl = switch Context.getType('String') {
      case TInst(ref, _): haxe.macro.Type.ModuleType.TClassDecl(ref);
      default: Context.fatalError('KeepRuleProbe: String is not a class',
          Context.currentPos());
    };
    final arrayDecl = switch Context.getType('Array') {
      case TInst(ref, _): haxe.macro.Type.ModuleType.TClassDecl(ref);
      default: Context.fatalError('KeepRuleProbe: Array is not a class',
          Context.currentPos());
    };
    cases++;
    if (GenerationChangeSet.waveForKey('class:String') != 0)
      Context.fatalError('KeepRuleProbe: waveForKey must be 0 outside observe',
        Context.currentPos());
    cases++;
    if (!GenerationChangeSet.sameObjectCached('class:String', 1, stringDecl,
      stringDecl))
      Context.fatalError('KeepRuleProbe: sameObjectCached returned false for '
        + 'the same declaration',
        Context.currentPos());
    cases++;
    if (GenerationChangeSet.sameObjectCached('class:String', 1, stringDecl,
      arrayDecl))
      Context.fatalError('KeepRuleProbe: sameObjectCached reused a cached true '
        + 'answer outside an active wave',
        Context.currentPos());
    cases++;
    if (!GenerationChangeSet.sameObjectCached('class:String', 0, stringDecl,
      stringDecl))
      Context.fatalError('KeepRuleProbe: sameObjectCached with writtenWave 0 '
        + 'returned false for the same declaration',
        Context.currentPos());
    cases++;
    if (GenerationChangeSet.sameObjectCached('class:String', 0, stringDecl,
      arrayDecl))
      Context.fatalError('KeepRuleProbe: sameObjectCached with writtenWave 0 '
        + 'returned true for different declarations',
        Context.currentPos());
  }

  /**
   * Checks `PublicSurfaceComparison.compare` directly: equal surfaces count
   * zero failures, differing surfaces or one-sided missing surfaces count one
   * failure, and both-missing (post-DCE fallback on both sides) counts zero.
   */
  static function checkPublicSurfaceComparison(): Void {
    function classSurface(path: String): PublicSurface {
      return switch Context.getType(path) {
        case TInst(ref, _): PublicSurface.forClass(ref.get());
        default: Context.fatalError('KeepRuleProbe: $path is not a class',
            Context.currentPos());
      };
    }
    final stringSurface = classSurface('String');
    final arraySurface = classSurface('Array');
    function expectSurfaceCompare(name: String, expectedFailures: Int,
        keptSurface: Null<PublicSurface>,
        newSurface: Null<PublicSurface>): Void {
      cases++;
      final counts = KeptRecords.of('keepRuleProbeSurface');
      final before = counts.compareFailureTotal();
      final comparison = new PublicSurfaceComparison(counts);
      comparison.compare('probe.Surface.$cases', keptSurface, newSurface);
      final failures = counts.compareFailureTotal() - before;
      if (failures != expectedFailures)
        Context.fatalError('KeepRuleProbe: public surface comparison "$name" '
          + 'counted $failures failures, expected $expectedFailures',
          Context.currentPos());
    }
    expectSurfaceCompare('equal class surfaces', 0, stringSurface,
      stringSurface);
    expectSurfaceCompare('both missing (post-DCE fallback)', 0, null, null);
    expectSurfaceCompare('different class surfaces', 1, stringSurface,
      arraySurface);
    expectSurfaceCompare('kept missing, new present', 1, null, stringSurface);
    expectSurfaceCompare('kept present, new missing', 1, stringSurface, null);
    // Typedef surface comparison and class-vs-typedef mismatch.
    final typedefSurface = switch Context.getType('haxe.PosInfos') {
      case TType(ref, _): PublicSurface.forTypedef(ref.get());
      default: Context.fatalError('KeepRuleProbe: haxe.PosInfos is not a typedef',
          Context.currentPos());
    };
    expectSurfaceCompare('equal typedef surfaces', 0, typedefSurface,
      typedefSurface);
    expectSurfaceCompare('class vs typedef surface', 1, stringSurface,
      typedefSurface);
    // Verify `PublicSurface.install()` is idempotent on double registration.
    PublicSurface.install();
    PublicSurface.install();
    cases++;
  }

  /**
   * The shapes of a difference about a local in compare mode. `firstRead`
   * says whether the kept bucket of the owner is the read of the request
   * that typed it.
   */
  static function checkComparison(): Void {
    final one: haxe.macro.Type = TDynamic(null);
    final other: haxe.macro.Type = TFun([], TDynamic(null));
    expectComparison('kept none, new answer, first read', Explained, true,
      null, one);
    expectComparison('kept T1, new T2, first read', Failure, true, one, other);
    expectComparison('kept answer, new none, first read', Failure, true, one,
      null);
    expectComparison('kept none, new answer, not a first read', Failure,
      false, null, one);
    expectComparison('equal answers, first read', Equal, true, one, one);
  }

  static function expectComparison(name: String, wanted: ComparisonResult,
      firstRead: Bool, keptAnswer: Null<haxe.macro.Type>,
      newAnswer: Null<haxe.macro.Type>): Void {
    cases++;
    final counts = KeptRecords.of('keepRuleProbe');
    final failuresBefore = counts.compareFailureTotal();
    final explainedBefore = explainedOf();
    final comparison = new SignatureComparison(counts);
    final owner = 'class:app.Models.User';
    final id = cases;
    comparison.replay(owner,
      keptAnswer == null ? [] : [LocalSourceType(id, keptAnswer)], firstRead);
    if (newAnswer != null)
      comparison.noteNew(owner, LocalSourceType(id, newAnswer));
    comparison.locals('localSourceType', id, keptAnswer, newAnswer);
    final failures = counts.compareFailureTotal() - failuresBefore;
    final explained = explainedOf() - explainedBefore;
    final got: Null<ComparisonResult> = if (failures == 0 && explained == 0)
      Equal else if (failures == 0
      && explained == 1) Explained else if (failures == 1 && explained == 0)
      Failure else null;
    if (got != wanted)
      Context.fatalError('KeepRuleProbe: comparison case "$name" counts '
        + '$failures failures and $explained explained differences, not '
        + '$wanted',
        Context.currentPos());
  }

  /** The explained differences that the probe store counted so far. */
  static function explainedOf(): Int {
    for (report in KeptRecords.reports())
      if (report.pass == 'keepRuleProbe')
        return report.compareExplained;
    return 0;
  }

  static function declaration(arrival: DeclarationArrival,
      stamp: String): StampedDeclaration {
    return {
      key: 'class:app.Models.User',
      module: 'app.Models',
      stamp: stamp,
      arrival: arrival
    };
  }

  static function expect(name: String, wanted: KeepDecision,
      got: KeepDecision): Void {
    cases++;
    if (!Type.enumEq(wanted, got))
      Context.fatalError('KeepRuleProbe: case "$name" gives $got, not $wanted',
        Context.currentPos());
  }
}

/** What one comparison case must count. */
private enum ComparisonResult {
  Equal;
  Explained;
  Failure;
}
