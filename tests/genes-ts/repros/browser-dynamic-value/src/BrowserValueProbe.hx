import js.html.CanvasElement;
import js.html.CanvasRenderingContext2D;
import js.html.FileReader;
import js.html.webgl.RenderingContext;
import js.html.webgl.WebGL2RenderingContext;

class Pen {
  public final context: CanvasRenderingContext2D;

  public function new(context: CanvasRenderingContext2D)
    this.context = context;
}

/** Haxe types these browser methods and fields as `Dynamic`. TypeScript does not. */
class BrowserValueProbe {
  static var kept: Null<CanvasRenderingContext2D> = null;

  static function member(canvas: CanvasElement): Void
    canvas.getContext2d().fillRect(0, 0, 1, 1);

  static function local(canvas: CanvasElement): Void {
    final context = canvas.getContext2d();
    context.fillRect(0, 0, 2, 2);
  }

  static function returned(canvas: CanvasElement): CanvasRenderingContext2D
    return canvas.getContext2d();

  static function argument(canvas: CanvasElement): Void
    draw(3, canvas.getContext2d());

  static function draw(size: Int, context: CanvasRenderingContext2D): Void
    context.fillRect(0, 0, size, size);

  static function webgl(canvas: CanvasElement): RenderingContext
    return canvas.getContextWebGL();

  static function webgl2(canvas: CanvasElement): WebGL2RenderingContext
    return canvas.getContextWebGL2();

  static function writtenCast(canvas: CanvasElement): Void
    (cast canvas.getContext("2d") : CanvasRenderingContext2D).fillRect(0, 0,
      4, 4);

  static function writtenType(canvas: CanvasElement): Void {
    final context: CanvasRenderingContext2D = canvas.getContext("2d");
    context.fillRect(0, 0, 5, 5);
  }

  static function nullable(canvas: CanvasElement): Null<CanvasRenderingContext2D>
    return canvas.getContext("none");

  static function assigned(canvas: CanvasElement): Void
    kept = canvas.getContext("2d");

  static function constructed(canvas: CanvasElement): Pen
    return new Pen(canvas.getContext("2d"));

  static function branch(canvas: CanvasElement,
      wide: Bool): CanvasRenderingContext2D
    return wide ? canvas.getContext("2d") : kept;

  static function parts(canvas: CanvasElement): {context: CanvasRenderingContext2D}
    return {context: canvas.getContext("2d")};

  static function elements(canvas: CanvasElement): Array<CanvasRenderingContext2D>
    return [canvas.getContext("2d")];

  static function later(canvas: CanvasElement): () -> CanvasRenderingContext2D
    return () -> canvas.getContext("2d");

  static function fileText(reader: FileReader): String
    return reader.result;

  static function restArguments(reader: FileReader): Int
    return count("first", reader.result, reader.result);

  static function count(first: String, others: haxe.Rest<String>): Int
    return others.length;

  static function rawCode(reader: FileReader): String
    return js.Syntax.code("String({0})", reader.result);

  /** The outer cast gives the type that the member needs. */
  static function twoCasts(reader: FileReader): String
    return (cast(cast reader.result : Int) : String).charAt(0);

  static function anyResult(reader: FileReader): Any
    return reader.result;

  static function nullableAny(reader: FileReader): Null<Any>
    return reader.result;

  static function fileLength(reader: FileReader): Int {
    final text: String = reader.result;
    return text.length;
  }

  static function color(context: CanvasRenderingContext2D): Dynamic
    return context.fillStyle;

  /** A `Dynamic` value stays `Dynamic`: the output adds no type. */
  static function dynamicLocal(canvas: CanvasElement): Dynamic {
    final context: Dynamic = canvas.getContext("2d");
    return context;
  }

  static function compared(canvas: CanvasElement): Bool
    return canvas.getContext("none") == null;

  static function written(context: CanvasRenderingContext2D): Void
    context.fillStyle = "green";

  static function assignedMember(canvas: CanvasElement): Void
    canvas.getContext2d().fillStyle = "blue";

  /** Haxe knows the type of these, so nothing changes. */
  static function typed(canvas: CanvasElement): String
    return canvas.toDataURL();

  static function main(): Void {
    final drawn: Array<String> = [];
    final canvas: CanvasElement = js.Syntax.code("Function('drawn', `
      const context = {
        fillStyle: 'red',
        fillRect: (x, y, width, height) => drawn.push(width + 'x' + height)
      };
      return {
        getContext: (name) => name === 'none' ? null : context,
        toDataURL: () => 'data'
      };
    `)({0})", drawn);
    member(canvas);
    local(canvas);
    argument(canvas);
    writtenCast(canvas);
    writtenType(canvas);
    assigned(canvas);
    final context = returned(canvas);
    final values: Array<Dynamic> = [
      constructed(canvas).context,
      branch(canvas, true),
      branch(canvas, false),
      parts(canvas).context,
      elements(canvas)[0],
      later(canvas)(),
      webgl(canvas),
      webgl2(canvas)
    ];
    final same = values.filter(value -> value == context).length;
    final before = color(context);
    written(context);
    final after = color(context);
    assignedMember(canvas);
    final reader: FileReader = js.Syntax.code("Function(`return { result: 'file' }`)()");
    trace('${drawn.join(" ")}, $same, ${nullable(canvas) == null}, $before, $after, ${color(context)}, ${dynamicLocal(canvas) == context}, ${compared(canvas)}, ${typed(canvas)}, ${fileText(reader)}, ${fileLength(reader)}, ${restArguments(reader)}, ${rawCode(reader)}, ${anyResult(reader)}, ${nullableAny(reader)}, ${twoCasts(reader)}');
  }
}
