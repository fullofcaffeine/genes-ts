package colliding.subB;

@:keep
class Token {
  public final b: Int;

  public function new(b: Int) {
    this.b = b;
  }
}

@:keep
class RelMod {
  public static function makeToken(): Token {
    return new Token(7);
  }
}
