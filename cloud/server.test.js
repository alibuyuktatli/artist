'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { createServer, loadCloudEnv } = require('./server');

const token = 'a'.repeat(32);
const recipes = { 'minecraft:stick': {
  count: 4, display_name: 'Stick',
  pattern: [{ slot: 1, name: 'minecraft:planks', display_name: 'Planks' }, { slot: 5, name: 'minecraft:planks' }],
} };

test('authenticated storage, validation, concurrency and restart', async t => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'artist-cloud-test-'));
  const dataFile = path.join(directory, 'recipes.json');
  let server = createServer({ token, dataFile });
  t.after(() => { server.close(); fs.rmSync(directory, { recursive: true, force: true }); });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  let url = `http://127.0.0.1:${server.address().port}`;
  const send = (method, body, auth = token) => fetch(`${url}/api/recipes`, {
    method,
    headers: { Authorization: `Bearer ${auth}`, ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  assert.equal((await send('GET', undefined, 'wrong')).status, 401);
  let response = await send('GET');
  assert.deepEqual(await response.json(), { revision: 0, recipes: {} });
  response = await send('PUT', { revision: 0, recipes });
  assert.equal(response.status, 200);
  assert.equal((await response.json()).revision, 1);
  assert.equal((await send('PUT', { revision: 0, recipes: {} })).status, 409);
  const invalid = { bad: { count: 1, pattern: [{ slot: 4, name: 'invalid' }] } };
  assert.equal((await send('PUT', { revision: 1, recipes: invalid })).status, 400);
  assert.equal((await send('PUT', { revision: 1, recipes: { bad: { count: 1, pattern: [
    { slot: 1, name: 'x' }, { slot: 1, name: 'y' },
  ] } } })).status, 400);
  assert.deepEqual((await (await send('GET')).json()).recipes, recipes);
  await new Promise(resolve => server.close(resolve));
  server = createServer({ token, dataFile });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  url = `http://127.0.0.1:${server.address().port}`;
  assert.deepEqual(await (await send('GET')).json(), { revision: 1, recipes });
  response = await send('PUT', { revision: 1, recipes: [], mode: 'replace' });
  assert.deepEqual(await response.json(), { revision: 2, recipes: {} });
  const page = await fetch(url);
  assert.equal(page.status, 200);
  assert.match(page.headers.get('content-security-policy'), /frame-ancestors 'none'/);
});

test('rejects weak credentials and corrupted persisted data', t => {
  assert.throws(() => createServer({ token: 'short', dataFile: 'unused' }), /32 characters/);
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'artist-cloud-test-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const dataFile = path.join(directory, 'recipes.json');
  fs.writeFileSync(dataFile, '{broken');
  assert.throws(() => createServer({ token, dataFile }));
});

test('loads the optional token file without overriding the environment', t => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'artist-cloud-env-test-'));
  const file = path.join(directory, '.env');
  const original = process.env.ARTIST_CLOUD_TOKEN;
  t.after(() => {
    if (original === undefined) delete process.env.ARTIST_CLOUD_TOKEN;
    else process.env.ARTIST_CLOUD_TOKEN = original;
    fs.rmSync(directory, { recursive: true, force: true });
  });
  delete process.env.ARTIST_CLOUD_TOKEN;
  loadCloudEnv(file);
  fs.writeFileSync(file, `ARTIST_CLOUD_TOKEN=${token}\n`);
  if (typeof process.loadEnvFile !== 'function') {
    assert.throws(() => loadCloudEnv(file), /Node.js 20\.12/);
    return;
  }
  loadCloudEnv(file);
  assert.equal(process.env.ARTIST_CLOUD_TOKEN, token);
  process.env.ARTIST_CLOUD_TOKEN = 'b'.repeat(32);
  loadCloudEnv(file);
  assert.equal(process.env.ARTIST_CLOUD_TOKEN, 'b'.repeat(32));
});

test('merges game uploads while web saves can delete recipes', async t => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'artist-cloud-merge-test-'));
  const server = createServer({ token, dataFile: path.join(directory, 'recipes.json') });
  t.after(() => { server.close(); fs.rmSync(directory, { recursive: true, force: true }); });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const url = `http://127.0.0.1:${server.address().port}/api/recipes`;
  const send = body => fetch(url, {
    method: 'PUT', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  await send({ revision: 0, recipes });
  const replacement = { count: 2, pattern: [{ slot: 1, name: 'test:ore' }] };
  let response = await send({ revision: 1, mode: 'merge', recipes: { 'test:gear': replacement } });
  assert.deepEqual(await response.json(), { revision: 2, recipes: { ...recipes, 'test:gear': replacement } });
  response = await send({ revision: 2, mode: 'merge', recipes: { 'minecraft:stick': replacement } });
  assert.deepEqual(await response.json(), { revision: 3, recipes: {
    'minecraft:stick': replacement, 'test:gear': replacement,
  } });
  assert.equal((await send({ revision: 2, mode: 'merge', recipes: {} })).status, 409);
  assert.equal((await send({ revision: 3, mode: 'invalid', recipes: {} })).status, 400);
  response = await send({ revision: 3, mode: 'replace', recipes: { 'test:gear': replacement } });
  assert.deepEqual(await response.json(), { revision: 4, recipes: { 'test:gear': replacement } });
  response = await send({ revision: 4, recipes: {} });
  assert.deepEqual(await response.json(), { revision: 5, recipes: { 'test:gear': replacement } });
});
