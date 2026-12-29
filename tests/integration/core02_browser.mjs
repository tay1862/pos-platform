import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { createHash, X509Certificate } from 'node:crypto';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';
import { readFile as read } from 'node:fs/promises';
import { request } from 'node:http';
import { createServer } from 'node:https';
import { join } from 'node:path';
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

function fixturePage(response) {
  response.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
  response.end('<!doctype html><title>CORE-02 synthetic browser test</title>');
}

const proxy = createServer(tls, (incoming, outgoing) => {
  if (!incoming.url.startsWith('/v1/')) {
    fixturePage(outgoing);
    return;
  }
  const headers = { ...incoming.headers, 'x-pos-client-ip': clientAddress };
  const backend = request({ host: '127.0.0.1', port: apiPort, path: incoming.url,
    method: incoming.method, headers }, response => {
    events.push({ path: incoming.url, origin: incoming.headers.origin, status: response.statusCode,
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

async function poll(check, message) {
  for (let attempt = 0; attempt < 120; attempt++) {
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

async function api(path, expected, payload) {
  const options = payload === undefined ? {} : {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload),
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
  assert.equal((await api('/v1/auth/logout', 200, {})).status, 'logged_out');
  assert.equal((await cdp('Network.getCookies', { urls: [origin] })).cookies.length, 0);
  console.log('PASS in-browser cross-origin denial, same-origin logout and cookie-free retry');

  clientAddress = '198.51.100.32';
  assert.equal((await api('/v1/auth/login', 200, { email, password })).status, 'mfa_required');
} finally {
  socket?.close();
  if (browser.exitCode === null) browser.kill();
  proxy.closeAllConnections();
  sibling.closeAllConnections();
  proxy.close();
  sibling.close();
  await Promise.race([stopped, delay(1_000)]);
}
