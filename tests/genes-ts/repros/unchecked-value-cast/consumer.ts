import {
  ChildTarget,
  ParentTarget,
  UncheckedCastProbe,
  UncheckedCastTarget
} from "./out/typescript/UncheckedCastProbe.js";
import { directCastToCrossTarget } from "./out/typescript/UncheckedCastDirect.js";
import type { CrossTarget } from "./out/typescript/UncheckedCastCrossModule.js";

const localTarget: UncheckedCastTarget = UncheckedCastProbe.castLocal("hello");
const returnTarget: UncheckedCastTarget = UncheckedCastProbe.castReturn("hello");
const singleEvalTarget: UncheckedCastTarget = UncheckedCastProbe.castSingleEval();
const crossArg: string = UncheckedCastProbe.castCrossModuleArgument("cross");
const assignedTarget: UncheckedCastTarget = UncheckedCastProbe.castAssignment("assign");
const collection: {
  readonly items: Array<UncheckedCastTarget>;
  readonly item: UncheckedCastTarget;
} = UncheckedCastProbe.castArrayAndRecord("coll");
const switched: UncheckedCastTarget = UncheckedCastProbe.castSwitchValue(1, "sw");
const memberLabel: string = UncheckedCastProbe.castMemberRead({ label: "ok" });
const nullableLabel: string = UncheckedCastProbe.castNullableMemberRead({ label: "ok" });
const boundGreet: () => string = UncheckedCastProbe.castBoundMethod({
  label: "ok",
  greet: () => "hi"
});
const child: ChildTarget = new ChildTarget("c", 1);
const downcast: ChildTarget = UncheckedCastProbe.castDowncast(child);
const upcast: ParentTarget = UncheckedCastProbe.keepAssignableUpcast(child);
const numeric: number = UncheckedCastProbe.keepAssignableNumeric(7);
const fromDyn: UncheckedCastTarget = UncheckedCastProbe.keepDynamicSource("dyn");
const primitive: number = UncheckedCastProbe.castUnrelatedPrimitive("42");
const direct: CrossTarget = directCastToCrossTarget("direct");

void [
  localTarget,
  returnTarget,
  singleEvalTarget,
  crossArg,
  assignedTarget,
  collection,
  switched,
  memberLabel,
  nullableLabel,
  boundGreet,
  downcast,
  upcast,
  numeric,
  fromDyn,
  primitive,
  direct
];
