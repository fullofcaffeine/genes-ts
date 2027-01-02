import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {spawnSync} from 'node:child_process';
import {createServer} from 'node:http';
import {dirname, join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {tmpdir} from 'node:os';
import {existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync} from 'node:fs';
import {analyzeCommits} from '@semantic-release/commit-analyzer';
import {generateNotes} from '@semantic-release/release-notes-generator';

const require = createRequire(import.meta.url);
const checkedPackages = new Set();
for (const consumer of ['semantic-release', '@semantic-release/commit-analyzer']) {
  const fromConsumer = createRequire(require.resolve(consumer));
  const fromMicromatch = createRequire(fromConsumer.resolve('micromatch'));
  // Resolve each actual release consumer: a root copy can hide a nested dependency.
  const packagePath = fromMicromatch.resolve('braces/package.json');
  const packageInfo = fromMicromatch(packagePath);
  assert.equal(packageInfo.name, '@fullofcaffeine/braces', consumer);
  assert.equal(packageInfo.version, '3.0.3-caf.1', consumer);
  if (!checkedPackages.has(packagePath)) {
    // Git advisory coverage cannot establish that this repair works.
    const depth = spawnSync(process.execPath, [join(dirname(packagePath), 'scripts/verify-depth.cjs')],
      {cwd:tmpdir(),encoding:'utf8',timeout:90000,maxBuffer:1024*1024});
    assert.ifError(depth.error);
    assert.equal(depth.status,0,depth.stderr || depth.stdout);
    checkedPackages.add(packagePath);
  }
  const matches = fromConsumer('micromatch');
  assert.deepEqual(matches(['core','ui','docs'], '{core,ui}'), ['core','ui']);
}
const logger = {log(){}, error(){}, success(){}};
const commit = message => ({message, hash:'1234567890123456789012345678901234567890'});
const base = {cwd:process.cwd(),logger};
assert.equal(await analyzeCommits({releaseRules:[{type:'feat',scope:'{core,ui}',release:'minor'}]},
  {...base,commits:[commit('feat(ui): add a useful feature')]}),'minor');
assert.equal(await analyzeCommits({}, {...base,commits:[commit('fix: preserve existing behavior')]}),'patch');
assert.equal(await analyzeCommits({}, {...base,commits:[commit('feat: change interface\n\nBREAKING CHANGE: callers must use the new input')]}),'major');
const notes = await generateNotes({}, {...base,
  options:{repositoryUrl:'https://github.com/fullofcaffeine/genes-ts'},
  lastRelease:{gitTag:'v0.1.0',version:'0.1.0'},
  nextRelease:{gitTag:'v0.2.0',version:'0.2.0'},
  commits:[commit('feat(ui): add a useful feature')]
});
assert.match(notes,/add a useful feature/);
assert.match(notes,/0\.2\.0/);
console.log('Release compatibility passed: actual nested fork, brace matching, minor/patch/major classification and release notes. No release or network publication requested.');

const fromHooks = createRequire(require.resolve('eslint-plugin-react-hooks'));
assert.equal(fromHooks('zod/package.json').version, '4.6.6');
console.log('Dependency compatibility passed: the hooks consumer selects patched Zod. Hooks behavior is checked by test:react-hooks.');

// Exercise the versions reached by consumers.
const fromAjv = createRequire(require.resolve('ajv'));
assert.equal(fromAjv('fast-uri/package.json').version, '3.1.9');
assert.equal(fromAjv('fast-uri').resolve('https://example.invalid/schema/', '../value'),
  'https://example.invalid/value');
const fromGithub = createRequire(import.meta.resolve('@semantic-release/github'));
assert.equal(fromGithub('undici/package.json').version, '7.30.1');
const {MockAgent, request: send} = fromGithub('undici');
const dispatcher = new MockAgent();
dispatcher.disableNetConnect();
try {
  dispatcher.get('https://example.invalid').intercept({path:'/probe',method:'GET'})
    .reply(200, {ok:true}, {headers:{'content-type':'application/json'}});
  const result = await send('https://example.invalid/probe', {dispatcher});
  assert.equal(result.statusCode, 200);
  assert.deepEqual(await result.body.json(), {ok:true});
  dispatcher.assertNoPendingInterceptors();
} finally {
  await dispatcher.close();
}

// Keep JSON parsing and rejection behavior at the actual Express boundary.
const fromExpress = createRequire(require.resolve('express'));
assert.equal(fromExpress('body-parser/package.json').version, '1.20.9');
const parseJson = fromExpress('body-parser').json({limit:'64b'});
const server = createServer((request, response) => {
  parseJson(request, response, error => {
    response.setHeader('content-type', 'application/json');
    response.statusCode = error ? error.status : 200;
    response.end(JSON.stringify(error ? {error:error.type} : request.body));
  });
});
try {
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(0, '127.0.0.1', resolve);
  });
  const address = server.address();
  assert(address !== null && typeof address === 'object');
  for (const [body, status, expected] of [
    ['{"ok":true}', 200, {ok:true}],
    ['{', 400, {error:'entity.parse.failed'}],
    [JSON.stringify({value:'x'.repeat(100)}), 413, {error:'entity.too.large'}]
  ]) {
    const response = await fetch(`http://127.0.0.1:${address.port}/`, {
      method:'POST', headers:{'content-type':'application/json'}, body
    });
    assert.equal(response.status, status);
    assert.deepEqual(await response.json(), expected);
  }
} finally {
  server.closeAllConnections();
  await new Promise((resolve, reject) => server.close(error => error ? reject(error) : resolve()));
}
console.log('Dependency compatibility passed: installed URI resolution, the HTTP client of the release plugin, and JSON parsing with malformed/oversized input rejection.');

// Keep the major glob and minimatch updates compatible with their real tool consumers.
// eslint and its config loaders call Minimatch; rimraf calls glob.
for (const consumer of ['eslint', '@eslint/config-array', '@eslint/eslintrc', 'rimraf']) {
  const fromConsumer = createRequire(require.resolve(consumer));
  assert.equal(fromConsumer('minimatch/package.json').version, '11.0.26', consumer);
  assert.equal(fromConsumer('glob/package.json').version, '15.0.14', consumer);
}
const minimatch = createRequire(require.resolve('eslint'))('minimatch');
const {Minimatch} = minimatch;
assert.equal(new Minimatch('src/**/*.js', {dot:true}).match('src/a/.b.js'), true);
assert.equal(new Minimatch('*.js', {matchBase:true}).match('src/a/b.js'), true);
assert.equal(new Minimatch('src/**/*.js').match('test/a.js'), false);
assert.equal(new Minimatch(minimatch.escape('src/[a-b].js')).match('src/[a-b].js'), true);
assert.equal(new Minimatch(minimatch.escape('src/[a-b].js')).match('src/a.js'), false);
const fixtureRoot = mkdtempSync(join(tmpdir(), 'genes-glob-'));
try {
  mkdirSync(join(fixtureRoot, 'a/b'), {recursive:true});
  for (const name of ['a/b/drop.txt', 'a/keep.md']) writeFileSync(join(fixtureRoot, name), '');
  const {globSync} = createRequire(require.resolve('rimraf'))('glob');
  assert.deepEqual(globSync('**/*.txt', {cwd:fixtureRoot, posix:true}), ['a/b/drop.txt']);
  const {rimraf} = await import('rimraf');
  await rimraf(join(fixtureRoot, '**/*.txt'), {glob:true});
  assert.equal(existsSync(join(fixtureRoot, 'a/b/drop.txt')), false);
  assert.equal(existsSync(join(fixtureRoot, 'a/keep.md')), true);
} finally {
  rmSync(fixtureRoot, {recursive:true, force:true});
}

// Keep Express query parsing working and the patched comma serializer from throwing.
const qs = fromExpress('qs');
assert.equal(fromExpress('qs/package.json').version, '6.16.1');
assert.deepEqual(qs.parse('a[b]=1&c=2'), {a:{b:'1'}, c:'2'});
assert.equal(qs.stringify({a:['b','c']}, {arrayFormat:'comma'}), 'a=b%2Cc');
assert.doesNotThrow(() => qs.stringify({a:[{toString:'x'}]}, {arrayFormat:'comma'}));

// The tooling release scripts list archives with tar.
const tar = require('tar');
assert.equal(require('tar/package.json').version, '8.2.2', 'direct root tar');
const tarFixtureRoot = mkdtempSync(join(tmpdir(), 'genes-tar-'));
try {
  mkdirSync(join(tarFixtureRoot, 'package'));
  for (const name of ['package.json', 'index.js']) writeFileSync(join(tarFixtureRoot, 'package', name), '{}');
  const file = join(tarFixtureRoot, 'probe.tgz');
  tar.createSync({file, cwd:tarFixtureRoot, gzip:true}, ['package/index.js', 'package/package.json']);
  const listed = [];
  tar.listSync({file, strict:true, onEntry:entry => listed.push(entry.path)});
  assert.deepEqual(listed, ['package/index.js', 'package/package.json']);
} finally {
  rmSync(tarFixtureRoot, {recursive:true, force:true});
}
console.log('Dependency compatibility passed: eslint Minimatch, rimraf and glob traversal on the patched majors, Express query parsing with the patched comma serializer, and direct tar listing.');

// semantic-release installs its npm plugin, and with it the complete npm
// program, also when a project does not use the plugin. A small package in
// tools/unused-npm-plugin takes its place. The release configuration must load
// without the plugin, and the default plugin list must fail with a clear text.
for (const unused of ['npm/package.json', 'pacote/package.json', 'node-gyp/package.json'])
  assert.throws(() => require.resolve(unused), {code:'MODULE_NOT_FOUND'}, `${unused} must not be installed`);
const {default: getConfig} = await import(
  new URL('lib/get-config.js', pathToFileURL(require.resolve('semantic-release/package.json'))));
const loadRelease = cwd => getConfig({cwd, env:{}, stdout:process.stdout, stderr:process.stderr, logger}, {});
const release = await loadRelease(process.cwd());
assert.deepEqual(release.options.plugins, require('../release.config.cjs').plugins);
const defaultsRoot = mkdtempSync(join(tmpdir(), 'genes-release-defaults-'));
try {
  writeFileSync(join(defaultsRoot, 'package.json'), JSON.stringify({name:'probe', version:'0.0.0'}));
  await assert.rejects(loadRelease(defaultsRoot), /replaced by tools\/unused-npm-plugin/);
} finally {
  rmSync(defaultsRoot, {recursive:true, force:true});
}
console.log('Release configuration passed: semantic-release loads it without the npm plugin, and the npm program is not installed.');
