// Browser smoke test for the local demo only. Uses a fresh Chrome profile and
// deletes it on completion. No production credentials or remote state.
import {spawn} from 'node:child_process';
import {mkdtemp, rm, writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import assert from 'node:assert/strict';

const base = 'http://127.0.0.1:9292';
const profile = await mkdtemp(join(tmpdir(), 'works-platform-'));
const browser = spawn('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', [
  '--headless=new', '--no-proxy-server', '--disable-gpu', '--no-first-run',
  '--disable-background-networking', `--user-data-dir=${profile}`,
  '--remote-debugging-address=127.0.0.1', '--remote-debugging-port=9334', 'about:blank'
], {stdio: 'ignore'});
let socket;
let sequence = 0;
const pending = new Map();
const errors = [];
const failures = [];
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
const call = (method, params = {}) => new Promise((resolve, reject) => {
  const id = ++sequence;
  const timeout = setTimeout(() => { pending.delete(id); reject(new Error(`Timeout: ${method}`)); }, 15000);
  pending.set(id, {resolve, reject, timeout});
  socket.send(JSON.stringify({id, method, params}));
});
const evaluate = async expression => {
  const result = await call('Runtime.evaluate', {expression, returnByValue: true, awaitPromise: true});
  if (result.exceptionDetails) throw new Error(result.exceptionDetails.text);
  return result.result.value;
};
async function navigate(path) {
  await call('Page.navigate', {url: new URL(path, base).href});
  await delay(1200);
}
async function screenshot(name) {
  const result = await call('Page.captureScreenshot', {format: 'png', captureBeyondViewport: true});
  await writeFile(resolve('local-demo', name), Buffer.from(result.data, 'base64'));
}

try {
  for (let attempt = 0; attempt < 40; attempt++) {
    try {
      const response = await fetch(`${base}/works`);
      if (response.ok) break;
    } catch (_) {}
    if (attempt === 39) throw new Error('Website is not ready on 127.0.0.1:9292');
    await delay(250);
  }
  let pages;
  for (let attempt = 0; attempt < 50; attempt++) {
    try {
      pages = await (await fetch('http://127.0.0.1:9334/json')).json();
      if (pages.some(page => page.type === 'page')) break;
    } catch (_) {}
    await delay(200);
  }
  const page = pages.find(page => page.type === 'page');
  socket = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
  socket.onmessage = event => {
    const message = JSON.parse(event.data);
    if (message.id) {
      const request = pending.get(message.id);
      if (!request) return;
      clearTimeout(request.timeout);
      pending.delete(message.id);
      if (message.error) request.reject(new Error(message.error.message));
      else request.resolve(message.result);
    } else if (message.method === 'Runtime.exceptionThrown') {
      errors.push(message.params.exceptionDetails.text);
    } else if (message.method === 'Network.responseReceived' && message.params.response.status >= 400) {
      failures.push({url: message.params.response.url, status: message.params.response.status});
    }
  };
  await call('Page.enable');
  await call('Runtime.enable');
  await call('Network.enable');
  await call('Emulation.setDeviceMetricsOverride', {width: 1440, height: 1100, deviceScaleFactor: 1, mobile: false});

  await navigate('/works');
  assert.match(await evaluate('document.body.innerText'), /作品广场/);
  assert.equal(await evaluate('document.querySelectorAll(".works-card").length > 0'), true);
  await screenshot('platform-directory.png');

  await navigate('/signin');
  await evaluate(`(() => {
    document.querySelector('[name=username]').value = 'localdemo';
    document.querySelector('[name=password]').value = 'LocalDemo2026!';
    document.querySelector('form').requestSubmit();
  })()`);
  await delay(1500);
  await navigate('/my/works');
  assert.match(await evaluate('document.body.innerText'), /我的作品/);
  assert.equal(await evaluate('Boolean(document.querySelector(".works-user"))'), true);
  await screenshot('platform-mine.png');

  await navigate('/my/works/works-demo');
  assert.match(await evaluate('document.body.innerText'), /草稿文件/);
  assert.match(await evaluate('document.body.innerText'), /版本发布/);
  await screenshot('platform-manage.png');

  await navigate('/preview/works-demo/');
  assert.match(await evaluate('document.body.innerText'), /有一个自己的网址/);
  assert.equal(await evaluate('getComputedStyle(document.body).margin'), '0px');

  await navigate('/works/works-demo');
  assert.match(await evaluate('document.body.innerText'), /已发布作品/);
  await screenshot('platform-detail.png');

  // Exercise real browser forms with a new, local-only fixture. It is left
  // unpublished at the end so no test content appears in the public directory.
  const slug = `ui-check-${Date.now().toString(36)}`;
  await navigate('/my/works/new');
  await evaluate(`(() => {
    document.querySelector('[name=title]').value = '浏览器闭环验证';
    document.querySelector('[name=slug]').value = ${JSON.stringify(slug)};
    document.querySelector('form[action="/my/works"]').requestSubmit();
  })()`);
  await delay(1000);
  assert.equal(await evaluate('location.pathname'), `/my/works/${slug}`);
  await evaluate(`(() => {
    const folder = document.querySelector('[data-folder-upload]');
    const transfer = new DataTransfer();
    const files = [
      new File(['<!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="assets/test.css"></head><body><h1>browser version one</h1></body></html>'], 'index.html', {type:'text/html'}),
      new File(['body { margin: 0; color: rgb(20, 100, 80); }'], 'test.css', {type:'text/css'})
    ];
    Object.defineProperty(files[0], 'webkitRelativePath', {value:'fixture/index.html'});
    Object.defineProperty(files[1], 'webkitRelativePath', {value:'fixture/assets/test.css'});
    files.forEach(file => transfer.items.add(file));
    folder.files = transfer.files;
    folder.dispatchEvent(new Event('change', {bubbles:true}));
    document.querySelector('[data-work-upload]').requestSubmit();
  })()`);
  await delay(1500);
  assert.match(await evaluate('document.body.innerText'), /assets\/test.css/);
  await navigate(`/preview/${slug}/`);
  assert.match(await evaluate('document.body.innerText'), /browser version one/);
  assert.equal(await evaluate('getComputedStyle(document.body).margin'), '0px');

  await navigate(`/my/works/${slug}`);
  await evaluate(`document.querySelector('form[action$="/publish"]').requestSubmit()`);
  await delay(1000);
  await navigate(`/w/${slug}/`);
  assert.match(await evaluate('document.body.innerText'), /browser version one/);
  assert.equal(await evaluate('getComputedStyle(document.body).margin'), '0px');
  await navigate(`/my/works/${slug}/file?path=index.html`);
  await evaluate(`(() => {
    document.querySelector('[name=content]').value = '<html><body>browser version two draft</body></html>';
    document.querySelector('form[action$="/file"]').requestSubmit();
  })()`);
  await delay(1000);
  await navigate(`/w/${slug}/`);
  assert.match(await evaluate('document.body.innerText'), /browser version one/);
  assert.doesNotMatch(await evaluate('document.body.innerText'), /version two/);
  await navigate(`/my/works/${slug}`);
  await evaluate(`document.querySelector('form[action$="/publish"]').requestSubmit()`);
  await delay(1000);
  await navigate(`/w/${slug}/`);
  assert.match(await evaluate('document.body.innerText'), /browser version two draft/);
  await navigate(`/my/works/${slug}`);
  await evaluate(`(() => {
    window.confirm = () => true;
    document.querySelector('form[action$="/rollback"]').requestSubmit();
  })()`);
  await delay(1000);
  await navigate(`/w/${slug}/`);
  assert.match(await evaluate('document.body.innerText'), /browser version one/);
  await navigate(`/my/works/${slug}`);
  await evaluate(`(() => {
    window.confirm = () => true;
    document.querySelector('form[action$="/unpublish"]').requestSubmit();
  })()`);
  await delay(1000);
  const unpublished = await fetch(`${base}/w/${slug}/`);
  assert.equal(unpublished.status, 404);

  await call('Emulation.setDeviceMetricsOverride', {width: 390, height: 844, deviceScaleFactor: 1, mobile: true});
  await navigate('/works');
  assert.equal(await evaluate('document.documentElement.scrollWidth <= window.innerWidth'), true);
  await screenshot('platform-mobile.png');

  assert.deepEqual(errors, []);
  const localFailures = failures.filter(failure => failure.url.startsWith(base) && !failure.url.endsWith('/favicon.ico'));
  assert.deepEqual(localFailures, []);
  console.log(JSON.stringify({result: 'passed', checks: [
    'directory render', 'demo login', 'my works', 'management forms',
    'draft preview and stylesheet', 'published details', 'responsive layout',
    'no JavaScript exceptions', 'no failed local assets', 'browser draft creation',
    'folder upload with nested CSS', 'private preview assets', 'private published assets',
    'draft edit preserves publication', 'new version publication', 'rollback',
    'unpublish returns 404'
  ]}, null, 2));
} catch (error) {
  console.error(JSON.stringify({browserErrors: errors, failedRequests: failures}, null, 2));
  throw error;
} finally {
  socket?.close();
  browser.kill('SIGTERM');
  await Promise.race([new Promise(resolve => browser.once('exit', resolve)), delay(5000)]);
  if (browser.exitCode === null) browser.kill('SIGKILL');
  await rm(profile, {recursive: true, force: true});
}
