#if (duplicate_case == "duplicate_classes")
@:keep
@:native("Twin")
class First {
  public static function id(): Int
    return 1;
}

@:keep
@:native("Twin")
class Second {
  public static function id(): Int
    return 2;
}
#elseif (duplicate_case == "native_clashes_declared")
@:keep
class Twin {
  public static function id(): Int
    return 1;
}

@:keep
@:native("Twin")
class Alias {
  public static function id(): Int
    return 2;
}
#elseif (duplicate_case == "duplicate_enums")
@:keep
@:native("SharedEnum")
enum FirstEnum {
  Alpha;
}

@:keep
@:native("SharedEnum")
enum SecondEnum {
  Beta;
}
#elseif (duplicate_case == "class_and_enum")
@:keep
@:native("SharedKind")
class KindClass {
  public static function id(): Int
    return 1;
}

@:keep
@:native("SharedKind")
enum KindEnum {
  Tag;
}
#elseif (duplicate_case == "class_and_typedef")
@:keep
@:native("SharedAlias")
class AliasClass {
  public static function id(): Int
    return 1;
}

typedef SharedAlias = {
  final value: Int;
}
#elseif (duplicate_case == "abstract_and_class")
abstract Counter(Int) {
  public static function next(value: Int): Int
    return value + 1;
}

@:keep
@:native("Counter")
class CounterAlias {
  public static function id(): Int
    return 2;
}
#elseif (duplicate_case == "extern_twins_allowed")
@:native("SharedExtern")
extern class ExtA {}

@:native("SharedExtern")
extern class ExtB {}

@:native("MixedName")
class PrintedOne {
  public static function id(): Int
    return 7;
}

@:native("MixedName")
extern class HostOne {}
#elseif (duplicate_case == "abstract_then_impl_named_class_allowed")
abstract Counter(Int) {
  public static function next(value: Int): Int
    return value + 1;
}

@:keep
@:native("Counter_Impl_")
class Helper {
  public static function id(): Int
    return 9;
}
#elseif (duplicate_case == "impl_named_class_then_abstract_allowed")
@:keep
@:native("Counter_Impl_")
class Helper {
  public static function id(): Int
    return 9;
}

abstract Counter(Int) {
  public static function next(value: Int): Int
    return value + 1;
}
#end

class DuplicateEmittedNameMain {
  #if (duplicate_case == "class_and_typedef")
  public static function acceptAlias(item: SharedAlias): Int
    return item.value;
  #elseif (duplicate_case == "late_reachability")
  public static function touchLate(value: DuplicateLateModule.LateSecond): Void {
    final _ = value;
  }
  #elseif (duplicate_case == "extern_twins_allowed")
  public static function acceptExterns(a: ExtA, b: ExtB, h: HostOne): Int {
    final _a = a;
    final _b = b;
    final _h = h;
    return PrintedOne.id();
  }
  #end

  static function main(): Void {
    #if (duplicate_case == "duplicate_classes")
    final _ = First.id() + Second.id();
    #elseif (duplicate_case == "native_clashes_declared")
    final _ = Twin.id() + Alias.id();
    #elseif (duplicate_case == "duplicate_enums")
    final _a = FirstEnum.Alpha;
    final _b = SecondEnum.Beta;
    #elseif (duplicate_case == "class_and_enum")
    final _ = KindClass.id();
    final __ = KindEnum.Tag;
    #elseif (duplicate_case == "class_and_typedef")
    final _ = AliasClass.id() + acceptAlias({value: 3});
    #elseif (duplicate_case == "abstract_and_class")
    final _ = Counter.next(1) + CounterAlias.id();
    #elseif (duplicate_case == "late_reachability")
    final _ = DuplicateLateModule.LateFirst.id();
    touchLate(null);
    #elseif (duplicate_case == "extern_twins_allowed")
    final _ = PrintedOne.id();
    #elseif (duplicate_case == "abstract_then_impl_named_class_allowed")
    final _ = Counter.next(4) + Helper.id();
    #elseif (duplicate_case == "impl_named_class_then_abstract_allowed")
    final _ = Helper.id() + Counter.next(1);
    #end
  }
}
