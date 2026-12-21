// LNReader v3 / Tadami CommonJS plugin runtime for VyseTV (loaded after vega_runtime.js).
(function () {
  if (globalThis.__novelRuntimeLoaded) return;
  globalThis.__novelRuntimeLoaded = true;

  // Built-ins the plugins expect from the engines LNReader runs them on (Hermes, a browser) that
  // this engine lacks or reads more strictly. Each is added only where it is missing.
  function __define(obj, name, fn) {
    if (obj && typeof obj[name] === 'undefined') {
      Object.defineProperty(obj, name, { value: fn, writable: true, configurable: true, enumerable: false });
    }
  }
  function __relIndex(len, i) {
    i = Math.trunc(Number(i)) || 0;
    return i < 0 ? len + i : i;
  }
  __define(Array.prototype, 'at', function (i) { var k = __relIndex(this.length, i); return k < 0 || k >= this.length ? undefined : this[k]; });
  __define(String.prototype, 'at', function (i) { var s = String(this); var k = __relIndex(s.length, i); return k < 0 || k >= s.length ? undefined : s.charAt(k); });
  __define(Array.prototype, 'findLast', function (f, t) { for (var i = this.length - 1; i >= 0; i--) if (f.call(t, this[i], i, this)) return this[i]; return undefined; });
  __define(Array.prototype, 'findLastIndex', function (f, t) { for (var i = this.length - 1; i >= 0; i--) if (f.call(t, this[i], i, this)) return i; return -1; });
  __define(Array.prototype, 'toSorted', function (f) { return Array.prototype.slice.call(this).sort(f); });
  __define(Array.prototype, 'toReversed', function () { return Array.prototype.slice.call(this).reverse(); });
  __define(Array.prototype, 'toSpliced', function () { var c = Array.prototype.slice.call(this); Array.prototype.splice.apply(c, arguments); return c; });
  __define(Array.prototype, 'with', function (i, v) {
    var k = __relIndex(this.length, i);
    if (k < 0 || k >= this.length) throw new RangeError('Invalid index');
    var c = Array.prototype.slice.call(this); c[k] = v; return c;
  });
  __define(Object, 'hasOwn', function (o, k) { return Object.prototype.hasOwnProperty.call(o, k); });
  __define(Object, 'groupBy', function (items, f) {
    var out = Object.create(null), i = 0;
    for (var x of items) { var k = f(x, i++); (out[k] || (out[k] = [])).push(x); }
    return out;
  });
  __define(globalThis, 'structuredClone', function (v) { return v === undefined ? undefined : JSON.parse(JSON.stringify(v)); });
  __define(globalThis, 'Intl', {
    DateTimeFormat: function (locale, options) {
      return {
        format: function (d) { return new Date(d === undefined ? Date.now() : d).toLocaleDateString(locale, options); },
        resolvedOptions: function () { return { locale: 'en-US', timeZone: 'UTC', calendar: 'gregory', numberingSystem: 'latn' }; }
      };
    },
    NumberFormat: function () {
      return { format: function (n) { return Number(n).toLocaleString(); }, resolvedOptions: function () { return { locale: 'en-US' }; } };
    }
  });

  // Dates as a browser reads them. This engine only takes ISO and RFC dates, so "2016-12-07
  // 04:09:33", "December 7, 2016" or "12/07/2016" came out as an invalid date; plugins write
  // chapter dates like these. A date the engine reads itself is left exactly as it reads it.
  var __NativeDate = Date;
  var __monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  var __dayNames = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
  var __monthIndex = { jan: 0, feb: 1, mar: 2, apr: 3, may: 4, jun: 5, jul: 6, aug: 7, sep: 8, sept: 8, oct: 9, nov: 10, dec: 11 };
  function __pad(n, w) { n = String(Math.abs(n)); while (n.length < (w || 2)) n = '0' + n; return n; }
  function __hour12(h, ap) {
    if (!ap) return h;
    ap = ap.charAt(0).toLowerCase();
    if (ap === 'p' && h < 12) return h + 12;
    if (ap === 'a' && h === 12) return 0;
    return h;
  }
  function __lenientDateMs(raw) {
    var s = String(raw).trim(), m;
    m = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[ T]+(\d{1,2}):(\d{2})(?::(\d{2})(?:[.,](\d+))?)?)?\s*(Z|UTC|GMT|[+-]\d{2}:?\d{2})?$/i.exec(s);
    if (m) {
      var zone = m[8] ? m[8].toUpperCase() : '';
      zone = zone === 'UTC' || zone === 'GMT' ? 'Z' : (zone && zone !== 'Z' && zone.indexOf(':') < 0 ? zone.slice(0, 3) + ':' + zone.slice(3) : zone);
      return __NativeDate.parse(m[1] + '-' + __pad(m[2]) + '-' + __pad(m[3]) + 'T' + __pad(m[4] || 0) + ':' + (m[5] || '00') + ':' +
        (m[6] || '00') + (m[7] ? '.' + (m[7] + '00').slice(0, 3) : '') + zone);
    }
    m = /^(\d{4})[\/.](\d{1,2})[\/.](\d{1,2})(?:[ T,]+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([ap]\.?m\.?)?)?$/i.exec(s);
    if (m) return new __NativeDate(+m[1], m[2] - 1, +m[3], __hour12(+(m[4] || 0), m[7]), +(m[5] || 0), +(m[6] || 0)).getTime();
    // month first, as a browser reads 12/07/2016
    m = /^(\d{1,2})[\/.-](\d{1,2})[\/.-](\d{4})(?:[ T,]+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([ap]\.?m\.?)?)?$/i.exec(s);
    if (m) return new __NativeDate(+m[3], m[1] - 1, +m[2], __hour12(+(m[4] || 0), m[7]), +(m[5] || 0), +(m[6] || 0)).getTime();
    var words = s.toLowerCase().replace(/(\d)(st|nd|rd|th)\b/g, '$1').replace(/\bat\b/g, ' ').replace(/,/g, ' ');
    var mon = /\b(jan|feb|mar|apr|may|jun|jul|aug|sept|sep|oct|nov|dec)[a-z]*\.?/.exec(words);
    if (!mon) return NaN;
    var rest = words.slice(0, mon.index) + ' ' + words.slice(mon.index + mon[0].length);
    var hh = 0, mi = 0, se = 0;
    var time = /(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([ap]\.?m\.?)?/.exec(rest);
    if (time) {
      hh = __hour12(+time[1], time[4]); mi = +time[2]; se = +(time[3] || 0);
      rest = rest.replace(time[0], ' ');
    }
    var yr = /\b(\d{4})\b/.exec(rest);
    if (!yr) return NaN;
    rest = rest.replace(yr[0], ' ');
    var dy = /\b(\d{1,2})\b/.exec(rest);
    return new __NativeDate(+yr[1], __monthIndex[mon[1]], dy ? +dy[1] : 1, hh, mi, se).getTime();
  }
  if (!__NativeDate.__vyseLenient) {
    var __LenientDate = function Date() {
      if (new.target === undefined) return __NativeDate();
      var args = Array.prototype.slice.call(arguments);
      if (args.length === 1 && typeof args[0] === 'string' && isNaN(__NativeDate.parse(args[0]))) {
        var ms = __lenientDateMs(args[0]);
        if (!isNaN(ms)) args = [ms];
      }
      return Reflect.construct(__NativeDate, args, new.target);
    };
    __LenientDate.prototype = __NativeDate.prototype;
    __LenientDate.now = __NativeDate.now;
    __LenientDate.UTC = __NativeDate.UTC;
    __LenientDate.parse = function (s) {
      var v = __NativeDate.parse(s);
      return isNaN(v) && typeof s === 'string' ? __lenientDateMs(s) : v;
    };
    __LenientDate.__vyseLenient = true;
    globalThis.Date = __LenientDate;
  }

  // toLocaleDateString / toLocaleString with options, in English (this engine ignores them).
  var __nativeLocaleDate = __NativeDate.prototype.toLocaleDateString;
  __NativeDate.prototype.toLocaleDateString = function (locale, o) {
    if (isNaN(this.getTime())) return 'Invalid Date';
    if (!o || typeof o !== 'object') return (this.getMonth() + 1) + '/' + this.getDate() + '/' + this.getFullYear();
    var utc = o.timeZone === 'UTC';
    var Y = utc ? this.getUTCFullYear() : this.getFullYear(), M = utc ? this.getUTCMonth() : this.getMonth();
    var D = utc ? this.getUTCDate() : this.getDate(), W = utc ? this.getUTCDay() : this.getDay();
    var month = o.month === 'long' ? __monthNames[M] : o.month === 'short' ? __monthNames[M].slice(0, 3)
      : o.month === '2-digit' ? __pad(M + 1) : o.month === 'numeric' ? String(M + 1) : '';
    var day = o.day === '2-digit' ? __pad(D) : o.day ? String(D) : '';
    var year = o.year === '2-digit' ? String(Y).slice(-2) : o.year ? String(Y) : '';
    var weekday = o.weekday === 'long' ? __dayNames[W] : o.weekday ? __dayNames[W].slice(0, 3) : '';
    var out;
    if (month && !/^\d/.test(month)) out = [month, day].filter(Boolean).join(' ') + (year ? (day ? ', ' : ' ') + year : '');
    else out = [month, day, year].filter(Boolean).join('/');
    if (!out) return __nativeLocaleDate.call(this);
    return weekday ? weekday + ', ' + out : out;
  };


  var __storageData = (globalThis.__novelStorage && typeof globalThis.__novelStorage === 'object')
    ? globalThis.__novelStorage
    : {};

  function __clone(v) {
    if (v === undefined) return undefined;
    try { return JSON.parse(JSON.stringify(v)); } catch (_) { return v; }
  }

  function __emitStorage(op, key, val) {
    try {
      if (typeof sendMessage === 'function') {
        sendMessage('storage', JSON.stringify({ op: op, key: key, value: val }));
      }
    } catch (_) {}
  }

  var __storageApi = {
    get: function (key, parse) {
      key = String(key);
      if (!Object.prototype.hasOwnProperty.call(__storageData, key)) return undefined;
      var raw = __storageData[key];
      if (parse === false) return raw;
      if (typeof raw === 'string') {
        try { return JSON.parse(raw); } catch (_) { return raw; }
      }
      return raw;
    },
    set: function (key, value) {
      key = String(key);
      var str = typeof value === 'string' ? value : JSON.stringify(value);
      __storageData[key] = str;
      __emitStorage('set', key, str);
    },
    delete: function (key) {
      key = String(key);
      delete __storageData[key];
      __emitStorage('delete', key, null);
    },
    clearAll: function () {
      __storageData = {};
      __emitStorage('clear', '', null);
    },
    getAllKeys: function () {
      return Object.keys(__storageData);
    }
  };

  var __localStorage = {
    getItem: function (k) {
      k = String(k);
      if (!Object.prototype.hasOwnProperty.call(__storageData, k)) return null;
      return String(__storageData[k]);
    },
    setItem: function (k, v) {
      __storageData[String(k)] = String(v);
      __emitStorage('set', String(k), String(v));
    },
    removeItem: function (k) {
      delete __storageData[String(k)];
      __emitStorage('delete', String(k), null);
    },
    clear: function () {
      __storageApi.clearAll();
    },
    key: function (i) {
      var ks = Object.keys(__storageData);
      return i >= 0 && i < ks.length ? ks[i] : null;
    },
    get length() { return Object.keys(__storageData).length; }
  };
  if (typeof globalThis.localStorage === 'undefined') globalThis.localStorage = __localStorage;
  if (typeof globalThis.sessionStorage === 'undefined') globalThis.sessionStorage = __localStorage;

  if (typeof globalThis.Headers !== 'function') {
    function __Headers(init) {
      this._map = Object.create(null);
      if (init) {
        if (typeof init.forEach === 'function' && !Array.isArray(init)) {
          var self = this;
          init.forEach(function (v, k) { self.append(k, v); });
        } else if (Array.isArray(init)) {
          for (var i = 0; i < init.length; i++) {
            if (Array.isArray(init[i]) && init[i].length >= 2) this.append(init[i][0], init[i][1]);
          }
        } else if (typeof init === 'object') {
          var ks = Object.keys(init);
          for (var j = 0; j < ks.length; j++) this.set(ks[j], init[ks[j]]);
        }
      }
    }
    __Headers.prototype.set = function (k, v) { this._map[String(k).toLowerCase()] = String(v); };
    __Headers.prototype.append = function (k, v) {
      var lk = String(k).toLowerCase();
      this._map[lk] = lk in this._map ? this._map[lk] + ', ' + String(v) : String(v);
    };
    __Headers.prototype.get = function (k) {
      var lk = String(k).toLowerCase();
      return lk in this._map ? this._map[lk] : null;
    };
    __Headers.prototype.has = function (k) { return String(k).toLowerCase() in this._map; };
    __Headers.prototype.delete = function (k) { delete this._map[String(k).toLowerCase()]; };
    __Headers.prototype.forEach = function (fn, thisArg) {
      var ks = Object.keys(this._map);
      for (var i = 0; i < ks.length; i++) fn.call(thisArg, this._map[ks[i]], ks[i], this);
    };
    __Headers.prototype.entries = function () {
      var ks = Object.keys(this._map), idx = 0, map = this._map;
      return {
        next: function () {
          if (idx >= ks.length) return { done: true, value: undefined };
          var k = ks[idx++];
          return { done: false, value: [k, map[k]] };
        }
      };
    };
    globalThis.Headers = __Headers;
  }

  if (typeof globalThis.FormData !== 'function') {
    function __FormData() { this._entries = []; }
    __FormData.prototype.append = function (k, v) { this._entries.push([String(k), v == null ? '' : String(v)]); };
    __FormData.prototype.set = function (k, v) {
      k = String(k);
      this._entries = this._entries.filter(function (e) { return e[0] !== k; });
      this._entries.push([k, v == null ? '' : String(v)]);
    };
    __FormData.prototype.delete = function (k) {
      k = String(k);
      this._entries = this._entries.filter(function (e) { return e[0] !== k; });
    };
    __FormData.prototype.get = function (k) {
      k = String(k);
      for (var i = 0; i < this._entries.length; i++) if (this._entries[i][0] === k) return this._entries[i][1];
      return null;
    };
    __FormData.prototype.getAll = function (k) {
      k = String(k);
      return this._entries.filter(function (e) { return e[0] === k; }).map(function (e) { return e[1]; });
    };
    __FormData.prototype.has = function (k) { return this.get(k) !== null; };
    __FormData.prototype.forEach = function (fn, thisArg) {
      for (var i = 0; i < this._entries.length; i++) fn.call(thisArg, this._entries[i][1], this._entries[i][0], this);
    };
    __FormData.prototype.entries = function () {
      var list = this._entries, i = 0;
      return {
        next: function () { return i >= list.length ? { done: true, value: undefined } : { done: false, value: list[i++] }; }
      };
    };
    __FormData.prototype.toString = function () {
      return this._entries.map(function (e) { return encodeURIComponent(e[0]) + '=' + encodeURIComponent(e[1]); }).join('&');
    };
    globalThis.FormData = __FormData;
  }

  function __headersToPlain(src) {
    var out = {};
    if (!src) return out;
    if (src._map) {
      Object.keys(src._map).forEach(function (k) { out[k] = String(src._map[k]); });
    } else if (typeof src.forEach === 'function' && !Array.isArray(src)) {
      src.forEach(function (v, k) { out[String(k)] = String(v); });
    } else if (Array.isArray(src)) {
      for (var i = 0; i < src.length; i++) out[String(src[i][0])] = String(src[i][1]);
    } else if (typeof src === 'object') {
      Object.keys(src).forEach(function (k) { if (src[k] != null) out[k] = String(src[k]); });
    }
    return out;
  }

  function __decodeBase64Bytes(b64) {
    var raw = atob(String(b64 || ''));
    var bytes = new Uint8Array(raw.length);
    for (var i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
    return bytes;
  }

  function __bytesToBase64(bytes) {
    var s = '';
    for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
    return btoa(s);
  }

  async function __novelFetchApi(url, init, textEncoding) {
    init = init || {};
    var headers = __headersToPlain(init.headers);
    var body = init.body;
    var opts = {
      method: (init.method || 'GET').toUpperCase(),
      headers: headers,
      timeout: init.timeout || 15000,
      // a novel plugin may take a bigger answer than other plugins (a site's whole index, an EPUB)
      large: true,
      // and is sent LNReader's own default headers (js_plugins.dart, _novelHeaders)
      novel: true
    };
    if (textEncoding || init.encoding) opts.textEncoding = String(textEncoding || init.encoding);
    if (init._binary) opts.binary = true;

    if (body != null) {
      if (typeof FormData === 'function' && body instanceof FormData) {
        opts.formEntries = body._entries.map(function (e) { return { key: e[0], value: e[1] }; });
      } else if (typeof URLSearchParams === 'function' && body instanceof URLSearchParams) {
        opts.body = body.toString();
        if (!Object.keys(headers).some(function (k) { return k.toLowerCase() === 'content-type'; })) {
          headers['Content-Type'] = 'application/x-www-form-urlencoded;charset=UTF-8';
        }
      } else if (typeof body === 'string') {
        opts.body = body;
      } else {
        opts.body = JSON.stringify(body);
      }
    }

    var r = await http(String(url), opts);
    if (!r.status) throw new Error('Network request failed: ' + (r.error || url));

    var hdrs = new globalThis.Headers(r.headers || {});
    var makeResponse = function () {
      return {
        ok: r.status >= 200 && r.status < 300,
        status: r.status,
        statusText: '',
        url: r.url || String(url),
        headers: hdrs,
        text: function () { return Promise.resolve(r.text || ''); },
        json: function () {
          return Promise.resolve().then(function () { return JSON.parse(r.text || 'null'); });
        },
        arrayBuffer: function () {
          return Promise.resolve().then(function () {
            if (r.base64) return __decodeBase64Bytes(r.base64).buffer;
            return new TextEncoder().encode(r.text || '').buffer;
          });
        },
        bytes: function () {
          return Promise.resolve().then(function () {
            if (r.base64) return __decodeBase64Bytes(r.base64);
            return new TextEncoder().encode(r.text || '');
          });
        },
        blob: function () {
          return Promise.resolve().then(function () {
            var bytes = r.base64 ? __decodeBase64Bytes(r.base64) : new TextEncoder().encode(r.text || '');
            return {
              size: bytes.length,
              type: hdrs.get('content-type') || 'application/octet-stream',
              arrayBuffer: function () { return Promise.resolve(bytes.buffer); },
              text: function () { return Promise.resolve(r.text || ''); }
            };
          });
        },
        clone: makeResponse
      };
    };
    return makeResponse();
  }

  globalThis.fetch = function (input, init) {
    if (input && typeof input === 'object' && input.url) {
      init = Object.assign({ method: input.method, headers: input.headers }, init || {});
      return __novelFetchApi(input.url, init);
    }
    return __novelFetchApi(String(input), init);
  };

  async function __fetchText(url, init, encoding) {
    var r = await __novelFetchApi(url, init, encoding);
    return r.text();
  }

  async function __fetchFile(url, init) {
    var o = Object.assign({}, init || {}, { _binary: true });
    var r = await __novelFetchApi(url, o);
    var mime = r.headers.get('content-type') || 'image/jpeg';
    var bytes = new Uint8Array(await r.arrayBuffer());
    return 'data:' + mime.split(';')[0].trim() + ';base64,' + __bytesToBase64(bytes);
  }

  // `new htmlparser2.Parser(handler)` for plugins. The page is parsed once, by the htmlparser2 DOM
  // cheerio carries, and its events are then played back in document order the way htmlparser2
  // calls them: onparserinit, onopentagname, onattribute, onopentag, ontext, onclosetag (true when
  // implied, as for a void element), oncomment and oncommentend, onprocessinginstruction, onend.
  // pause() stops the playback where it is and resume() goes on from there; isVoidElement answers
  // as htmlparser2's does. A handler that throws stops the parse and the error reaches the plugin,
  // as with htmlparser2 (LNReader's ReadNovelFull-style plugins rely on isVoidElement and pause).
  var __voidElements = {
    area: 1, base: 1, basefont: 1, br: 1, col: 1, command: 1, embed: 1, frame: 1, hr: 1, image: 1,
    img: 1, input: 1, isindex: 1, keygen: 1, link: 1, meta: 1, param: 1, source: 1, track: 1, wbr: 1
  };

  function __htmlEvents(html, options) {
    var xml = !!(options && options.xmlMode);
    var $ = __cheerioLib.load(html, Object.assign({ decodeEntities: true }, options || {}), false);
    var ev = [];
    function walkAll(list) {
      if (!Array.isArray(list)) return;
      for (var i = 0; i < list.length; i++) walk(list[i]);
    }
    function walk(node) {
      if (!node) return;
      var t = node.type;
      if (t === 'text') {
        if (node.data) ev.push(['ontext', node.data]);
      } else if (t === 'comment') {
        ev.push(['oncomment', node.data || '']);
        ev.push(['oncommentend']);
      } else if (t === 'directive') {
        ev.push(['onprocessinginstruction', String(node.name || ''), String(node.data || '')]);
      } else if (t === 'cdata') {
        ev.push(['oncdatastart']);
        walkAll(node.children);
        ev.push(['oncdataend']);
      } else if (t === 'tag' || t === 'script' || t === 'style') {
        var name = node.name || '';
        var attrs = node.attribs || {};
        ev.push(['onopentagname', name]);
        for (var k in attrs) {
          if (Object.prototype.hasOwnProperty.call(attrs, k)) ev.push(['onattribute', k, attrs[k], '"']);
        }
        ev.push(['onopentag', name, attrs, false]);
        walkAll(node.children);
        ev.push(['onclosetag', name, !xml && Object.prototype.hasOwnProperty.call(__voidElements, name)]);
      } else {
        walkAll(node.children);
      }
    }
    walk($.root()[0]);
    ev.push(['onend']);
    return ev;
  }

  function __HtmlParser(handler, options) {
    this._handler = handler || {};
    this._options = options || {};
    this._buf = '';
    this._events = null;
    this._at = 0;
    this._paused = false;
    if (typeof this._handler.onparserinit === 'function') this._handler.onparserinit(this);
  }
  __HtmlParser.prototype.isVoidElement = function (name) {
    return !this._options.xmlMode && Object.prototype.hasOwnProperty.call(__voidElements, String(name).toLowerCase());
  };
  __HtmlParser.prototype.write = function (chunk) {
    if (chunk != null) this._buf += String(chunk);
  };
  __HtmlParser.prototype.parseChunk = __HtmlParser.prototype.write;
  __HtmlParser.prototype.end = function (chunk) {
    if (chunk != null) this._buf += String(chunk);
    if (this._events) return;
    this._events = __htmlEvents(this._buf, this._options);
    this._buf = '';
    this._at = 0;
    this._play();
  };
  __HtmlParser.prototype.done = __HtmlParser.prototype.end;
  __HtmlParser.prototype.parseComplete = function (data) {
    this.reset();
    this.end(data);
  };
  __HtmlParser.prototype.pause = function () {
    this._paused = true;
  };
  __HtmlParser.prototype.resume = function () {
    if (!this._paused) return;
    this._paused = false;
    if (this._events) this._play();
  };
  __HtmlParser.prototype.reset = function () {
    this._buf = '';
    this._events = null;
    this._at = 0;
    this._paused = false;
    if (typeof this._handler.onreset === 'function') this._handler.onreset();
    if (typeof this._handler.onparserinit === 'function') this._handler.onparserinit(this);
  };
  __HtmlParser.prototype._play = function () {
    var h = this._handler;
    var ev = this._events;
    while (!this._paused && this._at < ev.length) {
      var e = ev[this._at++];
      var f = h[e[0]];
      if (typeof f === 'function') f.apply(h, e.slice(1));
    }
  };

  // htmlparser2's DomHandler: a tree of tag/text/comment nodes with parent, prev, next and
  // children, built from the parser's calls above (the stub before it built nothing)
  function __DomHandler(callback, options) {
    if (typeof callback === 'object' && callback !== null && typeof options !== 'function') {
      options = callback;
      callback = null;
    }
    this._callback = typeof callback === 'function' ? callback : null;
    this._options = options || {};
    this.dom = [];
    this._tagStack = [];
    var self = this;
    function add(node) {
      var parent = self._tagStack.length ? self._tagStack[self._tagStack.length - 1] : null;
      var siblings = parent ? parent.children : self.dom;
      node.parent = parent;
      node.prev = siblings.length ? siblings[siblings.length - 1] : null;
      node.next = null;
      if (node.prev) node.prev.next = node;
      siblings.push(node);
      return node;
    }
    this.onreset = function () {
      self.dom = [];
      self._tagStack = [];
    };
    this.onopentag = function (name, attribs) {
      self._tagStack.push(add({
        type: name === 'script' || name === 'style' ? name : 'tag',
        name: name,
        attribs: attribs || {},
        children: []
      }));
    };
    this.ontext = function (data) { add({ type: 'text', data: String(data || '') }); };
    this.oncomment = function (data) { add({ type: 'comment', data: String(data || '') }); };
    this.onclosetag = function () { self._tagStack.pop(); };
    this.onerror = function (err) { if (self._callback) self._callback(err, self.dom); };
    this.onend = function () { if (self._callback) self._callback(null, self.dom); };
  }

  // (htmlparser2's parseDocument gives the Document node: cheerio's own, children and all)
  function __parseDocument(data, options) {
    return __cheerioLib.load(String(data || ''), Object.assign({ decodeEntities: true }, options || {}), false).root()[0];
  }

  // dayjs as plugins use it (LNReader ships the real one): parsing as above, format() with its
  // tokens and the English long formats (LL is "December 7, 2016"), add/subtract, startOf/endOf,
  // diff, comparisons, getters and setters, and fromNow/from as its relativeTime plugin words them.
  var __longFormats = {
    LT: 'h:mm A', LTS: 'h:mm:ss A', L: 'MM/DD/YYYY', LL: 'MMMM D, YYYY', LLL: 'MMMM D, YYYY h:mm A',
    LLLL: 'dddd, MMMM D, YYYY h:mm A', l: 'M/D/YYYY', ll: 'MMM D, YYYY', lll: 'MMM D, YYYY h:mm A', llll: 'ddd, MMM D, YYYY h:mm A'
  };
  function __ordinal(n) { var s = ['th', 'st', 'nd', 'rd'], v = n % 100; return n + (s[(v - 20) % 10] || s[v] || s[0]); }
  function __formatDate(d, fmt) {
    if (isNaN(d.getTime())) return 'Invalid Date';
    var f = String(fmt).replace(/\[[^\]]*]|LTS|LT|LLLL|LLL|LL|L|llll|lll|ll|l/g, function (t) { return __longFormats[t] || t; });
    return f.replace(/\[([^\]]*)]|YYYY|YY|MMMM|MMM|MM|M|DD|Do|D|dddd|ddd|dd|d|HH|H|hh|h|mm|m|ss|s|SSS|A|a|ZZ|Z|X|x/g, function (t, lit) {
      if (lit !== undefined) return lit;
      var h = d.getHours(), off = -d.getTimezoneOffset();
      switch (t) {
        case 'YYYY': return String(d.getFullYear());
        case 'YY': return String(d.getFullYear()).slice(-2);
        case 'MMMM': return __monthNames[d.getMonth()];
        case 'MMM': return __monthNames[d.getMonth()].slice(0, 3);
        case 'MM': return __pad(d.getMonth() + 1);
        case 'M': return String(d.getMonth() + 1);
        case 'DD': return __pad(d.getDate());
        case 'Do': return __ordinal(d.getDate());
        case 'D': return String(d.getDate());
        case 'dddd': return __dayNames[d.getDay()];
        case 'ddd': return __dayNames[d.getDay()].slice(0, 3);
        case 'dd': return __dayNames[d.getDay()].slice(0, 2);
        case 'd': return String(d.getDay());
        case 'HH': return __pad(h);
        case 'H': return String(h);
        case 'hh': return __pad(h % 12 || 12);
        case 'h': return String(h % 12 || 12);
        case 'mm': return __pad(d.getMinutes());
        case 'm': return String(d.getMinutes());
        case 'ss': return __pad(d.getSeconds());
        case 's': return String(d.getSeconds());
        case 'SSS': return __pad(d.getMilliseconds(), 3);
        case 'A': return h < 12 ? 'AM' : 'PM';
        case 'a': return h < 12 ? 'am' : 'pm';
        case 'Z': return (off >= 0 ? '+' : '-') + __pad(Math.floor(Math.abs(off) / 60)) + ':' + __pad(Math.abs(off) % 60);
        case 'ZZ': return (off >= 0 ? '+' : '-') + __pad(Math.floor(Math.abs(off) / 60)) + __pad(Math.abs(off) % 60);
        case 'X': return String(Math.floor(d.getTime() / 1000));
        case 'x': return String(d.getTime());
      }
      return t;
    });
  }
  function __unit(u) {
    u = String(u == null ? '' : u).trim();
    var short = { y: 'year', Q: 'quarter', M: 'month', w: 'week', d: 'day', D: 'date', h: 'hour', m: 'minute', s: 'second', ms: 'millisecond' };
    if (short[u]) return short[u];
    return u.toLowerCase().replace(/s$/, '');
  }
  var __unitMs = { week: 6048e5, day: 864e5, date: 864e5, hour: 36e5, minute: 6e4, second: 1e3, millisecond: 1 };
  function __shift(d, n, unit) {
    var c = new __NativeDate(d.getTime());
    n = Number(n) || 0;
    switch (__unit(unit)) {
      case 'year': c.setFullYear(c.getFullYear() + n); break;
      case 'quarter': c.setMonth(c.getMonth() + 3 * n); break;
      case 'month': c.setMonth(c.getMonth() + n); break;
      case 'week': c.setDate(c.getDate() + 7 * n); break;
      case 'day': case 'date': c.setDate(c.getDate() + n); break;
      default: c.setTime(c.getTime() + n * (__unitMs[__unit(unit)] || 1));
    }
    return c;
  }
  function __startOf(d, unit, end) {
    var c = new __NativeDate(d.getTime()), u = __unit(unit);
    switch (u) {
      case 'year': c.setMonth(0, 1); c.setHours(0, 0, 0, 0); break;
      case 'quarter': c.setMonth(c.getMonth() - (c.getMonth() % 3), 1); c.setHours(0, 0, 0, 0); break;
      case 'month': c.setDate(1); c.setHours(0, 0, 0, 0); break;
      case 'week': c.setDate(c.getDate() - c.getDay()); c.setHours(0, 0, 0, 0); break;
      case 'day': case 'date': c.setHours(0, 0, 0, 0); break;
      case 'hour': c.setMinutes(0, 0, 0); break;
      case 'minute': c.setSeconds(0, 0); break;
      case 'second': c.setMilliseconds(0); break;
      default: return c;
    }
    return end ? new __NativeDate(__shift(c, 1, u).getTime() - 1) : c;
  }
  function __relative(ms, withoutSuffix) {
    var a = Math.abs(ms) / 1000, past = ms <= 0, t;
    var r = function (n, one, many) { n = Math.round(n); return n <= 1 ? one : n + ' ' + many; };
    if (a < 45) t = 'a few seconds';
    else if (a < 90) t = 'a minute';
    else if (a < 45 * 60) t = r(a / 60, 'a minute', 'minutes');
    else if (a < 90 * 60) t = 'an hour';
    else if (a < 22 * 3600) t = r(a / 3600, 'an hour', 'hours');
    else if (a < 36 * 3600) t = 'a day';
    else if (a < 26 * 86400) t = r(a / 86400, 'a day', 'days');
    else if (a < 46 * 86400) t = 'a month';
    else if (a < 320 * 86400) t = r(a / (30.4 * 86400), 'a month', 'months');
    else if (a < 548 * 86400) t = 'a year';
    else t = r(a / (365.25 * 86400), 'a year', 'years');
    return withoutSuffix ? t : (past ? t + ' ago' : 'in ' + t);
  }
  function __dayjs(input) {
    var d;
    if (input && input.__isDayjs) d = new __NativeDate(input._d.getTime());
    else if (input instanceof __NativeDate) d = new __NativeDate(input.getTime());
    else if (typeof input === 'number') d = new __NativeDate(input);
    else if (input === undefined) d = new __NativeDate();
    else if (input === null) d = new __NativeDate(NaN);
    else d = new Date(String(input));
    var self;
    function part(getter, setter) {
      return function (v) {
        if (v === undefined) return d[getter]();
        var c = new __NativeDate(d.getTime()); c[setter](v); return __dayjs(c);
      };
    }
    var units = {
      year: ['getFullYear', 'setFullYear'], month: ['getMonth', 'setMonth'], date: ['getDate', 'setDate'],
      hour: ['getHours', 'setHours'], minute: ['getMinutes', 'setMinutes'], second: ['getSeconds', 'setSeconds'],
      millisecond: ['getMilliseconds', 'setMilliseconds']
    };
    self = {
      __isDayjs: true,
      _d: d,
      $d: d,
      format: function (fmt) { return fmt ? __formatDate(d, fmt) : (isNaN(d.getTime()) ? 'Invalid Date' : __formatDate(d, 'YYYY-MM-DDTHH:mm:ssZ')); },
      add: function (n, unit) { return __dayjs(__shift(d, n, unit)); },
      subtract: function (n, unit) { return __dayjs(__shift(d, -n, unit)); },
      startOf: function (unit) { return __dayjs(__startOf(d, unit, false)); },
      endOf: function (unit) { return __dayjs(__startOf(d, unit, true)); },
      diff: function (other, unit, float) {
        var o = __dayjs(other)._d, u = __unit(unit), r;
        if (u === 'month' || u === 'year' || u === 'quarter') {
          var months = (d.getFullYear() - o.getFullYear()) * 12 + (d.getMonth() - o.getMonth());
          var anchor = __shift(o, months, 'month');
          r = months + (d.getTime() - anchor.getTime()) / (30.44 * 864e5);
          if (u === 'year') r /= 12;
          if (u === 'quarter') r /= 3;
        } else {
          r = (d.getTime() - o.getTime()) / (__unitMs[u] || 1);
        }
        return float ? r : (r < 0 ? Math.ceil(r) : Math.floor(r));
      },
      isBefore: function (o, unit) { return unit ? __startOf(d, unit, true) < __dayjs(o).startOf(unit)._d : d < __dayjs(o)._d; },
      isAfter: function (o, unit) { return unit ? __startOf(d, unit, false) > __dayjs(o).endOf(unit)._d : d > __dayjs(o)._d; },
      isSame: function (o, unit) {
        var x = __dayjs(o)._d;
        return unit ? __startOf(d, unit, false).getTime() === __startOf(x, unit, false).getTime() : d.getTime() === x.getTime();
      },
      isValid: function () { return !isNaN(d.getTime()); },
      toDate: function () { return new __NativeDate(d.getTime()); },
      toISOString: function () { return isNaN(d.getTime()) ? 'Invalid Date' : d.toISOString(); },
      toJSON: function () { return isNaN(d.getTime()) ? null : d.toISOString(); },
      toString: function () { return isNaN(d.getTime()) ? 'Invalid Date' : d.toUTCString(); },
      valueOf: function () { return d.getTime(); },
      unix: function () { return Math.floor(d.getTime() / 1000); },
      day: function (v) { return v === undefined ? d.getDay() : __dayjs(__shift(d, v - d.getDay(), 'day')); },
      daysInMonth: function () { return new __NativeDate(d.getFullYear(), d.getMonth() + 1, 0).getDate(); },
      get: function (unit) { var u = __unit(unit); return u === 'day' ? d.getDay() : (units[u] ? d[units[u][0]]() : undefined); },
      set: function (unit, v) { var u = __unit(unit); return u === 'day' ? self.day(v) : (units[u] ? self[u](v) : self); },
      fromNow: function (withoutSuffix) { return __relative(d.getTime() - Date.now(), withoutSuffix); },
      from: function (o, withoutSuffix) { return __relative(d.getTime() - __dayjs(o)._d.getTime(), withoutSuffix); },
      toNow: function (withoutSuffix) { return __relative(Date.now() - d.getTime(), withoutSuffix); },
      to: function (o, withoutSuffix) { return __relative(__dayjs(o)._d.getTime() - d.getTime(), withoutSuffix); },
      locale: function (l) { return l === undefined ? 'en' : self; },
      utc: function () { return self; },
      local: function () { return self; },
      tz: function () { return self; },
      clone: function () { return __dayjs(d); }
    };
    for (var u in units) self[u] = part(units[u][0], units[u][1]);
    self.hours = self.hour; self.minutes = self.minute; self.seconds = self.second; self.milliseconds = self.millisecond;
    return self;
  }
  __dayjs.extend = function () { return __dayjs; };
  __dayjs.locale = function (l) { return l === undefined ? 'en' : 'en'; };
  __dayjs.isDayjs = function (x) { return !!(x && x.__isDayjs); };
  __dayjs.unix = function (s) { return __dayjs(Number(s) * 1000); };
  __dayjs.utc = function (x) { return __dayjs(x); };
  __dayjs.default = __dayjs;

  function __escapeHtml(s) {
    return String(s || '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function __proseMirrorToHtml(doc) {
    if (!doc) return '';
    if (typeof doc === 'string') return doc;
    function marksWrap(text, marks) {
      var out = __escapeHtml(text);
      if (!Array.isArray(marks)) return out;
      for (var i = 0; i < marks.length; i++) {
        var m = marks[i];
        if (!m) continue;
        switch (m.type) {
          case 'bold':
          case 'strong': out = '<strong>' + out + '</strong>'; break;
          case 'italic':
          case 'em': out = '<em>' + out + '</em>'; break;
          case 'underline':
          case 'u': out = '<u>' + out + '</u>'; break;
          case 'strike':
          case 's': out = '<s>' + out + '</s>'; break;
          case 'code': out = '<code>' + out + '</code>'; break;
          case 'link':
            var href = m.attrs && m.attrs.href ? __escapeHtml(m.attrs.href) : '#';
            out = '<a href="' + href + '">' + out + '</a>';
            break;
        }
      }
      return out;
    }
    function render(node) {
      if (!node) return '';
      if (node.type === 'text') return marksWrap(node.text || '', node.marks);
      var inner = Array.isArray(node.content) ? node.content.map(render).join('') : '';
      switch (node.type) {
        case 'doc': return inner;
        case 'paragraph': return '<p>' + (inner || '<br>') + '</p>';
        case 'heading':
          var lvl = Math.min(Math.max((node.attrs && node.attrs.level) || 2, 1), 6);
          return '<h' + lvl + '>' + inner + '</h' + lvl + '>';
        case 'blockquote': return '<blockquote>' + inner + '</blockquote>';
        case 'codeBlock': return '<pre><code>' + inner + '</code></pre>';
        case 'bulletList': return '<ul>' + inner + '</ul>';
        case 'orderedList': return '<ol>' + inner + '</ol>';
        case 'listItem': return '<li>' + inner + '</li>';
        case 'horizontalRule': return '<hr>';
        case 'hardBreak': return '<br>';
        case 'image':
          var src = node.attrs && node.attrs.src ? __escapeHtml(node.attrs.src) : '';
          return src ? '<img src="' + src + '">' : '';
        default: return inner;
      }
    }
    return render(doc);
  }

  var __novelStatus = {
    Unknown: 'Unknown',
    Ongoing: 'Ongoing',
    Completed: 'Completed',
    Licensed: 'Licensed',
    PublishingFinished: 'Publishing Finished',
    Cancelled: 'Cancelled',
    OnHiatus: 'On Hiatus',
    STUB: 'STUB',
    Inactive: 'Inactive'
  };

  var __pluginError = {
    Captcha: 'Captcha error, please open in webview',
    Cloudflare: 'Cloudflare is blocking requests. Try again later.',
    RateLimited: 'Too many requests (429). Please try again later.',
    Forbidden: 'Access denied (403).',
    NotFound: 'Not found (404).',
    ServerError: 'Server error.',
    NetworkError: 'Network error.',
    InvalidResponse: 'Invalid response.',
    ParseError: 'Parse error.',
    Unsupported: 'Unsupported.',
    Unknown: 'Unknown error.'
  };

  function __createPluginError(code, opts) {
    opts = opts || {};
    var err = new Error(opts.message || __pluginError[code] || String(code || 'Plugin error'));
    err.code = code;
    err.status = opts.status;
    err.url = opts.url;
    return err;
  }

  function __httpError(status, message, url) {
    var code = status === 403 ? __pluginError.Forbidden
      : status === 404 ? __pluginError.NotFound
      : status === 429 ? __pluginError.RateLimited
      : status >= 500 ? __pluginError.ServerError
      : __pluginError.NetworkError;
    return __createPluginError(code, { status: status, message: message || ('HTTP ' + status), url: url });
  }

  var __challengeTitles = ['bot verification', 'you are being redirected...', 'un instant...', 'one moment...',
    'just a moment...', 'redirecting...', 'attention required! | cloudflare'];

  function __isAppStoreUrl(url) {
    return !!(url && /^https?:\/\/(?:play\.google\.com|apps\.apple\.com)(?:[\/?#]|$)/i.test(String(url)));
  }

  // a site's name without www. and its last part (www.site.com and site.net are the same site)
  function __hostBase(url) {
    var m = String(url).match(/^https?:\/\/([^\/?#]+)/i);
    var host = (m ? m[1] : '').toLowerCase().replace(/^www\./, '');
    if (!host) return '';
    var parts = host.split('.');
    if (parts.length > 1) parts.pop();
    return parts.join('.');
  }

  var __pluginErrorMod = {
    PluginError: __pluginError,
    NovelStatus: __novelStatus,
    createPluginError: __createPluginError,
    httpError: __httpError,
    checkResponse: function (res, opts) {
      if (res && (res.ok || (opts && opts.search && res.status === 404))) return res;
      if (res && res.status === 404 && opts && opts.notFoundCode) {
        throw __createPluginError(opts.notFoundCode, { status: res.status, message: res.statusText, url: res.url });
      }
      throw __httpError(res ? res.status : 0, opts && opts.message, res && res.url);
    },
    isChallengeHtml: function (html, requestUrl, responseUrl) {
      if (__isAppStoreUrl(responseUrl)) return false;
      if (requestUrl && responseUrl) {
        var a = __hostBase(requestUrl);
        var b = __hostBase(responseUrl);
        if (a && b && a !== b) return true;
      }
      var m = String(html || '').match(/<title[^>]*>([^<]*)<\/title>/i);
      var title = m ? m[1].trim().toLowerCase() : '';
      if (!title) return false;
      return __challengeTitles.indexOf(title) !== -1 || /\bcloudflare\b/i.test(title);
    },
    assertNoChallenge: function (html, requestUrl, responseUrl, msg) {
      if (__isAppStoreUrl(responseUrl)) {
        throw __createPluginError(__pluginError.InvalidResponse, {
          message: msg || 'Site redirected to an app store; content is unavailable on the web.',
          url: responseUrl
        });
      }
      if (__pluginErrorMod.isChallengeHtml(html, requestUrl, responseUrl)) {
        throw __createPluginError(__pluginError.Captcha, { status: 403, message: msg, url: responseUrl || requestUrl });
      }
    },
    isPluginError: function (e) { return !!(e instanceof Error && e.code); }
  };

  var __filterTypes = {
    TextInput: 'Text',
    Picker: 'Picker',
    CheckboxGroup: 'Checkbox',
    Switch: 'Switch',
    ExcludableCheckboxGroup: 'XCheckbox'
  };

  var __isAbsoluteUrl = function (u) {
    return /^([a-z][a-z\d+\-.]*:)?\/\//i.test(String(u || ''));
  };

  function __urlencode(str) { return encodeURIComponent(String(str == null ? '' : str)); }
  __urlencode.encode = __urlencode;
  __urlencode.decode = function (str) { return decodeURIComponent(String(str == null ? '' : str)); };

  var __aesStub = {
    encrypt: function () { throw new Error('@libs/aes encrypt is not supported in JS runtime'); },
    decrypt: function () { throw new Error('@libs/aes decrypt is not supported in JS runtime'); }
  };

  var __cheerioCompat = Object.assign({}, __cheerioLib, {
    default: __cheerioLib,
    // As LNReader's cheerio: a document load (the default) of a piece of a page puts it in
    // <html><body>, so $('body') finds it; the cheerio carried here would leave it bare.
    load: function (content, options, isDocument) {
      var html = String(content == null ? '' : content);
      if (isDocument !== false && !(options && options.xmlMode) && !/<html[\s>]|<body[\s>]/i.test(html)) {
        html = '<html><head></head><body>' + html + '</body></html>';
      }
      return __cheerioLib.load(html, options, isDocument);
    }
  });

  var __moduleRegistry = {
    'cheerio': __cheerioCompat,
    'axios': __axiosLib,
    'htmlparser2': { Parser: __HtmlParser, DomHandler: __DomHandler, parseDocument: __parseDocument },
    'domhandler': { DomHandler: __DomHandler, default: __DomHandler },
    'dayjs': __dayjs,
    'dayjs/plugin/relativeTime': function () {},
    'urlencode': __urlencode,
    '@libs/fetch': {
      fetchApi: __novelFetchApi,
      fetchText: __fetchText,
      fetchFile: __fetchFile,
      fetchProto: function () { throw new Error('fetchProto is not supported'); },
      default: __novelFetchApi
    },
    '@libs/storage': {
      Storage: __storageApi,
      storage: __storageApi,
      localStorage: __localStorage,
      sessionStorage: __localStorage,
      default: __storageApi
    },
    '@libs/novelStatus': { NovelStatus: __novelStatus, default: __novelStatus },
    '@libs/pluginError': __pluginErrorMod,
    '@libs/filterInputs': { FilterTypes: __filterTypes, default: __filterTypes },
    '@libs/defaultCover': { defaultCover: '', default: '' },
    '@libs/isAbsoluteUrl': { isUrlAbsolute: __isAbsoluteUrl, isAbsoluteUrl: __isAbsoluteUrl, default: __isAbsoluteUrl },
    '@libs/proseMirrorToHtml': { proseMirrorToHtml: __proseMirrorToHtml, default: __proseMirrorToHtml },
    '@libs/aes': __aesStub,
    '@libs/utils': {
      sleep: function (ms) { return new Promise(function (r) { setTimeout(r, ms || 0); }); },
      parseDate: function (s) { return s ? String(s) : undefined; }
    },
    '@/types/constants': {
      isUrlAbsolute: __isAbsoluteUrl,
      defaultCover: '',
      NovelStatus: __novelStatus,
      FilterTypes: __filterTypes
    }
  };

  globalThis.exports = {};
  globalThis.module = { exports: globalThis.exports };
  globalThis.require = function (name) {
    if (Object.prototype.hasOwnProperty.call(__moduleRegistry, name)) {
      return __moduleRegistry[name];
    }
    var clean = String(name || '').replace(/^\.\//, '');
    if (Object.prototype.hasOwnProperty.call(__moduleRegistry, clean)) {
      return __moduleRegistry[clean];
    }
    if (typeof console !== 'undefined') console.warn('novel_runtime: unknown require(' + name + ')');
    return {};
  };

  function __getPlugin() {
    if (globalThis.__novelPlugin) return globalThis.__novelPlugin;
    // (module.exports, or exports when the script replaced it; under up to three defaults)
    var modEx = globalThis.module && globalThis.module.exports;
    var ex = modEx && (typeof modEx !== 'object' || Object.keys(modEx).length > 0 || modEx.default !== undefined) ? modEx : globalThis.exports;
    for (var depth = 0; depth < 3 && ex && ex.default !== undefined; depth++) ex = ex.default;
    if (typeof ex === 'function') ex = new ex();
    if (!ex || typeof ex !== 'object') throw new Error('Novel plugin did not export a plugin instance');
    globalThis.__novelPlugin = ex;
    return ex;
  }

  function __absUrl(site, raw) {
    if (!raw) return '';
    var s = String(raw).trim();
    if (!s || /^data:/i.test(s) || /^https?:/i.test(s)) return s;
    if (s.indexOf('//') === 0) return 'https:' + s;
    if (!site) return s;
    try { return new URL(s, String(site)).toString(); } catch (_) { return s; }
  }

  function __normNovels(site, list) {
    if (!Array.isArray(list)) return [];
    return list
      .filter(function (x) { return x && typeof x.path === 'string' && x.path; })
      .map(function (x) {
        return {
          name: String(x.name || x.title || 'Untitled'),
          path: String(x.path),
          cover: __absUrl(site, x.cover)
        };
      });
  }

  function __normChapters(list) {
    if (!Array.isArray(list)) return [];
    return list
      .filter(function (c) { return c && typeof c.path === 'string' && c.path; })
      .map(function (c) {
        return {
          name: String(c.name || c.title || 'Chapter'),
          path: String(c.path),
          releaseTime: c.releaseTime == null || String(c.releaseTime) === 'Invalid Date' ? '' : String(c.releaseTime),
          chapterNumber: typeof c.chapterNumber === 'number' ? c.chapterNumber : null,
          page: c.page == null ? null : String(c.page)
        };
      });
  }

  globalThis.__novelInfo = async function () {
    var p = __getPlugin();
    return {
      id: String(p.id || ''),
      name: String(p.name || ''),
      site: String(p.site || ''),
      version: String(p.version || ''),
      icon: __absUrl(p.site, p.icon),
      hasFilters: !!(p.filters && typeof p.filters === 'object' && Object.keys(p.filters).length > 0),
      filters: p.filters ? __clone(p.filters) : {},
      hasResolveUrl: typeof p.resolveUrl === 'function',
      imageRequestInit: p.imageRequestInit ? __clone(p.imageRequestInit) : null
    };
  };

  globalThis.__novelPopular = async function (q) {
    q = q || {};
    var p = __getPlugin();
    var page = Number(q.page) || 1;
    var opts = {
      showLatestNovels: !!q.latest,
      filters: (q.filters && typeof q.filters === 'object') ? q.filters : {}
    };
    if (!opts.showLatestNovels && !Object.keys(opts.filters).length && p.filters && typeof p.filters === 'object') {
      var defaults = {};
      Object.keys(p.filters).forEach(function (k) {
        if (p.filters[k] && p.filters[k].value !== undefined) {
          defaults[k] = { type: p.filters[k].type, value: p.filters[k].value };
        }
      });
      opts.filters = defaults;
    }
    var list = await p.popularNovels(page, opts);
    return { items: __normNovels(p.site, list) };
  };

  globalThis.__novelSearch = async function (q) {
    q = q || {};
    var p = __getPlugin();
    var list = await p.searchNovels(String(q.query || ''), Number(q.page) || 1, q.filters || {});
    return { items: __normNovels(p.site, list) };
  };

  globalThis.__novelDetails = async function (q) {
    q = q || {};
    var p = __getPlugin();
    var n = await p.parseNovel(String(q.path || ''));
    if (!n || typeof n !== 'object') throw new Error('parseNovel returned empty result');
    var genres = Array.isArray(n.genres)
      ? n.genres.map(function (g) { return String(g); })
      : (typeof n.genres === 'string' && n.genres.trim()
          ? n.genres.split(',').map(function (g) { return g.trim(); }).filter(Boolean)
          : []);
    return {
      path: String(n.path || q.path || ''),
      name: String(n.name || n.title || ''),
      cover: __absUrl(p.site, n.cover),
      summary: n.summary == null ? '' : String(n.summary),
      author: n.author == null ? '' : String(n.author),
      artist: n.artist == null ? '' : String(n.artist),
      status: n.status == null ? '' : String(n.status),
      genres: genres,
      totalPages: typeof n.totalPages === 'number' ? n.totalPages : null,
      chapters: __normChapters(n.chapters)
    };
  };

  globalThis.__novelPage = async function (q) {
    q = q || {};
    var p = __getPlugin();
    if (typeof p.parsePage !== 'function') return { chapters: [], latestChapter: null };
    var res = await p.parsePage(String(q.path || ''), String(q.page || '1'));
    return {
      chapters: __normChapters(res && res.chapters),
      latestChapter: res && res.latestChapter ? __normChapters([res.latestChapter])[0] : null
    };
  };

  globalThis.__novelChapter = async function (q) {
    q = q || {};
    var p = __getPlugin();
    var html = await p.parseChapter(String(q.path || ''));
    return { html: html == null ? '' : String(html) };
  };

  globalThis.__novelResolveUrl = async function (q) {
    q = q || {};
    var p = __getPlugin();
    var path = String(q.path || '');
    if (typeof p.resolveUrl === 'function') {
      return { url: __absUrl(p.site, await p.resolveUrl(path, q.isNovel !== false)) };
    }
    return { url: __absUrl(p.site, path) };
  };
})();
