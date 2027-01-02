package enumtag;

enum abstract ButtonVariant(String) to String {
  final Link = "link";
}

enum abstract IconName(String) {
  final Search = "search";
}

@:genes.jsxComponentProps("enumtag.Link.LinkProps")
enum abstract NonExternTaggedEnum(String) {
  final TaggedLink = "link";
}

class Button {
  public static function label(): String {
    return "button";
  }
}
