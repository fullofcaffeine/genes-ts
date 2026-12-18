package tests.generationcaches;

/**
 * Three types that refer to each other. None of them reaches a JSON helper.
 *
 * `GenerationCachesProbe` types this module after generation, so it is not
 * part of the test program and emits nothing.
 */
typedef LinkedPerson = {
  @:optional final team: LinkedTeam;
  @:optional final company: LinkedCompany;
}

typedef LinkedTeam = {
  @:optional final lead: LinkedPerson;
  @:optional final company: LinkedCompany;
}

abstract LinkedCompany({
  final owner: LinkedPerson;
  final teams: Array<LinkedTeam>;
}) {}
