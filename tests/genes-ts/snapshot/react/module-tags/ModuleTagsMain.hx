import genes.react.Element;
import genes.ts.Imports;

/**
 * Runs the HXX tags of package `shelf` and prints the markup that each one
 * renders, one JSON line, so the TypeScript and classic builds can be
 * compared with the same expected text.
 *
 * See `shelf.Shelf` for the resolution rule that each tag exercises.
 */
class ModuleTagsMain {
  static function main() {
    final render: Element->String = Imports.namedImport("react-dom/server",
      "renderToStaticMarkup");
    trace(haxe.Json.stringify({
      packageField: render(shelf.Shelf.packageField()),
      packageFieldInChild: render(shelf.Shelf.packageFieldInChild("x")),
      local: render(shelf.Shelf.local()),
      imported: render(shelf.Imported.imported()),
      componentType: render(shelf.Shelf.componentType()),
      localDynamicTag: render(shelf.Shelf.localDynamicTag()),
      aliasedOverEnum: render(shelf.AliasedOverEnum.aliasedOverEnum()),
      narrowImportOverEnum: render(shelf.NarrowImportControl.narrowImportOverEnum())
    }));
  }
}
