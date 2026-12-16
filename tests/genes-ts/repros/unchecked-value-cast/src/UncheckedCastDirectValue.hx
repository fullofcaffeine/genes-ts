import UncheckedCastCrossModule.CrossTarget;

/**
 * Pure `@:genes.moduleValue`-only module omitting its synthetic `_Fields_`
 * owner class. TypeScript must retain `Register` for the planned unchecked
 * casts while Classic JavaScript stays free of `Register`.
 */
@:keep
@:genes.moduleValue("directOnlyCastVal")
final directOnlyCastVal: CrossTarget = cast "direct-only";

@:keep
@:genes.moduleValue("directOnlyCastList")
final directOnlyCastList: Array<CrossTarget> = [cast "direct-item"];
