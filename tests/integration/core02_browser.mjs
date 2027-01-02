import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { createHash, randomUUID, X509Certificate } from 'node:crypto';
import { once } from 'node:events';
import { readFileSync, createReadStream, statSync, mkdirSync, writeFileSync } from 'node:fs';
import { readFile as read } from 'node:fs/promises';
import { request } from 'node:http';
import { createServer } from 'node:https';
import { join, resolve, sep, extname } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

const [origin, apiPort, temporary] = process.argv.slice(2);
const ownerUrl = new URL(origin);
assert.equal(ownerUrl.hostname, 'pos-browser.example.test');
assert.equal(ownerUrl.protocol, 'https:');
const keyPath = join(temporary, 'loopback.key');
const certPath = join(temporary, 'loopback.crt');
execFileSync('openssl', [
  'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-noenc',
  '-days', '1', '-subj', `/CN=${ownerUrl.hostname}`, '-addext', `subjectAltName=DNS:${ownerUrl.hostname}`,
  '-keyout', keyPath, '-out', certPath,
], { stdio: 'ignore' });
const tls = { key: readFileSync(keyPath), cert: readFileSync(certPath) };
const spki = new X509Certificate(tls.cert).publicKey.export({ type: 'spki', format: 'der' });
const thumbprint = createHash('sha256').update(spki).digest('base64');
const events = [];
let clientAddress = '198.51.100.31';
const webDist = process.env.POS_TEST_OWNER_WEB_DIST ? resolve(process.env.POS_TEST_OWNER_WEB_DIST) : null;
let serveOwnerWeb = false;
let failCategoryPageOnce = null;
if (webDist) {
  assert(statSync(join(webDist, 'index.html')).isFile());
  assert(statSync(join(webDist, 'main.dart.js')).isFile());
}

// Serve only the supplied compiled build from the same synthetic HTTPS origin.
function ownerWebAsset(incoming, outgoing) {
  const pathname = new URL(incoming.url, origin).pathname;
  const file = resolve(webDist, '.' + (pathname === '/' ? '/index.html' : pathname));
  const mime = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.json': 'application/json', '.wasm': 'application/wasm', '.css': 'text/css', '.png': 'image/png', '.woff2': 'font/woff2', '.ttf': 'font/ttf', '.otf': 'font/otf' };
  let size;
  try {
    if (!file.startsWith(webDist + sep)) throw Error('invalid local asset');
    size = statSync(file);
    if (!size.isFile()) throw Error('asset not found');
  } catch {
    outgoing.writeHead(404); outgoing.end(); return;
  }
  outgoing.writeHead(200, { 'Content-Type': mime[extname(file)] || 'application/octet-stream', 'Content-Length': size.size, 'Cache-Control': 'no-store' });
  createReadStream(file).pipe(outgoing);
}


function fixturePage(response) {
  response.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
  response.end('<!doctype html><title>CORE-02 synthetic browser test</title>');
}

const proxy = createServer(tls, (incoming, outgoing) => {
  if (!incoming.url.startsWith('/v1/')) {
    if (serveOwnerWeb) ownerWebAsset(incoming, outgoing);
    else fixturePage(outgoing);
    return;
  }
  // The connected B04 rehearsal can fail one exact local read. Every
  // subsequent read, including retry, continues to the real fixture API.
  if (serveOwnerWeb && incoming.method === 'GET' && incoming.url === failCategoryPageOnce) {
    failCategoryPageOnce = null;
    events.push({path:incoming.url, method:incoming.method, status:503, injected:true});
    outgoing.writeHead(503, {'Cache-Control':'no-store'});
    outgoing.end();
    return;
  }
  const headers = { ...incoming.headers, 'x-pos-client-ip': clientAddress };
  const backend = request({ host: '127.0.0.1', port: apiPort, path: incoming.url,
    method: incoming.method, headers }, response => {
    events.push({ path: incoming.url, method: incoming.method, origin: incoming.headers.origin, status: response.statusCode,
      hasCookie: Boolean(incoming.headers.cookie) });
    outgoing.writeHead(response.statusCode, response.headers);
    response.pipe(outgoing);
  });
  backend.on('error', () => { outgoing.writeHead(502); outgoing.end(); });
  incoming.pipe(backend);
});
const sibling = createServer(tls, (_request, response) => fixturePage(response));
proxy.listen(Number(ownerUrl.port), '127.0.0.1');
sibling.listen(0, '127.0.0.1');
await Promise.all([once(proxy, 'listening'), once(sibling, 'listening')]);
const siblingOrigin = `https://${ownerUrl.hostname}:${sibling.address().port}`;

const profile = join(temporary, 'chromium-profile');
const browser = spawn(process.env.POS_TEST_CHROMIUM || 'chromium', [
  '--headless', '--no-sandbox', '--no-first-run', '--no-default-browser-check',
  '--disable-background-networking', '--disable-component-update', '--no-proxy-server',
  '--remote-debugging-port=0', `--user-data-dir=${profile}`,
  `--host-resolver-rules=MAP ${ownerUrl.hostname} 127.0.0.1`,
  `--ignore-certificate-errors-spki-list=${thumbprint}`, 'about:blank',
], { stdio: 'ignore' });
const stopped = once(browser, 'exit').catch(() => []);
let socket;
let id = 0;
const pending = new Map();

async function poll(check, message, attempts = 120) {
  for (let attempt = 0; attempt < attempts; attempt++) {
    const result = await check();
    if (result) return result;
    await delay(50);
  }
  throw Error(message);
}

function cdp(method, params = {}) {
  const call = ++id;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      pending.delete(call);
      reject(Error(`${method} timed out`));
    }, 10_000);
    pending.set(call, { resolve, reject, timer });
    socket.send(JSON.stringify({ id: call, method, params }));
  });
}

async function evaluate(expression) {
  const response = await cdp('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
  if (response.exceptionDetails) {
    const kind = response.exceptionDetails.exception?.className || response.exceptionDetails.text;
    throw Error(`Browser JavaScript rejected operation (${kind})`);
  }
  return response.result.value;
}

async function visit(url) {
  await cdp('Page.navigate', { url });
  await poll(async () => {
    try {
      return await evaluate(`location.origin === ${JSON.stringify(url)} && document.readyState === 'complete'`);
    } catch {
      return false;
    }
  }, 'Browser did not reach the local HTTPS origin');
}

async function enableOwnerWebAccessibility() {
  await cdp('Accessibility.enable');
  // Flutter's explicit accessibility control is a 1px element at (-1,-1),
  // so dispatching a pointer at its center never reaches the page viewport.
  // Activate only this accessibility opt-in via its own DOM click handler.
  await poll(async () => await evaluate(`(() => {
    function find(root) {
      const direct = root.querySelector('flt-semantics-placeholder');
      if (direct) return direct;
      for (const element of root.querySelectorAll('*')) {
        if (element.shadowRoot) {
          const nested = find(element.shadowRoot);
          if (nested) return nested;
        }
      }
      return null;
    }
    const placeholder = find(document);
    if (placeholder) { placeholder.click(); return true; }
    return Boolean(document.querySelector('flt-semantics'));
  })()`), 'Flutter accessibility opt-in not found', 400);
}

async function clickVisibleSemantics(label, role = null) {
  const point = await poll(async () => {
    try {
      const tree = await cdp('Accessibility.getFullAXTree');
      const candidates = tree.nodes.filter(node => !node.ignored && node.backendDOMNodeId &&
        (!role || node.role?.value === role));
      const partial = candidates.filter(node => typeof node.name?.value === 'string' && node.name.value.includes(label));
      const node = candidates.find(node => node.name?.value === label || node.name?.value?.split('\n').includes(label)) ||
        (role && partial.length === 1 ? partial[0] : undefined);
      if (node) {
        await cdp('DOM.scrollIntoViewIfNeeded', {backendNodeId: node.backendDOMNodeId});
        const model = await cdp('DOM.getBoxModel', {backendNodeId: node.backendDOMNodeId});
        const quad = model.model.border;
        return {x:(quad[0]+quad[4])/2,y:(quad[1]+quad[5])/2};
      }
    } catch { /* Semantics can be rebuilding; retry. */ }
    try {
      return await evaluate(`(() => {
        const label = ${JSON.stringify(label)};
        const all = [];
        function walk(root) {
          for (const element of root.querySelectorAll('*')) {
            all.push(element);
            if (element.shadowRoot) walk(element.shadowRoot);
          }
        }
        walk(document);
        const match = all.find(element => element.getAttribute('aria-label') === label ||
          (element.tagName.toLowerCase().startsWith('flt-semantics') && element.textContent.trim() === label));
        if (!match) return null;
        match.scrollIntoView({block: 'nearest', inline: 'nearest'});
        const box = match.getBoundingClientRect();
        return box.width > 0 && box.height > 0 ? {x:box.x+box.width/2,y:box.y+box.height/2} : null;
      })()`);
    } catch { return false; }
  }, `Visible Owner web control not found: ${label}`, 400);
  await cdp('Input.dispatchMouseEvent', {type:'mousePressed', x:point.x, y:point.y, button:'left', clickCount:1});
  await cdp('Input.dispatchMouseEvent', {type:'mouseReleased', x:point.x, y:point.y, button:'left', clickCount:1});
}

// Flutter rebuilds the action strip after a row checkbox changes. Wait for
// the observable selection and enabled action before dispatching its next tap.
async function waitSelectedCatalogAction(label) {
  await poll(async () => {
    const tree = await cdp('Accessibility.getFullAXTree');
    const visible = tree.nodes.filter(node => !node.ignored);
    const selected = visible.some(node => typeof node.name?.value === 'string' && node.name.value.includes('ເລືອກ 1/50'));
    const action = visible.find(node => node.role?.value === 'button' && node.name?.value === label);
    return selected && action && !action.properties?.some(property => property.name === 'disabled' && property.value?.value === true);
  }, `Selected catalog action did not become enabled: ${label}`, 400);
  // Give the updated visible action strip a complete layout/paint frame.
  await delay(100);
}

async function captureOwnerWebDiagnostic() {
  const report = process.env.POS_TEST_OWNER_WEB_REPORT;
  if (!report || !serveOwnerWeb) return;
  try {
    mkdirSync(report, {recursive: true});
    const screenshot = await cdp('Page.captureScreenshot', {format:'png'});
    writeFileSync(join(report, 'owner-web.png'), Buffer.from(screenshot.data, 'base64'));
    const tree = await cdp('Accessibility.getFullAXTree');
    // Names/roles only, no cookies, credentials, URLs, profile or session files.
    const visible = tree.nodes.filter(node => !node.ignored && node.name?.value)
      .map(node => ({role:node.role?.value, name:String(node.name.value).slice(0,160)})).slice(0,150);
    writeFileSync(join(report, 'visible-accessibility.json'), JSON.stringify(visible,null,2));
    console.log('Saved synthetic Owner web screenshot and visible accessibility labels');
  } catch (error) { console.log('Owner web diagnostic unavailable:', String(error)); }
}

async function api(path, expected, payload, method = 'POST') {
  const options = payload === undefined ? {} : {
    method, headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload),
  };
  const response = await evaluate(`(async () => {
    const response = await fetch(${JSON.stringify(path)}, ${JSON.stringify(options)});
    return { status: response.status, body: await response.json() };
  })()`);
  assert.equal(response.status, expected, path);
  assert(typeof response.body.request_id === 'string', path);
  return response.body.data;
}

function codeFrom(channel) {
  return read(join(temporary, `${channel}.code`), 'utf8');
}

try {
  const debugPort = await poll(async () => {
    try { return (await read(join(profile, 'DevToolsActivePort'), 'utf8')).split('\n')[0]; }
    catch { return false; }
  }, 'Chromium did not expose its local test endpoint');
  const tabs = await (await fetch(`http://127.0.0.1:${debugPort}/json/list`)).json();
  socket = new WebSocket(tabs.find(tab => tab.type === 'page').webSocketDebuggerUrl);
  await once(socket, 'open');
  socket.addEventListener('message', ({ data }) => {
    const response = JSON.parse(data);
    const handler = pending.get(response.id);
    if (!handler) return;
    pending.delete(response.id);
    clearTimeout(handler.timer);
    if (response.error) handler.reject(Error(response.error.message));
    else handler.resolve(response.result);
  });
  await cdp('WebAuthn.enable');
  await cdp('WebAuthn.addVirtualAuthenticator', { options: {
    protocol: 'ctap2', transport: 'internal', hasResidentKey: true, hasUserVerification: true,
    isUserVerified: true, automaticPresenceSimulation: true,
  } });
  await visit(origin);
  const email = 'chromium-owner@example.test';
  const password = 'Synthetic Chromium Owner Password';
  await api('/v1/auth/register', 202, { email });
  await api('/v1/auth/verify-email', 200, { code: await codeFrom('register'), password });
  const initialize = await api('/v1/auth/login', 200, { email, password });
  assert.equal(initialize.status, 'passkey_setup_required');
  const enrollment = await api('/v1/auth/mfa/enroll/start', 200, { login: initialize.login, code: await codeFrom('setup') });
  const credential = await evaluate(`(async () => {
    const publicKey = PublicKeyCredential.parseCreationOptionsFromJSON(${JSON.stringify(enrollment.options.publicKey)});
    const result = await navigator.credentials.create({ publicKey });
    return result.toJSON();
  })()`);
  await api('/v1/auth/mfa/enroll/complete', 200, { registration: enrollment.registration, credential });
  const login = await api('/v1/auth/login', 200, { email, password });
  assert.equal(login.status, 'mfa_required');
  const assertion = await evaluate(`(async () => {
    const publicKey = PublicKeyCredential.parseRequestOptionsFromJSON(${JSON.stringify(login.options.publicKey)});
    const result = await navigator.credentials.get({ publicKey });
    return result.toJSON();
  })()`);
  const signedIn = await api('/v1/auth/mfa/verify', 200, { login: login.login, credential: assertion });
  assert.deepEqual(Object.keys(signedIn), ['status']);
  assert.equal(signedIn.status, 'signed_in');
  assert.equal((await api('/v1/me', 200)).status, 'store_selection_required');
  console.log('PASS actual Chromium WebAuthn registration and assertion over loopback HTTPS');

  const before = (await cdp('Network.getCookies', { urls: [origin] })).cookies;
  assert.deepEqual(before.map(cookie => cookie.name).sort(), ['__Host-pos-owner', '__Host-pos-owner-refresh']);
  assert(before.every(cookie => cookie.secure && cookie.httpOnly && cookie.sameSite === 'Strict' && cookie.path === '/'));
  assert.equal(await evaluate('document.cookie'), '');
  await api('/v1/auth/refresh', 200, {});
  const after = (await cdp('Network.getCookies', { urls: [origin] })).cookies;
  assert.equal(after.length, 2);
  assert(before.every(cookie => after.some(current => current.name === cookie.name && current.value !== cookie.value)));
  console.log('PASS actual Chromium HttpOnly Secure Strict cookies, refresh rotation and identity lookup');

  if (webDist) {
    const fixture = await api('/v1/tenants', 201, {
      command_id: randomUUID(), business_name: 'Synthetic Browser Business',
      branch_name: 'Synthetic Browser Branch', owner_name: 'Synthetic Browser Owner',
      register_name: 'Synthetic Register', default_locale: 'lo',
      timezone: 'Asia/Vientiane', day_cutoff: '04:00',
    });
    assert.equal((await api('/v1/me', 200)).status, 'store_selection_required');
    const start = events.length;
    serveOwnerWeb = true;
    await visit(origin);
    await poll(() => events.slice(start).some(event => event.path === '/v1/tenants?limit=25' && event.status === 200),
      'Compiled Owner web did not retrieve businesses from the real API', 600);
    // The following interactions are normal accessible controls in the compiled UI.
    // No direct session or scope manipulation is performed.
    await enableOwnerWebAccessibility();
    await clickVisibleSemantics('Synthetic Browser Business');
    await poll(() => events.slice(start).some(event => {
      const url = new URL(event.path, origin);
      return url.pathname === '/v1/stores' && url.searchParams.get('tenant_id') === fixture.tenant_id && event.status === 200;
    }), 'Compiled Owner web did not retrieve the selected business branches', 400);
    // The actual Flutter ListTile accessible name combines title and subtitle.
    await clickVisibleSemantics('Synthetic Browser Branch Synthetic Browser Business');
    await poll(() => events.slice(start).some(event => event.path === '/v1/auth/select-store' && event.status === 200),
      'Compiled Owner web did not submit the selected branch', 400);
    const selected = await api('/v1/me', 200);
    assert.equal(selected.status, 'store_selected');
    assert.equal(selected.tenant_id, fixture.tenant_id);
    assert.equal(selected.store_id, fixture.store_id);
    console.log('PASS compiled Owner web selected real synthetic business and branch through the current API');

    // Real backend read-only B11, before any catalog fixture writes.
    await cdp('Emulation.setDeviceMetricsOverride', {width:430,height:1600,deviceScaleFactor:1,mobile:false});
    await poll(() => evaluate('window.innerWidth === 430 && window.innerHeight === 1600'),
      'Narrow workspace viewport did not settle', 400);
    await delay(150);
    await clickVisibleSemantics('ຈັດການສາຂາ', 'button');
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored && node.role?.value === 'button' &&
        node.name?.value === 'ການຕັ້ງຄ່າສາຂາ') &&
        !tree.nodes.some(node => !node.ignored && node.role?.value === 'button' &&
          node.name?.value === 'ລາຍການສະຖານີ');
    }, 'Branch workspace did not expose only its management panel controls', 400);
    const branchPath = `/v1/stores/${fixture.store_id}`;
    const branchBaseline = await api(branchPath, 200);
    const settingsBaseline = await api('/v1/settings', 200);
    const settingsStart = events.length;
    await clickVisibleSemantics('ການຕັ້ງຄ່າສາຂາ', 'button');
    await poll(() => [branchPath, '/v1/settings'].every(path => events.slice(settingsStart)
      .some(event => event.path === path && event.method === 'GET' && event.status === 200)),
      'B11 settings did not read both selected-branch API endpoints', 400);
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const labels = tree.nodes.filter(node => !node.ignored).map(node => node.name?.value || '');
      return [
        'ຄ່າປັດຈຸບັນ · ອ່ານຢ່າງດຽວ',
        `ຊື່ສາຂາ: ${branchBaseline.name}`,
        `ສະກຸນເງິນ: ${branchBaseline.currency}`,
        `ເຂດເວລາ: ${branchBaseline.timezone}`,
        `ເວລາຕັດຮອບວັນຂາຍ: ${branchBaseline.day_cutoff}`,
        `ເວີຊັນຂໍ້ມູນສາຂາ: ${branchBaseline.version}`,
        `ເວີຊັນການຕັ້ງຄ່າ: ${settingsBaseline.version}`,
        'ໂທນເລີ່ມຕົ້ນຮ້ານ: ຕາມລະບົບ',
        'ວັນເປີດຮ້ານ: ຈັນ, ອັງຄານ, ພຸດ, ພະຫັດ, ສຸກ, ເສົາ, ອາທິດ',
      ].every(label => labels.some(name => typeof name === 'string' && name.includes(label)));
    }, 'B11 selected-branch values did not render', 400);
    assert.deepEqual(await api(branchPath, 200), branchBaseline);
    assert.deepEqual(await api('/v1/settings', 200), settingsBaseline);
    assert(!events.slice(settingsStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B11 read-only inspection made a mutation request');
    await clickVisibleSemantics('ປິດການຕັ້ງຄ່າສາຂາ', 'button');
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored && node.role?.value === 'button' &&
        node.name?.value === 'ການຕັ້ງຄ່າສາຂາ') &&
        !tree.nodes.some(node => !node.ignored && node.name?.value === 'ຄ່າປັດຈຸບັນ · ອ່ານຢ່າງດຽວ');
    }, 'B11 panel did not close', 400);
    console.log('PASS compiled B11 selected branch profile and typed settings from real GET, unchanged server snapshots, no writes');

    // B07 actual ordinary register inventory. Business provisioning already
    // supplied the synthetic register; no register creation/edit is performed.
    const registersPath = '/v1/registers?limit=25';
    const registerBaseline = await api(registersPath, 200);
    assert.equal(registerBaseline.items.length, 1);
    const fixtureRegister = registerBaseline.items[0];
    assert.equal(fixtureRegister.name, 'Synthetic Register');
    assert.equal(fixtureRegister.active, true);
    const registerStart = events.length;
    await clickVisibleSemantics('ລາຍການຈຸດຂາຍ', 'button');
    await poll(() => events.slice(registerStart).some(event =>
      event.path === registersPath && event.method === 'GET' && event.status === 200),
      'B07 actual register inventory GET missing', 400);
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const labels = tree.nodes.filter(node => !node.ignored).map(node => node.name?.value || '');
      return ['ຈຸດຂາຍຂອງສາຂາ · ອ່ານຢ່າງດຽວ', fixtureRegister.name,
        'ສະຖານະ: ເປີດໃຊ້', `ລະຫັດ: ${fixtureRegister.id}`,
        `ເວີຊັນ: ${fixtureRegister.version}`, 'ໜ້າ 1 · 1 ຈຸດຂາຍ']
        .every(label => labels.some(name => typeof name === 'string' && name.includes(label)));
    }, 'B07 actual register values did not render', 400);
    const refreshStart = events.length;
    await clickVisibleSemantics('ໂຫຼດຈຸດຂາຍຄືນ', 'button');
    await poll(() => events.slice(refreshStart).some(event =>
      event.path === registersPath && event.method === 'GET' && event.status === 200),
      'B07 refresh did not issue the current page GET', 400);
    assert.deepEqual(await api(registersPath, 200), registerBaseline);
    assert(!events.slice(registerStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B07 inventory made a mutation request');
    await clickVisibleSemantics('ປິດລາຍການຈຸດຂາຍ', 'button');
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored && node.role?.value === 'button' &&
        node.name?.value === 'ລາຍການຈຸດຂາຍ') &&
        !tree.nodes.some(node => !node.ignored && node.name?.value === fixtureRegister.name);
    }, 'B07 register inventory did not close', 400);
    console.log('PASS compiled B07 selected branch register inventory actual GET and refresh, unchanged record, no writes');

    // B05 uses the existing API and real disposable branch. Set up two station
    // rows outside the UI observation interval, before recording inventory reads.
    await clickVisibleSemantics('ຈຸດປຸງອາຫານ', 'button');
    const stationsPath = '/v1/stations';
    assert(!events.slice(start).some(event => event.path === stationsPath),
      'B05 inventory loaded before it was opened');
    const emptyStart = events.length;
    await clickVisibleSemantics('ລາຍການສະຖານີ', 'button');
    await poll(() => events.slice(emptyStart).some(event =>
      event.path === stationsPath && event.method === 'GET' && event.status === 200),
      'B05 unopened fixture branch was not read', 400);
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored &&
        String(node.name?.value ?? '').includes('ສາຂານີ້ຍັງບໍ່ມີສະຖານີທີ່ຕັ້ງໄວ້'));
    }, 'B05 empty selected branch did not render', 400);
    await clickVisibleSemantics('ປິດລາຍການສະຖານີ', 'button');
    assert(!events.slice(emptyStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B05 empty inspection made a mutation request');

    const stationFixtures = [
      {name:'Synthetic Browser Kitchen', icon_key:'kitchen', target_seconds:420, kds_enabled:true, active:true},
      {name:'Synthetic Browser Bar', icon_key:'bar', target_seconds:90, kds_enabled:false, active:false},
    ];
    for (const data of stationFixtures) {
      await api(stationsPath, 201, {command_id:randomUUID(), id:randomUUID(), data});
    }
    const stationBaseline = await api(stationsPath, 200);
    assert.equal(stationBaseline.length, 2);
    const stationsStart = events.length;
    await clickVisibleSemantics('ລາຍການສະຖານີ', 'button');
    await poll(() => events.slice(stationsStart).some(event =>
      event.path === stationsPath && event.method === 'GET' && event.status === 200),
      'B05 populated fixture branch was not read', 400);
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const labels = tree.nodes.filter(node => !node.ignored).map(node => node.name?.value || '');
      return [
        'ການຕັ້ງຄ່າສະຖານີຂອງສາຂາ · ອ່ານຢ່າງດຽວ',
        'Synthetic Browser Kitchen', 'Synthetic Browser Bar',
        'ສະຖານະຕັ້ງຄ່າ · ເປີດໃຊ້', 'ສະຖານະຕັ້ງຄ່າ · ປິດໃຊ້',
        'ໄອຄອນ · kitchen', 'ໄອຄອນ · bar',
        'ເວລາເປົ້າໝາຍ · 420 ວິນາທີ', 'ເວລາເປົ້າໝາຍ · 90 ວິນາທີ',
        'ເປີດ KDS', 'ປິດ KDS', 'ເວີຊັນ · 1',
      ].every(label => labels.some(name => typeof name === 'string' && name.includes(label))) &&
        stationBaseline.every(station => !labels.some(name => typeof name === 'string' && name.includes(station.id)));
    }, 'B05 station configuration values or private-field exclusion did not render', 400);
    const stationsRefresh = events.length;
    await clickVisibleSemantics('ໂຫຼດສະຖານີຄືນ', 'button');
    await poll(() => events.slice(stationsRefresh).some(event =>
      event.path === stationsPath && event.method === 'GET' && event.status === 200),
      'B05 refresh did not read current stations', 400);
    assert.deepEqual(await api(stationsPath, 200), stationBaseline);
    assert(!events.slice(stationsStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B05 populated inventory made a mutation request');
    await clickVisibleSemantics('ປິດລາຍການສະຖານີ', 'button');
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored && node.role?.value === 'button' &&
        node.name?.value === 'ລາຍການສະຖານີ') &&
        !tree.nodes.some(node => !node.ignored && String(node.name?.value ?? '').includes('Synthetic Browser Kitchen'));
    }, 'B05 station inventory did not close', 400);
    console.log('PASS compiled B05 branch station inventory actual empty, active/inactive GET and refresh, unchanged records, no UI writes');

    // B05 route inventory reads only actual configured rows. This fixture
    // has no route rows yet; populated states are covered by widget tests.
    const routesBaseline = await api('/v1/station-routes', 200);
    assert.deepEqual(routesBaseline.category_routes, []);
    assert.deepEqual(routesBaseline.product_routes, []);
    const routesStart = events.length;
    await clickVisibleSemantics('ເສັ້ນທາງອໍເດີ', 'button');
    await poll(() => events.slice(routesStart).some(event =>
      event.path === '/v1/station-routes' && event.method === 'GET' && event.status === 200),
      'B05 actual route inventory GET missing', 400);
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored &&
        String(node.name?.value || '').includes('ຍັງບໍ່ມີເສັ້ນທາງທີ່ກຳນົດ'));
    }, 'B05 actual empty route inventory did not render', 400);
    const routeRefreshStart = events.length;
    await clickVisibleSemantics('ໂຫຼດເສັ້ນທາງຄືນ', 'button');
    await poll(() => events.slice(routeRefreshStart).some(event =>
      event.path === '/v1/station-routes' && event.method === 'GET' && event.status === 200),
      'B05 route refresh did not GET', 400);
    assert.deepEqual(await api('/v1/station-routes', 200), routesBaseline);
    assert(!events.slice(routesStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B05 route inventory made a mutation request');
    await clickVisibleSemantics('ປິດເສັ້ນທາງອໍເດີ', 'button');
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored && node.role?.value === 'button' &&
        node.name?.value === 'ເສັ້ນທາງອໍເດີ') &&
        !tree.nodes.some(node => !node.ignored && String(node.name?.value || '').includes('ຍັງບໍ່ມີເສັ້ນທາງທີ່ກຳນົດ'));
    }, 'B05 route inventory did not close', 400);
    console.log('PASS compiled B05 configured route inventory actual empty GET, refresh, unchanged records/no UI writes');
    await clickVisibleSemantics('ເມນູສິນຄ້າ', 'button');

    await cdp('Emulation.clearDeviceMetricsOverride');


    // Seed two ordinary synthetic products through the actual authorized API.
    const category = randomUUID(), modifier = randomUUID(), first = randomUUID(), second = randomUUID();
    await api('/v1/categories', 201, {command_id: randomUUID(), id: category,
      data: {name: 'Browser Fixture Category', sort_order: 0, archived: false}});
    await api('/v1/modifier-groups', 201, {command_id: randomUUID(), id: modifier,
      data: {name: 'Browser Fixture Modifier', min_select: 0, max_select: 1,
        options: [
          {id:randomUUID(),name:'Fixture extra option',price_delta_lak:3500,active:true},
          {id:randomUUID(),name:'Fixture retired option',price_delta_lak:-2000,active:false}
        ]}});
    for (const [id, name, sku] of [[first, 'Synthetic Product A', 'browser-a'], [second, 'Synthetic Product B', 'browser-b']]) {
      await api('/v1/products', 201, {command_id: randomUUID(), id,
        data: {name, sku, category_id: category, base_price_lak: 20000, modifier_group_ids: id === first ? [modifier] : [], archived: false}});
    }
    const beforeFirst = await api(`/v1/products/${first}`, 200);
    const beforeSecond = await api(`/v1/products/${second}`, 200);
    assert.equal(beforeFirst.branch.available, true);
    assert.equal(beforeSecond.branch.available, true);
    // The tall, narrow viewport exercises the responsive card checkboxes,
    // not a physical-phone claim. Reload gives the connected UI actual data.
    await cdp('Emulation.setDeviceMetricsOverride', {width:430,height:1600,deviceScaleFactor:1,mobile:false});
    const catalogStart = events.length;
    await visit(origin);
    await poll(() => events.slice(catalogStart).some(event => {
      const url = new URL(event.path, origin);
      return url.pathname === '/v1/products' && event.status === 200;
    }), 'Compiled Owner web did not retrieve the active catalog', 600);
    await enableOwnerWebAccessibility();
    await clickVisibleSemantics('Synthetic Product A', 'checkbox');
    await waitSelectedCatalogAction('ຕັ້ງໝົດ');
    await clickVisibleSemantics('ຕັ້ງໝົດ', 'button');
    assert(!events.slice(catalogStart).some(event => event.path === '/v1/products/bulk-update'),
      'No availability write before explicit confirmation');
    await clickVisibleSemantics('ຢືນຢັນ', 'button');
    await poll(() => events.slice(catalogStart).some(event => event.path === '/v1/products/bulk-update' && event.status === 200),
      'Confirmed availability action did not complete through the actual API', 400);
    const afterFirst = await api(`/v1/products/${first}`, 200);
    const afterSecond = await api(`/v1/products/${second}`, 200);
    assert.equal(afterFirst.branch.available, false);
    assert.equal(afterFirst.branch.version, beforeFirst.branch.version + 1);
    assert.equal(afterSecond.branch.available, beforeSecond.branch.available);
    assert.equal(afterSecond.branch.version, beforeSecond.branch.version);
    assert.equal(afterFirst.base_price_lak, beforeFirst.base_price_lak);
    const savedEvent = events.findIndex((event, index) => index >= catalogStart && event.path === '/v1/products/bulk-update' && event.status === 200);
    await poll(() => events.slice(savedEvent + 1).some(event => new URL(event.path, origin).pathname === '/v1/products' && event.status === 200),
      'Compiled Owner web did not refresh the actual product list after confirmation', 400);
    console.log('PASS compiled B02 availability confirmation updated exactly one synthetic product in actual PostgreSQL and refreshed the list');

    // The combined narrow UI has a separate accessible name button and checkbox.
    // Open the visible name, observe real detail/category/modifier reads, then return.
    const detailStart = events.length;
    await clickVisibleSemantics('Synthetic Product A', 'button');
    await poll(() => [ `/v1/products/${first}`, `/v1/categories/${category}`, `/v1/modifier-groups/${modifier}` ]
      .every(path => events.slice(detailStart).some(event => event.path === path && event.status === 200)),
      'Combined detail did not fetch the actual product and its references', 400);
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const names = tree.nodes.filter(node => !node.ignored).map(node => node.name?.value || '');
      return ['ລາຍລະອຽດສິນຄ້າ','Browser Fixture Category','Browser Fixture Modifier','ໃຊ້ລາຄາພື້ນຖານ']
        .every(label => names.some(name => typeof name === 'string' && name.includes(label)));
    }, 'Combined detail did not show the real product references', 400);
    await captureOwnerWebDiagnostic();

    // Before any request, routing inspection is an explicit read-only action.
    assert(!events.slice(detailStart).some(event => event.path === '/v1/station-routes'));
    const routeStart = events.length;
    await clickVisibleSemantics('ເບິ່ງຈຸດຜະລິດ', 'button');
    await poll(() => events.slice(routeStart).some(event => event.path === '/v1/station-routes' && event.method === 'GET' && event.status === 200),
      'B03 did not retrieve the real branch routing configuration on demand', 400);
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const names = tree.nodes.filter(node => !node.ignored).map(node => node.name?.value || '');
      return ['ບໍ່ມີການຕັ້ງຄ່າ','ບໍ່ພົບຈຸດຜະລິດ']
        .every(label => names.some(name => name.includes(label)));
    }, 'B03 did not show the real unconfigured production destination', 400);
    assert(!events.slice(routeStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'Viewing routing configuration made a mutating request');
    console.log('PASS compiled B03 current branch routing inspection on demand without writes');
    await captureOwnerWebDiagnostic();

    // Read the current assigned group without altering the product or group.
    const beforeDetailGroup = await api(`/v1/modifier-groups/${modifier}`, 200);
    const modifierDetailStart = events.length;
    await clickVisibleSemantics('ເບິ່ງລາຍລະອຽດຕົວເລືອກ', 'button');
    await poll(() => events.slice(modifierDetailStart).some(event => event.path === `/v1/modifier-groups/${modifier}` && event.method === 'GET' && event.status === 200),
      'B03 did not read the current assigned modifier group on demand', 400);
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const names = tree.nodes.filter(node => !node.ignored).map(node => node.name?.value || '');
      return ['ການຕັ້ງຄ່າກຸ່ມປັດຈຸບັນ','ຊື່ປັດຈຸບັນ: Browser Fixture Modifier','ເລືອກ 0–1','ສະບັບ: 1','Fixture extra option','3.500 ₭','Fixture retired option','-2.000 ₭','ບໍ່ໃຊ້ງານ']
        .every(label => names.some(name => name.includes(label)));
    }, 'B03 did not show current assigned group selection limits, options and signed prices', 400);
    assert.deepEqual(await api(`/v1/modifier-groups/${modifier}`, 200), beforeDetailGroup);
    assert.deepEqual(await api(`/v1/products/${first}`, 200), afterFirst);
    assert(!events.slice(modifierDetailStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'Current assigned modifier inspection made a mutating request');
    await captureOwnerWebDiagnostic();
    await clickVisibleSemantics('ປິດລາຍລະອຽດຕົວເລືອກ', 'button');
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return !tree.nodes.some(node => !node.ignored && node.name?.value === 'Fixture retired option');
    }, 'B03 modifier options remained visible after closing', 400);
    await delay(100);
    console.log('PASS compiled B03 current assigned modifier details from real GET, selection limits, signed option values and inactive status, unchanged product and group/no writes');

    // B03 local-only editing uses the visible text fields and ordinary review controls.
    const draftStart = events.length;
    const draftLabel = 'Synthetic local draft A';
    const draftAmount = '12345';
    const draftShows = async (labels, {absent = []} = {}) => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const names = tree.nodes.filter(node => !node.ignored).map(node => node.name?.value || '');
      const includes = label => names.some(name => typeof name === 'string' && name.includes(label));
      return labels.every(includes) && !absent.some(includes);
    };
    const validationFeedbackInViewport = async label => {
      const {nodes} = await cdp('Accessibility.getFullAXTree');
      const {cssVisualViewport: viewport} = await cdp('Page.getLayoutMetrics');
      for (const node of nodes) {
        if (node.ignored || !node.backendDOMNodeId ||
            !String(node.name?.value ?? '').startsWith(label)) continue;
        try {
          const {model} = await cdp('DOM.getBoxModel', {backendNodeId:node.backendDOMNodeId});
          const q = model.border;
          const x = (q[0] + q[4]) / 2, y = (q[1] + q[5]) / 2;
          if (model.width > 0 && model.height > 0 &&
              x >= 0 && x < viewport.clientWidth && y >= 0 && y < viewport.clientHeight) return true;
        } catch { /* Wait for the semantics box to settle. */ }
      }
      return false;
    };
    const replaceDraftText = async (label, value) => {
      await clickVisibleSemantics(label, 'textbox');
      await delay(100);
      await cdp('Input.dispatchKeyEvent', {type:'rawKeyDown',key:'a',code:'KeyA',windowsVirtualKeyCode:65,modifiers:2});
      await cdp('Input.dispatchKeyEvent', {type:'keyUp',key:'a',code:'KeyA',windowsVirtualKeyCode:65,modifiers:2});
      await cdp('Input.insertText', {text:value});
      await delay(100);
    };
    await clickVisibleSemantics('ຮ່າງແກ້ໄຂ', 'button');
    await poll(() => events.slice(draftStart).some(event =>
      event.path === '/v1/modifier-groups?limit=5' && event.method === 'GET' && event.status === 200),
      'B03 draft did not fetch actual modifier groups via the bounded API', 400);
    await poll(() => draftShows(['ຮ່າງແກ້ໄຂສິນຄ້າ','ໝວດໝູ່ຍັງໃຊ້ງານ','1. Browser Fixture Modifier','ເລືອກແລ້ວ 1 ກຸ່ມ · ແບບຮ່າງເທົ່ານັ້ນ']),
      'B03 draft did not show the local form, active category, and assigned modifier group', 400);
    const reviewError = 'ກວດຮ່າງບໍ່ສຳເລັດ';
    await replaceDraftText('ຊື່ສິນຄ້າ', ' ');
    await replaceDraftText('ລາຄາພື້ນຖານ (ກີບ)', draftAmount);
    await clickVisibleSemantics('ກວດຮ່າງ', 'button');
    await poll(async () => await validationFeedbackInViewport(reviewError) &&
      !await draftShows(['ແກ້ໄຂຕໍ່']),
      'B03 invalid product name did not show on-screen Lao review feedback without opening a preview', 400);
    await replaceDraftText('ຊື່ສິນຄ້າ', draftLabel);
    await clickVisibleSemantics('ກວດຮ່າງ', 'button');
    await poll(async () => await draftShows([draftLabel,'browser-a','12.345 ₭','Browser Fixture Category','1. Browser Fixture Modifier','ເລືອກແລ້ວ 1 ກຸ່ມ · ແບບຮ່າງເທົ່ານັ້ນ','ແກ້ໄຂຕໍ່']) &&
      !await draftShows([reviewError]),
      'B03 corrected local preview did not retain name, SKU, whole-LAK price, category and assigned modifier or clear the review error', 400);
    assert.deepEqual(await api(`/v1/products/${first}`, 200), afterFirst,
      'Reviewing a draft must not change the actual product');
    assert.deepEqual(await api(`/v1/modifier-groups/${modifier}`, 200), beforeDetailGroup,
      'Reviewing a draft must not change the actual modifier group');
    assert(!events.slice(draftStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'Local product draft made a mutating request');
    console.log('PASS compiled B03 invalid name blocked review with on-screen Lao feedback, corrected preview retained local fields and assigned modifier group, unchanged product/group and no writes');
    await captureOwnerWebDiagnostic();
    await clickVisibleSemantics('ກັບຫາລາຍລະອຽດ', 'button');
    await poll(() => draftShows(['ລາຍລະອຽດສິນຄ້າ','Synthetic Product A']),
      'Returning from local draft did not show the real product baseline', 400);
    await clickVisibleSemantics('ກັບຫາລາຍການ', 'button');
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const visible = tree.nodes.filter(node => !node.ignored);
      return visible.some(node => node.role?.value === 'checkbox' && node.name?.value?.includes('Synthetic Product A'))
        && visible.some(node => node.role?.value === 'button' && node.name?.value === 'Synthetic Product A')
        && !visible.some(node => node.name?.value === 'ລາຍລະອຽດສິນຄ້າ');
    }, 'Combined detail did not return to the product list', 400);
    assert(!events.slice(detailStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)), 'Read-only detail made no catalog write');
    console.log('PASS combined B03 read-only product detail, real category/modifier reads and back to B02 list');

    // Ordinary branch price actions on the same disposable catalog.
    // The existing sold-out product stays sold out and the second product is untouched.
    const priceStart = events.length;
    await clickVisibleSemantics('Synthetic Product A', 'checkbox');
    await waitSelectedCatalogAction('ຕັ້ງລາຄາສາຂາ');
    await clickVisibleSemantics('ຕັ້ງລາຄາສາຂາ', 'button');
    await clickVisibleSemantics('ລາຄາໃໝ່ (ກີບ)', 'textbox');
    await cdp('Input.insertText', {text:'25000'});
    assert(!events.slice(priceStart).some(event => event.path === '/v1/products/bulk-update'),
      'Branch price must not write before confirmation');
    await clickVisibleSemantics('ຢືນຢັນ', 'button');
    const priceSaved = await poll(() => {
      const i = events.findIndex((event, index) => index >= priceStart && event.path === '/v1/products/bulk-update' && event.status === 200);
      return i >= 0 ? {i} : false;
    }, 'Confirmed branch price did not complete through the actual API', 400);
    const raised = await api(`/v1/products/${first}`, 200);
    const otherAfterPrice = await api(`/v1/products/${second}`, 200);
    assert.equal(raised.base_price_lak, afterFirst.base_price_lak);
    assert.deepEqual(raised.branch, {version: afterFirst.branch.version + 1, available: false, price_override_lak: 25000});
    assert.deepEqual(otherAfterPrice, afterSecond);
    await poll(() => events.slice(priceSaved.i + 1).some(event => new URL(event.path, origin).pathname === '/v1/products' && event.status === 200),
      'Compiled Owner web did not refresh after price override', 400);
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const row = tree.nodes.find(node => !node.ignored && node.role?.value === 'checkbox' && node.name?.value?.includes('Synthetic Product A'));
      return row?.name?.value?.includes('25.000');
    }, 'Refreshed list did not display the branch override', 400);
    await captureOwnerWebDiagnostic();

    const overrideDetailStart = events.length;
    await clickVisibleSemantics('Synthetic Product A', 'button');
    await poll(() => draftShows([
      'ລາຍລະອຽດສິນຄ້າ','20.000 ₭','25.000 ₭','ໃຊ້ລາຄາສະເພາະສາຂາ',
    ]), 'B03 detail did not show actual base, effective price and override source', 400);
    await clickVisibleSemantics('ກັບຫາລາຍການ', 'button');
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored && node.role?.value === 'checkbox'
        && node.name?.value?.includes('Synthetic Product A'));
    }, 'B03 override detail did not return to the product list', 400);
    assert(!events.slice(overrideDetailStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'Viewing the price source made a mutating request');
    console.log('PASS compiled B03 actual branch price override source and read-only detail');

    const resetStart = events.length;
    await clickVisibleSemantics('Synthetic Product A', 'checkbox');
    await waitSelectedCatalogAction('ໃຊ້ລາຄາກາງ');
    await clickVisibleSemantics('ໃຊ້ລາຄາກາງ', 'button');
    assert(!events.slice(resetStart).some(event => event.path === '/v1/products/bulk-update'),
      'Reset to shared price must not write before confirmation');
    await clickVisibleSemantics('ຢືນຢັນ', 'button');
    const resetSaved = await poll(() => {
      const i = events.findIndex((event, index) => index >= resetStart && event.path === '/v1/products/bulk-update' && event.status === 200);
      return i >= 0 ? {i} : false;
    }, 'Confirmed base price reset did not complete through the actual API', 400);
    const restored = await api(`/v1/products/${first}`, 200);
    assert.equal(restored.base_price_lak, afterFirst.base_price_lak);
    assert.deepEqual(restored.branch, {version: raised.branch.version + 1, available: false, price_override_lak: null});
    assert.deepEqual(await api(`/v1/products/${second}`, 200), afterSecond);
    await poll(() => events.slice(resetSaved.i + 1).some(event => new URL(event.path, origin).pathname === '/v1/products' && event.status === 200),
      'Compiled Owner web did not refresh after base price reset', 400);
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const row = tree.nodes.find(node => !node.ignored && node.role?.value === 'checkbox' && node.name?.value?.includes('Synthetic Product A'));
      return row?.name?.value?.includes('20.000');
    }, 'Refreshed list did not display the shared base price', 400);
    assert.equal(events.slice(priceStart).filter(event => event.path === '/v1/products/bulk-update' && event.status === 200).length, 2);
    await captureOwnerWebDiagnostic();
    console.log('PASS compiled B02 branch price override and shared base reset used explicit confirmation, preserved availability, shared price and other product, and refreshed rendered values');

    // Inspect B04 through the ordinary visible section controls, without any
    // catalog mutation. The fixture already contains the exact real records.
    const configurationStart = events.length;
    const visibleLabels = async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.filter(node => !node.ignored).map(node => node.name?.value || '');
    };
    const shows = async labels => {
      const names = await visibleLabels();
      return labels.every(label => names.some(name => typeof name === 'string' && name.includes(label)));
    };
    await clickVisibleSemantics('ໝວດໝູ່', 'button');
    await poll(() => events.slice(configurationStart).some(event => event.path === '/v1/categories?limit=25' && event.method === 'GET' && event.status === 200),
      'B04 did not fetch actual categories via the bounded API', 400);
    await poll(() => shows(['Browser Fixture Category','ລຳດັບ: 0','ສະບັບ: 1','ອ່ານຢ່າງດຽວ']),
      'B04 did not display real category order and version', 400);
    assert(!(await visibleLabels()).some(name => name === 'Synthetic Product A'),
      'Hidden product list remained in accessible navigation');
    await captureOwnerWebDiagnostic();

    // Start from real configuration snapshots. B04 edits here are local drafts.
    const baselineCategory = await api(`/v1/categories/${category}`, 200);
    const baselineGroup = await api(`/v1/modifier-groups/${modifier}`, 200);
    // After reload, resolve the exact selected business name via the existing
    // discovery read, without changing the confirmed branch or saving a draft.
    await poll(() => events.slice(configurationStart).some(event =>
      event.path === '/v1/tenants?limit=25' && event.method === 'GET' && event.status === 200),
      'B04 did not resolve the actual business name after reload', 400);
    const reloadedBusinessLabel = 'ທຸລະກິດ: Synthetic Browser Business';
    const categoryDraftName = 'Local category browser draft';
    const groupDraftName = 'Local group browser draft';
    await clickVisibleSemantics('ຮ່າງແກ້ໄຂໝວດ', 'button');
    await poll(() => shows(['ແກ້ໄຂໝວດ',reloadedBusinessLabel,'ຍັງບໍ່ໄດ້ບັນທຶກ']),
      'B04 category draft did not open with current business and local-only notice', 400);
    await replaceDraftText('ຊື່ໝວດ', categoryDraftName);
    await replaceDraftText('ລຳດັບ', '7');
    await poll(() => shows([`${categoryDraftName} · 7`,'ການປ່ຽນແປງ']),
      'B04 category local preview did not show the proposed name and rank', 400);
    assert.deepEqual(await api(`/v1/categories/${category}`, 200), baselineCategory);
    await captureOwnerWebDiagnostic();

    const navDraftStart = events.length;
    await clickVisibleSemantics('ຈຸດປຸງອາຫານ', 'button');
    await poll(async () => await shows(['ລາຍການສະຖານີ']) &&
      !await shows([categoryDraftName]), 'Production workspace leaked hidden catalog draft', 400);
    await clickVisibleSemantics('ເມນູສິນຄ້າ', 'button');
    await poll(() => shows([`${categoryDraftName} · 7`]), 'Catalog draft was not retained across workspace navigation', 400);
    assert(!events.slice(navDraftStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'Workspace navigation made a mutation request');
    console.log('PASS compiled workspace navigation retains the real catalog local draft and hides it while away');

    // Navigate directly from the open local editor: no server save.
    const modifierStart = events.length;
    await clickVisibleSemantics('ກຸ່ມຕົວເລືອກ', 'button');
    await poll(() => events.slice(modifierStart).some(event => event.path === '/v1/modifier-groups?limit=5' && event.method === 'GET' && event.status === 200),
      'B04 did not fetch actual modifier groups using the bounded default', 400);
    await poll(() => shows(['Browser Fixture Modifier','ເລືອກ 0–1','2 ຕົວເລືອກ','ສະບັບ: 1']),
      'B04 did not display real modifier group configuration', 400);
    await clickVisibleSemantics('ເບິ່ງຕົວເລືອກເພີ່ມ', 'button');
    await poll(() => shows(['Fixture extra option','3.500 ₭','Fixture retired option','-2.000 ₭','ບໍ່ໃຊ້ງານ']),
      'B04 did not display real signed option price and inactive status', 400);
    await captureOwnerWebDiagnostic();
    await clickVisibleSemantics('ຮ່າງແກ້ໄຂກຸ່ມ', 'button');
    await poll(() => shows(['ແກ້ໄຂກຸ່ມຕົວເລືອກ',reloadedBusinessLabel,'ຍັງບໍ່ໄດ້ບັນທຶກ']),
      'B04 modifier draft did not open with business and local-only notice', 400);
    await replaceDraftText('ຊື່ກຸ່ມ', groupDraftName);
    const selectionError = 'ຕ່ຳສຸດຕ້ອງບໍ່ເກີນສູງສຸດ';
    await replaceDraftText('ເລືອກສູງສຸດ', '3');
    await poll(async () => await validationFeedbackInViewport(selectionError) &&
      !await shows(['ການປ່ຽນແປງ']),
      'B04 maximum above the two-option fixture did not show on-screen Lao feedback without a preview', 400);
    await replaceDraftText('ເລືອກສູງສຸດ', '2');
    // Ordinary scroll to the proposed-change preview beneath the option rows.
    await cdp('Input.dispatchMouseEvent', {type:'mouseWheel',x:215,y:1200,deltaX:0,deltaY:1300});
    await delay(150);
    await poll(async () => await shows([`${groupDraftName} · 0–2`,'ການປ່ຽນແປງ']) &&
      !await shows([selectionError]),
      'B04 corrected modifier preview did not retain the proposed name and maximum or clear the selection error', 400);
    assert.deepEqual(await api(`/v1/modifier-groups/${modifier}`, 200), baselineGroup);
    assert(!events.slice(modifierStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B04 modifier draft review and correction made a mutating request');
    console.log('PASS compiled B04 invalid maximum suppressed preview with on-screen Lao feedback, corrected preview retained the draft, unchanged modifier group/no writes');
    await captureOwnerWebDiagnostic();
    await clickVisibleSemantics('ກັບຫາລາຍການ', 'button');
    await poll(() => shows(['Browser Fixture Modifier','ເລືອກ 0–1']),
      'B04 backing out did not restore the original group list', 400);

    // Reopen the previously edited category after section change, cancel and
    // then confirm local-only discard. Reopen from the unchanged actual row.
    await clickVisibleSemantics('ໝວດໝູ່', 'button');
    await poll(() => shows(['Browser Fixture Category','ລຳດັບ: 0']),
      'B04 category list did not preserve original data', 400);
    await clickVisibleSemantics('ຮ່າງແກ້ໄຂໝວດ', 'button');
    await poll(() => shows([`${categoryDraftName} · 7`,'ການປ່ຽນແປງ']),
      'B04 category draft was not retained across sections', 400);
    await clickVisibleSemantics('ລຶບແບບຮ່າງ', 'button');
    await poll(() => shows(['ລຶບແບບຮ່າງ?']), 'B04 local discard confirmation absent', 400);
    await clickVisibleSemantics('ຍົກເລີກ', 'button');
    await poll(() => shows([`${categoryDraftName} · 7`]),
      'Cancelling B04 local discard did not retain the draft', 400);
    await clickVisibleSemantics('ລຶບແບບຮ່າງ', 'button');
    await poll(() => shows(['ລຶບແບບຮ່າງ?']), 'B04 local discard confirmation absent on retry', 400);
    await clickVisibleSemantics('ລຶບແບບຮ່າງ', 'button');
    await poll(() => shows(['Browser Fixture Category','ລຳດັບ: 0']),
      'Confirmed B04 local discard did not return to original list', 400);
    await clickVisibleSemantics('ຮ່າງແກ້ໄຂໝວດ', 'button');
    await poll(() => shows(['Browser Fixture Category · 0','ບໍ່ມີການປ່ຽນແປງ']),
      'Reopening after discard did not reconstruct actual category baseline', 400);
    assert(!(await visibleLabels()).some(label => label.includes(categoryDraftName)));
    await clickVisibleSemantics('ກັບຫາລາຍການ', 'button');
    // Closing the taller editor recenters the section controls in the narrow
    // viewport. Wait for the actual category list and completed layout before
    // measuring the next visible control, rather than tapping its old location.
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const visible = tree.nodes.filter(node => !node.ignored);
      return visible.some(node => node.role?.value === 'group'
          && node.name?.value?.includes('Browser Fixture Category')
          && node.name?.value?.includes('ລຳດັບ: 0'))
        && !visible.some(node => node.name?.value === 'ແກ້ໄຂໝວດ')
        && visible.some(node => node.role?.value === 'button'
          && node.name?.value === 'ກຸ່ມຕົວເລືອກ'
          && !node.properties?.some(p => p.name === 'disabled' && p.value?.value === true));
    }, 'B04 category list did not settle after closing the editor', 400);
    await delay(100);

    await clickVisibleSemantics('ກຸ່ມຕົວເລືອກ', 'button');
    await poll(() => shows(['Browser Fixture Modifier','ເລືອກ 0–1']),
      'B04 original group list was not restored', 400);
    await clickVisibleSemantics('ຮ່າງແກ້ໄຂກຸ່ມ', 'button');
    await poll(() => shows(['ແກ້ໄຂກຸ່ມຕົວເລືອກ']), 'B04 could not reopen group draft', 400);
    await cdp('Input.dispatchMouseEvent', {type:'mouseWheel',x:215,y:1200,deltaX:0,deltaY:1300});
    await delay(150);
    await poll(() => shows([`${groupDraftName} · 0–2`,'ການປ່ຽນແປງ']),
      'B04 group draft was not retained after category discard', 400);
    assert.deepEqual(await api(`/v1/categories/${category}`, 200), baselineCategory);
    assert.deepEqual(await api(`/v1/modifier-groups/${modifier}`, 200), baselineGroup);
    assert.deepEqual(await api(`/v1/products/${first}`, 200), restored);
    assert.deepEqual(await api(`/v1/products/${second}`, 200), afterSecond);
    assert(!events.slice(configurationStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B04 local drafting and discard made a mutating request');
    await captureOwnerWebDiagnostic();
    console.log('PASS compiled B04 local category and modifier drafts retained changes across sections, cancel and confirmed local discard, with unchanged actual category, modifier and product snapshots and no writes');
    await clickVisibleSemantics('ສິນຄ້າ', 'button');
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const visible = tree.nodes.filter(node => !node.ignored);
      return visible.some(node => node.role?.value === 'checkbox' && node.name?.value?.includes('Synthetic Product A'))
        && visible.some(node => node.role?.value === 'button' && node.name?.value === 'Synthetic Product A')
        && !visible.some(node => node.name?.value === 'Browser Fixture Modifier');
    }, 'B04 did not return to the mounted product list', 400);
    assert(!events.slice(configurationStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B04 catalog inspection and local drafts made a mutating request');
    console.log('PASS compiled B04 real category and modifier reads, visible order/version/min/max/signed option status, and return to Products without writes');

    // Exercise B03 local-only product draft discard on the existing second
    // synthetic product without new fixtures or mutations, then verify the
    // first product's retained draft stays intact right after.
    const discardProductStart = events.length;
    const discardDraftLabel = 'Synthetic local draft B';
    const discardDraftAmount = '54321';
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored && node.role?.value === 'button' && node.name?.value === 'Synthetic Product B');
    }, 'B03 discard scenario did not find Synthetic Product B in the product list', 400);
    await clickVisibleSemantics('Synthetic Product B', 'button');
    await poll(() => draftShows(['ລາຍລະອຽດສິນຄ້າ','Synthetic Product B','browser-b','20.000 ₭']),
      'B03 discard scenario did not open real Synthetic Product B details', 400);
    await clickVisibleSemantics('ຮ່າງແກ້ໄຂ', 'button');
    await poll(async () => await draftShows(['ຮ່າງແກ້ໄຂສິນຄ້າ','ໝວດໝູ່ຍັງໃຊ້ງານ','ຍັງບໍ່ໄດ້ເລືອກກຸ່ມຕົວເລືອກ','Browser Fixture Modifier','ເພີ່ມກຸ່ມ']) &&
      !await draftShows(['ລຶບແບບຮ່າງ']),
      'Unchanged B03 draft unexpectedly offered local discard or missed active category/available modifier group', 400);
    await clickVisibleSemantics('ເພີ່ມກຸ່ມ', 'button');
    await poll(() => draftShows(['1. Browser Fixture Modifier','ເລືອກແລ້ວ 1 ກຸ່ມ · ແບບຮ່າງເທົ່ານັ້ນ','ລຶບແບບຮ່າງ']),
      'Adding a local modifier group did not update selection or reveal local discard', 400);
    await replaceDraftText('ຊື່ສິນຄ້າ', discardDraftLabel);
    await replaceDraftText('ລາຄາພື້ນຖານ (ກີບ)', discardDraftAmount);
    await clickVisibleSemantics('ລຶບແບບຮ່າງ', 'button');
    await poll(() => draftShows(['ລຶບແບບຮ່າງ?','ລຶບສະເພາະແບບຮ່າງນີ້']),
      'B03 local discard confirmation dialog did not appear', 400);
    await clickVisibleSemantics('ຍົກເລີກ', 'button');
    await poll(async () => !await draftShows(['ລຶບແບບຮ່າງ?']) && await draftShows(['ກວດຮ່າງ','1. Browser Fixture Modifier','ລຶບແບບຮ່າງ']),
      'Cancelling B03 local discard did not stay in the draft editor with the selected modifier group', 400);
    await clickVisibleSemantics('ກວດຮ່າງ', 'button');
    await poll(() => draftShows([discardDraftLabel,'browser-b','54.321 ₭','1. Browser Fixture Modifier','ເລືອກແລ້ວ 1 ກຸ່ມ · ແບບຮ່າງເທົ່ານັ້ນ','ແກ້ໄຂຕໍ່','ລຶບແບບຮ່າງ']),
      'Cancelling B03 local discard did not keep the edited draft fields and modifier assignment', 400);
    const confirmDiscardStart = events.length;
    await clickVisibleSemantics('ລຶບແບບຮ່າງ', 'button');
    await poll(() => draftShows(['ລຶບແບບຮ່າງ?']),
      'B03 local discard confirmation did not appear from preview', 400);
    await clickVisibleSemantics('ລຶບແບບຮ່າງ', 'button');
    await poll(() => events.slice(confirmDiscardStart).some(event =>
      event.path === `/v1/products/${second}` && event.method === 'GET' && event.status === 200),
      'Confirmed B03 local discard did not reload the actual product detail read', 400);
    await poll(() => draftShows(['ລາຍລະອຽດສິນຄ້າ','Synthetic Product B','20.000 ₭'],
      {absent:[discardDraftLabel,'54.321 ₭']}),
      'Confirmed B03 local discard did not return to actual Synthetic Product B details', 400);
    await clickVisibleSemantics('ຮ່າງແກ້ໄຂ', 'button');
    await poll(() => draftShows(['ຮ່າງແກ້ໄຂສິນຄ້າ','ໝວດໝູ່ຍັງໃຊ້ງານ','ຍັງບໍ່ໄດ້ເລືອກກຸ່ມຕົວເລືອກ','ເພີ່ມກຸ່ມ'],
      {absent:['ລຶບແບບຮ່າງ','1. Browser Fixture Modifier']}),
      'Reopening B03 after discard did not restore empty modifier baseline or still showed discard', 400);
    await clickVisibleSemantics('ກວດຮ່າງ', 'button');
    await poll(() => draftShows(['Synthetic Product B','browser-b','20.000 ₭','ຍັງບໍ່ໄດ້ເລືອກກຸ່ມຕົວເລືອກ','ແກ້ໄຂຕໍ່'],
      {absent:[discardDraftLabel,'54.321 ₭','1. Browser Fixture Modifier','ລຶບແບບຮ່າງ']}),
      'Reopening B03 after discard did not restore the current server baseline', 400);
    await clickVisibleSemantics('ກັບຫາລາຍລະອຽດ', 'button');
    await poll(() => draftShows(['ລາຍລະອຽດສິນຄ້າ','Synthetic Product B']),
      'B03 discard baseline check did not return to Synthetic Product B detail', 400);
    await clickVisibleSemantics('ກັບຫາລາຍການ', 'button');
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const visible = tree.nodes.filter(node => !node.ignored);
      return visible.some(node => node.role?.value === 'button' && node.name?.value === 'Synthetic Product A')
        && visible.some(node => node.role?.value === 'button' && node.name?.value === 'Synthetic Product B')
        && !visible.some(node => node.name?.value === 'ລາຍລະອຽດສິນຄ້າ');
    }, 'B03 discard scenario did not return to the product list', 400);
    assert.deepEqual(await api(`/v1/products/${first}`, 200), restored);
    assert.deepEqual(await api(`/v1/products/${second}`, 200), afterSecond);
    assert.deepEqual(await api(`/v1/modifier-groups/${modifier}`, 200), baselineGroup);
    assert(!events.slice(discardProductStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B03 local product draft discard made a mutating request');
    console.log('PASS compiled B03 local modifier assignment and product draft discard confirmed cancel, returned to actual detail read, restored server baseline on reopen, and left server products/groups unchanged with no writes');

    // Reopen the same product in the same workspace after branch-price changes
    // and switching B04 sections. The preview must still be local only.
    const reopenedDraftStart = events.length;
    await clickVisibleSemantics('Synthetic Product A', 'button');
    await poll(() => draftShows(['ລາຍລະອຽດສິນຄ້າ','Synthetic Product A','20.000 ₭','ໃຊ້ລາຄາພື້ນຖານ']),
      'Reopened B03 detail did not show the actual unchanged shared base', 400);
    await clickVisibleSemantics('ຮ່າງແກ້ໄຂ', 'button');
    await poll(() => draftShows(['ຮ່າງແກ້ໄຂສິນຄ້າ','ໝວດໝູ່ຍັງໃຊ້ງານ','1. Browser Fixture Modifier']),
      'Reopened B03 draft did not load its real category and assigned modifier group', 400);
    await clickVisibleSemantics('ກວດຮ່າງ', 'button');
    await poll(() => draftShows([draftLabel,'12.345 ₭','1. Browser Fixture Modifier','ແກ້ໄຂຕໍ່']),
      'Local B03 draft was not retained after B02 price actions and B04 navigation', 400);
    assert.deepEqual(await api(`/v1/products/${first}`, 200), restored);
    assert.deepEqual(await api(`/v1/products/${second}`, 200), afterSecond);
    assert.deepEqual(await api(`/v1/modifier-groups/${modifier}`, 200), baselineGroup);
    assert(!events.slice(reopenedDraftStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'Reopened local product draft made a mutating request');
    await captureOwnerWebDiagnostic();
    console.log('PASS compiled B03 local product draft retained name, whole-LAK price and assigned modifier through B02 price override/reset and B04 navigation without modifying either synthetic product');

    // Workspace-only saved filter: actual submitted query, reset and restore.
    const savedViewStart = events.length;
    await clickVisibleSemantics('ກັບຫາລາຍລະອຽດ', 'button');
    await poll(() => draftShows(['ລາຍລະອຽດສິນຄ້າ','Synthetic Product A']), 'Saved view test did not return to detail', 400);
    await clickVisibleSemantics('ກັບຫາລາຍການ', 'button');
    await poll(() => draftShows(['Synthetic Product A','Synthetic Product B','ຕົວກອງທີ່ເກັບໄວ້']), 'Saved view test did not return to catalog', 400);
    await delay(100);
    const actualQuery = (from, query) => events.slice(from).some(event => {
      const url = new URL(event.path, origin);
      return event.method === 'GET' && event.status === 200 && url.pathname === '/v1/products'
        && url.searchParams.get('query') === query && !url.searchParams.has('after');
    });
    const productResultVisible = async name => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored && node.role?.value === 'button' && node.name?.value === name);
    };
    await replaceDraftText('ຊື່, SKU ຫຼື ບາໂຄດ', 'Synthetic Product A');
    const savedSearchStart = events.length;
    await clickVisibleSemantics('ຄົ້ນຫາ', 'button');
    await poll(() => actualQuery(savedSearchStart, 'Synthetic Product A'), 'B02 saved view did not submit actual search', 400);
    await poll(async () => await productResultVisible('Synthetic Product A') && !await productResultVisible('Synthetic Product B'), 'B02 search did not filter synthetic products', 400);
    await clickVisibleSemantics('ຕົວກອງທີ່ເກັບໄວ້', 'button');
    await clickVisibleSemantics('ເກັບຕົວກອງປັດຈຸບັນ', 'button');
    await replaceDraftText('ຊື່ຕົວກອງ', 'Fixture filter A');
    await clickVisibleSemantics('ເກັບຕົວກອງ', 'button');
    await poll(() => draftShows(['ໃຊ້: Fixture filter A','ບໍ່ຂ້າມການໂຫຼດໃໝ່']), 'B02 did not save the named workspace-only filter', 400);
    const navViewStart = events.length;
    await clickVisibleSemantics('ຈັດການສາຂາ', 'button');
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const visible = tree.nodes.filter(node => !node.ignored);
      // Chromium may retain static text values in hidden platform text-input
      // forms after a Flutter text dialog is closed. These are not the
      // Catalog's saved-filter action buttons or search textbox.
      const hiddenCatalogControls = visible.some(node => {
        const name = String(node.name?.value ?? '');
        return (node.role?.value === 'button' &&
          (name.includes('Fixture filter A') || name === 'ຕົວກອງທີ່ເກັບໄວ້' ||
            name === 'ເຊື່ອງຕົວກອງທີ່ເກັບໄວ້' || name === 'ລ້າງຕົວກອງ')) ||
          (node.role?.value === 'textbox' && name.includes('ຊື່, SKU ຫຼື ບາໂຄດ'));
      });
      return visible.some(node => node.role?.value === 'button' &&
        node.name?.value === 'ລາຍການຈຸດຂາຍ') && !hiddenCatalogControls;
    }, 'Branch workspace leaked hidden Catalog saved-filter or search controls', 400);
    await clickVisibleSemantics('ເມນູສິນຄ້າ', 'button');
    await poll(() => draftShows(['ໃຊ້: Fixture filter A']), 'Saved filter lost across workspace navigation', 400);
    assert(!events.slice(navViewStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)), 'Workspace navigation made a mutation request');
    console.log('PASS compiled workspace navigation retains named saved filter and excludes hidden controls');
    const savedResetStart = events.length;
    await clickVisibleSemantics('ລ້າງຕົວກອງ', 'button');
    await poll(() => actualQuery(savedResetStart, null), 'B02 reset did not fetch actual first-page defaults', 400);
    await poll(async () => await productResultVisible('Synthetic Product A') && await productResultVisible('Synthetic Product B'), 'B02 reset did not restore both products', 400);
    const savedApplyStart = events.length;
    await clickVisibleSemantics('ໃຊ້: Fixture filter A', 'button');
    await poll(() => actualQuery(savedApplyStart, 'Synthetic Product A'), 'B02 apply did not restore actual saved search on first page', 400);
    await poll(async () => await productResultVisible('Synthetic Product A') && !await productResultVisible('Synthetic Product B'), 'B02 restored view did not filter actual products', 400);
    assert.deepEqual(await api(`/v1/products/${first}`, 200), restored);
    assert.deepEqual(await api(`/v1/products/${second}`, 200), afterSecond);
    await captureOwnerWebDiagnostic();
    await clickVisibleSemantics('ລົບ: Fixture filter A', 'button');
    await poll(async () => !await draftShows(['ໃຊ້: Fixture filter A']), 'B02 saved view did not remove locally', 400);
    assert(!events.slice(savedViewStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)), 'Saved filter actions made a mutating request');
    console.log('PASS compiled B02 named workspace-only saved filter applied actual submitted query and first page, reset/remove, unchanged actual products/no writes');

    // Seed configured routes only after the earlier catalog scenarios have
    // exercised the same products with no routes. Observe UI reads separately.
    const configuredPath = '/v1/station-routes';
    const routeStation = stationBaseline.find(station => station.name === 'Synthetic Browser Kitchen');
    assert(routeStation?.active, 'The disposable fixture needs its active kitchen station');
    await api(configuredPath, 200, {
      command_id: randomUUID(), target_id: category, expected_version: 0, target: 'category',
      route: {kind: 'station', station_id: routeStation.id},
    }, 'PUT');
    await api(configuredPath, 200, {
      command_id: randomUUID(), target_id: first, expected_version: 0, target: 'product',
      route: {kind: 'inherit_category'},
    }, 'PUT');
    const configuredBaseline = await api(configuredPath, 200);
    assert.deepEqual(configuredBaseline.category_routes, [{
      target_id: category, station_id: routeStation.id, production_required: true, version: 1,
    }]);
    assert.deepEqual(configuredBaseline.product_routes, [{
      target_id: first, station_id: null, production_required: false, inherit_category: true, version: 1,
    }]);

    const configuredStart = events.length;
    await visit(origin);
    await poll(() => events.slice(configuredStart).some(event =>
      new URL(event.path, origin).pathname === '/v1/products' && event.status === 200),
    'B05 populated route fixture did not restore the connected Owner workspace', 600);
    await enableOwnerWebAccessibility();
    assert(!events.slice(configuredStart).some(event => event.path === configuredPath),
      'B05 populated routes loaded before the panel opened');
    await clickVisibleSemantics('ຈຸດປຸງອາຫານ', 'button');
    await clickVisibleSemantics('ເສັ້ນທາງອໍເດີ', 'button');
    await poll(() => events.slice(configuredStart).some(event =>
      event.path === configuredPath && event.method === 'GET' && event.status === 200),
    'B05 configured route GET missing', 400);
    await poll(() => draftShows([
      'ເສັ້ນທາງທີ່ກຳນົດ · ອ່ານຢ່າງດຽວ', 'ໜ້າ 1 · 2 ລາຍການ',
      'ໝວດອາຫານ · ຄ່າເລີ່ມຕົ້ນ', 'Synthetic Browser Kitchen', category,
      'ສິນຄ້າ · ກຳນົດສະເພາະ', 'ຕາມໝວດ', first, 'ເວີຊັນ 1',
    ]), 'B05 saved category and product route states did not render', 400);
    const categoryDetailPath = `/v1/categories/${category}`;
    const productDetailPath = `/v1/products/${first}`;
    assert(!events.slice(configuredStart).some(event => [categoryDetailPath, productDetailPath].includes(event.path)),
      'B05 route rows requested target names eagerly');
    const categoryNameStart = events.length;
    await clickVisibleSemantics('ເບິ່ງຊື່ລາຍການ', 'button');
    await poll(() => events.slice(categoryNameStart).some(event =>
      event.path === categoryDetailPath && event.method === 'GET' && event.status === 200),
    'B05 category route name did not use the existing detail GET', 400);
    await poll(() => draftShows(['Browser Fixture Category']), 'B05 category route name did not render', 400);
    const productNameStart = events.length;
    await clickVisibleSemantics('ເບິ່ງຊື່ລາຍການ', 'button');
    await poll(() => events.slice(productNameStart).some(event =>
      event.path === productDetailPath && event.method === 'GET' && event.status === 200),
    'B05 product route name did not use the existing detail GET', 400);
    await poll(async () => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored &&
        !['button','checkbox'].includes(node.role?.value) &&
        String(node.name?.value ?? '').includes('Synthetic Product A'));
    }, 'B05 product route name did not render', 400);
    assert.deepEqual(await api(configuredPath, 200), configuredBaseline);
    assert.deepEqual(await api(stationsPath, 200), stationBaseline);
    assert.deepEqual(await api(categoryDetailPath, 200), baselineCategory);
    assert.deepEqual(await api(productDetailPath, 200), restored);
    assert(!events.slice(configuredStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B05 populated route inspection made a mutation request');
    await captureOwnerWebDiagnostic();
    console.log('PASS compiled B05 populated category-to-station and product inheritance, lazy actual name GETs, unchanged snapshots/no UI writes');

    await clickVisibleSemantics('ປິດເສັ້ນທາງອໍເດີ', 'button');
    await poll(() => draftShows(['ເສັ້ນທາງອໍເດີ']), 'B05 routes panel did not close before page check', 400);
    await clickVisibleSemantics('ເມນູສິນຄ້າ', 'button');
    await poll(async () => await productResultVisible('Synthetic Product A') &&
      await productResultVisible('Synthetic Product B'), 'Catalog product page was not retained after Production navigation', 400);
    const pageCoverageStart = events.length;
    await clickVisibleSemantics('ກວດເສັ້ນທາງສິນຄ້າໜ້ານີ້', 'button');
    await poll(() => events.slice(pageCoverageStart).some(event =>
      event.path === configuredPath && event.method === 'GET' && event.status === 200),
      'B02 current page route inspection did not read configuration', 400);
    await poll(() => draftShows(['ກວດເສັ້ນທາງສະເພາະໜ້ານີ້',
      '2 ສິນຄ້າ · 0 ຕ້ອງກວດ', 'Synthetic Product A', 'Synthetic Product B',
      'Synthetic Browser Kitchen', 'ຕາມໝວດ']),
      'B02 configured current page route results did not render', 400);
    assert.equal(events.slice(pageCoverageStart).filter(event =>
      event.path === configuredPath && event.method === 'GET' && event.status === 200).length, 1);
    assert(!events.slice(pageCoverageStart).some(event =>
      [productDetailPath, `/v1/products/${second}`, categoryDetailPath].includes(event.path)),
      'B02 page route inspection fetched per-product or category details');
    assert.deepEqual(await api(configuredPath, 200), configuredBaseline);
    assert.deepEqual(await api(productDetailPath, 200), restored);
    assert.deepEqual(await api(`/v1/products/${second}`, 200), afterSecond);
    assert(!events.slice(pageCoverageStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B02 page route inspection made a mutation request');
    await clickVisibleSemantics('ປິດກວດເສັ້ນທາງໜ້ານີ້', 'button');
    await poll(async () => !await draftShows(['ກວດເສັ້ນທາງສະເພາະໜ້ານີ້']),
      'B02 current page route inspection did not close', 400);
    console.log('PASS compiled B02 current product page route check one real GET, both names/destination, unchanged records/no UI writes');

    // The configured route rehearsal reloaded the workspace after the earlier
    // retained-product-draft assertions. Require a clean draft before editing.
    const stationDraftStart = events.length;
    await clickVisibleSemantics('Synthetic Product A', 'button');
    await clickVisibleSemantics('ຮ່າງແກ້ໄຂ', 'button');
    await clickVisibleSemantics('ຮ່າງເສັ້ນທາງສະຖານີ', 'button');
    await poll(() => [configuredPath, stationsPath].every(path =>
      events.slice(stationDraftStart).some(event => event.path === path && event.method === 'GET' && event.status === 200)),
    'B03 station draft did not read actual configured routes and stations', 400);
    await poll(() => draftShows(['ເສັ້ນທາງສິນຄ້າປັດຈຸບັນ: ໃຊ້ເສັ້ນທາງຕາມໝວດໝູ່',
      'ເສັ້ນທາງໝວດທີ່ເລືອກ: Synthetic Browser Kitchen']),
    'B03 station draft did not distinguish actual inheritance from the category destination', 400);
    assert(!await draftShows(['ລຶບແບບຮ່າງ']), 'B03 station-only draft did not start clean after the workspace reload');
    const chooseStationRoute = 'ເລືອກເສັ້ນທາງຮ່າງ';
    const inheritStationRoute = 'ໃຊ້ເສັ້ນທາງຕາມໝວດໝູ່';
    const stationProposal = `ຮ່າງທີ່ເລືອກ: ${routeStation.name}`;
    await clickVisibleSemantics(chooseStationRoute, 'button');
    await clickVisibleSemantics(routeStation.name);
    await poll(() => draftShows([stationProposal, 'ລຶບແບບຮ່າງ']),
      'B03 active station selection did not create a local proposal', 400);
    await clickVisibleSemantics('ກວດຮ່າງ', 'button');
    await poll(() => draftShows([stationProposal, 'ແກ້ໄຂຕໍ່']),
      'B03 active station proposal did not appear in review', 400);
    await clickVisibleSemantics('ລຶບແບບຮ່າງ', 'button');
    await poll(() => draftShows(['ລຶບແບບຮ່າງ?']), 'B03 active station discard confirmation did not open', 400);
    await clickVisibleSemantics('ຍົກເລີກ', 'button');
    await poll(() => draftShows([stationProposal, 'ແກ້ໄຂຕໍ່'], {absent: ['ລຶບແບບຮ່າງ?']}),
      'B03 cancelling discard did not retain the active station proposal in review', 400);
    await clickVisibleSemantics('ກັບຫາລາຍລະອຽດ', 'button');
    await poll(() => draftShows(['ລາຍລະອຽດສິນຄ້າ', 'Synthetic Product A']),
      'B03 leaving active station review did not return to product details', 400);
    await clickVisibleSemantics('ຮ່າງແກ້ໄຂ', 'button');
    await poll(() => draftShows([chooseStationRoute, stationProposal, 'ລຶບແບບຮ່າງ']),
      'B03 reopening the draft did not retain the active station proposal', 400);
    await clickVisibleSemantics(chooseStationRoute, 'button');
    await clickVisibleSemantics(inheritStationRoute);
    await poll(() => draftShows([chooseStationRoute, `ເສັ້ນທາງສິນຄ້າປັດຈຸບັນ: ${inheritStationRoute}`,
      `ເສັ້ນທາງໝວດທີ່ເລືອກ: ${routeStation.name}`], {absent: ['ຮ່າງທີ່ເລືອກ:', 'ລຶບແບບຮ່າງ']}),
      'B03 selecting the explicit inheritance baseline did not clear the local proposal', 400);
    console.log('PASS compiled B03 active station proposal survived review, cancel and reopen, then explicit inheritance cleared it');

    await clickVisibleSemantics('ເລືອກເສັ້ນທາງຮ່າງ', 'button');
    await clickVisibleSemantics('ບໍ່ຕ້ອງຜະລິດ');
    await clickVisibleSemantics('ກວດຮ່າງ', 'button');
    await poll(() => draftShows(['ແກ້ໄຂຕໍ່','ຮ່າງທີ່ເລືອກ: ບໍ່ຕ້ອງຜະລິດ']),
    'B03 station proposal did not survive local review', 400);
    await clickVisibleSemantics('ລຶບແບບຮ່າງ', 'button');
    await poll(() => draftShows(['ລຶບແບບຮ່າງ?']), 'B03 station draft discard confirmation did not open', 400);
    await clickVisibleSemantics('ລຶບແບບຮ່າງ', 'button');
    await poll(() => draftShows(['ລາຍລະອຽດສິນຄ້າ','Synthetic Product A']), 'B03 station discard did not return to product details', 400);
    await clickVisibleSemantics('ກັບຫາລາຍການ', 'button');
    assert.deepEqual(await api(configuredPath, 200), configuredBaseline);
    assert.deepEqual(await api(stationsPath, 200), stationBaseline);
    assert.deepEqual(await api(productDetailPath, 200), restored);
    assert(!events.slice(stationDraftStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B03 local station choice made a mutating request');
    console.log('PASS compiled B03 local station draft read actual inheritance and category station, proposed no production, discarded locally, unchanged records/no UI writes');

    // A second disposable fixture distinguishes deliberate no-production
    // from an explicit product destination that was later disabled.
    const bar = stationBaseline.find(station => station.name === 'Synthetic Browser Bar');
    assert(bar && !bar.active, 'Mixed route fixture needs its initially inactive bar');
    const barPath = `${stationsPath}/${bar.id}`;
    const barData = active => ({name:bar.name, icon_key:bar.icon_key,
      target_seconds:bar.target_seconds, kds_enabled:bar.kds_enabled, active});
    const enabledBar = await api(barPath, 200, {
      command_id: randomUUID(), expected_version: bar.version, data: barData(true),
    }, 'PATCH');
    assert.equal(enabledBar.version, bar.version + 1);
    assert.equal(enabledBar.active, true);
    await api(configuredPath, 200, {
      command_id: randomUUID(), target_id: first, expected_version: 1, target: 'product',
      route: {kind: 'no_production'},
    }, 'PUT');
    await api(configuredPath, 200, {
      command_id: randomUUID(), target_id: second, expected_version: 0, target: 'product',
      route: {kind: 'station', station_id: bar.id},
    }, 'PUT');
    const disabledBar = await api(barPath, 200, {
      command_id: randomUUID(), expected_version: enabledBar.version, data: barData(false),
    }, 'PATCH');
    assert.equal(disabledBar.version, enabledBar.version + 1);
    const mixedRoutes = await api(configuredPath, 200);
    const mixedStations = await api(stationsPath, 200);
    const mixedProductA = await api(productDetailPath, 200);
    const mixedProductB = await api(`/v1/products/${second}`, 200);
    assert.deepEqual(mixedRoutes.category_routes, configuredBaseline.category_routes);
    assert.equal(mixedRoutes.product_routes.length, 2);
    assert.deepEqual(mixedRoutes.product_routes.find(row => row.target_id === first), {
      target_id: first, station_id: null, production_required: false, inherit_category: false, version: 2,
    });
    assert.deepEqual(mixedRoutes.product_routes.find(row => row.target_id === second), {
      target_id: second, station_id: bar.id, production_required: true, inherit_category: false, version: 1,
    });
    assert.equal(mixedStations.find(station => station.id === bar.id).active, false);
    assert.equal(mixedRoutes.stations.find(station => station.id === bar.id).active, false);

    const mixedStart = events.length;
    const noProductionLabel = 'ບໍ່ສົ່ງຜະລິດ';
    const inactiveBarLabel = 'ຈຸດປຸງປິດໃຊ້ · Synthetic Browser Bar';
    await clickVisibleSemantics('ກວດເສັ້ນທາງສິນຄ້າໜ້ານີ້', 'button');
    await poll(() => draftShows(['2 ສິນຄ້າ · 1 ຕ້ອງກວດ', noProductionLabel,
      inactiveBarLabel, 'ກຳນົດສະເພາະສິນຄ້າ']),
      'B02 mixed page must distinguish no-production from inactive destination', 400);
    await clickVisibleSemantics('ສະເພາະອັນທີ່ຕ້ອງກວດ', 'button');
    await poll(async () => await draftShows(['2 ສິນຄ້າ · 1 ຕ້ອງກວດ', inactiveBarLabel,
      'ສະແດງການກວດທັງໝົດ']) && !await draftShows([noProductionLabel]),
      'B02 needs-attention filter must exclude deliberate no-production', 400);
    await poll(async () => await productResultVisible('Synthetic Product A') &&
      await productResultVisible('Synthetic Product B'), 'B02 route filter changed the catalog list', 400);
    await clickVisibleSemantics('ສະແດງການກວດທັງໝົດ', 'button');
    await poll(() => draftShows([noProductionLabel, inactiveBarLabel]),
      'B02 show-all route check did not restore both states', 400);
    assert.equal(events.slice(mixedStart).filter(event =>
      event.path === configuredPath && event.method === 'GET' && event.status === 200).length, 1);
    assert(!events.slice(mixedStart).some(event =>
      [productDetailPath, `/v1/products/${second}`, categoryDetailPath, stationsPath].includes(event.path)),
      'B02 mixed page check or local filter made extra detail/station requests');
    assert(!events.slice(mixedStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B02 mixed page route inspection/filter made a mutation request');
    assert.deepEqual(await api(configuredPath, 200), mixedRoutes);
    assert.deepEqual(await api(stationsPath, 200), mixedStations);
    assert.deepEqual(await api(productDetailPath, 200), mixedProductA);
    assert.deepEqual(await api(`/v1/products/${second}`, 200), mixedProductB);
    assert.deepEqual(await api(categoryDetailPath, 200), baselineCategory);
    await clickVisibleSemantics('ປິດກວດເສັ້ນທາງໜ້ານີ້', 'button');
    await poll(async () => !await draftShows(['ກວດເສັ້ນທາງສະເພາະໜ້ານີ້']),
      'B02 mixed page route inspection did not close', 400);
    console.log('PASS compiled B02 mixed explicit no-production and inactive destination, local attention filter/show-all, one route GET and unchanged records/no UI writes');

    // Seed a page boundary only after the two-product route and catalog checks.
    // UUID order is deterministic; insert the products in reverse order.
    const cursorSearch = 'Browser Cursor Fixture';
    const cursorAlternateCategory = randomUUID();
    await api('/v1/categories', 201, {command_id:randomUUID(), id:cursorAlternateCategory,
      data:{name:'Browser Cursor Alternate', sort_order:1, archived:false}});
    const cursorProducts = Array.from({length:26}, (_, index) => {
      const ordinal = String(index + 1).padStart(2, '0');
      return {
        id: '8ad1e8ac-d31f-4362-8821-0000000000' + ordinal,
        name: cursorSearch + ' ' + ordinal,
        sku: 'browser-cursor-' + String(26 - index).padStart(2, '0'),
        category_id: index === 0 || index === 25 ? cursorAlternateCategory : category,
      };
    });
    for (const product of [...cursorProducts].reverse()) {
      const {id, ...data} = product;
      await api('/v1/products', 201, {command_id:randomUUID(), id,
        data:{...data, base_price_lak:21000, modifier_group_ids:[], archived:false}});
    }
    const cursorFixturePath = '/v1/products?' + new URLSearchParams({query:cursorSearch, limit:'100'});
    const cursorBaseline = await api(cursorFixturePath, 200);
    assert.deepEqual(cursorBaseline.items.map(row => row.id), cursorProducts.map(row => row.id));
    const [cursorFirst, cursorSecond] = [cursorProducts.slice(0, 25), cursorProducts.slice(25)];
    const cursorAnchor = cursorFirst.at(-1).id;

    const cursorStart = events.length;
    await cdp('Emulation.setDeviceMetricsOverride', {width:1280,height:2400,deviceScaleFactor:1,mobile:false});
    await visit(origin);
    await poll(() => events.slice(cursorStart).some(event =>
      new URL(event.path, origin).pathname === '/v1/products' && event.status === 200),
    'B02 cursor fixture did not restore the connected Catalog', 600);
    await enableOwnerWebAccessibility();

    const cursorRequest = (from, query, after, {sort = 'id', categoryId = null} = {}) =>
      events.slice(from).some(event => {
        const {pathname, searchParams} = new URL(event.path, origin);
        return event.method === 'GET' && event.status === 200 && pathname === '/v1/products' &&
          searchParams.get('query') === query && searchParams.get('limit') === '25' &&
          searchParams.get('sort') === sort && searchParams.get('order') === 'asc' &&
          searchParams.get('category_id') === categoryId && searchParams.get('after') === after;
      });
    const cursorRowsVisible = async products => {
      const tree = await cdp('Accessibility.getFullAXTree');
      const names = tree.nodes.filter(node => !node.ignored && node.role?.value === 'button')
        .map(node => String(node.name?.value ?? ''))
        .filter(name => name.startsWith(cursorSearch + ' '));
      return names.length === products.length && products.every(row => names.includes(row.name));
    };
    const expectCursorPage = async (from, query, after, page, products, options) => {
      await poll(() => cursorRequest(from, query, after, options),
        'B02 did not request the expected Catalog cursor for page ' + page, 400);
      await poll(async () => await draftShows(['ໜ້າ ' + page]) && await cursorRowsVisible(products),
        'B02 did not render the expected Catalog rows for page ' + page, 400);
    };

    await replaceDraftText('ຊື່, SKU ຫຼື ບາໂຄດ', cursorSearch);
    const cursorSearchStart = events.length;
    await clickVisibleSemantics('ຄົ້ນຫາ', 'button');
    await expectCursorPage(cursorSearchStart, cursorSearch, null, 1, cursorFirst);
    const cursorNextStart = events.length;
    await clickVisibleSemantics('ໜ້າຕໍ່ໄປ', 'button');
    await expectCursorPage(cursorNextStart, cursorSearch, cursorAnchor, 2, cursorSecond);
    await captureOwnerWebDiagnostic();

    const cursorPreviousStart = events.length;
    await clickVisibleSemantics('ໜ້າກ່ອນ', 'button');
    await expectCursorPage(cursorPreviousStart, cursorSearch, null, 1, cursorFirst);
    const cursorAgainStart = events.length;
    await clickVisibleSemantics('ໜ້າຕໍ່ໄປ', 'button');
    await expectCursorPage(cursorAgainStart, cursorSearch, cursorAnchor, 2, cursorSecond);

    const narrowedProduct = cursorFirst[0];
    await replaceDraftText('ຊື່, SKU ຫຼື ບາໂຄດ', narrowedProduct.name);
    const cursorResetStart = events.length;
    await clickVisibleSemantics('ຄົ້ນຫາ', 'button');
    await expectCursorPage(cursorResetStart, narrowedProduct.name, null, 1, [narrowedProduct]);
    assert(!events.slice(cursorStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B02 connected cursor inspection made a mutation request');
    assert.deepEqual(await api(cursorFixturePath, 200), cursorBaseline);
    console.log('PASS compiled B02 filtered Catalog cursor boundary, previous page, first-page search reset, unchanged records/no UI writes');

    // Reuse the same filtered catalog. SKU order reverses the UUID order,
    // making both the rendered boundary and continuation anchor distinct.
    const sortCategoryStart = events.length;
    await replaceDraftText('ຊື່, SKU ຫຼື ບາໂຄດ', cursorSearch);
    await clickVisibleSemantics('ຄົ້ນຫາ', 'button');
    await expectCursorPage(sortCategoryStart, cursorSearch, null, 1, cursorFirst);
    const beforeSortPage = events.length;
    await clickVisibleSemantics('ໜ້າຕໍ່ໄປ', 'button');
    await expectCursorPage(beforeSortPage, cursorSearch, cursorAnchor, 2, cursorSecond);

    await clickVisibleSemantics('ຈັດລຽງ ລຳດັບເລີ່ມຕົ້ນ', 'button');
    // Flutter exposes the AX menu before the popup's entry animation
    // settles. Wait before taking pointer coordinates for the menu item.
    await delay(350);
    const sortChangeStart = events.length;
    await clickVisibleSemantics('SKU', 'menuitem');
    const skuOrder = [...cursorProducts].reverse();
    const skuFirst = skuOrder.slice(0, 25);
    const skuSecond = skuOrder.slice(25);
    const skuOptions = {sort:'sku'};
    await expectCursorPage(sortChangeStart, cursorSearch, null, 1, skuFirst, skuOptions);
    const afterSortPage = events.length;
    await clickVisibleSemantics('ໜ້າຕໍ່ໄປ', 'button');
    await expectCursorPage(afterSortPage, cursorSearch, skuFirst.at(-1).id, 2, skuSecond, skuOptions);

    await clickVisibleSemantics('ໝວດໝູ່ ທັງໝົດ', 'button');
    await delay(350);
    const categoryChangeStart = events.length;
    await clickVisibleSemantics('Browser Fixture Category', 'menuitem');
    const filteredSkuRows = skuOrder.filter(row => row.category_id === category);
    assert.equal(filteredSkuRows.length, 24);
    await expectCursorPage(categoryChangeStart, cursorSearch, null, 1, filteredSkuRows,
      {...skuOptions, categoryId:category});
    assert(!await productResultVisible('Synthetic Product A') && !await productResultVisible('Synthetic Product B'),
      'B02 category and search must intersect; category-only products were visible');
    assert(!events.slice(sortCategoryStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B02 sort and category inspection made a mutation request');
    assert.deepEqual(await api(cursorFixturePath, 200), cursorBaseline);
    assert.deepEqual(await api(productDetailPath, 200), restored);
    assert.deepEqual(await api(`/v1/products/${second}`, 200), afterSecond);
    await captureOwnerWebDiagnostic();
    console.log('PASS compiled B02 SKU sort resets a real cursor, sorted continuation, category and search intersection, unchanged records/no UI writes');

    // Extend the disposable fixture only after every smaller-list assertion.
    for (let index = 1; index <= 24; index++) {
      await api('/v1/categories', 201, {command_id:randomUUID(), id:randomUUID(),
        data:{name:'B04 page category ' + String(index).padStart(2, '0'), sort_order:index, archived:false}});
    }
    for (let index = 1; index <= 5; index++) {
      await api('/v1/modifier-groups', 201, {command_id:randomUUID(), id:randomUUID(),
        data:{name:'B04 page group ' + index, min_select:0, max_select:1,
          options:[{id:randomUUID(),name:'B04 option ' + index,price_delta_lak:0,active:true}]}});
    }

    const pagedConfiguration = [
      {
        path:'/v1/categories', limit:25, section:'ໝວດໝູ່', edit:'ຮ່າງແກ້ໄຂໝວດ',
        field:'ຊື່ໝວດ', draft:'Local paged category preview',
        preview:row => 'Local paged category preview · ' + row.sort_order,
      },
      {
        path:'/v1/modifier-groups', limit:5, section:'ກຸ່ມຕົວເລືອກ', edit:'ຮ່າງແກ້ໄຂກຸ່ມ',
        field:'ຊື່ກຸ່ມ', draft:'Local paged modifier preview',
        preview:row => 'Local paged modifier preview · ' + row.min_select + '–' + row.max_select,
      },
    ];
    // Fit all 25 category cards and the paging controls in the test viewport.
    await cdp('Emulation.setDeviceMetricsOverride', {width:1280,height:4200,deviceScaleFactor:1,mobile:false});
    await delay(150);
    const b04PageStart = events.length;
    for (const fixture of pagedConfiguration) {
      const {path, limit, section, edit, field, draft, preview} = fixture;
      const firstPath = path + '?limit=' + limit;
      const firstConfigurationPage = await api(firstPath, 200);
      assert.equal(firstConfigurationPage.items.length, limit, path);
      assert.equal(firstConfigurationPage.next, firstConfigurationPage.items.at(-1).id, path);
      const secondPath = firstPath + '&after=' + encodeURIComponent(firstConfigurationPage.next);
      const secondConfigurationPage = await api(secondPath, 200);
      assert.equal(secondConfigurationPage.items.length, 1, path);
      assert.equal(secondConfigurationPage.next, null, path);
      const row = secondConfigurationPage.items[0];
      const firstNames = firstConfigurationPage.items.map(item => item.name);
      assert(!firstNames.includes(row.name), path);

      const expectConfigPage = async (from, requestPath, names, absent) => {
        await poll(() => events.slice(from).some(event =>
          event.path === requestPath && event.method === 'GET' && event.status === 200),
        'B04 configuration GET missing: ' + requestPath, 400);
        await poll(async () => {
          const labels = await visibleLabels();
          return names.every(name => labels.some(label => label.includes(name))) &&
            absent.every(name => !labels.some(label => label.includes(name)));
        }, 'B04 wrong configuration records for ' + requestPath, 400);
      };

      const openStart = events.length;
      await clickVisibleSemantics(section, 'button');
      await expectConfigPage(openStart, firstPath, firstNames, [row.name]);
      const nextStart = events.length;
      await clickVisibleSemantics('ໜ້າຕໍ່ໄປ', 'button');
      await expectConfigPage(nextStart, secondPath, [row.name], firstNames);

      await clickVisibleSemantics(edit, 'button');
      await replaceDraftText(field, draft);
      await poll(() => shows([preview(row), 'ການປ່ຽນແປງ']),
        'B04 updated draft preview missing: ' + path, 400);
      await clickVisibleSemantics('ກັບຫາລາຍການ', 'button');
      await poll(() => shows([row.name]), 'B04 draft did not close to the same page: ' + path, 400);

      const previousStart = events.length;
      await clickVisibleSemantics('ໜ້າກ່ອນ', 'button');
      await expectConfigPage(previousStart, firstPath, firstNames, [row.name]);
      const revisitStart = events.length;
      await clickVisibleSemantics('ໜ້າຕໍ່ໄປ', 'button');
      await expectConfigPage(revisitStart, secondPath, [row.name], firstNames);
      await clickVisibleSemantics(edit, 'button');
      await poll(() => shows([preview(row), 'ການປ່ຽນແປງ']),
        'B04 unsaved draft was lost across page navigation: ' + path, 400);
      await captureOwnerWebDiagnostic();

      assert.deepEqual(await api(firstPath, 200), firstConfigurationPage);
      assert.deepEqual(await api(secondPath, 200), secondConfigurationPage);
      console.log('PASS compiled B04 ' + path + ' cursor, previous and draft reopen retained; unchanged records');

      if (path === '/v1/categories') {
        const recoveryStart = events.length;
        await clickVisibleSemantics('ກັບຫາລາຍການ', 'button');
        await poll(() => shows([row.name]), 'B04 draft did not close before the failure rehearsal', 400);
        const beforeFailure = events.length;
        await clickVisibleSemantics('ໜ້າກ່ອນ', 'button');
        await expectConfigPage(beforeFailure, firstPath, firstNames, [row.name]);

        const failedPageStart = events.length;
        failCategoryPageOnce = secondPath;
        await clickVisibleSemantics('ໜ້າຕໍ່ໄປ', 'button');
        await poll(() => events.slice(failedPageStart).some(event =>
          event.path === secondPath && event.method === 'GET' && event.status === 503 && event.injected),
        'B04 did not encounter the injected 503 on the exact next-page cursor', 400);
        await poll(async () => {
          const tree = await cdp('Accessibility.getFullAXTree');
          const retry = tree.nodes.find(node => !node.ignored && node.role?.value === 'button' &&
            node.name?.value === 'ລອງໃໝ່');
          return retry && !retry.properties?.some(item => item.name === 'disabled' && item.value?.value === true) &&
            await shows(['ໂຫຼດບໍ່ສຳເລັດ']) && !await shows(['ບໍ່ພົບຂໍ້ມູນ']);
        }, 'B04 503 did not render an enabled retry and a distinct failure state', 400);

        const retryStart = events.length;
        await clickVisibleSemantics('ລອງໃໝ່', 'button');
        await expectConfigPage(retryStart, secondPath, [row.name], firstNames);
        assert.deepEqual(events.slice(failedPageStart).filter(event =>
          event.method === 'GET' && new URL(event.path, origin).pathname === path)
          .map(event => [event.path, event.status]), [[secondPath,503], [secondPath,200]]);
        assert.equal(failCategoryPageOnce, null);
        assert(!await shows(['ໂຫຼດບໍ່ສຳເລັດ']), 'B04 error persisted after successful retry');

        await clickVisibleSemantics(edit, 'button');
        await poll(() => shows([preview(row), 'ການປ່ຽນແປງ']),
          'B04 category draft was lost across a connected page failure and retry', 400);
        assert(!events.slice(recoveryStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
          'B04 connected recovery made a mutation request');
        assert.deepEqual(await api(firstPath, 200), firstConfigurationPage);
        assert.deepEqual(await api(secondPath, 200), secondConfigurationPage);
        console.log('PASS compiled B04 injected next-page 503, visible retry with identical cursor, real rows and retained draft, unchanged records/no UI writes');
      }
    }
    assert(!events.slice(b04PageStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'B04 connected pagination and drafting made a mutation request');

    // Locale changes on a fully connected workspace must preserve the open
    // local-only draft, while actual management reads remain usable.
    const localeFirstPath = '/v1/modifier-groups?limit=5';
    const localeFirst = await api(localeFirstPath, 200);
    assert(localeFirst.next);
    const localeSecondPath = localeFirstPath + '&after=' + encodeURIComponent(localeFirst.next);
    const localeSecond = await api(localeSecondPath, 200);
    assert.equal(localeSecond.items.length, 1);
    const localeDraftRecord = localeSecond.items[0];
    const localeDraftPreview = 'Local paged modifier preview · ' + localeDraftRecord.min_select + '–' + localeDraftRecord.max_select;
    const localeStations = await api(stationsPath, 200);
    const localeBranch = await api(branchPath, 200);
    const localeSettings = await api('/v1/settings', 200);
    const localeStart = events.length;
    const hasControl = async (label, role = 'button') => {
      const tree = await cdp('Accessibility.getFullAXTree');
      return tree.nodes.some(node => !node.ignored && node.role?.value === role && node.name?.value === label);
    };
    const assertDraftLocale = async ({language, back, discard, field, changes, section}) => {
      await poll(async () => await shows([localeDraftPreview, changes]) &&
        await hasControl(language) && await hasControl(back) && await hasControl(discard) &&
        await hasControl(field, 'textbox') && await hasControl(section),
      'B04 draft or translated controls missing after locale change: ' + language, 400);
    };
    const changeLanguage = async (current, selected, next) => {
      await clickVisibleSemantics(current, 'button');
      await delay(350); // Same popup animation as the earlier Catalog dropdowns.
      await clickVisibleSemantics(selected, 'menuitem');
      await poll(() => hasControl(next), 'Back Office locale did not switch to ' + next, 400);
    };
    const laoDraft = {language:'ພາສາ', back:'ກັບຫາລາຍການ', discard:'ລຶບແບບຮ່າງ',
      field:'ຊື່ກຸ່ມ', changes:'ການປ່ຽນແປງ', section:'ເມນູສິນຄ້າ'};
    const englishDraft = {language:'Language', back:'Back to configuration', discard:'Discard draft',
      field:'Group name', changes:'Proposed changes', section:'Catalog'};
    const thaiDraft = {language:'ภาษา', back:'กลับไปรายการ', discard:'ทิ้งฉบับร่าง',
      field:'ชื่อกลุ่ม', changes:'การเปลี่ยนแปลงที่เสนอ', section:'แคตตาล็อก'};
    await assertDraftLocale(laoDraft);
    await changeLanguage('ພາສາ', 'English', 'Language');
    await assertDraftLocale(englishDraft);
    await clickVisibleSemantics('Branch management', 'button');
    await poll(async () => await hasControl('Branch settings') &&
      !await hasControl('Group name', 'textbox'), 'English Branch workspace did not hide the draft', 400);
    const englishBranchStart = events.length;
    await clickVisibleSemantics('Branch settings', 'button');
    await poll(() => [branchPath, '/v1/settings'].every(path => events.slice(englishBranchStart)
      .some(event => event.path === path && event.method === 'GET' && event.status === 200)),
      'English B11 branch settings GETs missing', 400);
    await poll(() => shows(['Current configuration · Read only', 'Branch profile', 'Store defaults', localeBranch.name]),
      'English B11 configuration did not render actual branch data', 400);
    await clickVisibleSemantics('Close branch settings', 'button');
    await clickVisibleSemantics('Catalog', 'button');
    await assertDraftLocale(englishDraft);

    await changeLanguage('Language', 'ไทย', 'ภาษา');
    await assertDraftLocale(thaiDraft);
    await clickVisibleSemantics('จุดผลิตอาหาร', 'button');
    await poll(async () => await hasControl('รายการสถานีผลิต') &&
      !await hasControl('ชื่อกลุ่ม', 'textbox'), 'Thai Production did not hide the draft', 400);
    const thaiStationStart = events.length;
    await clickVisibleSemantics('รายการสถานีผลิต', 'button');
    await poll(() => events.slice(thaiStationStart).some(event =>
      event.path === stationsPath && event.method === 'GET' && event.status === 200),
      'Thai station inventory GET missing', 400);
    await poll(() => shows(['โหลดสถานีใหม่', 'Synthetic Browser Kitchen', 'Synthetic Browser Bar']),
      'Thai station configuration did not render actual fixture stations', 400);
    await clickVisibleSemantics('ปิดรายการสถานี', 'button');
    await clickVisibleSemantics('แคตตาล็อก', 'button');
    await assertDraftLocale(thaiDraft);
    await changeLanguage('ภาษา', 'ລາວ', 'ພາສາ');
    await assertDraftLocale(laoDraft);
    assert(!events.slice(localeStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'Language switching or read-only management navigation made a mutation request');
    assert.deepEqual(await api(localeFirstPath, 200), localeFirst);
    assert.deepEqual(await api(localeSecondPath, 200), localeSecond);
    assert.deepEqual(await api(stationsPath, 200), localeStations);
    assert.deepEqual(await api(branchPath, 200), localeBranch);
    assert.deepEqual(await api('/v1/settings', 200), localeSettings);
    await captureOwnerWebDiagnostic();
    console.log('PASS compiled Lao English Thai Lao locale switching, translated ordinary B04/B11/B05 controls, retained local draft, actual reads and unchanged records/no UI writes');

    // Exercise the same connected draft in a short phone browser viewport.
    // Resolve controls without DOM scrolling; only touch gestures move the app.
    await cdp('Emulation.setDeviceMetricsOverride', {
      width:390,height:844,deviceScaleFactor:1,mobile:true,
    });
    await cdp('Emulation.setTouchEmulationEnabled', {enabled:true,maxTouchPoints:1});
    await poll(() => evaluate(`window.innerWidth === 390 && window.innerHeight === 844 &&
      Math.round(window.visualViewport.width) === 390 && Math.round(window.visualViewport.height) === 844`),
    'Connected Back Office did not lay out in a 390×844 CSS viewport', 400);

    const phoneStart = events.length;
    const phonePoint = async (label, role) => {
      const {nodes} = await cdp('Accessibility.getFullAXTree');
      const candidates = nodes.filter(node => !node.ignored && node.backendDOMNodeId &&
        (!role || node.role?.value === role) &&
        (node.name?.value === label || (!role && node.name?.value?.includes(label))) &&
        !node.properties?.some(item => item.name === 'disabled' && item.value?.value === true));
      for (const node of candidates) {
        try {
          const {model} = await cdp('DOM.getBoxModel', {backendNodeId:node.backendDOMNodeId});
          const q = model.border;
          const x = (q[0] + q[4]) / 2;
          const y = (q[1] + q[5]) / 2;
          if (model.width > 0 && model.height > 0 && x > 0 && x < 390 && y > 70 && y < 835) return {x,y};
        } catch { /* Flutter may replace a semantics node during layout. */ }
      }
      return null;
    };
    const swipePhone = async (direction, distance = 400) => {
      await cdp('Input.synthesizeScrollGesture', {
        x:328,y:direction > 0 ? 680 : 190,yDistance:direction * -distance,
        gestureSourceType:'touch',preventFling:true,speed:900,
      });
      await delay(120);
    };
    const revealOnPhone = async (label, role, direction) => {
      for (let step = 0; step <= 6; step++) {
        const point = await phonePoint(label, role);
        if (point) return point;
        if (step === 6) break;
        await swipePhone(direction);
      }
      throw Error('Phone scrolling did not reveal an on-screen control: ' + label);
    };
    const tapOnPhone = async (label, direction) => {
      const point = await revealOnPhone(label, 'button', direction);
      await cdp('Input.dispatchTouchEvent', {type:'touchStart',touchPoints:[point]});
      await cdp('Input.dispatchTouchEvent', {type:'touchEnd',touchPoints:[]});
    };

    const phoneMenuAtTop = await revealOnPhone(laoDraft.section, 'button', -1);
    await swipePhone(1, 560);
    await poll(async () => {
      const menuAfterSwipe = await phonePoint(laoDraft.section, 'button');
      return !menuAfterSwipe || menuAfterSwipe.y < phoneMenuAtTop.y - 80;
    }, 'Touch swipe did not move the visible phone navigation', 400);
    await revealOnPhone(localeDraftPreview, null, 1);
    await tapOnPhone('ຈັດການສາຂາ', -1);
    await poll(async () => await hasControl('ການຕັ້ງຄ່າສາຂາ') &&
      !await hasControl(laoDraft.field, 'textbox'),
    'Phone Branch menu did not hide the B04 draft controls', 400);
    const phoneBranchStart = events.length;
    await tapOnPhone('ການຕັ້ງຄ່າສາຂາ', 1);
    await poll(() => [branchPath, '/v1/settings'].every(path => events.slice(phoneBranchStart)
      .some(event => event.path === path && event.method === 'GET' && event.status === 200)),
    'Phone B11 settings GETs missing', 400);
    await poll(() => shows(['ຄ່າປັດຈຸບັນ · ອ່ານຢ່າງດຽວ', localeBranch.name]),
      'Phone B11 did not render actual branch settings', 400);
    await revealOnPhone('ເວລາຕັດຮອບວັນຂາຍ:', null, 1);

    await tapOnPhone(laoDraft.section, -1);
    await poll(async () => await shows([localeDraftPreview]) &&
      await hasControl(laoDraft.field, 'textbox'), 'Phone Catalog did not restore the local B04 draft', 400);
    await swipePhone(1, 560);
    await revealOnPhone(localeDraftPreview, null, 1);
    assert.deepEqual(await api(localeFirstPath, 200), localeFirst);
    assert.deepEqual(await api(localeSecondPath, 200), localeSecond);
    assert.deepEqual(await api(branchPath, 200), localeBranch);
    assert.deepEqual(await api('/v1/settings', 200), localeSettings);
    assert(!events.slice(phoneStart).some(event => ['POST','PATCH','PUT','DELETE'].includes(event.method)),
      'Phone menu, draft and branch settings navigation made a mutation request');
    await captureOwnerWebDiagnostic();
    console.log('PASS compiled 390×844 phone-sized Back Office touch scrolling, Branch settings and retained Catalog draft, unchanged records/no UI writes');
    await cdp('Emulation.setTouchEmulationEnabled', {enabled:false});
    await cdp('Emulation.clearDeviceMetricsOverride');

    serveOwnerWeb = false;
  }

  await visit(siblingOrigin);
  await evaluate(`fetch(${JSON.stringify(`${origin}/v1/auth/logout`)}, {
    method: 'POST', credentials: 'include'
  }).then(() => true, () => false)`);
  const crossOrigin = events.find(event => event.path === '/v1/auth/logout' && event.origin === siblingOrigin);
  assert(crossOrigin?.hasCookie, 'Same-site sibling origin sent the Owner cookie');
  assert.equal(crossOrigin?.status, 401, 'Server denied same-site cross-origin logout');
  await visit(origin);
  await api('/v1/me', 200);
  await api('/v1/auth/logout', 200, {});
  assert.equal((await cdp('Network.getCookies', { urls: [origin] })).cookies.length, 0);
  await api('/v1/me', 401);
  console.log('PASS in-browser same-site cross-origin denial and same-origin logout');

  clientAddress = '198.51.100.32';
  assert.equal((await api('/v1/auth/login', 200, { email, password })).status, 'mfa_required');
} finally {
  if (serveOwnerWeb) await captureOwnerWebDiagnostic();
  socket?.close();
  if (browser.exitCode === null) browser.kill();
  proxy.closeAllConnections();
  sibling.closeAllConnections();
  proxy.close();
  sibling.close();
  await Promise.race([stopped, delay(1_000)]);
}
