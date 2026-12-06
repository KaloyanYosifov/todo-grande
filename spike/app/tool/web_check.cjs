// Web check for the spike. Build first:
//   flutter build web --dart-define=SPIKE_USER=<user> --dart-define=SPIKE_RUN=<run>
// Run: NODE_PATH=<dir with playwright> SPIKE_USER=<user> SPIKE_RUN=<run> node tool/web_check.cjs
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { chromium } = require('playwright');

const root = path.join(__dirname, '..', 'build', 'web');
const compose = path.join(__dirname, '..', '..', 'compose.yml');
const user = process.env.SPIKE_USER;
const run = process.env.SPIKE_RUN;
const port = 47090;
const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm',
  '.json': 'application/json', '.png': 'image/png', '.otf': 'font/otf', '.ttf': 'font/ttf', '.frag': 'text/plain' };

function psql(sql) {
  return execFileSync('docker', ['compose', '-f', compose, 'exec', '-T', 'postgres', 'psql', '-U', 'spike', '-d', 'spike', '-tAc', sql])
    .toString().trim();
}

async function waitFor(what, timeoutMs, fn) {
  const start = Date.now();
  for (;;) {
    if (await fn()) return Date.now() - start;
    if (Date.now() - start > timeoutMs) throw new Error(`timeout after ${timeoutMs} ms: ${what}`);
    await new Promise((r) => setTimeout(r, 100));
  }
}

// Turns on the Flutter accessibility tree (as in my-player e2e/helpers.ts).
async function enableSemantics(page) {
  const placeholder = page.locator('flt-semantics-placeholder');
  const host = page.locator('flt-semantics-host flt-semantics');
  await host.first().or(placeholder).waitFor({ state: 'attached', timeout: 30_000 });
  if ((await placeholder.count()) > 0) await placeholder.dispatchEvent('click');
  await host.first().waitFor({ state: 'attached' });
}

const visible = (page, text) => () => page.getByText(text, { exact: true }).isVisible();

(async () => {
  const server = http.createServer((req, res) => {
    let file = path.join(root, decodeURIComponent(new URL(req.url, 'http://x').pathname));
    if (!file.startsWith(root)) { res.writeHead(403).end(); return; }
    if (fs.existsSync(file) && fs.statSync(file).isDirectory()) file = path.join(file, 'index.html');
    if (!fs.existsSync(file)) { res.writeHead(404).end(); return; }
    const headers = { 'Content-Type': types[path.extname(file)] ?? 'application/octet-stream' };
    // SPIKE_CSP sets a Content-Security-Policy header, to find the CSP that the app needs.
    if (process.env.SPIKE_CSP) headers['Content-Security-Policy'] = process.env.SPIKE_CSP;
    res.writeHead(200, headers);
    fs.createReadStream(file).pipe(res);
  }).listen(port);

  const browser = await chromium.launch();
  const context = await browser.newContext();
  const page = await context.newPage();
  page.on('console', (m) => { if (m.type() === 'error') console.log('console error:', m.text()); });
  page.on('worker', (w) => console.log('worker:', w.url()));
  await context.addInitScript(() => document.addEventListener('securitypolicyviolation', (e) =>
    console.error(`CSP violation: ${e.violatedDirective} ${e.blockedURI}`)));
  let failed = false;
  const step = async (name, fn) => {
    try { console.log(`PASS ${name} (${await fn()})`); } catch (e) { failed = true; console.log(`FAIL ${name}: ${e.message}`); }
  };

  try {
    await page.goto(`http://localhost:${port}/`);
    await enableSemantics(page);
    await waitFor('first sync', 60_000, visible(page, `Items (${user}) connected=true synced=true`));

    await step('psql insert shows', async () => {
      psql(`insert into items (id, user_id, title) values (gen_random_uuid(), '${user}', 'psql-${run}')`);
      return `${await waitFor('psql row in the list', 10_000, visible(page, `psql-${run}`))} ms`;
    });

    await step('Add makes a Postgres row', async () => {
      await page.getByRole('button', { name: 'Add' }).click();
      let row = '';
      await waitFor('Add row in Postgres', 10_000, () => (row = psql(`select title from items where user_id = '${user}' and title like 'Added %'`)) !== '');
      return row;
    });

    const afterReload = async (what) => {
      await enableSemantics(page);
      await waitFor(`psql row after ${what}`, 20_000, visible(page, `psql-${run}`));
      await waitFor(`Add row after ${what}`, 5_000, () => page.getByText(/^Added /).first().isVisible());
      return 'psql row and Add row shown';
    };

    await step('reload with the sync service and token server unreachable', async () => {
      await context.route(/:4708[01]\//, (route) => route.abort('internetdisconnected'));
      await page.reload();
      return afterReload('reload without backend');
    });

    await step('browser offline: reload', async () => {
      await context.setOffline(true);
      await page.reload();
      return afterReload('offline reload');
    });

  } catch (e) {
    failed = true;
    console.log(`FAIL setup: ${e.message}`);
  } finally {
    await browser.close();
    server.close();
  }
  process.exit(failed ? 1 : 0);
})();
