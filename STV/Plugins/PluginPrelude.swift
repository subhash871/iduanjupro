/// Trusted prelude evaluated in every plugin context before the plugin itself. It captures the single native
/// entry point `__host`, builds the frozen `host` API and then deletes `__host` from the global object.
enum PluginPrelude {
    static let source = #"""
(function (h) {
  'use strict';
  const call = (n, a) => { const r = h(n, JSON.stringify(a === undefined ? null : a)); return r === undefined ? undefined : JSON.parse(r); };
  const deepFreeze = (o) => { for (const k of Object.getOwnPropertyNames(o)) { const v = o[k]; if (v && typeof v === 'object' && !Object.isFrozen(v)) deepFreeze(v); } return Object.freeze(o); };
  const node = (id) => Object.freeze({
    text: () => call('html.text', { id }),
    html: () => call('html.html', { id }),
    outerHtml: () => call('html.outer', { id }),
    attr: (k) => call('html.attr', { id, k: String(k) }),
    select: (q) => call('html.select', { id, q: String(q) }).map(node),
    selectFirst: (q) => { const r = call('html.select', { id, q: String(q), first: true }); return r.length ? node(r[0]) : null; }
  });
  const opt = (o, extra) => Object.assign({}, o || {}, extra);
  const host = {
    version: call('host.version'),
    has: (cap) => call('host.has', { cap: String(cap) }),
    http: {
      request: async (o) => call('http.request', o || {}),
      get: async (url, o) => call('http.request', opt(o, { url: String(url) })),
      post: async (url, body, o) => call('http.request', opt(o, { url: String(url), method: 'POST', body: body })),
      allowed: (url) => call('http.allowed', { url: String(url) })
    },
    cookie: {
      get: (url, name) => call('cookie.get', { url: String(url), name: name == null ? '' : String(name) }),
      set: (url, name, value) => { call('cookie.set', { url: String(url), name: String(name), value: value == null ? '' : String(value) }); }
    },
    html: { parse: (text, baseUrl) => node(call('html.parse', { text: text == null ? '' : String(text), base: baseUrl ? String(baseUrl) : '' })) },
    url: {
      resolve: (base, rel) => call('url.resolve', { base: String(base), rel: String(rel) }),
      encodeForm: (obj) => Object.keys(obj || {}).map(k => encodeURIComponent(k) + '=' + encodeURIComponent(obj[k] == null ? '' : String(obj[k]))).join('&')
    },
    crypto: {
      md5: (s, o) => call('crypto.hash', opt(o, { alg: 'md5', data: String(s) })),
      sha1: (s, o) => call('crypto.hash', opt(o, { alg: 'sha1', data: String(s) })),
      sha256: (s, o) => call('crypto.hash', opt(o, { alg: 'sha256', data: String(s) })),
      sha512: (s, o) => call('crypto.hash', opt(o, { alg: 'sha512', data: String(s) })),
      hmac: (alg, key, data, o) => call('crypto.hmac', opt(o, { alg: String(alg), key: String(key), data: String(data) })),
      aes: (o) => call('crypto.aes', o || {}),
      rsa: (o) => call('crypto.rsa', o || {}),
      randomHex: (n) => call('crypto.random', { n: n | 0 })
    },
    codec: {
      base64Encode: (s, o) => call('codec.convert', opt(o, { data: String(s), from: (o && o.from) || 'utf8', to: 'base64' })),
      base64Decode: (s, o) => call('codec.convert', opt(o, { data: String(s), from: 'base64', to: (o && o.to) || 'utf8' })),
      hexEncode: (s, o) => call('codec.convert', opt(o, { data: String(s), from: (o && o.from) || 'utf8', to: 'hex' })),
      convert: (s, from, to) => call('codec.convert', { data: String(s), from: String(from), to: String(to) }),
      gunzip: (b64) => call('codec.gunzip', { data: String(b64) }),
      unpackPacker: (js) => call('codec.unpack', { js: String(js) })
    },
    m3u8: { parse: (text, baseUrl) => call('m3u8.parse', { text: String(text), base: baseUrl ? String(baseUrl) : '' }) },
    storage: {
      get: (k) => call('storage.get', { k: String(k) }),
      set: (k, v) => { call('storage.set', { k: String(k), v: v === undefined ? null : v }); },
      remove: (k) => { call('storage.remove', { k: String(k) }); }
    },
    settings: call('settings.all') || {},
    error: (code, message) => { const e = new Error(String(message == null ? code : message)); e.code = String(code); return e; },
    log: (...a) => { call('log', { m: a.map(x => typeof x === 'string' ? x : JSON.stringify(x)).join(' ') }); }
  };
  deepFreeze(host);
  Object.defineProperty(globalThis, 'host', { value: host, enumerable: false, writable: false, configurable: false });
  const con = Object.freeze({ log: host.log, info: host.log, warn: host.log, error: host.log });
  Object.defineProperty(globalThis, 'console', { value: con, enumerable: false, writable: false, configurable: false });
})(globalThis.__host);
delete globalThis.__host;
"""#
}
