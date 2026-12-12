'use strict';

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

const MAX_BODY = 2 * 1024 * 1024;
const SLOTS = new Set([1, 2, 3, 5, 6, 7, 9, 10, 11]);
const PUBLIC = path.join(__dirname, 'public');

function validateJson(value, depth = 0) {
  if (depth > 32) throw new Error('Recipe data is nested too deeply');
  if (value && typeof value === 'object') {
    for (const child of Object.values(value)) validateJson(child, depth + 1);
  }
}

function validateRecipes(value) {
  if (Array.isArray(value) && value.length === 0) return {};
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error('Recipes must be an object');
  validateJson(value);
  for (const [hash, recipe] of Object.entries(value)) {
    if (!hash || hash.length > 512 || !recipe || typeof recipe !== 'object' || Array.isArray(recipe)) {
      throw new Error('Invalid recipe entry');
    }
    if (!Number.isSafeInteger(recipe.count) || recipe.count < 1) {
      throw new Error(`Invalid output count for ${hash}`);
    }
    if (recipe.display_name !== undefined && (typeof recipe.display_name !== 'string' || recipe.display_name.length > 512)) {
      throw new Error(`Invalid display name for ${hash}`);
    }
    if (!Array.isArray(recipe.pattern) || recipe.pattern.length < 1 || recipe.pattern.length > 9) {
      throw new Error(`Invalid pattern for ${hash}`);
    }
    const used = new Set();
    for (const item of recipe.pattern) {
      if (!item || typeof item !== 'object' || Array.isArray(item) ||
          typeof item.name !== 'string' || !item.name || item.name.length > 512 ||
          !SLOTS.has(item.slot) || used.has(item.slot) ||
          (item.display_name !== undefined && (typeof item.display_name !== 'string' || item.display_name.length > 512))) {
        throw new Error(`Invalid ingredient for ${hash}`);
      }
      used.add(item.slot);
    }
  }
  return value;
}

function loadCloudEnv(file = path.join(__dirname, '.env')) {
  if (!fs.existsSync(file)) return;
  if (typeof process.loadEnvFile !== 'function') {
    throw new Error('Loading cloud/.env requires Node.js 20.12 or newer');
  }
  process.loadEnvFile(file);
}

function createServer({ token, dataFile }) {
  if (typeof token !== 'string' || token.length < 32 || /[\r\n]/.test(token)) {
    throw new Error('ARTIST_CLOUD_TOKEN must contain at least 32 characters without line breaks');
  }
  if (!dataFile) throw new Error('A data file is required');
  const secret = Buffer.from(token);
  let state = { revision: 0, recipes: {} };
  if (fs.existsSync(dataFile)) {
    const saved = JSON.parse(fs.readFileSync(dataFile, 'utf8'));
    if (!saved || !Number.isSafeInteger(saved.revision) || saved.revision < 0) throw new Error('Invalid cloud revision');
    state = { revision: saved.revision, recipes: validateRecipes(saved.recipes) };
  }

  function save(next) {
    fs.mkdirSync(path.dirname(dataFile), { recursive: true });
    const temporary = `${dataFile}.${crypto.randomBytes(12).toString('hex')}.tmp`;
    try {
      fs.writeFileSync(temporary, JSON.stringify(next), { flag: 'wx', mode: 0o600 });
      fs.renameSync(temporary, dataFile);
    } finally {
      if (fs.existsSync(temporary)) fs.unlinkSync(temporary);
    }
    state = next;
  }

  function json(res, status, value) {
    res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify(value));
  }

  return http.createServer((req, res) => {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Content-Security-Policy', "default-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'");
    const url = new URL(req.url, 'http://localhost');
    if (url.pathname === '/api/recipes') {
      const authorization = req.headers.authorization || '';
      const provided = Buffer.from(authorization.startsWith('Bearer ') ? authorization.slice(7) : '');
      if (provided.length !== secret.length || !crypto.timingSafeEqual(provided, secret)) {
        return json(res, 401, { error: 'Unauthorized' });
      }
      if (req.method === 'GET') return json(res, 200, state);
      if (req.method !== 'PUT') return json(res, 405, { error: 'Method not allowed' });
      if (!/^application\/json(?:\s*;|$)/i.test(req.headers['content-type'] || '')) {
        return json(res, 415, { error: 'Expected application/json' });
      }
      let size = 0, tooLarge = false;
      const chunks = [];
      req.on('data', chunk => {
        size += chunk.length;
        if (size > MAX_BODY) {
          if (!tooLarge) json(res, 413, { error: 'Request is too large' });
          tooLarge = true;
          chunks.length = 0;
        } else if (!tooLarge) chunks.push(chunk);
      });
      req.on('end', () => {
        if (tooLarge) return;
        let body, recipes;
        try {
          body = JSON.parse(Buffer.concat(chunks).toString('utf8'));
          if (!body || !Number.isSafeInteger(body.revision) || body.revision < 0) throw new Error('Invalid revision');
          if (body.mode !== undefined && body.mode !== 'merge' && body.mode !== 'replace') throw new Error('Invalid save mode');
          recipes = validateRecipes(body.recipes);
        } catch (err) {
          return json(res, 400, { error: err.message });
        }
        if (body.revision !== state.revision) return json(res, 409, { error: 'Cloud changed; reload before saving', revision: state.revision });
        if (state.revision >= Number.MAX_SAFE_INTEGER) return json(res, 500, { error: 'Revision limit reached' });
        if (body.mode !== 'replace') recipes = { ...state.recipes, ...recipes };
        try {
          save({ revision: state.revision + 1, recipes });
        } catch (err) {
          console.error('Cannot save cloud data:', err.message);
          return json(res, 500, { error: 'Cannot save cloud data' });
        }
        return json(res, 200, state);
      });
      req.on('error', err => console.error('Request error:', err.message));
      return;
    }
    const staticFiles = {
      '/': ['index.html', 'text/html; charset=utf-8'],
      '/app.js': ['app.js', 'text/javascript; charset=utf-8'],
      '/styles.css': ['styles.css', 'text/css; charset=utf-8'],
    };
    const file = staticFiles[url.pathname];
    if (!file || req.method !== 'GET') return json(res, 404, { error: 'Not found' });
    fs.readFile(path.join(PUBLIC, file[0]), (err, data) => {
      if (err) {
        console.error('Cannot read web asset:', err.message);
        return json(res, 500, { error: 'Cannot load web application' });
      }
      res.writeHead(200, { 'Content-Type': file[1] });
      res.end(data);
    });
  });
}

if (require.main === module) {
  loadCloudEnv();
  const port = Number(process.env.PORT || 8080);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid PORT');
  const server = createServer({
    token: process.env.ARTIST_CLOUD_TOKEN,
    dataFile: process.env.ARTIST_CLOUD_DATA || path.join(__dirname, 'data', 'recipes.json'),
  });
  server.listen(port, '127.0.0.1', () => console.log(`Artist Cloud listening on http://127.0.0.1:${port}`));
}

module.exports = { createServer, validateRecipes, loadCloudEnv };
