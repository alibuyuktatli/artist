'use strict';

const $ = id => document.getElementById(id);
const slots = [1, 2, 3, 5, 6, 7, 9, 10, 11];
let token = '', revision = 0, draft = Object.create(null), selected = null, dirty = false, editorDirty = false;
let generation = 0, saving = false, importGeneration = null;
const checkedRecipes = new Set();
let visibleRecipes = [];

function message(text, isError = false) {
  $('status').textContent = text;
  $('status').classList.toggle('error', isError);
}

function objectCopy(value) {
  const result = Object.create(null);
  for (const [key, recipe] of Object.entries(value)) result[key] = recipe;
  return result;
}

function validateDraft(value) {
  if (!value || typeof value !== 'object' || (Array.isArray(value) && value.length)) throw new Error('Expected a recipe object.');
  for (const [hash, recipe] of Object.entries(value)) {
    if (!hash || hash.length > 512 || !recipe || typeof recipe !== 'object' || Array.isArray(recipe) ||
        !Number.isSafeInteger(recipe.count) || recipe.count < 1 ||
        (recipe.display_name !== undefined && (typeof recipe.display_name !== 'string' || recipe.display_name.length > 512)) ||
        !Array.isArray(recipe.pattern) || !recipe.pattern.length || recipe.pattern.length > 9) {
      throw new Error(`Invalid recipe: ${hash}`);
    }
    const seen = new Set();
    for (const item of recipe.pattern) {
      if (!item || typeof item !== 'object' || Array.isArray(item) || !slots.includes(item.slot) || seen.has(item.slot) ||
          typeof item.name !== 'string' || !item.name || item.name.length > 512 ||
          (item.display_name !== undefined && (typeof item.display_name !== 'string' || item.display_name.length > 512))) {
        throw new Error(`Invalid ingredient: ${hash}`);
      }
      seen.add(item.slot);
    }
  }
  return value;
}

function hasPendingEditor() {
  return !$('form').hidden && editorDirty;
}

function canDiscardEditor() {
  return !hasPendingEditor() || confirm('Discard changes in the open editor?');
}

function canDiscardDraft() {
  return !(dirty || hasPendingEditor()) || confirm('Discard unsaved changes?');
}

async function request(method, body) {
  const response = await fetch('/api/recipes', {
    method,
    headers: { Authorization: `Bearer ${token}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body && JSON.stringify(body),
    cache: 'no-store',
  });
  let data;
  try { data = await response.json(); } catch { throw new Error(`Invalid server response (${response.status})`); }
  if (!response.ok) throw new Error(data.error || `HTTP ${response.status}`);
  return data;
}

function renderList() {
  const list = $('list');
  list.replaceChildren();
  const query = $('search').value;
  let regex = null, searchError = '';
  if ($('regex').checked && query) {
    try { regex = new RegExp(query, 'i'); }
    catch (err) { searchError = `Invalid regex: ${err.message}`; }
  }
  $('search-error').hidden = !searchError;
  $('search-error').textContent = searchError;
  $('search').setAttribute('aria-invalid', String(Boolean(searchError)));
  visibleRecipes = [];
  for (const hash of checkedRecipes) if (!Object.hasOwn(draft, hash)) checkedRecipes.delete(hash);
  for (const hash of Object.keys(draft).sort((a, b) => a.localeCompare(b))) {
    const recipe = draft[hash];
    const searchable = [hash, recipe.display_name || ''];
    if (searchError || !searchable.some(text => regex ? regex.test(text) : text.toLowerCase().includes(query.toLowerCase()))) continue;
    visibleRecipes.push(hash);
    const row = document.createElement('div');
    row.className = 'recipe-row' + (checkedRecipes.has(hash) ? ' checked' : '');
    const checkbox = document.createElement('input');
    checkbox.type = 'checkbox';
    checkbox.checked = checkedRecipes.has(hash);
    checkbox.setAttribute('aria-label', `Select ${hash}`);
    checkbox.addEventListener('change', () => {
      if (checkbox.checked) checkedRecipes.add(hash); else checkedRecipes.delete(hash);
      renderList();
    });
    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'recipe' + (hash === selected ? ' selected' : '');
    button.textContent = recipe.display_name || hash;
    const id = document.createElement('span');
    id.textContent = hash;
    button.append(id);
    button.addEventListener('click', () => { if (canDiscardEditor()) openRecipe(hash); });
    row.append(checkbox, button);
    list.append(row);
  }
  $('list-summary').textContent = `${visibleRecipes.length} / ${Object.keys(draft).length} recipes shown · ${checkedRecipes.size} selected`;
  $('select-visible').disabled = !visibleRecipes.length;
  $('clear-selection').disabled = !checkedRecipes.size;
  $('delete-selected').disabled = !checkedRecipes.size || saving;
  $('delete-selected').textContent = `Delete selected (${checkedRecipes.size})`;
  $('revision').textContent = `revision ${revision}${dirty ? ' · unsaved' : ''}`;
}

function openRecipe(hash) {
  selected = hash;
  const recipe = hash === null ? null : draft[hash];
  $('empty').hidden = true;
  $('form').hidden = false;
  $('editor-title').textContent = recipe ? recipe.display_name || hash : 'New recipe';
  $('delete').hidden = !recipe;
  $('hash').value = hash || '';
  $('name').value = recipe && recipe.display_name || '';
  $('count').value = recipe ? recipe.count : 1;
  for (const slot of slots) {
    const ingredient = recipe && recipe.pattern.find(entry => entry.slot === slot);
    $(`slot-${slot}`).value = ingredient ? ingredient.name : '';
    $(`label-${slot}`).value = ingredient && ingredient.display_name || '';
  }
  editorDirty = false;
  renderList();
}

async function loadCloud() {
  const loadGeneration = generation, loadRevision = revision;
  const data = await request('GET');
  if (!Number.isSafeInteger(data.revision) || data.revision < 0 || !data.recipes || Array.isArray(data.recipes)) {
    throw new Error('Invalid cloud data');
  }
  validateDraft(data.recipes);
  if (generation !== loadGeneration || revision !== loadRevision || saving) {
    throw new Error('Draft changed while loading; reload again.');
  }
  draft = objectCopy(data.recipes);
  revision = data.revision;
  selected = null;
  checkedRecipes.clear();
  dirty = editorDirty = false;
  generation++;
  $('form').hidden = true;
  $('empty').hidden = false;
  renderList();
  message(`Connected · revision ${revision}`);
}

for (const [index, slot] of slots.entries()) {
  const box = document.createElement('div');
  box.className = 'slot';
  const label = document.createElement('label');
  label.htmlFor = `slot-${slot}`;
  label.textContent = `SLOT ${index + 1}`;
  const input = document.createElement('input');
  input.id = `slot-${slot}`;
  input.placeholder = 'Item ID / hash';
  input.maxLength = 512;
  const name = document.createElement('input');
  name.id = `label-${slot}`;
  name.placeholder = 'Display name (optional)';
  name.maxLength = 512;
  name.setAttribute('aria-label', `Slot ${index + 1} display name`);
  box.append(label, input, name);
  $('grid').append(box);
}

$('connect').addEventListener('click', async () => {
  token = $('token').value;
  if (!token) return message('Enter an access token.', true);
  try {
    await loadCloud();
    $('token').value = '';
    $('auth').hidden = true;
    $('workspace').hidden = false;
  } catch (err) {
    token = '';
    message(err.message, true);
  }
});
$('search').addEventListener('input', renderList);
$('regex').addEventListener('change', renderList);
$('select-visible').addEventListener('click', () => {
  for (const hash of visibleRecipes) checkedRecipes.add(hash);
  renderList();
});
$('clear-selection').addEventListener('click', () => { checkedRecipes.clear(); renderList(); });
$('delete-selected').addEventListener('click', () => {
  if (saving) return message('Wait for the current save to finish.', true);
  if (!checkedRecipes.size) return;
  if (hasPendingEditor()) return message('Apply or discard the open editor changes first.', true);
  if (!confirm(`Delete ${checkedRecipes.size} selected recipes from the draft, including selections hidden by the filter? Save to cloud to publish.`)) return;
  const count = checkedRecipes.size;
  if (checkedRecipes.has(selected)) {
    selected = null;
    $('form').hidden = true;
    $('empty').hidden = false;
    editorDirty = false;
  }
  for (const hash of checkedRecipes) delete draft[hash];
  checkedRecipes.clear();
  dirty = true;
  generation++;
  renderList();
  message(`${count} recipes removed from draft. Save to cloud to publish.`);
});
$('new').addEventListener('click', () => { if (canDiscardEditor()) openRecipe(null); });
$('form').addEventListener('input', () => { editorDirty = true; generation++; });
$('form').addEventListener('submit', event => {
  event.preventDefault();
  const hash = $('hash').value.trim(), name = $('name').value.trim(), count = Number($('count').value);
  if (!hash || !Number.isSafeInteger(count) || count < 1) return message('Enter a valid output ID and positive count.', true);
  if (hash !== selected && Object.hasOwn(draft, hash)) return message('That output ID already exists.', true);
  const existing = selected !== null ? draft[selected] : null;
  const pattern = [];
  for (const slot of slots) {
    const ingredientName = $(`slot-${slot}`).value.trim();
    const display = $(`label-${slot}`).value.trim();
    if (!ingredientName && display) return message('A slot display name requires an item ID.', true);
    if (ingredientName) {
      const old = existing && existing.pattern.find(item => item.slot === slot && item.name === ingredientName);
      const ingredient = { ...(old || {}), slot, name: ingredientName };
      if (display) ingredient.display_name = display; else delete ingredient.display_name;
      pattern.push(ingredient);
    }
  }
  if (!pattern.length) return message('Add at least one ingredient.', true);
  const recipe = { ...(existing || {}), count, pattern };
  if (name) recipe.display_name = name; else delete recipe.display_name;
  if (selected !== null && selected !== hash) {
    delete draft[selected];
    if (checkedRecipes.delete(selected)) checkedRecipes.add(hash);
  }
  draft[hash] = recipe;
  selected = hash;
  dirty = true;
  generation++;
  editorDirty = false;
  openRecipe(hash);
  message('Draft updated. Save to cloud to publish.');
});
$('delete').addEventListener('click', () => {
  if (selected === null || !confirm('Delete this recipe from the draft?')) return;
  delete draft[selected];
  selected = null;
  dirty = true;
  generation++;
  editorDirty = false;
  $('form').hidden = true;
  $('empty').hidden = false;
  renderList();
  message('Recipe removed from draft. Save to cloud to publish.');
});
$('reload').addEventListener('click', async () => {
  if (saving) return message('Wait for the current save to finish.', true);
  if (!canDiscardDraft()) return;
  try { await loadCloud(); } catch (err) { message(err.message, true); }
});
$('save').addEventListener('click', async () => {
  if (saving) return;
  if (hasPendingEditor()) return message('Apply or discard the open editor changes first.', true);
  if (!dirty) return message('No draft changes to save.');
  const savedGeneration = generation;
  saving = true;
  $('save').disabled = true;
  try {
    const data = await request('PUT', { revision, recipes: draft, mode: 'replace' });
    revision = data.revision;
    dirty = generation !== savedGeneration;
    renderList();
    message(dirty ? `Saved revision ${revision}; newer draft changes remain.` : `Saved · revision ${revision}`);
  } catch (err) { message(err.message, true); }
  finally { saving = false; $('save').disabled = false; renderList(); }
});
$('export').addEventListener('click', () => {
  if (hasPendingEditor()) return message('Apply or discard the open editor changes first.', true);
  const url = URL.createObjectURL(new Blob([JSON.stringify(draft, null, 2)], { type: 'application/json' }));
  const link = document.createElement('a');
  link.href = url;
  link.download = 'craft.json';
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
});
$('import').addEventListener('click', () => {
  if (saving) return message('Wait for the current save to finish.', true);
  if (canDiscardDraft()) {
    importGeneration = generation;
    $('file').click();
  }
});
$('file').addEventListener('change', async () => {
  const file = $('file').files[0];
  $('file').value = '';
  if (!file) return;
  try {
    if (file.size > 2 * 1024 * 1024) throw new Error('File is too large.');
    const recipes = validateDraft(JSON.parse(await file.text()));
    if (generation !== importGeneration || saving) throw new Error('Draft changed while reading the file; import again.');
    draft = objectCopy(recipes);
    selected = null;
    checkedRecipes.clear();
    dirty = true;
    generation++;
    editorDirty = false;
    $('form').hidden = true;
    $('empty').hidden = false;
    renderList();
    message('Imported as draft. Save to cloud to validate and publish.');
  } catch (err) { message(err.message, true); }
});
window.addEventListener('beforeunload', event => { if (dirty || hasPendingEditor()) event.preventDefault(); });
