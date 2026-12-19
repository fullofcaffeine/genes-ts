package module_function_invalid;

function occupiedBinding(): Int {
  return 1;
}

#if module_function_extern
@:genes.moduleFunction("externalSelected")
extern function externalSelected(): String;
#end

#if module_function_renamed_unaliasable_collision
@:expose("occupiedBinding")
@:genes.moduleFunction("occupiedBinding")
function differentlyAuthored(): Int {
  return 2;
}
#end

#if module_function_module_field_rename
@:genes.moduleFunction("renamedModuleFunction")
function originalModuleFunction(): Int {
  return 1;
}
#end

#if module_function_compiler_internal
// A compiler-internal field is in no module request plan, so the check of its
// marker stays in the root-export loop of the generator.

@:genes.compilerInternal
@:genes.moduleFunction("await")
function compilerInternalCarrier(): Int {
  return 3;
}
#end

#if (module_value_arity || module_value_arity_multiple
  || module_value_nonliteral || module_value_empty
  || module_value_identifier || module_value_public_name
  || module_value_native_name || module_value_dual_marker
  || module_value_mutable || module_value_function || module_value_call
  || module_value_constructor || module_value_operator || module_value_local
  || module_value_control_flow || module_value_function_value
  || module_value_property || module_value_enum
  || module_value_explicit_cast || module_value_later_reference
  || module_value_mixed || module_value_empty_position_public_name)
@:keep
class ModuleValueWitness {
  static final value = ModuleValueInvalid.value;
}
#elseif module_value_class_static
@:keep
class ModuleValueWitness {
  static final value = ModuleValueInvalid.value;
}
#end

@:keep
class CollisionOwner {}

#if module_function_generic_owner
@:keep
class Invalid<T> {
  @:genes.moduleFunction("genericOwnerFunction")
  public static function selected(value: Int): Int {
    return value;
  }
}
#else
@:keep
class Invalid {
  #if module_function_instance
  public function new() {}
  #end

  #if module_function_arity
  @:genes.moduleFunction
  #elseif module_function_arity_multiple
  @:genes.moduleFunction("first", "second")
  #elseif module_function_nonliteral
  @:genes.moduleFunction(BINDING)
  #elseif module_function_empty
  @:genes.moduleFunction("")
  #elseif module_function_identifier
  @:genes.moduleFunction("await")
  #elseif module_function_object_global
  @:genes.moduleFunction("Object")
  #elseif module_function_undefined_global
  @:genes.moduleFunction("undefined")
  #elseif module_function_collision
  @:genes.moduleFunction("CollisionOwner")
  #elseif module_function_window_global
  @:genes.moduleFunction("window")
  #elseif module_function_duplicate
  @:genes.moduleFunction("duplicateBinding")
  #elseif module_function_instance
  @:genes.moduleFunction("instanceFunction")
  #elseif module_function_inline
  @:genes.moduleFunction("inlineFunction")
  #elseif module_function_dynamic
  @:genes.moduleFunction("dynamicFunction")
  #elseif module_function_overload
  @:genes.moduleFunction("overloadedFunction")
  @:overload(function(value: String): String {})
  #elseif module_function_raw_syntax
  @:genes.moduleFunction("rawSyntaxFunction")
  #elseif module_function_lazy_raw_syntax
  @:genes.moduleFunction("lazyRawSyntaxFunction")
  #elseif module_function_property
  @:genes.moduleFunction("propertyFunction")
  #elseif module_function_prototype
  @:native("prototype")
  @:genes.moduleFunction("prototypeFunction")
  #elseif module_function_duplicate_native
  @:native("sharedProperty")
  @:genes.moduleFunction("duplicateNativeFunction")
  #elseif module_function_import_collision
  @:genes.moduleFunction("ImportedBinding")
  #elseif module_function_module_field_collision
  @:genes.moduleFunction("occupiedBinding")
  #elseif module_function_global_collision
  @:genes.moduleFunction("\u0024global")
  #elseif module_function_private_helper_collision
  @:genes.moduleFunction("__Invalid_privateHelper")
  #end
  #if module_function_property
  public static var selected: Int = 1;
  #elseif module_function_instance
  public function selected(value: Int): Int {
  #elseif module_function_inline
  public static inline function selected(value: Int): Int {
  #elseif module_function_dynamic
  public static dynamic function selected(value: Int): Int {
  #else
  #if module_function_expose_mismatch
  @:expose("publicSelected")
  @:genes.moduleFunction("privateSelected")
  #elseif module_function_expose_arity
  @:expose("first", "second")
  @:genes.moduleFunction("selected")
  #elseif module_function_expose_nonliteral
  @:expose(BINDING)
  @:genes.moduleFunction("selected")
  #elseif module_function_expose_empty
  @:expose("")
  @:genes.moduleFunction("selected")
  #elseif module_function_expose_identifier
  @:expose("await")
  @:genes.moduleFunction("selected")
  #end
  public static function selected(value: Int): Int {
  #end
#if !module_function_property
#if module_function_raw_syntax
return js.Syntax.code("{0} + 1", value);
#elseif module_function_lazy_raw_syntax
genes.Genes.dynamicImport(ImportedBinding -> {
  js.Syntax.code("this.value = {0}", ImportedBinding.value());
});
return value;
#elseif (module_function_import_collision
  || module_function_empty_position_import_collision)
return ImportedBinding.value();
#elseif module_function_private_helper_collision
return privateHelper(value);
#else
return value;
#end
}
#end

#if module_function_duplicate
@:genes.moduleFunction("duplicateBinding")
public static function second(value: Int): Int {
  return value + 1;
}
#end

#if module_function_duplicate_native
@:native("sharedProperty")
public static function second(value: Int): Int {
  return value + 1;
}
#end

#if module_function_private_helper_collision
@:genesLowerPrivateHelper
static function privateHelper(value: Int): Int {
  return value + 1;
}
#end
}
#end

class Main {
  static function main(): Void {
    occupiedBinding();
    #if module_value_deferred
    trace(metadata.title);
    #elseif module_function_extern
    trace(externalSelected());
    #elseif module_function_renamed_unaliasable_collision
    trace(differentlyAuthored());
    #elseif module_function_module_field_rename
    originalModuleFunction();
    #elseif module_function_compiler_internal
    compilerInternalCarrier();
    #elseif module_function_generic_owner
    Invalid.selected(1);
    #elseif module_function_instance
    new Invalid().selected(1);
    #elseif module_function_property
    Invalid.selected;
    #else
    Invalid.selected(1);
    #end
  }
}
