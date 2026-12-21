package tests.signaturecache;

/** The closed value set that the probe looks for inside other types. */
enum abstract AnswerPhase(String) {
  var Draft = "draft";
  var Done = "done";
}

/**
 * `CycleA` and its two neighbours name each other; only `CycleA` holds the
 * phase. The probe must not depend on the order in which the compiler lists
 * declarations or record fields:
 *
 * - one neighbour is declared before `CycleA` and one after it, so the first
 *   declaration that the cache reads is a neighbour in either order;
 * - the phase field sorts between the two neighbour fields, so the walk of
 *   `CycleA` enters a neighbour before it finds the phase in either order.
 */
typedef CycleEarly = {
  final a: CycleA;
}

typedef CycleA = {
  final early: CycleEarly;
  final middle: AnswerPhase;
  final zone: CycleLate;
}

typedef CycleLate = {
  final a: CycleA;
}

/** A generic record whose answer depends only on its type argument. */
typedef AnswerBox<T> = {
  final value: T;
}

/** No field holds a phase, so the capture can leave out the copy of `value`. */
typedef CopyClean = {
  > AnswerBox<String>,
  final own: Int;
}

/** The copied field is clean, but the own field is not. */
typedef CopyOwnPhase = {
  > AnswerBox<String>,
  final own: AnswerPhase;
}

/** `AnswerBox` alone is clean; its argument puts a phase into the copy. */
typedef CopyArgument = {
  > AnswerBox<AnswerPhase>,
  final own: Int;
}

typedef AnswerPhaseBox = AnswerBox<AnswerPhase>;

/** The same, but the extended name shows no argument. */
typedef CopyAlias = {
  > AnswerPhaseBox,
  final own: Int;
}

typedef AnswerPhaseRecord = {
  final phase: AnswerPhase;
  final text: String;
}

/** The extended structure itself holds a phase. */
typedef CopyBody = {
  > AnswerPhaseRecord,
  final own: Int;
}

/** One extended structure is clean and the other is not. */
typedef CopyTwoParents = {
  > AnswerPhaseRecord,
  > CopyClean,
  final last: AnswerPhase;
}

/** The phase is in a structure inside the copied field. */
typedef CopyNested = {
  > AnswerBox<{final inner: AnswerPhase;}>,
  final own: Int;
}

/** Generic aliases that Haxe follows straight to their type argument. */
typedef AnswerSameEarly<T> = T;

/**
 * The fields of `AnswerSameEarly` depend on its argument. `CopySameFirst` copies
 * `one` and `CopySameSecond` copies `two`, and each has its own phase with the
 * name that the other one copies. So names that are remembered for the alias
 * alone lose a fact in one of them, whichever Haxe reads first.
 */
typedef CopySameFirst = {
  > AnswerSameEarly<{final one: String;}>,
  final two: AnswerPhase;
}

typedef CopySameSecond = {
  > AnswerSameEarly<{final two: String;}>,
  final one: AnswerPhase;
}

typedef AnswerSameLate<T> = T;

/**
 * A recursive record that reaches itself through the two aliases. As in
 * `CycleA`, the phase field sorts between them.
 */
typedef AnswerLoop = {
  final early: AnswerSameEarly<AnswerLoop>;
  final middle: AnswerPhase;
  final zone: AnswerSameLate<AnswerLoop>;
}

/**
 * A closed value set that has a literal TypeScript spelling in every output
 * profile.
 *
 * Why `@:ts.type`: this fixture compiles in the classic profile, where an
 * ordinary enum abstract prints as its underlying `string`. The metadata
 * replaces the printed type of `AnswerLevel` with the given text, so the
 * probe has a literal spelling to compare. It changes no runtime value.
 */
@:ts.type('"low" | "high"')
enum abstract AnswerLevel(String) {
  var Low = "low";
  var High = "high";
}

/**
 * Field types for `EnumAbstractAnswersProbe`. The field order is part of the
 * test: `genes.ts.SignatureCache` reads the fields in this order, and each
 * later field asks again about a declaration that an earlier field walked.
 */
@:keep
interface EnumAbstractAnswers {
  var cycleFirst: CycleA;
  var cycleEarly: CycleEarly;
  var cycleLate: CycleLate;
  var plainBox: AnswerBox<String>;
  var phaseBox: AnswerBox<AnswerPhase>;
  var loop: AnswerLoop;
  var plainSameEarly: AnswerSameEarly<String>;
  var plainSameLate: AnswerSameLate<String>;
  var plainText: String;
  var nullableLevel: Null<AnswerLevel>;
}
