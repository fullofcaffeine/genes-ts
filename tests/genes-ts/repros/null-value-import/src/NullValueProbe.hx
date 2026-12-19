class NullValueProbe {
  static function main()
    trace([
      Argument.run(),
      Construct.run(),
      ObjectField.run(),
      Element.run(),
      Branch.run(),
      Returned.run(),
      Compare.run(),
      Optional.run(),
      Assign.run(),
      SameName.run()
    ].join(", "));
}
