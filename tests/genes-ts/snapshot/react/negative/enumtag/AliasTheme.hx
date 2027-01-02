package enumtag;

import enumtag.Button.ButtonVariant;

typedef VariantAlias1 = ButtonVariant;
typedef VariantAlias2 = VariantAlias1;

class AliasTheme {
  public static final AliasedLink: VariantAlias2 = ButtonVariant.Link;
}
