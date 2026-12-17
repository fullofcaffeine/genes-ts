package importlocal;

/** Prints one transcript that every output profile must produce. */
class Main {
  static function main(): Void {
    final sync = [
      ImportCollision.nested(),
      ImportCollision.closureOnly(),
      ImportCollision.several(true),
      ImportCollision.several(false),
      ImportCollision.unrelated(),
      ImportCollision.innerLocalOnly(),
      ImportCollision.laterSuffix(true),
      ImportCollision.laterSuffix(false),
      ImportCollision.earlierSuffix(),
      ImportCollision.closureSuffix(),
      ImportCollision.enclosingSuffix(),
      Direct.directSuffix(true),
      Direct.directSuffix(false)
    ].join("|");
    ImportCollision.read().then(session -> NodeConsole.log('$session|$sync'));
  }
}
