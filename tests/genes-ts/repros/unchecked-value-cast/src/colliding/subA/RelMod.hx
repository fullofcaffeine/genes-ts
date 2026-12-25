package colliding.subA;

@:keep
class Token {
  public final a: String;

  public function new(a: String) {
    this.a = a;
  }
}

@:keep
class RelMod {
  public static function makeToken(): Token {
    return new Token("rel-a");
  }
}
