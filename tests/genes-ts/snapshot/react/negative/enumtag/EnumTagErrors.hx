package enumtag;

import genes.react.Element;
#if hxx_negative_enum_tag_imported
import enumtag.Link;
import enumtag.Button;
#elseif hxx_negative_enum_tag_no_to_string
import enumtag.Button;
#elseif hxx_negative_enum_tag_dotted
import enumtag.Button;
#elseif hxx_negative_string_const_tag
import enumtag.Constants.Link;
#elseif hxx_negative_imported_string_field_tag
import enumtag.Constants.DynamicLink;
#elseif hxx_negative_imported_getter_string_tag
import enumtag.Constants.GetterLink;
#elseif hxx_negative_imported_module_getter_string_tag
import enumtag.ModuleGetter;
#elseif hxx_negative_enum_tag_two_hop_alias
import enumtag.AliasTheme.AliasedLink;
#elseif hxx_negative_non_extern_tagged_enum
import enumtag.Button;
#end

/**
 * Negative cases for capitalized HXX tags shadowed by string enum-abstract
 * values or imported string constants/fields (`GTS-HXX-TAG-007`, genes-562s.13).
 */
class EnumTagErrors {
  public static function render(): Element {
    #if hxx_negative_enum_tag_imported
    return <Link href="/enum">Go</Link>;
    #elseif hxx_negative_enum_tag_no_to_string
    return <Search />;
    #elseif hxx_negative_enum_tag_dotted
    return <ButtonVariant.Link href="/dotted">Go</ButtonVariant.Link>;
    #elseif hxx_negative_string_const_tag
    return <Link href="/const">Go</Link>;
    #elseif hxx_negative_imported_string_field_tag
    return <DynamicLink href="/field">Go</DynamicLink>;
    #elseif hxx_negative_imported_getter_string_tag
    return <GetterLink href="/getter">Go</GetterLink>;
    #elseif hxx_negative_imported_module_getter_string_tag
    return <ModGetterLink href="/mod-getter">Go</ModGetterLink>;
    #elseif hxx_negative_enum_tag_two_hop_alias
    return <AliasedLink href="/alias">Go</AliasedLink>;
    #elseif hxx_negative_non_extern_tagged_enum
    return <TaggedLink href="/tagged">Go</TaggedLink>;
    #else
    return <div />;
    #end
  }
}
