import genes.Genes;
import genes.react.Element;
import genes.react.JSX.*;
import genes.react.React.useState;
import lazy.Numbers;
import lazy.Words;

/** Runs a component without a browser. */
@:jsRequire("react-dom/server")
private extern class ReactDomServer {
  static function renderToStaticMarkup(element: Element): String;
}

private typedef LoadProps = {
  var text: String;

  /** Gets the function that a click would run. */
  var onReady: (load: () -> Void)->Void;

  var onText: String->Void;
}

/** React components and a hook that load a module when they need it. */
@:jsx_inline_markup
class DynamicImportProbe {
  @:genes.reactComponent
  public static function Shouter(props: LoadProps): Element {
    final result = useState(props.text);
    function load(): Void {
      Genes.dynamicImport(Words -> {
        final text = Words.shout(props.text);
        result.set(text);
        props.onText(text);
      });
    }
    props.onReady(load);
    return <button onClick={_ -> load()}>{result.value}</button>;
  }

  @:genes.reactHook
  public static function useTwoModules(text: String,
      onText: String->Void): () -> Void {
    final count = useState(2);
    return () -> {
      Genes.dynamicImport((Words, Numbers) -> {
        onText(Words.shout(text) + Numbers.twice(count.value));
      });
    };
  }

  @:genes.reactComponent
  public static function Both(props: LoadProps): Element {
    props.onReady(useTwoModules(props.text, props.onText));
    return <p>{props.text}</p>;
  }

  @:genes.moduleFunction("loadWords")
  public static function loadLater(text: String, onText: String->Void): Void {
    Genes.dynamicImport(Words -> {
      onText(Words.shout(text));
    });
  }

  static function main(): Void {
    final texts: Array<String> = [];
    final loads: Array<() -> Void> = [];
    final onReady = (load: () -> Void) -> {
      loads.push(load);
    };
    final onText = (text: String) -> {
      texts.push(text);
      if (texts.length > 4) {
        texts.sort(Reflect.compare);
        trace(texts.join(" "));
      }
    };
    texts.push(ReactDomServer.renderToStaticMarkup(<Shouter text="a" onReady={onReady} onText={onText} />));
    texts.push(ReactDomServer.renderToStaticMarkup(<Both text="b" onReady={onReady} onText={onText} />));
    for (load in loads)
      load();
    loadLater("c", onText);
  }
}
