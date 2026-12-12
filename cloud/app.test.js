'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

function setup() {
  class Element {
    constructor() {
      this.children = [];
      this.handlers = {};
      this.value = '';
      this.hidden = false;
      this.checked = false;
      this.classList = { toggle() {} };
    }
    append(...children) { this.children.push(...children); }
    replaceChildren() { this.children = []; }
    setAttribute() {}
    addEventListener(name, handler) { this.handlers[name] = handler; }
    fire(name) { return this.handlers[name]({ preventDefault() {} }); }
  }
  const elements = new Map();
  const get = id => {
    if (!elements.has(id)) elements.set(id, new Element());
    return elements.get(id);
  };
  get('form').hidden = true;
  const recipe = name => ({ count: 1, display_name: name,
    pattern: [{ slot: 1, name: 'test:ore', display_name: 'Raw Material' }] });
  let state = { revision: 0, recipes: {
    'test:gear': recipe('Gear'), 'test:plate': recipe('Plate'), 'other:gear': recipe('Other Gear'),
  } };
  let confirmation = true, lastSave;
  const context = vm.createContext({
    document: { getElementById: get, createElement: () => new Element() },
    window: { addEventListener() {} },
    confirm: () => confirmation,
    fetch: async (_, options) => {
      if (options.method === 'PUT') {
        lastSave = JSON.parse(options.body);
        state = { revision: state.revision + 1, recipes: lastSave.recipes };
      }
      return { ok: true, json: async () => structuredClone(state) };
    },
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, 'public', 'app.js'), 'utf8'), context);
  return { get, setConfirmation: value => { confirmation = value; }, save: () => lastSave,
    state: () => state };
}

test('regex filtering, hidden bulk selections and confirmed deletion persist on save', async () => {
  const t = setup();
  t.get('token').value = 'test-token';
  await t.get('connect').fire('click');
  t.get('regex').checked = true;
  t.get('search').value = '^test:(gear|plate)$';
  t.get('search').fire('input');
  assert.equal(t.get('list').children.length, 2);
  t.get('select-visible').fire('click');
  t.get('search').value = '^other:';
  t.get('search').fire('input');
  assert.equal(t.get('list').children.length, 1);
  assert.equal(t.get('delete-selected').textContent, 'Delete selected (2)');
  t.setConfirmation(false);
  t.get('delete-selected').fire('click');
  assert.equal(t.get('delete-selected').textContent, 'Delete selected (2)');
  t.setConfirmation(true);
  t.get('delete-selected').fire('click');
  assert.match(t.get('status').textContent, /2 recipes removed/);
  assert.equal(Object.keys(t.state().recipes).length, 3);
  await t.get('save').fire('click');
  assert.equal(t.save().mode, 'replace');
  assert.deepEqual(Object.keys(t.state().recipes), ['other:gear']);
});

test('invalid regex shows an error; literal searches, checkboxes and clearing still work', async () => {
  const t = setup();
  t.get('token').value = 'test-token';
  await t.get('connect').fire('click');
  t.get('regex').checked = true;
  t.get('search').value = '[';
  t.get('search').fire('input');
  assert.equal(t.get('search-error').hidden, false);
  assert.equal(t.get('list').children.length, 0);
  assert.equal(t.get('select-visible').disabled, true);
  t.get('regex').checked = false;
  t.get('search').value = 'GEAR';
  t.get('regex').fire('change');
  assert.equal(t.get('search-error').hidden, true);
  assert.equal(t.get('list').children.length, 2);
  const checkbox = t.get('list').children[0].children[0];
  checkbox.checked = true;
  checkbox.fire('change');
  assert.equal(t.get('delete-selected').textContent, 'Delete selected (1)');
  t.get('clear-selection').fire('click');
  assert.equal(t.get('delete-selected').disabled, true);
});

test('literal and regex searches match output names and IDs only', async () => {
  const t = setup();
  t.get('token').value = 'test-token';
  await t.get('connect').fire('click');
  for (const regex of [false, true]) {
    t.get('regex').checked = regex;
    for (const [query, count] of [['test:ore', 0], ['Raw Material', 0], ['plate', 1], ['other:gear', 1]]) {
      t.get('search').value = query;
      t.get('search').fire('input');
      assert.equal(t.get('list').children.length, count, `${regex ? 'regex' : 'literal'}: ${query}`);
    }
  }
});
