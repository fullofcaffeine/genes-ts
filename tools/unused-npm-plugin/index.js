// semantic-release always installs its npm plugin, and that plugin brings in
// the complete npm program: about 150 packages, some with known weaknesses.
// release.config.cjs does not use the plugin, because this repository does not
// publish to npm with semantic-release. `resolutions` in package.json installs
// this file in its place.
throw new Error(
  "@semantic-release/npm is replaced by tools/unused-npm-plugin. To publish to npm with semantic-release, first remove that entry from `resolutions` in package.json."
);
