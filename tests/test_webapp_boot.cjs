// Run with node --test tests/test_webapp_boot.cjs (no npm dependencies).
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const vm = require('node:vm');
const app = readFileSync('app/webapp/static/app.js', 'utf8');

function boot({initData = '', hash = '', htmxAvailable = true, sdk = true} = {}) {
  function element() {
    return {children: [], textContent: '', appendChild(child) {this.children.push(child);},
      replaceChildren() {this.children = [];}, setAttribute() {}, addEventListener() {}};
  }
  const view = element();
  const listeners = {};
  const requests = [];
  const timers = new Map();
  let sequence = 0;
  const htmx = {ajax(method, url, target) {
    const detail = {headers: {}};
    listeners['htmx:configRequest']({detail});
    requests.push({method, url, target, headers: detail.headers});
    return new Promise(() => {});
  }};
  const window = {location: {hash}, scrollTo() {}, htmx: htmxAvailable ? htmx : undefined,
    Telegram: sdk ? {WebApp: {initData, ready() {}, expand() {},
      BackButton: {onClick() {}, show() {}, hide() {}}}} : undefined};
  const document = {getElementById() {return view;}, createElement: element,
    body: {addEventListener(event, listener) {listeners[event] = listener;}},
    addEventListener() {}, querySelector() {return null;}};
  vm.runInNewContext(app, {window, document, htmx, URLSearchParams, console,
    setTimeout(callback) {timers.set(++sequence, callback); return sequence;},
    clearTimeout(id) {timers.delete(id);}});
  return {view, requests, listeners, timers, message: () => view.children[0]?.children[0]?.textContent};
}

test('a regular browser shows persistent Telegram launch instructions', () => {
  const state = boot();
  assert.match(state.message(), /Откройте приложение через кнопку/);
  assert.equal(state.requests.length, 0);
});

test('signed init data is forwarded to the original protected endpoint', () => {
  const state = boot({initData: 'signed-test-data'});
  assert.equal(state.requests[0].url, '/app/home');
  assert.equal(state.requests[0].headers['X-Telegram-Init-Data'], 'signed-test-data');
  state.listeners['htmx:afterSwap']({detail: {target: {id: 'view'}}});
  assert.equal(state.timers.size, 0);
});

test('the signed fragment is retained when the SDK is unavailable', () => {
  const raw = 'user=%7B%7D&auth_date=1&hash=abc';
  const state = boot({sdk: false, hash: '#tgWebAppData=' + encodeURIComponent(raw)});
  assert.equal(state.requests[0].headers['X-Telegram-Init-Data'], raw);
});

test('401 stops the loader and displays a persistent error', () => {
  const state = boot({initData: 'invalid'});
  state.listeners['htmx:responseError']({detail: {xhr: {responseText: '{"detail":"Сессия устарела"}'}}});
  assert.equal(state.message(), 'Сессия устарела');
  assert.equal(state.timers.size, 0);
});

test('a stalled request times out visibly', () => {
  const state = boot({initData: 'signed-test-data'});
  [...state.timers.values()][0]();
  assert.match(state.message(), /Не удалось загрузить данные/);
});

test('missing htmx does not leave an endless loader', () => {
  const state = boot({initData: 'signed-test-data', htmxAvailable: false});
  assert.match(state.message(), /Не удалось загрузить интерфейс/);
  assert.equal(state.requests.length, 0);
});
