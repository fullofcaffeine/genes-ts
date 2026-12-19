import genes.react.DomElement;
import genes.react.Element;
import genes.react.JSX.*;
import genes.react.MouseEvent;

@:jsRequire("react-dom/server")
private extern class ReactDomServer {
  static function renderToStaticMarkup(element: Element): String;
}

/** Each element with all its own attributes that React accepts. */
class ElementAttributes {
  static function text(): Element
    return jsx('<div>
      <blockquote cite="/source">a</blockquote>
      <q cite="/source">b</q>
      <del cite="/why" dateTime="2026-12-18">c</del>
      <ins cite="/why" dateTime="2026-12-19">d</ins>
      <time dateTime="2026-12-19">e</time>
      <data value={12}>f</data>
      <ol reversed start={3} type="a"><li value={2}>g</li></ol>
      <details name="group" open><summary>h</summary>i</details>
    </div>');

  static function form(): Element
    return jsx('<form id="f">
      <fieldset disabled form="f" name="group"><legend>a</legend></fieldset>
      <select><optgroup disabled label="b"><option>c</option></optgroup></select>
      <output form="f" htmlFor="x" name="sum">d</output>
      <progress max={5} value={2} />
      <meter high={0.8} low={0.2} max={1} min={0} optimum={0.5} value={0.4} />
      <input formEncType="text/plain" formMethod="post" formNoValidate formTarget="_self" type="submit" />
      <textarea dirName="text.dir" />
    </form>');

  static function media(): Element
    return jsx('<div>
      <video controlsList="nodownload" disablePictureInPicture disableRemotePlayback height={90} poster="/a.png" width={160}>
        <source src="/a.mp4" type="video/mp4" />
        <track kind="captions" label="English" src="/a.vtt" srcLang="en" />
      </video>
      <picture><source height={9} media="(min-width: 1px)" sizes="1px" srcSet="/b.png" width={16} /></picture>
      <canvas height={10} width="20" />
      <embed height={1} src="/c.svg" type="image/svg+xml" width={2} />
      <object data="/d.svg" form="f" height={1} name="d" type="image/svg+xml" width={2} />
      <map name="m"><area alt="e" coords="0,0,1" download href="/e" referrerPolicy="origin" shape="circle" target="_self" /></map>
    </div>');

  static function table(): Element
    return jsx('<table><colgroup span={1} /><colgroup><col span={2} /></colgroup></table>');

  static function head(): Element
    return jsx('<head>
      <base href="/" target="_self" />
      <link blocking="render" href="/a.css" imageSizes="1px" imageSrcSet="/a.png" precedence="low" rel="stylesheet" />
      <style blocking="render" href="b" media="print" precedence="low" />
      <script async blocking="render" fetchPriority="low" src="/a.js" />
    </head>');

  static function slot(): Element
    return jsx('<slot name="title" />');

  /** The ref has the type of the canvas, so its own members are available. */
  static function canvasRef(): Element
    return jsx('<canvas ref={canvas -> {
      if (canvas != null)
        canvas.toDataURL();
    }} />');

  static function draw(event: MouseEvent<js.html.CanvasElement>): Void
    event.currentTarget.toDataURL();

  static function focus(event: MouseEvent<DomElement>): Void
    event.currentTarget.focus();

  /** A handler can name the canvas, or any HTML element. */
  static function canvasHandlers(): Element
    return jsx('<canvas onClick={draw} onMouseDown={focus} />');

  static function main()
    for (element in [
      text(),
      form(),
      media(),
      table(),
      head(),
      slot(),
      canvasRef(),
      canvasHandlers(),
      SharedAttributes.attributes(),
      SharedAttributes.events(),
      SharedAttributes.members(),
      SharedAttributes.exactElements()
    ])
      trace(ReactDomServer.renderToStaticMarkup(element));
}
