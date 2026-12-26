package enumtag;

import genes.react.Node;

typedef LinkProps = {
  final href: String;
  @:optional final children: Node;
}

@:genes.jsxComponentProps("enumtag.Link.LinkProps")
@:jsRequire("next/link", "default")
extern class Link {}
