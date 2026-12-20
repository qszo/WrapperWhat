import WebKit

/// All injected JavaScript lives here so it is easy to tune without touching app logic.
enum Scripts {

    static var userScripts: [WKUserScript] {
        [
            WKUserScript(source: polyfills, injectionTime: .atDocumentStart, forMainFrameOnly: false),
            WKUserScript(source: viewport, injectionTime: .atDocumentStart, forMainFrameOnly: true),
            WKUserScript(source: mobileLayout, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        ]
    }

    // MARK: - 1. Polyfills (documentStart)

    static let polyfills = #"""
(function () {
  'use strict';
  if (window.__waPolyfilled) return;
  window.__waPolyfilled = true;

  function def(obj, name, value) {
    if (obj && !(name in obj)) {
      try {
        Object.defineProperty(obj, name, { value: value, writable: true, configurable: true, enumerable: false });
      } catch (e) {}
    }
  }
  function rel(len, i) { i = Math.trunc(i) || 0; return i < 0 ? len + i : i; }

  // ---- globalThis / queueMicrotask / requestIdleCallback ----
  if (typeof globalThis === 'undefined') { try { window.globalThis = window; } catch (e) {} }
  def(window, 'queueMicrotask', function (cb) {
    Promise.resolve().then(cb).catch(function (e) { setTimeout(function () { throw e; }); });
  });
  def(window, 'requestIdleCallback', function (cb, opts) {
    var start = Date.now();
    return setTimeout(function () {
      cb({ didTimeout: false, timeRemaining: function () { return Math.max(0, 50 - (Date.now() - start)); } });
    }, 1);
  });
  def(window, 'cancelIdleCallback', function (id) { clearTimeout(id); });

  // ---- Array / String / TypedArray ----
  var atFn = function (i) { var n = this.length >>> 0; var k = rel(n, i); return (k < 0 || k >= n) ? undefined : this[k]; };
  def(Array.prototype, 'at', atFn);
  def(String.prototype, 'at', function (i) { var s = String(this); var k = rel(s.length, i); return (k < 0 || k >= s.length) ? undefined : s.charAt(k); });
  try { def(Object.getPrototypeOf(Int8Array.prototype), 'at', atFn); } catch (e) {}

  def(Array.prototype, 'findLast', function (fn, thisArg) {
    for (var i = this.length - 1; i >= 0; i--) { if (fn.call(thisArg, this[i], i, this)) return this[i]; }
    return undefined;
  });
  def(Array.prototype, 'findLastIndex', function (fn, thisArg) {
    for (var i = this.length - 1; i >= 0; i--) { if (fn.call(thisArg, this[i], i, this)) return i; }
    return -1;
  });
  def(Array.prototype, 'toSorted', function (c) { return this.slice().sort(c); });
  def(Array.prototype, 'toReversed', function () { return this.slice().reverse(); });
  def(Array.prototype, 'toSpliced', function () { var a = this.slice(); Array.prototype.splice.apply(a, arguments); return a; });
  def(Array.prototype, 'with', function (i, v) {
    var n = this.length, k = rel(n, i);
    if (k < 0 || k >= n) throw new RangeError('Invalid index : ' + i);
    var a = this.slice(); a[k] = v; return a;
  });
  def(String.prototype, 'replaceAll', function (search, rep) {
    var s = String(this);
    if (search instanceof RegExp) {
      if (!search.global) throw new TypeError('replaceAll must be called with a global RegExp');
      return s.replace(search, rep);
    }
    var escaped = String(search).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    return s.replace(new RegExp(escaped, 'g'), rep);
  });

  // ---- Object ----
  def(Object, 'hasOwn', function (o, p) {
    if (o == null) throw new TypeError('Cannot convert undefined or null to object');
    return Object.prototype.hasOwnProperty.call(Object(o), p);
  });
  def(Object, 'groupBy', function (items, fn) {
    var out = Object.create(null), i = 0;
    for (var item of items) { var k = fn(item, i++); (out[k] || (out[k] = [])).push(item); }
    return out;
  });

  // ---- Promise helpers / AggregateError ----
  if (typeof AggregateError === 'undefined') {
    var AE = function AggregateError(errors, message) {
      var e = new Error(message);
      e.name = 'AggregateError';
      e.errors = Array.from(errors);
      Object.setPrototypeOf(e, AE.prototype);
      return e;
    };
    AE.prototype = Object.create(Error.prototype, { constructor: { value: AE, writable: true, configurable: true } });
    window.AggregateError = AE;
  }
  def(Promise, 'allSettled', function (list) {
    return Promise.all(Array.from(list).map(function (p) {
      return Promise.resolve(p).then(
        function (value) { return { status: 'fulfilled', value: value }; },
        function (reason) { return { status: 'rejected', reason: reason }; });
    }));
  });
  def(Promise, 'any', function (list) {
    return new Promise(function (resolve, reject) {
      var items = Array.from(list), errors = [], left = items.length;
      if (!left) return reject(new AggregateError([], 'All promises were rejected'));
      items.forEach(function (p, i) {
        Promise.resolve(p).then(resolve, function (e) {
          errors[i] = e;
          if (--left === 0) reject(new AggregateError(errors, 'All promises were rejected'));
        });
      });
    });
  });

  // ---- WeakRef / FinalizationRegistry (strong-ref fallbacks) ----
  if (typeof WeakRef === 'undefined') {
    window.WeakRef = function WeakRef(t) { this._t = t; };
    window.WeakRef.prototype.deref = function () { return this._t; };
  }
  if (typeof FinalizationRegistry === 'undefined') {
    window.FinalizationRegistry = function FinalizationRegistry() {};
    window.FinalizationRegistry.prototype.register = function () {};
    window.FinalizationRegistry.prototype.unregister = function () {};
  }

  // ---- AbortSignal.timeout ----
  if (typeof AbortController !== 'undefined' && typeof AbortSignal !== 'undefined' && !AbortSignal.timeout) {
    AbortSignal.timeout = function (ms) {
      var c = new AbortController();
      setTimeout(function () { c.abort(); }, ms);
      return c.signal;
    };
  }

  // ---- structuredClone (synchronous, no transfer list) ----
  def(window, 'structuredClone', function (value) {
    var seen = new Map();
    function fail(msg) {
      try { return new DOMException(msg, 'DataCloneError'); }
      catch (e) { var x = new Error(msg); x.name = 'DataCloneError'; return x; }
    }
    function clone(v) {
      var t = typeof v;
      if (v === null || (t !== 'object' && t !== 'function')) {
        if (t === 'symbol') throw fail('Symbol could not be cloned.');
        return v;
      }
      if (t === 'function') throw fail('Function could not be cloned.');
      if (seen.has(v)) return seen.get(v);
      var out;
      if (typeof Blob !== 'undefined' && v instanceof Blob) return v;
      if (v instanceof Date) { out = new Date(v.getTime()); seen.set(v, out); return out; }
      if (v instanceof RegExp) { out = new RegExp(v.source, v.flags); seen.set(v, out); return out; }
      if (v instanceof ArrayBuffer) { out = v.slice(0); seen.set(v, out); return out; }
      if (ArrayBuffer.isView(v)) {
        var buf = clone(v.buffer);
        out = (typeof DataView !== 'undefined' && v instanceof DataView)
          ? new DataView(buf, v.byteOffset, v.byteLength)
          : new v.constructor(buf, v.byteOffset, v.length);
        seen.set(v, out); return out;
      }
      if (v instanceof Map) { out = new Map(); seen.set(v, out); v.forEach(function (val, k) { out.set(clone(k), clone(val)); }); return out; }
      if (v instanceof Set) { out = new Set(); seen.set(v, out); v.forEach(function (val) { out.add(clone(val)); }); return out; }
      if (v instanceof Error) {
        var Ctor = (typeof window[v.name] === 'function') ? window[v.name] : Error;
        out = new Ctor(v.message); try { out.stack = v.stack; } catch (e) {}
        seen.set(v, out); return out;
      }
      if (v instanceof Boolean || v instanceof Number || v instanceof String) { out = Object(v.valueOf()); seen.set(v, out); return out; }
      if (Array.isArray(v)) {
        out = new Array(v.length); seen.set(v, out);
        for (var i = 0; i < v.length; i++) { if (i in v) out[i] = clone(v[i]); }
        return out;
      }
      out = {}; seen.set(v, out);
      Object.keys(v).forEach(function (k) { out[k] = clone(v[k]); });
      return out;
    }
    return clone(value);
  });

  // ---- Notification stub (WKWebView has no Notification API; sites often read Notification.permission) ----
  if (typeof window.Notification === 'undefined') {
    var N = function Notification(title) { this.title = title; this.close = function () {}; };
    N.permission = 'denied';
    N.maxActions = 0;
    N.requestPermission = function (cb) { if (typeof cb === 'function') cb('denied'); return Promise.resolve('denied'); };
    window.Notification = N;
  }

  // ---- WebRTC / media fallbacks ----
  if (!window.RTCPeerConnection && window.webkitRTCPeerConnection) window.RTCPeerConnection = window.webkitRTCPeerConnection;
  if (!window.RTCSessionDescription && window.webkitRTCSessionDescription) window.RTCSessionDescription = window.webkitRTCSessionDescription;
  if (!window.RTCIceCandidate && window.webkitRTCIceCandidate) window.RTCIceCandidate = window.webkitRTCIceCandidate;

  (function () {
    var nav = navigator;
    var legacy = nav.getUserMedia || nav.webkitGetUserMedia || nav.mozGetUserMedia || nav.msGetUserMedia;
    function unsupported() {
      try { return new DOMException('getUserMedia is not supported', 'NotSupportedError'); }
      catch (e) { var x = new Error('getUserMedia is not supported'); x.name = 'NotSupportedError'; return x; }
    }
    if (!nav.mediaDevices) {
      try { Object.defineProperty(nav, 'mediaDevices', { value: {}, configurable: true }); } catch (e) { return; }
    }
    var md = nav.mediaDevices;
    if (!md.getUserMedia) {
      md.getUserMedia = function (constraints) {
        if (!legacy) return Promise.reject(unsupported());
        return new Promise(function (resolve, reject) { legacy.call(nav, constraints, resolve, reject); });
      };
    }
    if (!md.enumerateDevices) md.enumerateDevices = function () { return Promise.resolve([]); };
    if (!md.getSupportedConstraints) md.getSupportedConstraints = function () { return {}; };
    if (!md.addEventListener) {
      md.addEventListener = function () {};
      md.removeEventListener = function () {};
      md.dispatchEvent = function () { return true; };
    }
  })();
})();
"""#

    // MARK: - 2. Viewport (documentStart)

    /// Forces a device-width viewport so WhatsApp's CSS sees ~375px and uses its narrow layout rules.
    static let viewport = #"""
(function () {
  var CONTENT = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
  function apply() {
    var head = document.head || document.documentElement;
    if (!head) return;
    var m = document.querySelector('meta[name="viewport"]');
    if (!m) { m = document.createElement('meta'); m.setAttribute('name', 'viewport'); head.appendChild(m); }
    if (m.getAttribute('content') !== CONTENT) m.setAttribute('content', CONTENT);
  }
  apply();
  var obs = new MutationObserver(apply);
  obs.observe(document.documentElement, { childList: true, subtree: true });
  document.addEventListener('DOMContentLoaded', apply);
  window.addEventListener('load', function () { apply(); setTimeout(function () { obs.disconnect(); }, 8000); });
})();
"""#

    // MARK: - 3. Mobile layout (documentEnd)

    /// CSS + a small layout controller that turns WhatsApp Web's two-pane desktop UI
    /// into a single-pane phone UI (chat list <-> conversation) with a back button.
    /// WhatsApp's class names are obfuscated and change, so this relies only on stable hooks
    /// (#app, #side, #main, header, role attributes). Tune the selectors here if a WhatsApp update breaks them.
    static let mobileLayout = #"""
(function () {
  if (window.__waMobileInstalled) return;
  window.__waMobileInstalled = true;

  var css = `
    html, body {
      width: 100% !important; height: 100% !important; max-width: 100vw !important;
      margin: 0 !important; overflow: hidden !important; overscroll-behavior: none;
      -webkit-text-size-adjust: 100%; -webkit-tap-highlight-color: transparent;
      touch-action: manipulation;
    }
    #app {
      width: 100% !important; height: 100% !important; box-sizing: border-box;
      padding-top: env(safe-area-inset-top);
      padding-bottom: env(safe-area-inset-bottom);
      padding-left: env(safe-area-inset-left);
      padding-right: env(safe-area-inset-right);
    }
    #app > div {
      position: relative !important; top: 0 !important; left: 0 !important;
      width: 100% !important; max-width: 100% !important; height: 100% !important;
      margin: 0 !important; min-width: 0 !important;
    }
    .wa-chain { max-width: 100% !important; min-width: 0 !important; }
    .wa-hide  { display: none !important; }
    .wa-full  { flex: 1 1 100% !important; width: 100% !important; max-width: 100% !important; min-width: 0 !important; }

    /* Prevent iOS focus-zoom, make controls touch friendly */
    input, textarea, [contenteditable="true"] { font-size: 16px !important; }
    button, [role="button"] { touch-action: manipulation; }
    header [role="button"], footer [role="button"], header button, footer button {
      min-width: 44px; min-height: 44px;
      display: inline-flex; align-items: center; justify-content: center;
    }

    /* Back button (only while a chat is open) */
    #wa-back {
      display: none; position: fixed; z-index: 2147483000;
      top: calc(env(safe-area-inset-top) + 10px); left: calc(env(safe-area-inset-left) + 6px);
      width: 40px; height: 40px; border-radius: 20px;
      align-items: center; justify-content: center;
      background: rgba(120, 130, 135, 0.28); color: #8696a0;
      -webkit-backdrop-filter: blur(6px); backdrop-filter: blur(6px);
    }
    body.wa-chat-open #wa-back { display: flex; }
    body.wa-chat-open #main header { padding-left: 54px !important; }
  `;

  var style = document.createElement('style');
  style.id = 'wa-mobile-style';
  style.textContent = css;
  (document.head || document.documentElement).appendChild(style);

  // Back button
  var back = document.createElement('div');
  back.id = 'wa-back';
  back.setAttribute('role', 'button');
  back.setAttribute('aria-label', 'Back');
  back.innerHTML = '<svg viewBox="0 0 24 24" width="26" height="26"><path fill="currentColor" d="M15.41 7.41 14 6l-6 6 6 6 1.41-1.41L10.83 12z"/></svg>';
  back.addEventListener('click', function (e) { e.preventDefault(); e.stopPropagation(); window.__waBack(); }, true);
  document.body.appendChild(back);

  // Closing a chat in WhatsApp Web = Escape key.
  window.__waBack = function () {
    if (!document.body.classList.contains('wa-chat-open')) return false;
    var target = document.activeElement || document.body;
    ['keydown', 'keyup'].forEach(function (type) {
      var ev = new KeyboardEvent(type, { key: 'Escape', code: 'Escape', bubbles: true, cancelable: true });
      try {
        Object.defineProperty(ev, 'keyCode', { get: function () { return 27; } });
        Object.defineProperty(ev, 'which', { get: function () { return 27; } });
      } catch (e) {}
      target.dispatchEvent(ev);
    });
    return true;
  };

  // ---- Single-pane controller ----
  var last = { open: null, side: null };

  function rowParent(el) {
    var app = document.getElementById('app');
    var n = el;
    while (n && n.parentElement && n.parentElement !== app) {
      var p = n.parentElement, cs = getComputedStyle(p);
      if (cs.display.indexOf('flex') > -1 && cs.flexDirection.indexOf('row') === 0 && p.children.length > 1) {
        return { container: p, child: n };
      }
      n = p;
    }
    return null;
  }

  function layout(force) {
    var side = document.getElementById('side');
    var main = document.getElementById('main');
    var open = !!main;
    document.body.classList.toggle('wa-chat-open', open);
    if (!side) return;
    if (!force && last.open === open && last.side === side) return;
    last.open = open; last.side = side;

    var r = rowParent(side);
    if (!r) return;
    var cont = r.container, sideW = r.child, mainW = null;
    if (main) { var n = main; while (n && n.parentElement !== cont) n = n.parentElement; mainW = n; }

    // Never let ancestors force a desktop width
    for (var a = cont; a && a.id !== 'app'; a = a.parentElement) a.classList.add('wa-chain');

    Array.prototype.forEach.call(cont.children, function (c) {
      if (c.dataset.waW === undefined && !c.classList.contains('wa-hide')) {
        var w = Math.round(c.getBoundingClientRect().width);
        if (w > 0) c.dataset.waW = String(w);
      }
      var rail = c !== sideW && c !== mainW && c.dataset.waW && +c.dataset.waW <= 96; // narrow nav rail
      var visible = open ? (c === mainW) : (c === sideW || rail);
      c.classList.toggle('wa-hide', !visible);
      c.classList.toggle('wa-full', c === (open ? mainW : sideW));
    });
  }

  var scheduled = false;
  function schedule() {
    if (scheduled) return;
    scheduled = true;
    requestAnimationFrame(function () { scheduled = false; try { layout(false); } catch (e) {} });
  }

  new MutationObserver(schedule).observe(document.body, { childList: true, subtree: true });
  window.addEventListener('resize', function () { try { layout(true); } catch (e) {} });
  window.addEventListener('orientationchange', function () { setTimeout(function () { try { layout(true); } catch (e) {} }, 300); });
  window.__waLayout = layout;
  schedule();
})();
"""#
}
