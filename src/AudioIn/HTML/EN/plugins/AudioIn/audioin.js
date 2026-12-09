(function () {
  'use strict';

  var data = JSON.parse(document.getElementById('audioin-data').textContent || '{}');
  var S = data.strings || {};
  // t('KEY', [a, b]): %s in the text are replaced in order
  function t(k, args) {
    var s = S[k] || k, i = 0;
    return args ? s.replace(/%s/g, function () { var v = args[i++]; return v === undefined ? '' : String(v); }) : s;
  }
  function $(id) { return document.getElementById(id); }

  document.title = t('TITLE');
  $('h-title').textContent = t('TITLE');
  Array.prototype.forEach.call(document.querySelectorAll('[data-t]'), function (el) {
    el.textContent = t(el.getAttribute('data-t'));
  });
  // tooltips; icon buttons also get the text as their accessible name. A disabled button gets no mouse events,
  // so the tooltip also sits on a wrapper around it (CSS: disabled buttons let the pointer through to the wrapper).
  Array.prototype.forEach.call(document.querySelectorAll('[data-tip]'), function (el) {
    el.title = t(el.getAttribute('data-tip'));
    if (el.classList.contains('icon')) el.setAttribute('aria-label', el.title);
    if (el.tagName !== 'BUTTON') return;
    var w = document.createElement('span');
    w.className = 'tipwrap'; w.title = el.title;
    el.parentNode.insertBefore(w, el);
    w.appendChild(el);
  });

  // ---------- Material Skin (iframe): the same colors and font as the AudioCD page ----------
  function parentDoc() {
    try { if (window.parent && window.parent !== window && window.parent.document) return window.parent.document; } catch (e) { /* another origin */ }
    return null;
  }
  function materialVar(pdoc, name) {
    var v = '';
    try { v = window.parent.getComputedStyle(pdoc.documentElement).getPropertyValue(name).trim(); } catch (e) { /* ignore */ }
    if (v && !/^var\(/.test(v)) return v;
    try { v = getComputedStyle(document.documentElement).getPropertyValue(name).trim(); } catch (e) { /* ignore */ }
    return /^var\(/.test(v) ? '' : v;
  }
  function parseColor(v) {
    if (!v) return null;
    v = String(v).trim();
    var m = /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(v);
    if (m) {
      var h = m[1].length === 3 ? m[1].replace(/./g, '$&$&') : m[1];
      return [parseInt(h.substr(0, 2), 16), parseInt(h.substr(2, 2), 16), parseInt(h.substr(4, 2), 16), 1];
    }
    m = /^rgba?\(([^)]+)\)$/i.exec(v);
    if (!m) return null;
    var n = m[1].split(/[ ,\/]+/).filter(Boolean).map(Number);
    if (n.length < 3 || n.some(isNaN)) return null;
    return [n[0], n[1], n[2], n.length > 3 ? n[3] : 1];
  }
  function luma(c) { return (0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]) / 255; }
  function cssColor(c) { return 'rgba(' + c[0] + ',' + c[1] + ',' + c[2] + ',' + c[3] + ')'; }
  function adoptMaterial() {
    var pdoc = parentDoc();
    if (!pdoc || !(pdoc.getElementById('iframe-page') || pdoc.querySelector('.v-application') || materialVar(pdoc, '--background-color'))) return;
    var root = document.documentElement;
    root.classList.add('embedded');
    var bg = parseColor(materialVar(pdoc, '--background-color')) || parseColor(materialVar(pdoc, '--std-background-color'));
    if (!bg) return;
    var dark = luma(bg) < 0.5;
    var text = parseColor(materialVar(pdoc, dark ? '--light-text-color' : '--dark-text-color')) || (dark ? [237, 236, 231, 1] : [51, 51, 51, 1]);
    var o = {};
    o['--bg'] = cssColor(bg);
    o['--card'] = cssColor(parseColor(materialVar(pdoc, '--std-popup-background-color')) || parseColor(materialVar(pdoc, '--popup-background-color')) || bg);
    o['--text'] = cssColor(text);
    o['--muted'] = cssColor([text[0], text[1], text[2], 0.7]);
    o['--line'] = cssColor([text[0], text[1], text[2], 0.2]);
    o['--btn'] = cssColor([text[0], text[1], text[2], 0.12]);
    o['--btn-hover'] = cssColor([text[0], text[1], text[2], 0.22]);
    o['--bar'] = o['--btn'];
    var accent = parseColor(materialVar(pdoc, '--primary-color'));
    if (accent) { o['--accent'] = cssColor(accent); o['--accent-text'] = luma(accent) > 0.6 ? '#111111' : '#ffffff'; }
    root.setAttribute('data-theme', dark ? 'dark' : 'light');
    root.style.colorScheme = dark ? 'dark' : 'light';
    Object.keys(o).forEach(function (k) { root.style.setProperty(k, o[k]); });
    var family = '';
    try { family = window.parent.getComputedStyle(pdoc.body).fontFamily; } catch (e) { /* ignore */ }
    if (family && !/^["']?(times|serif)/i.test(family)) root.style.setProperty('--font', family);
    var fs = materialVar(pdoc, '--std-font-size');
    if (/^[0-9.]+px$/.test(fs)) root.style.setProperty('--font-size', fs);
  }
  adoptMaterial();
  window.addEventListener('load', adoptMaterial);    // Material copies its variables only after loading

  var partsKey = null, formKey, formDirty = false, sessionsById = {};
  var state = null, busy = false, players = [], peakHold = [null, null], peakAt = [0, 0];

  function rpc(player, cmd) {
    return fetch('/jsonrpc.js', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ id: 1, method: 'slim.request', params: [player || '', cmd] })
    }).then(function (r) { return r.json(); }).then(function (j) { return j.result || {}; });
  }

  // msg(text, 'ok'|'err'|undefined) at the top of the page
  // a message box: a success goes away by itself after a few seconds (unless it carries a button, like
  // "Move to library" after an export); an error stays until it is closed with its X
  function showMsg(el, text, kind) {
    clearTimeout(el._timer);
    el.textContent = text || '';
    el.className = 'msg' + (kind ? ' ' + kind : '');
    el.hidden = !text;
    if (!text) return;
    if (kind === 'err') {
      var x = document.createElement('button');
      x.type = 'button'; x.className = 'msg-x'; x.textContent = '×'; x.title = t('UI_CLOSE_MSG'); x.setAttribute('aria-label', x.title);
      x.onclick = function () { el.hidden = true; };
      el.appendChild(x);
    }
    else {    // success: 6 s; a plain notice (progress, preview): 10 s, it is usually replaced before that
      el._timer = setTimeout(function () { if (!el.querySelector('button')) el.hidden = true; }, kind === 'ok' ? 6000 : 10000);
    }
  }
  function msg(text, kind) { showMsg($('msg'), text, kind || (text ? 'err' : '')); }

  function errText(r) {
    if (!r || !r.error) return '';
    var key = 'ERR_' + String(r.reason || r.error).toUpperCase();
    return S[key] || S['ERR_' + String(r.error).toUpperCase()] || (t('ERR_FAILED') + ' (' + (r.reason || r.error) + ')');
  }

  function cmd(args, withPlayer) {
    if (busy) return Promise.resolve();
    busy = true;
    var player = withPlayer ? $('player').value : '';
    return rpc(player, ['audioin'].concat(args)).then(function (r) {
      busy = false;
      msg(r.error ? errText(r) : '');
      return refresh().then(function () { return r; });
    }, function () { busy = false; msg(t('ERR_FAILED')); return { error: 'failed' }; });
  }

  // a spinner on the button while a slow command runs; with `until` it stays until that state is reached
  // (the input opens in the background: the card can take a few seconds), at most 15 s
  function spin(btn, p, until) {
    btn.classList.add('busy');
    var t0 = Date.now();
    var stop = function () { btn.classList.remove('busy'); };
    p.then(function check(r) {
      if ((r && r.error) || !until || until() || Date.now() - t0 > 15000) return stop();
      setTimeout(function () { refresh().then(function () { check(); }); }, 400);
    }, stop);
  }
  var inputOpen = function () { return !!(state && state.input && state.input.open); };

  function fmtTime(s) {
    s = Math.max(0, Math.floor(s || 0));
    var h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, sec = s % 60;
    return (h ? h + ':' + (m < 10 ? '0' : '') : '') + m + ':' + (sec < 10 ? '0' : '') + sec;
  }

  // ---------- meter ----------
  function pct(db) {
    if (db === null || db === undefined) return 0;
    return Math.max(0, Math.min(100, (db + 60) / 60 * 100));
  }
  function color(db) { return db >= -6 ? 'var(--rec)' : db >= -12 ? 'var(--warn)' : 'var(--ok)'; }

  function drawMeter(m) {
    var now = Date.now();
    ['l', 'r'].forEach(function (c, i) {
      var pk = m && m.pk ? m.pk[i] : null;
      var fill = $('m-' + c);
      fill.style.width = pct(pk) + '%';
      fill.style.background = color(pk === null ? -99 : pk);
      if (pk !== null && pk !== undefined && (peakHold[i] === null || pk >= peakHold[i] || now - peakAt[i] > 3000)) {
        peakHold[i] = pk; peakAt[i] = now;
      }
      if (!m) peakHold[i] = null;
      $('m-' + c + 'p').style.left = pct(peakHold[i]) + '%';
      $('m-' + c + 'v').textContent = pk === null || pk === undefined ? '' : pk.toFixed(1);
    });
  }

  var meterTimer = null;
  function meterLoop() {
    clearTimeout(meterTimer);
    if (document.hidden || !state || !state.input || !state.input.open) { drawMeter(null); return; }
    rpc('', ['audioin', 'meter']).then(function (r) {
      drawMeter(r.meter);
      meterTimer = setTimeout(meterLoop, 100);
    }, function () { meterTimer = setTimeout(meterLoop, 1000); });
  }

  // ---------- state ----------
  function render() {
    var s = state || {}, inp = s.input || {}, rec = s.rec, ses = s.session;
    var open = !!inp.open;
    var info = [];
    if (open) {
      info.push((inp.src === 'file' ? 'test: ' + (inp.path || '') : (inp.dev || '')));
      if (inp.rate) info.push('24 bit / ' + (inp.rate / 1000) + ' kHz');
      if (s.config && s.config.riaa && s.config.riaa !== 'off') info.push(t(s.config.riaa === 'riaa' ? 'UI_EQ_RIAA' : 'UI_EQ_RIAA_IEC'));
      info.push(t('UI_BUFFERED') + ' ' + fmtTime(inp.buffered));
      info.push(t('UI_LISTENERS') + ': ' + (s.listeners || 0));
    }
    $('in-state').textContent = !s.helper ? t('ERR_HELPER') : open ? '● ' + t('UI_INPUT') : t('UI_CLOSED');
    $('in-info').textContent = info.join(' · ');
    $('b-open').disabled = open || !s.helper;
    $('b-close').disabled = !open || !!rec;
    if (document.activeElement !== $('in-eq')) $('in-eq').value = (s.config && s.config.riaa) || 'off';
    $('in-eq').disabled = !!rec;

    var lags = inp.lags || [];
    $('ls-info').textContent = lags.length ? lags.map(function (l) { return '−' + fmtTime(l) + ' ' + t('UI_BEHIND'); }).join(', ') : '';
    $('b-live').disabled = !open;

    // recording
    var recState = rec ? rec.state : null;
    $('b-rec').disabled = !!rec || !s.helper;
    $('b-new').disabled = !!rec;
    $('b-pause').disabled = !rec || recState === 'stopping';
    $('b-pause').textContent = recState === 'paused' ? t('UI_RESUME') : t('UI_PAUSE');
    $('b-marker').disabled = !rec || recState !== 'rec';
    $('b-stop').disabled = !rec || recState === 'stopping';
    $('rc-time').innerHTML = '';
    if (rec) {
      if (recState === 'rec') { var d = document.createElement('span'); d.className = 'recdot'; $('rc-time').appendChild(d); }
      $('rc-time').appendChild(document.createTextNode(fmtTime(rec.seconds)));
      var ri = [t('UI_PART') + ' ' + rec.part, t('UI_MARKERS') + ': ' + (rec.markers || 0)];
      if (rec.xruns) ri.push(t('UI_XRUNS') + ': ' + rec.xruns);
      if (rec.clip_windows) ri.push(t('UI_CLIP') + '!');
      $('rc-info').textContent = ri.join(' · ');
    } else {
      $('rc-info').textContent = '';
    }
    $('rc-session').textContent = ses ? sessionTitle(ses) : t('UI_NO_SESSION');
    renderCover(ses);
    renderExports(ses);

    // parts
    var sel = $('part'), cur = s.part;
    var names = ses ? ses.parts.map(function (p) { return p.name; }) : ['A'];
    if (cur && names.indexOf(cur) < 0) names.push(cur);
    sel.innerHTML = '';
    names.forEach(function (n) { var o = document.createElement('option'); o.value = n; o.textContent = n; if (n === cur) o.selected = true; sel.appendChild(o); });
    sel.disabled = !!rec;
    $('b-next').disabled = !ses;

    // session: form (does not touch a field the user is editing)
    // without a current album the fields are emptied (old values would look like an album that is not there)
    var sesKey = ses ? ses.id : null;
    // typed but not saved values stay until Save / New album / another album (formDirty)
    if (sesKey !== formKey || (ses && !formDirty && document.activeElement.tagName !== 'INPUT' && document.activeElement.tagName !== 'SELECT')) {
      formKey = sesKey;
      formDirty = false;
      var m = ses ? ses.meta || {} : {};
      if (ses) $('s-type').value = ses.type || 'vinyl';
      $('s-artist').value = m.artist || '';
      $('s-album').value = m.album || '';
      $('s-year').value = m.year || '';
    }
    var parts = $('parts');
    var key = JSON.stringify([ses ? ses.parts : null, cur, !!rec]);
    if (key === partsKey) return;    // drawn only when it changes (the buttons do not flicker)
    partsKey = key;
    parts.innerHTML = '';
    var takesBox = $('takes');
    takesBox.innerHTML = '';
    if (!ses) return;
    // 1) the recordings, one row each: side, length, Edit tracks, side choice, Delete
    ses.parts.forEach(function (p) {
      p.takes.forEach(function (tk) {
        var x = document.createElement('div'); x.className = 'take';
        var bits = [t('UI_PART') + ' ' + p.name, tk.name, fmtTime(tk.seconds), t('UI_MARKERS') + ': ' + tk.markers];
        if (tk.xruns) bits.push(t('UI_XRUNS') + ': ' + tk.xruns);
        if (tk.clip_windows) bits.push(t('UI_CLIP') + '!');
        if (!tk.ok) bits.push('✕');
        x.textContent = bits.join(' · ') + ' ';
        if (tk.ok) {
          var eb = document.createElement('button'); eb.className = 'small'; eb.textContent = t('UI_EDIT'); eb.title = t('UI_TIP_EDIT_TAKE');
          eb.onclick = function () { openEditor(ses.id, tk.name); };
          x.appendChild(eb);
        }
        // the side this recording belongs to (a recording made as "1" can become side "A" of the release)
        var mv = document.createElement('select'); mv.className = 'small'; mv.title = t('UI_TIP_TAKE_SIDE'); mv.disabled = !!rec;
        var sideNames = ses.parts.map(function (q) { return q.name; });
        sideNames.forEach(function (n) {
          var o = document.createElement('option'); o.value = n; o.textContent = t('UI_PART') + ' ' + n; if (n === p.name) o.selected = true; mv.appendChild(o);
        });
        mv.onchange = function () {
          var to = this.value;
          // an open editor on this recording stays open and shows the tracks of the new side
          var reopen = ed && ed.sid === ses.id && ed.take === tk.name;
          if (reopen && ed.dirty && !window.confirm(t('UI_CONFIRM_DISCARD'))) { this.value = p.name; return; }
          cmd(['take_move', 'id:' + ses.id, 'take:' + tk.name, 'part:' + to]).then(function (r) {
            if (r && !r.error) msg(t('UI_TAKE_MOVED', [tk.name, to]), 'ok');
            if (reopen) openEditor(ses.id, tk.name);
            loadSessions();
          });
        };
        x.appendChild(document.createTextNode(' '));
        x.appendChild(mv);
        var db = document.createElement('button'); db.className = 'small ghost'; db.textContent = t('UI_DELETE'); db.title = t('UI_TIP_DELETE_TAKE');
        db.disabled = !!rec;
        db.onclick = function () {
          if (!confirm(t('UI_CONFIRM_DELETE_TAKE', [tk.name]))) return;
          if (ed && ed.sid === ses.id && ed.take === tk.name) closeEditorNow();
          cmd(['take_delete', 'id:' + ses.id, 'take:' + tk.name]).then(function (r) {
            if (r && !r.error) msg(t('UI_TAKE_DELETED', [tk.name]), 'ok');
            loadSessions();
          });
        };
        x.appendChild(document.createTextNode(' '));
        x.appendChild(db);
        takesBox.appendChild(x);
      });
    });
    if (!takesBox.children.length) {
      var none = document.createElement('p'); none.className = 'muted';
      none.textContent = t('UI_NO_TAKES_YET', [cur || '']);
      takesBox.appendChild(none);
    }
    // 2) the track list of the release: sides next to each other (A | B); a single list is split in two columns
    var withList = ses.parts.filter(function (p) { return p.mb_list && p.mb_list.length; });
    var column = function (title, sub, items) {
      var col = document.createElement('div'); col.className = 'side';
      var h = document.createElement('div'); h.className = 'side-h';
      var hb = document.createElement('b'); hb.textContent = title; h.appendChild(hb);
      if (sub) { var hs = document.createElement('span'); hs.className = 'muted'; hs.textContent = ' ' + sub; h.appendChild(hs); }
      col.appendChild(h);
      var ol = document.createElement('ol'); ol.className = 'tracklist';
      items.forEach(function (x) {
        var li = document.createElement('li');
        var n = document.createElement('span'); n.className = 'n'; n.textContent = x.n || ''; li.appendChild(n);
        var ti = document.createElement('span'); ti.className = 'ti'; ti.textContent = x.title || ''; li.appendChild(ti);
        var le = document.createElement('span'); le.className = 'le'; le.textContent = x.length ? fmtTime(x.length) : ''; li.appendChild(le);
        ol.appendChild(li);
      });
      col.appendChild(ol);
      return col;
    };
    var status = function (p) { return p.takes.length ? t('UI_SIDE_RECORDED') : t('UI_SIDE_NOT_RECORDED'); };
    if (withList.length === 1) {
      var p1 = withList[0], half = Math.ceil(p1.mb_list.length / 2);
      parts.appendChild(column(t('UI_PART') + ' ' + p1.name, status(p1), p1.mb_list.slice(0, half)));
      parts.appendChild(column(' ', '', p1.mb_list.slice(half)));
    }
    else withList.forEach(function (p) { parts.appendChild(column(t('UI_PART') + ' ' + p.name, status(p), p.mb_list)); });
  }

  // session id 20261203-104044 -> "2026-12-03 10:40" (when the recording session was created)
  function sessionDate(id) {
    var m = /^(\d{4})(\d\d)(\d\d)-(\d\d)(\d\d)/.exec(id || '');
    return m ? m[1] + '-' + m[2] + '-' + m[3] + ' ' + m[4] + ':' + m[5] : (id || '');
  }

  function sessionTitle(ses) {
    var m = ses.meta || {};
    var name = [m.artist, m.album].filter(Boolean).join(' - ');
    return name ? name + (m.year ? ' (' + m.year + ')' : '') : t('UI_UNTITLED', [sessionDate(ses.id)]);
  }

  var refreshTimer = null;
  function refresh() {
    clearTimeout(refreshTimer);
    return rpc('', ['audioin', 'status']).then(function (r) {
      var wasOpen = state && state.input && state.input.open;
      state = r;
      render();
      loadVolume();
      renderExport(state.export);
      if (state.input && state.input.open && !wasOpen) meterLoop();
      var fast = state.rec || (state.input && state.input.open) || (state.export && state.export.running);
      refreshTimer = setTimeout(refresh, fast ? 1000 : 5000);
    }, function () { refreshTimer = setTimeout(refresh, 5000); });
  }

  // volume of the chosen player (the standard LMS mixer command); a negative value means muted
  var volTimer = null, volBusy = false;
  // is the chosen player playing the input? Then Listen becomes Stop.
  var playerListening = false;
  function loadPlayerState() {
    var pid = $('player').value;
    if (!pid) return;
    rpc(pid, ['status', '-', 1, 'tags:u']).then(function (r) {
      var cur = (r.playlist_loop || [])[0];
      var on = (r.mode === 'play' || r.mode === 'pause') && !!cur && /^audioin:/.test(cur.url || '');
      var p = $('b-lpause');
      p.hidden = !on;
      p.textContent = t(r.mode === 'pause' ? 'UI_RESUME' : 'UI_PAUSE');
      if (on === playerListening) return;
      playerListening = on;
      var b = $('b-listen');
      b.textContent = t(on ? 'UI_STOP_LISTENING' : 'UI_LISTEN');
      b.title = t(on ? 'UI_TIP_STOP_LISTENING' : 'UI_TIP_LISTEN');
      if (b.parentNode.classList.contains('tipwrap')) b.parentNode.title = b.title;
    });
  }
  function loadVolume() {
    loadPlayerState();
    var pid = $('player').value;
    if (!pid || volBusy || document.activeElement === $('vol')) return;
    rpc(pid, ['mixer', 'volume', '?']).then(function (r) {
      if (volBusy || document.activeElement === $('vol')) return;
      var v = parseInt(r._volume, 10);
      if (isNaN(v)) return;
      $('vol').value = Math.abs(v);
      $('vol-v').textContent = v < 0 ? t('UI_MUTED') : Math.abs(v);
    });
  }
  function setVolume(v) {
    v = Math.max(0, Math.min(100, Math.round(v)));
    $('vol').value = v;
    $('vol-v').textContent = v;
    clearTimeout(volTimer);
    volBusy = true;
    volTimer = setTimeout(function () {
      var pid = $('player').value;
      if (!pid) { volBusy = false; return; }
      rpc(pid, ['mixer', 'volume', v]).then(function () { volBusy = false; }, function () { volBusy = false; });
    }, 120);
  }
  $('player').addEventListener('change', loadVolume);
  $('vol').oninput = function () { setVolume(+this.value); };
  $('vol-down').onclick = function () { setVolume(+$('vol').value - 2); };
  $('vol-up').onclick = function () { setVolume(+$('vol').value + 2); };

  function loadPlayers() {
    rpc('', ['players', 0, 100]).then(function (r) {
      players = r.players_loop || [];
      var sel = $('player');
      sel.innerHTML = '';
      players.forEach(function (p) {
        var o = document.createElement('option');
        o.value = p.playerid; o.textContent = p.name;
        if (p.playerid === data.player) o.selected = true;
        sel.appendChild(o);
      });
      loadVolume();
    });
  }

  function loadSessions() {
    rpc('', ['audioin', 'sessions']).then(function (r) {
      var ul = $('sessions');
      ul.innerHTML = '';
      sessionsById = {};
      (r.sessions || []).forEach(function (s) {
        sessionsById[s.id] = s;
        var li = document.createElement('li');
        var takes = 0;
        s.parts.forEach(function (p) { takes += p.takes.length; });
        var span = document.createElement('span');
        span.textContent = sessionTitle(s);
        var sub = document.createElement('span'); sub.className = 'sub';
        sub.textContent = sessionDate(s.id) + ' · ' + t('UI_TAKES') + ': ' + takes;
        span.appendChild(sub);
        var b = document.createElement('button'); b.className = 'small'; b.textContent = t('UI_SELECT'); b.title = t('UI_TIP_SELECT_SESSION');
        b.onclick = function () {
          cmd(['session_select', 'id:' + s.id]).then(function (r) {
            if (r && !r.error) { msg(t('UI_SELECTED', [sessionTitle(s)]), 'ok'); window.scrollTo({ top: 0, behavior: 'smooth' }); }
            loadSessions();
          });
        };
        var d = document.createElement('button'); d.className = 'small ghost'; d.textContent = t('UI_DELETE'); d.title = t('UI_TIP_DELETE_ALBUM');
        d.onclick = function () {
          if (!confirm(t('UI_CONFIRM_DELETE_ALBUM', [sessionTitle(s)]))) return;
          if (ed && ed.sid === s.id) closeEditorNow();
          cmd(['session_delete', 'id:' + s.id]).then(function (r) {
            if (r && !r.error) msg(t('UI_ALBUM_DELETED', [sessionTitle(s)]), 'ok');
            loadSessions();
          });
        };
        var btns = document.createElement('span'); btns.className = 'btns';
        btns.appendChild(b); btns.appendChild(d);
        li.appendChild(span); li.appendChild(btns);
        ul.appendChild(li);
      });
    });
  }

  // ---------- buttons ----------
  $('b-open').onclick = function () { spin(this, cmd(['open']), inputOpen); };
  $('in-eq').onchange = function () { var v = this.value; this.blur(); cmd(['eq', 'mode:' + v]); };
  $('b-close').onclick = function () { cmd(['close']); };
  $('b-listen').onclick = function () {
    if (playerListening) {
      var pid = $('player').value;
      rpc(pid, ['stop']).then(function () { playerListening = true; loadPlayerState(); setTimeout(loadPlayerState, 800); });
      return;
    }
    spin(this, cmd(['listen'], true).then(function (r) { setTimeout(loadPlayerState, 500); return r; }));
  };
  $('b-lpause').onclick = function () {
    var pid = $('player').value;
    if (pid) rpc(pid, ['pause']).then(function () { setTimeout(loadPlayerState, 300); });
  };
  $('b-live').onclick = function () { spin(this, cmd(['listen'], true)); };
  $('b-rec').onclick = function () { cmd(['rec_start', 'part:' + $('part').value]).then(loadSessions); };
  $('b-pause').onclick = function () { cmd([state && state.rec && state.rec.state === 'paused' ? 'rec_resume' : 'rec_pause']); };
  $('b-marker').onclick = function () { cmd(['marker'], true); };
  $('b-stop').onclick = function () { cmd(['rec_stop']).then(function () { setTimeout(loadSessions, 2000); }); };
  $('b-next').onclick = function () { cmd(['next_part']); };
  $('part').onchange = function () {
    if (state && state.session) cmd(['session_select', 'id:' + state.session.id, 'part:' + $('part').value]);
  };
  ['s-type', 's-artist', 's-album', 's-year'].forEach(function (id) {
    $(id).addEventListener('input', function () { formDirty = true; });
    $(id).addEventListener('change', function () { formDirty = true; });
  });
  // the source type is saved right away (it decides the sides and the now-playing picture); typed names wait for Save
  $('s-type').addEventListener('change', function () {
    if (state && state.session) cmd(['session_edit', 'id:' + state.session.id, 'type:' + $('s-type').value]).then(loadSessions);
  });
  $('sess-form').onsubmit = function (e) {
    e.preventDefault();
    formDirty = false;
    var args = ['type:' + $('s-type').value, 'artist:' + $('s-artist').value, 'album:' + $('s-album').value, 'year:' + $('s-year').value];
    if (state && state.session) cmd(['session_edit', 'id:' + state.session.id].concat(args)).then(loadSessions);
    else cmd(['session_new'].concat(args)).then(loadSessions);
  };
  // New album: an empty album of the chosen source type; the fields are cleared for the new record or cassette
  $('b-new').onclick = function () {
    cmd(['session_new', 'type:' + $('s-type').value]).then(function (r) {
      if (r && r.error) return;
      ['s-artist', 's-album', 's-year'].forEach(function (id) { $(id).value = ''; });
      formKey = null;
      formDirty = false;
      msg(t('UI_NEW_ALBUM_READY'), 'ok');
      $('s-artist').focus();
      loadSessions();
    });
  };
  document.addEventListener('visibilitychange', function () { if (!document.hidden) { refresh(); meterLoop(); } });

  // ---------- MusicBrainz ----------
  function mbSearch() {
    var ses = state && state.session;
    var args = ['mb_search', 'artist:' + $('s-artist').value, 'album:' + $('s-album').value];
    if (ses) args.push('id:' + ses.id);
    $('mb').hidden = false;
    $('mb-info').textContent = t('UI_MB_SEARCHING');
    $('mb-list').innerHTML = '';
    $('b-mb').classList.add('busy');    // MusicBrainz can take a while when it is busy (the server retries)
    rpc('', ['audioin'].concat(args)).then(function (r) {
      $('b-mb').classList.remove('busy');
      if (r.error) { $('mb-info').textContent = errText(r); return; }
      var list = r.releases || [];
      $('mb-info').textContent = list.length ? t('UI_MB_PICK') + (r.fuzzy ? ' ' + t('UI_MB_FUZZY') : '') + (r.title_only ? ' ' + t('UI_MB_TITLE_ONLY') : '') + (r.band ? ' ' + t('UI_MB_BAND', [r.bands || '']) : '') : t('UI_MB_NONE');
      list.forEach(function (x) {
        var li = document.createElement('li');
        var d = document.createElement('div'); d.className = 'mb-t';
        var a = document.createElement('div'); a.textContent = x.artist + ' - ' + x.title; if (x.match) a.className = 'hit';
        var b = document.createElement('div'); b.className = 'mb-sub';
        b.textContent = [x.formats, x.date, x.country, x.label, x.catno, x.tracks + ' ' + t('UI_TRACKS_N')].filter(Boolean).join(' · ');
        d.appendChild(a); d.appendChild(b);
        var btn = document.createElement('button'); btn.className = 'small'; btn.textContent = t('UI_MB_APPLY'); btn.title = t('UI_TIP_MB_APPLY');
        btn.onclick = function () { mbApply(x.id); };
        li.appendChild(d); li.appendChild(btn);
        $('mb-list').appendChild(li);
      });
    }, function () { $('b-mb').classList.remove('busy'); $('mb-info').textContent = t('ERR_FAILED'); });
  }

  function mbApply(release) {
    var go = function (sid) {
      $('mb-info').textContent = t('UI_MB_SEARCHING');
      rpc('', ['audioin', 'mb_apply', 'id:' + sid, 'release:' + release]).then(function (r) {
        if (r.error) { $('mb-info').textContent = errText(r); return; }
        $('mb-list').innerHTML = '';
        $('mb-info').textContent = t('UI_MB_APPLIED');
        partsKey = null;
        refresh(); loadSessions();
        if (ed && ed.sid === sid) openEditor(sid, ed.take);
        setTimeout(refresh, 3000);    // the cover arrives later
      });
    };
    if (state && state.session) return go(state.session.id);
    rpc('', ['audioin', 'session_new', 'type:' + $('s-type').value]).then(function (r) { if (r.id) go(r.id); });
  }

  $('b-mb').onclick = mbSearch;

  // Album exports: moving the last export into the chosen library folder.
  var exportsKey = null;
  function renderExports(ses) {
    var box = $('exports');
    var list = ses ? ses.exports || [] : [];
    var key = JSON.stringify([ses && ses.id, list]);
    if (key === exportsKey) return;
    exportsKey = key;
    box.innerHTML = '';
    list.forEach(function (x, i) {
      var row = document.createElement('div'); row.className = 'take';
      row.textContent = (x.moved ? t('UI_IN_LIBRARY') : t('UI_EXPORTED')) + ' ' + x.dir + (x.error ? ' (' + (S['ERR_' + String(x.error).toUpperCase()] || x.error) + ')' : '') + ' ';
      var last = i === list.length - 1 || list.slice(i + 1).every(function (y) { return y.moved; });
      if (!x.moved && last) {
        var b = document.createElement('button'); b.className = 'small primary'; b.textContent = t('UI_MOVE'); b.title = t('UI_TIP_MOVE');
        b.onclick = function () { pickLibrary(ses.id, ses.meta, x.dir); };
        row.appendChild(b);
      }
      // an export still in the recordings folder can be deleted to free space (the recording stays)
      if (!x.moved) {
        var del = document.createElement('button'); del.className = 'small'; del.textContent = t('UI_DELETE_RIP'); del.title = t('UI_TIP_DELETE_RIP');
        del.onclick = function () {
          if (!window.confirm(t('UI_CONFIRM_DELETE_RIP', [x.dir]))) return;
          rpc('', ['audioin', 'export_delete', 'id:' + ses.id, 'dir:' + x.dir]).then(function (r) {
            msg(r.error ? errText(r) : t('UI_RIP_DELETED', [x.dir]), r.error ? 'err' : 'ok');
            refresh(); loadSessions();
          }, function () { msg(t('ERR_FAILED')); });
        };
        row.appendChild(del);
      }
      box.appendChild(row);
    });
  }

  // Folder choice for moving the last export of the session into the library (from the album card or the editor).
  // Nothing is overwritten: the server refuses a destination that exists.
  function pickLibrary(sid, meta, dir) {
    window.FolderPicker.open({
      prefix: 'audioin', t: t, artist: (meta || {}).artist || '', name: String(dir).replace(/^.*\//, '').replace(/ \(\d+\)$/, ''),
      rpc: function (args) { return rpc('', args); },
      onPick: function (to, name) {
        if (ed && ed.sid === sid) edStatus(t('UI_MOVING'));
        rpc('', ['audioin', 'move', 'id:' + sid, 'dir:' + to, 'name:' + name]).then(function (r) {
          var text = r.error ? errText(r) : t('UI_MOVE_STARTED', [to + '/' + name]);
          if (ed && ed.sid === sid) edStatus(text, r.error ? 'err' : 'ok'); else msg(text, r.error ? 'err' : 'ok');
          refresh(); loadSessions();
        }, function () { msg(t('ERR_FAILED')); });
      }
    });
  }

  function renderCover(ses) {
    var img = $('s-cover');
    var c = ses && ses.meta && ses.meta.cover;
    if (!c) { img.hidden = true; return; }
    var src = '/plugins/AudioIn/cover/' + ses.id + '.' + c + '.jpg';
    if (img.getAttribute('src') !== src) img.setAttribute('src', src);
    img.hidden = false;
  }

  // ---------- track editor ----------
  // ed: { sid, take, data, tracks, zoom, cursor, sel (track), bsel (selected boundary), drag, dirty, playing }
  // Boundary k = start of track k; k == n = end of the last track.
  var ed = null;
  var HIT = 6;          // px around a boundary for grabbing
  var PREVIEW_S = 10;   // a preview plays this long, then the server stops it
  var previewTimer = null, exportWatch = false;

  // seconds -> "m:ss.s" / "h:mm:ss.s"
  function fmtPrec(s) {
    var d = Math.max(0, Math.round((s || 0) * 10)), ds = d % 10, sec = Math.floor(d / 10) % 60, min = Math.floor(d / 600) % 60, h = Math.floor(d / 36000);
    var tail = (sec < 10 ? '0' : '') + sec + '.' + ds;
    return h ? h + ':' + (min < 10 ? '0' : '') + min + ':' + tail : min + ':' + tail;
  }
  // "m:ss.s", "h:mm:ss.s" or "ss.s" (a comma works too) -> seconds, or null
  function parseTime(v) {
    v = String(v || '').trim().replace(',', '.');
    if (!/^\d+(?::\d{1,2}){0,2}(?:\.\d*)?$/.test(v)) return null;
    var parts = v.split(':'), s = 0;
    for (var i = 0; i < parts.length; i++) {
      var x = parseFloat(parts[i]);
      if (i > 0 && x >= 60) return null;
      s = s * 60 + x;
    }
    return s;
  }

  function edStatus(text, kind) { showMsg($('ed-status'), text, kind); }

  function setDirty(v) {
    ed.dirty = v;
    $('ed-save').textContent = t('UI_ED_SAVE') + (v ? ' *' : '');
  }

  function openEditor(sid, take, after) {
    rpc('', ['audioin', 'take', 'id:' + sid, 'take:' + take, 'points:3000']).then(function (r) {
      if (r.error) { msg(errText(r)); return; }
      var frames = +r.frames, dropped = 0, tracks = [];
      // tracks that lie outside the recording (an old analysis) cannot be saved: they are left out, with a notice
      (r.tracks || []).forEach(function (x) {
        var a = +x.start, b = Math.min(+x.end, frames);
        if (!(a >= 0 && a < frames && b > a)) { dropped++; return; }
        tracks.push({ start: a, end: b, title: x.title || '', keep: x.keep === undefined ? true : !!+x.keep, from: x.from,
          mbid: x.mbid, artist: x.artist, partial: !!x.partial });
      });
      if (!tracks.length) tracks = [{ start: 0, end: frames, title: '', keep: true, from: 'edge' }];
      ed = { sid: sid, take: take, data: r, zoom: 1, cursor: null, sel: 0, bsel: null, drag: null, tracks: tracks, playing: null };
      setDirty(dropped > 0);
      $('editor').hidden = false;
      edHeader();
      drawEd(); renderTracks();
      edStatus(dropped ? t('UI_DROPPED_OUTSIDE', [dropped]) : '');
      if (after) after();
      $('editor').scrollIntoView({ behavior: 'smooth' });
    }, function () { msg(t('ERR_FAILED')); });
  }

  function edHeader() {
    var ses = state && state.session && state.session.id === ed.sid ? state.session : sessionsById[ed.sid];
    $('ed-h').textContent = ses ? sessionTitle(ses) : t('UI_UNTITLED', [sessionDate(ed.sid)]);
    $('ed-sub').textContent = [t('UI_PART') + ' ' + ed.data.part, ed.take, t('UI_RECORDED_AT', [sessionDate(ed.sid)])].join(' · ');
    var r = ed.data, a = r.analysis || {};
    $('ed-info').textContent = fmtTime(r.frames / r.rate) + ' · ' + (r.rate / 1000) + ' kHz' +
      (a.floor_db !== undefined && a.floor_db !== null ? ' · ' + t('UI_FLOOR', [a.floor_db, a.thr_db]) : '') +
      ((r.xruns || []).length ? ' · ' + t('UI_XRUNS') + ': ' + r.xruns.length : '');
  }

  function canvasW() { return Math.max(300, Math.floor($('wave-wrap').clientWidth - 2) * ed.zoom); }
  function cssW() { return parseFloat($('wave').style.width) || canvasW(); }
  function boundFrame(k) { var tr = ed.tracks; return k < tr.length ? tr[k].start : tr[tr.length - 1].end; }
  function clampF(f) { return Math.max(0, Math.min(ed.data.frames, Math.round(f))); }

  // Boundaries: [frame, k]
  function bounds() {
    var b = ed.tracks.map(function (tr, i) { return [tr.start, i]; });
    b.push([ed.tracks[ed.tracks.length - 1].end, ed.tracks.length]);
    return b;
  }

  // keeps the frame in the visible part of the (zoomed) waveform
  function reveal(f) {
    var wrap = $('wave-wrap'), x = f / ed.data.frames * cssW();
    if (x < wrap.scrollLeft + 24 || x > wrap.scrollLeft + wrap.clientWidth - 24) wrap.scrollLeft = Math.max(0, x - wrap.clientWidth / 2);
  }

  function drawEd() {
    if (!ed) return;
    var cv = $('wave'), dpr = window.devicePixelRatio || 1;
    var w = canvasW(), h = 140;
    cv.style.width = w + 'px'; cv.style.height = h + 'px';
    cv.width = w * dpr; cv.height = h * dpr;
    var c = cv.getContext('2d');
    c.setTransform(dpr, 0, 0, dpr, 0, 0);
    var css = getComputedStyle(document.documentElement);
    var col = function (v) { return css.getPropertyValue(v).trim(); };
    c.clearRect(0, 0, w, h);
    var pts = ed.data.points || [], n = pts.length, mid = h / 2;
    var X = function (f) { return f * w / ed.data.frames; };
    ed.tracks.forEach(function (tr, i) {
      if (i === ed.sel) { c.fillStyle = col('--accent'); c.globalAlpha = 0.10; c.fillRect(X(tr.start), 0, X(tr.end) - X(tr.start), h); }
      if (!tr.keep) { c.fillStyle = col('--text'); c.globalAlpha = 0.08; c.fillRect(X(tr.start), 0, X(tr.end) - X(tr.start), h); }
    });
    c.globalAlpha = 1;
    for (var i = 0; i < n; i++) {
      var x = i / n * w, pk = pts[i][0], rm = pts[i][1];
      c.fillStyle = col('--muted'); c.fillRect(x, mid - pk * mid, Math.max(1, w / n), pk * mid * 2);
      c.fillStyle = col('--accent'); c.fillRect(x, mid - rm * mid, Math.max(1, w / n), rm * mid * 2);
    }
    // markers from the recording
    (ed.data.markers || []).forEach(function (m) {
      c.fillStyle = m.kind === 'pause' ? col('--warn') : col('--ok');
      c.beginPath(); var mx = X(m.frame); c.moveTo(mx - 5, 0); c.lineTo(mx + 5, 0); c.lineTo(mx, 8); c.fill();
    });
    (ed.data.xruns || []).forEach(function (f) { c.fillStyle = col('--rec'); c.fillRect(X(f) - 1, h - 8, 2, 8); });
    // boundaries: estimate = warn color, selected = accent and thicker
    bounds().forEach(function (b) {
      var est = b[1] < ed.tracks.length && ed.tracks[b[1]].from === 'estimate';
      var selB = b[1] === ed.bsel;
      c.strokeStyle = selB ? col('--accent') : est ? col('--warn') : col('--rec');
      c.lineWidth = selB ? 4 : 2;
      c.beginPath(); c.moveTo(X(b[0]), 0); c.lineTo(X(b[0]), h); c.stroke();
      if (b[1] < ed.tracks.length) {
        c.fillStyle = col('--text'); c.font = '11px system-ui'; c.fillText(String(b[1] + 1), X(b[0]) + 4, 12);
      }
    });
    if (ed.cursor !== null) {
      c.strokeStyle = col('--text'); c.lineWidth = 1; c.setLineDash([3, 3]);
      c.beginPath(); c.moveTo(X(ed.cursor), 0); c.lineTo(X(ed.cursor), h); c.stroke(); c.setLineDash([]);
    }
    var at = ed.bsel !== null ? t('UI_BOUNDARY_AT', [fmtPrec(boundFrame(ed.bsel) / ed.data.rate)])
      : ed.cursor !== null ? t('UI_CURSOR_AT', [fmtPrec(ed.cursor / ed.data.rate)]) : '';
    $('ed-cursor').textContent = at;
  }

  function evX(e) { var r = $('wave').getBoundingClientRect(); return (e.clientX - r.left) / r.width * ed.data.frames; }

  function nearestBound(f) {
    var px = ed.data.frames / cssW();
    var best = null;
    bounds().forEach(function (b) { var d = Math.abs(b[0] - f) / px; if (d <= HIT && (!best || d < best.d)) best = { d: d, k: b[1] }; });
    return best;
  }

  // moves boundary k (cannot pass the neighbouring boundaries; a track is at least 0.1 s long)
  function setBound(k, f) {
    var tr = ed.tracks, n = tr.length, gap = Math.round(ed.data.rate * 0.1);
    f = clampF(f);
    if (k === 0) tr[0].start = Math.max(0, Math.min(f, tr[0].end - gap));
    else if (k === n) tr[n - 1].end = Math.min(ed.data.frames, Math.max(f, tr[n - 1].start + gap));
    else {
      f = Math.max(tr[k - 1].start + gap, Math.min(f, tr[k].end - gap));
      tr[k - 1].end = f; tr[k].start = f; tr[k].from = 'user';
    }
    setDirty(true);
  }

  function selectBound(k) {
    ed.bsel = k;
    ed.sel = Math.min(k, ed.tracks.length - 1);
  }

  // one step of a boundary (or the cursor when no boundary is selected)
  function nudge(dir, fine) {
    var step = Math.round(ed.data.rate * (fine ? 0.1 : 1)) * dir;
    if (ed.bsel !== null) { setBound(ed.bsel, boundFrame(ed.bsel) + step); reveal(boundFrame(ed.bsel)); }
    else { ed.cursor = clampF((ed.cursor === null ? 0 : ed.cursor) + step); reveal(ed.cursor); }
    drawEd(); syncTable(true);
  }

  $('wave').addEventListener('pointerdown', function (e) {
    if (!ed) return;
    $('wave').focus({ preventScroll: true });
    var f = evX(e), nb = nearestBound(f);
    if (nb) { selectBound(nb.k); ed.drag = nb.k; $('wave').setPointerCapture(e.pointerId); }
    else {
      ed.cursor = clampF(f); ed.bsel = null;
      ed.tracks.forEach(function (tr, i) { if (f >= tr.start && f < tr.end) ed.sel = i; });
    }
    drawEd(); syncTable(true);
  });
  $('wave').addEventListener('pointermove', function (e) {
    if (!ed) return;
    if (ed.drag === null) { $('wave').style.cursor = nearestBound(evX(e)) ? 'ew-resize' : 'crosshair'; return; }
    setBound(ed.drag, evX(e));
    drawEd(); syncTable(true);
  });
  $('wave').addEventListener('pointerup', function () { if (ed) ed.drag = null; });
  $('wave').addEventListener('keydown', function (e) {
    if (!ed) return;
    if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') { e.preventDefault(); nudge(e.key === 'ArrowLeft' ? -1 : 1, e.shiftKey); }
    else if (e.key === ' ') { e.preventDefault(); previewAt(ed.bsel !== null ? boundFrame(ed.bsel) : ed.cursor !== null ? ed.cursor : ed.tracks[ed.sel].start); }
  });

  // ---------- track table ----------
  function timeInput(cls, title) {
    var inp = document.createElement('input');
    inp.type = 'text'; inp.className = 'tm ' + cls; inp.inputMode = 'decimal'; inp.autocomplete = 'off'; inp.spellcheck = false;
    inp.title = title;
    return inp;
  }

  function iconButton(svgPath, tip) {
    var b = document.createElement('button');
    b.type = 'button'; b.className = 'icon sm'; b.title = tip; b.setAttribute('aria-label', tip);
    b.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="' + svgPath + '"/></svg>';
    return b;
  }

  // a typed time is applied to boundary k (start of track i: k = i; length of track i: k = i + 1)
  function applyTyped(inp, k, base) {
    var s = parseTime(inp.value);
    if (s === null) { inp.classList.add('bad'); edStatus(t('UI_BAD_TIME'), 'err'); return; }
    inp.classList.remove('bad');
    setBound(k, base() + s * ed.data.rate);
    reveal(boundFrame(k));
    drawEd(); syncTable(true);
    edStatus('');
  }

  function wireTime(inp, k, base) {
    inp.onfocus = function () { selectBound(k); drawEd(); syncTable(false); };
    inp.onchange = function () { applyTyped(inp, k, base); };
    inp.onkeydown = function (e) {
      if (e.key === 'Enter') { e.preventDefault(); applyTyped(inp, k, base); }
      else if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
        e.preventDefault(); selectBound(k); nudge(e.key === 'ArrowDown' ? -1 : 1, e.shiftKey);
      }
    };
  }

  function renderTracks() {
    var tb = $('ed-tracks');
    tb.innerHTML = '';
    ed.tracks.forEach(function (tr, i) {
      var row = document.createElement('tr');
      var td = function (cls) { var d = document.createElement('td'); if (cls) d.className = cls; row.appendChild(d); return d; };
      td('num').textContent = i + 1;
      var cb = document.createElement('input'); cb.type = 'checkbox'; cb.checked = tr.keep; cb.title = t('UI_TIP_KEEP');
      cb.onchange = function () { tr.keep = cb.checked; setDirty(true); drawEd(); syncTable(true); };
      td().appendChild(cb);
      var st = timeInput('st', t('UI_TIP_START'));
      wireTime(st, i, function () { return 0; });
      td().appendChild(st);
      var ln = timeInput('ln', t('UI_TIP_LENGTH'));
      wireTime(ln, i + 1, function () { return ed.tracks[i].start; });
      td().appendChild(ln);
      var tcell = td();
      var inp = document.createElement('input'); inp.type = 'text'; inp.className = 'title'; inp.value = tr.title || '';
      inp.oninput = function () { tr.title = inp.value; setDirty(true); };
      inp.onfocus = function () { ed.sel = i; drawEd(); syncTable(false); };
      tcell.appendChild(inp);
      if (tr.partial) { var bd = document.createElement('span'); bd.className = 'badge'; bd.textContent = t('UI_PARTIAL'); bd.title = t('UI_TIP_PARTIAL'); tcell.appendChild(bd); }
      var act = td('acts');
      var pl = iconButton('M8 5v14l11-7z', t('UI_TIP_PLAY'));
      pl.onclick = function () { ed.sel = i; selectBound(i); drawEd(); syncTable(false); previewAt(tr.start); };
      act.appendChild(pl);
      if (i > 0) {
        var mg = iconButton('M12 4l-6 6h4v6h4v-6h4zM5 18h14v2H5z', t('UI_TIP_MERGE'));
        mg.onclick = function () {
          ed.tracks[i - 1].end = ed.tracks[i].end; ed.tracks.splice(i, 1);
          ed.sel = i - 1; ed.bsel = null; setDirty(true); renderTracks(); drawEd();
        };
        act.appendChild(mg);
      }
      tb.appendChild(row);
    });
    syncTable(true);
  }

  // table values and highlights from ed.tracks; a field the user is typing in is not overwritten (unless force)
  function syncTable(force) {
    var rows = $('ed-tracks').rows, rate = ed.data.rate, act = document.activeElement;
    for (var i = 0; i < rows.length && i < ed.tracks.length; i++) {
      var tr = ed.tracks[i], row = rows[i];
      row.className = (tr.keep ? '' : 'off') + (i === ed.sel ? ' sel' : '');
      var st = row.querySelector('input.st'), ln = row.querySelector('input.ln');
      if (force || st !== act) st.value = fmtPrec(tr.start / rate);
      if (force || ln !== act) ln.value = fmtPrec((tr.end - tr.start) / rate);
      st.classList.toggle('est', tr.from === 'estimate');
      st.classList.toggle('bsel', ed.bsel === i);
      ln.classList.toggle('bsel', ed.bsel === i + 1);
      if (force) { st.classList.remove('bad'); ln.classList.remove('bad'); }
    }
  }

  // ---------- preview on the selected player ----------
  function playerName() { var o = $('player').options[$('player').selectedIndex]; return o ? o.textContent : ''; }

  function previewAt(frame) {
    if (!ed || frame === null || frame === undefined) return;
    var player = $('player').value;
    if (!player) { edStatus(t('ERR_NO_PLAYER'), 'err'); return; }
    rpc(player, ['audioin', 'preview', 'id:' + ed.sid, 'take:' + ed.take, 'frame:' + Math.round(frame), 'secs:' + PREVIEW_S]).then(function (r) {
      if (r.error) { edStatus(errText(r), 'err'); return; }
      ed.playing = player; $('ed-stop').disabled = false;
      edStatus(t('UI_PREVIEWING', [playerName(), fmtPrec(frame / ed.data.rate), PREVIEW_S]));
      clearTimeout(previewTimer);
      previewTimer = setTimeout(function () { if (ed) { ed.playing = null; $('ed-stop').disabled = true; edStatus(''); } }, (PREVIEW_S + 3) * 1000);
    }, function () { edStatus(t('ERR_FAILED'), 'err'); });
  }

  $('ed-stop').onclick = function () {
    if (!ed || !ed.playing) return;
    clearTimeout(previewTimer);
    rpc(ed.playing, ['audioin', 'preview_stop']).then(function () {
      ed.playing = null; $('ed-stop').disabled = true; edStatus(t('UI_PREVIEW_STOPPED'), 'ok');
    });
  };

  // ---------- save / export ----------
  function badTracks() {
    var f = ed.data.frames, bad = [];
    ed.tracks.forEach(function (tr, i) {
      if (!(tr.start >= 0 && tr.end <= f && tr.end > tr.start) || (i > 0 && tr.start < ed.tracks[i - 1].end)) bad.push(i + 1);
    });
    return bad;
  }

  function saveTracks() {
    var bad = badTracks();
    if (bad.length) { edStatus(t('UI_BAD_TRACKS', [bad.join(', ')]), 'err'); return Promise.resolve(false); }
    var payload = ed.tracks.map(function (tr) { return { start: tr.start, end: tr.end, title: tr.title, keep: tr.keep ? 1 : 0, from: tr.from, mbid: tr.mbid, artist: tr.artist }; });
    $('ed-save').disabled = $('ed-export').disabled = true;
    var done = function () { $('ed-save').disabled = $('ed-export').disabled = false; };
    return rpc('', ['audioin', 'tracks', 'id:' + ed.sid, 'take:' + ed.take, 'tracks:' + JSON.stringify(payload)]).then(function (r) {
      done();
      if (r.error) { edStatus(errText(r), 'err'); return false; }
      setDirty(false);
      return true;
    }, function () { done(); edStatus(t('ERR_FAILED'), 'err'); return false; });
  }

  function keptCount() { return ed.tracks.filter(function (tr) { return tr.keep; }).length; }

  $('ed-save').onclick = function () {
    if (!ed) return;
    edStatus(t('UI_SAVING'));
    saveTracks().then(function (ok) { if (ok) edStatus(t('UI_SAVED_N', [ed.tracks.length, keptCount()]), 'ok'); });
  };

  $('ed-export').onclick = function () {
    if (!ed) return;
    if (!keptCount()) { edStatus(t('UI_NOTHING_TO_EXPORT'), 'err'); return; }
    var sid = ed.sid;
    edStatus(t('UI_SAVING'));
    saveTracks().then(function (ok) {
      if (!ok) return;
      rpc('', ['audioin', 'export', 'id:' + sid]).then(function (r) {
        if (r.error) { edStatus(errText(r), 'err'); return; }
        exportWatch = true;
        edStatus(t('UI_EXPORT_STARTED'));
        refresh();
      }, function () { edStatus(t('ERR_FAILED'), 'err'); });
    });
  };

  function renderExport(x) {
    if (!ed || !exportWatch || !x) return;
    if (x.running) { edStatus(t('UI_EXPORTING') + ' ' + x.done + '/' + x.total + (x.title ? ' · ' + x.title : '')); return; }
    exportWatch = false;
    if (x.ok) {
      var rg = x.replay_gain === 1 ? ' ' + t('UI_RG_ADDED') + (x.replay_gain_note ? ' ' + x.replay_gain_note : '') + '.'
        : x.replay_gain === 0 ? ' ' + t('UI_RG_SKIPPED') + (x.replay_gain_note ? ' (' + x.replay_gain_note + ')' : '') + '.' : '';
      edStatus(t('UI_EXPORT_DONE', [x.total || keptCount(), x.dir]) + rg, 'ok');
      var sid = ed.sid, ses = sessionsById[sid] || (state && state.session) || {};
      var b = document.createElement('button');
      b.type = 'button'; b.className = 'small primary'; b.textContent = t('UI_MOVE'); b.title = t('UI_TIP_MOVE');
      b.style.marginLeft = '8px';
      b.onclick = function () { pickLibrary(sid, ses.meta, x.dir); };
      $('ed-status').appendChild(b);
    }
    else if (x.error) edStatus(errText({ error: x.error }), 'err');
  }

  // ---------- editor buttons ----------
  function closeEditorNow() { $('editor').hidden = true; ed = null; }
  $('ed-close').onclick = function () {
    if (ed && ed.dirty && !window.confirm(t('UI_CONFIRM_DISCARD'))) return;
    $('editor').hidden = true; ed = null;
  };
  function zoom(z) {
    if (!ed) return;
    var focus = ed.bsel !== null ? boundFrame(ed.bsel) : ed.cursor;
    ed.zoom = Math.max(1, Math.min(64, z));
    drawEd();
    if (focus !== null) reveal(focus);
  }
  $('ed-zoom-in').onclick = function () { if (ed) zoom(ed.zoom * 2); };
  $('ed-zoom-out').onclick = function () { if (ed) zoom(ed.zoom / 2); };
  $('ed-add').onclick = function () {
    if (!ed) return;
    if (ed.cursor === null) { edStatus(t('UI_NEED_CURSOR'), 'err'); return; }
    var f = ed.cursor, gap = Math.round(ed.data.rate * 0.1);
    for (var i = 0; i < ed.tracks.length; i++) {
      var tr = ed.tracks[i];
      if (f > tr.start + gap && f < tr.end - gap) {
        ed.tracks.splice(i + 1, 0, { start: f, end: tr.end, title: '', keep: true, from: 'user' });
        tr.end = f; ed.sel = i + 1; ed.bsel = i + 1; ed.cursor = null;
        setDirty(true);
        break;
      }
    }
    renderTracks(); drawEd();
  };
  $('ed-analyze').onclick = function () {
    if (!ed) return;
    if (ed.dirty && !window.confirm(t('UI_CONFIRM_DISCARD'))) return;
    var sid = ed.sid, take = ed.take;
    edStatus(t('UI_ANALYZING'));
    rpc('', ['audioin', 'analyze', 'id:' + sid, 'take:' + take]).then(function (r) {
      if (r.error) { edStatus(errText(r), 'err'); return; }
      openEditor(sid, take, function () { edStatus(t('UI_ANALYZED', [(r.tracks || []).length]), 'ok'); });
    }, function () { edStatus(t('ERR_FAILED'), 'err'); });
  };
  window.addEventListener('resize', function () { if (ed) drawEd(); });
  window.addEventListener('beforeunload', function (e) { if (ed && ed.dirty) { e.preventDefault(); e.returnValue = ''; } });

  loadPlayers();
  loadSessions();
  refresh();
})();
