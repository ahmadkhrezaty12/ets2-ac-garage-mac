// Phone dashboard: reads /events (telemetry from the game) and draws the
// gauges and the map.
(() => {
  const $ = (id) => document.getElementById(id);
  const store = {
    get(k, d) { try { return localStorage.getItem(k) ?? d; } catch { return d; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch {} },
  };

  // ---------- views ----------
  let view = new URLSearchParams(location.search).get("view") || store.get("view", "dash");
  function setView(v) {
    view = v;
    document.body.dataset.view = v;
    store.set('view', v);
    if (v !== 'mirror') store.set('lastView', v);
    for (const b of $('tabs').children) b.classList.toggle('on', b.dataset.v === v);
    if (v === 'map' || v === 'split') { ensureMap(); setTimeout(() => map && map.resize(), 50); }
    if (typeof mirrorView === 'function') mirrorView(v === 'mirror');
  }
  $('tabs').addEventListener('click', (e) => { if (e.target.dataset.v) setView(e.target.dataset.v); });

  // ---------- formatting ----------
  const kmh = (ms) => Math.max(0, Math.round(Math.abs(ms) * 3.6));
  const pad = (n) => String(n).padStart(2, '0');
  const hm = (mins) => {
    if (!isFinite(mins)) return '–';
    const neg = mins < 0; mins = Math.abs(Math.round(mins));
    return (neg ? '-' : '') + Math.floor(mins / 60) + ':' + pad(mins % 60);
  };
  const days = ['الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];
  const clock = (gameMins) => pad(Math.floor(gameMins / 60) % 24) + ':' + pad(gameMins % 60);
  const euro = (n, sign = '') => '\u2066' + sign + '€' + Math.round(n).toLocaleString('en-US') + '\u2069';
  function gearText(t) {
    const g = t.dgear;
    if (g > 0) return String(g);
    if (g < 0) return 'R' + (-g);
    return 'N';
  }
  function set(id, text) { const el = $(id); if (el.textContent !== text) el.textContent = text; }
  function lamp(id, on) { $(id).classList.toggle('on', !!on); }

  // ---------- RPM bar ----------
  const SEG = 22;
  const rpmbar = $('rpmbar');
  for (let i = 0; i < SEG; i++) rpmbar.appendChild(document.createElement('i'));

  // ---------- events (fines, tolls, deliveries) ----------
  const offences = {
    crash: 'حادث', avoid_sleeping: 'ما نمت', wrong_way: 'عكس السير', speeding_camera: 'كاميرا سرعة',
    no_lights: 'بلا أضواء', red_signal: 'قطعت الإشارة', speeding: 'سرعة زايدة', avoid_weighing: 'هربت من الميزان',
    illegal_trailer: 'مقطورة مخالفة', avoid_inspection: 'هربت من التفتيش', illegal_border_crossing: 'حدود بلا إذن',
    hard_shoulder_violation: 'مشيت عالكتف', damaged_vehicle_usage: 'شاحنة معطوبة', generic: 'مخالفة',
  };
  let lastSeq = null, toastTimer = 0;
  function toast(text, kind) {
    const el = $('toast');
    el.textContent = text; el.className = 'toast ' + (kind || ''); el.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { el.hidden = true; }, 6000);
    if (navigator.vibrate) navigator.vibrate(kind === 'bad' ? [200, 100, 200] : 120);
  }
  function handleEvent(e) {
    if (!e) return;
    if (lastSeq === null) { lastSeq = e.seq; return; }
    if (e.seq === lastSeq) return;
    lastSeq = e.seq;
    switch (e.kind) {
      case 'player.fined': toast(`🚨 مخالفة: ${offences[e.text] || e.text}  ${euro(e.amount, '−')}`, 'bad'); break;
      case 'player.tollgate.paid': toast(`🛣️ رسوم طريق ${euro(e.amount, '−')}`); break;
      case 'job.delivered': toast(`✅ تم التسليم  ${euro(e.amount, '+')}`, 'good'); break;
      case 'job.cancelled': toast(`❌ انلغت المهمة  ${euro(e.amount, '−')}`, 'bad'); break;
      case 'player.use.ferry': toast(`⛴️ عبّارة إلى ${e.text}  ${euro(e.amount, '−')}`); break;
      case 'player.use.train': toast(`🚆 قطار إلى ${e.text}  ${euro(e.amount, '−')}`); break;
    }
  }

  // ---------- render ----------
  let last = null;
  function render(t) {
    const speed = kmh(t.speed);
    const limit = t.limit > 0.5 ? kmh(t.limit) : 0;
    const over = limit && speed > limit + 2;

    set('speed', String(speed)); $('speed').classList.toggle('over', !!over);
    set('mspeed', String(speed)); $('mspeed').classList.toggle('over', !!over);
    set('limitv', limit ? String(limit) : '–');
    $('limit').classList.toggle('none', !limit); $('limit').classList.toggle('over', !!over);
    set('mlimit', limit ? String(limit) : ''); $('mlimit').classList.toggle('none', !limit);
    $('cruise').classList.toggle('on', t.cruise > 0.5); set('cruisev', t.cruise > 0.5 ? String(kmh(t.cruise)) : '');

    const g = gearText(t);
    set('gear', g); set('mgear', g);
    set('rpm', String(Math.round(t.rpm)));
    const max = t.rpmMax > 0 ? t.rpmMax : 2500;
    const lit = Math.round(Math.min(1, t.rpm / max) * SEG);
    [...rpmbar.children].forEach((el, i) => {
      el.className = i < lit ? (i / SEG > 0.86 ? 'r' : i / SEG > 0.7 ? 'y' : 'g') : '';
    });

    const pct = t.fuelCap > 0 ? Math.round((t.fuel / t.fuelCap) * 100) : 0;
    set('fuelpct', String(pct)); $('fuelbar').style.width = pct + '%';
    $('fuelbar').parentElement.parentElement.classList.toggle('warn', !!t.fuelWarn || pct < 12);
    set('range', String(Math.round(t.fuelRange)));
    set('avg', (t.fuelAvg * 100).toFixed(1));

    // lamps
    lamp('L-lb', t.lb); lamp('L-rb', t.rb); lamp('L-low', t.low); lamp('L-high', t.high);
    lamp('L-pbrake', t.pbrake); lamp('L-mbrake', t.mbrake); lamp('L-beacon', t.beacon);
    lamp('L-hazard', t.hazard); lamp('L-air', t.airWarn);
    lamp('L-ret', t.retarder > 0); set('L-ret', 'R' + t.retarder);

    // clock & rest
    if (t.gameTime) set('clock', days[Math.floor(t.gameTime / 1440) % 7] + ' ' + clock(t.gameTime));
    set('rest', t.rest > 0 ? hm(t.rest) : t.rest < 0 ? 'نام هلق!' : '–');
    $('rest').className = (t.rest > 0 ? 'ltr ' : '') + (t.rest < 0 || (t.rest > 0 && t.rest < 60) ? 'bad' : t.rest > 0 && t.rest < 180 ? 'warn' : '');

    // wear
    const w = t.wear || {};
    const tw = Math.round(Math.max(w.engine || 0, w.trans || 0, w.cabin || 0, w.chassis || 0, w.wheels || 0) * 100);
    set('wear', tw + '%'); $('wear').className = 'ltr ' + (tw >= 25 ? 'bad' : tw >= 10 ? 'warn' : '');
    const cd = Math.round((w.cargo || 0) * 100);
    set('cdmg', t.job ? cd + '%' : '–'); $('cdmg').className = 'ltr ' + (cd >= 10 ? 'bad' : cd >= 3 ? 'warn' : '');
    set('water', t.water ? Math.round(t.water) + '°' : '–');
    set('truck', t.truck && t.truck.trim() ? '🚛 ' + t.truck : '');

    // job + navigation
    const navKm = t.navDist > 0 ? (t.navDist / 1000) : 0;
    set('navd', navKm ? (navKm >= 100 ? Math.round(navKm) : navKm.toFixed(1)) : '–');
    // navigation.time is in seconds; the game shows it scaled to game time
    const etaMins = t.navTime > 0 ? t.gameTime + t.navTime / 60 : NaN;
    set('eta', isFinite(etaMins) ? clock(Math.round(etaMins)) : '–');
    const j = t.job;
    if (j) {
      set('from', j.from || '—'); set('fromCo', j.fromCo || '');
      set('to', j.to || '—'); set('toCo', j.toCo || '');
      set('cargo', `📦 ${j.cargo}${j.mass ? ' · ' + (j.mass / 1000).toFixed(1) + ' طن' : ''}${j.km ? ' · ' + j.km + ' كم' : ''}`);
      set('income', j.income ? euro(j.income) : '–');
      const hasDue = j.due > 0 && j.due < 4000000000;
      const left = hasDue ? j.due - t.gameTime : NaN;
      set('due', hasDue ? hm(left) : 'بلا وقت');
      $('due').classList.toggle('late', hasDue && left < 0);
    } else {
      set('from', '—'); set('fromCo', ''); set('to', '—'); set('toCo', '');
      set('cargo', 'ما في مهمة هلق'); set('income', '–'); set('due', '–');
    }
    $('mnav').innerHTML = j
      ? `${escapeHtml(j.to)} · <b class="ltr">${navKm ? (navKm >= 100 ? Math.round(navKm) : navKm.toFixed(1)) + ' كم' : '–'}</b>`
      : (navKm ? `<b class="ltr">${navKm.toFixed(1)} كم</b>` : '');

    handleEvent(t.event);
    updateMap(t);
  }
  function escapeHtml(s) {
    return String(s || '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  }

  // ---------- connection ----------
  const offline = $('offline');
  function showOffline(msg) { set('offline-msg', msg); offline.hidden = false; }
  let es = null, lastData = 0;
  function connect() {
    if (es) es.close();
    es = new EventSource('events');
    es.onmessage = (m) => {
      lastData = Date.now();
      let d; try { d = JSON.parse(m.data); } catch { return; }
      if (d.age < 0 || d.age > 3 || !d.t || !d.t.v) {
        showOffline(d.age < 0 ? 'ناطر اللعبة…' : 'اللعبة مسكّرة أو بالقائمة');
        return;
      }
      offline.hidden = true;
      last = d.t;
      render(d.t);
    };
    es.onerror = () => showOffline('انقطع الاتصال بالماك… عم حاول من جديد');
  }
  setInterval(() => { if (Date.now() - lastData > 5000) { showOffline('انقطع الاتصال بالماك… عم حاول من جديد'); connect(); } }, 5000);

  // ---------- keep the screen awake ----------
  // Wake Lock needs https, which a LAN page doesn't have, so fall back to a
  // silent looping video (the trick NoSleep.js uses).
  let wakeOk = false;
  async function keepAwake() {
    try {
      if ('wakeLock' in navigator && window.isSecureContext) {
        await navigator.wakeLock.request('screen');
        wakeOk = true;
      }
    } catch {}
    if (!wakeOk) {
      const v = document.createElement('video');
      v.setAttribute('playsinline', ''); v.setAttribute('muted', ''); v.muted = true; v.loop = true;
      v.src = 'wake.mp4';
      v.style.cssText = 'position:fixed;width:1px;height:1px;opacity:0;pointer-events:none';
      document.body.appendChild(v);
      try { await v.play(); wakeOk = true; } catch {}
    }
    if (wakeOk) { $('wake').textContent = 'الشاشة رح تضل شاعلة ✓'; if (last) offline.hidden = true; }
    await enterFullscreen();
  }
  // ---------- full screen ----------
  const fsElement = () => document.fullscreenElement || document.webkitFullscreenElement;
  async function enterFullscreen() {
    const el = document.documentElement;
    try {
      if (!fsElement()) {
        if (el.requestFullscreen) await el.requestFullscreen({ navigationUI: 'hide' });
        else if (el.webkitRequestFullscreen) el.webkitRequestFullscreen();
      }
      if (screen.orientation && screen.orientation.lock) await screen.orientation.lock('landscape').catch(() => {});
    } catch {}
  }
  async function toggleFullscreen() {
    if (fsElement()) {
      try { (document.exitFullscreen || document.webkitExitFullscreen).call(document); } catch {}
    } else {
      await enterFullscreen();
    }
  }
  $('fs').addEventListener('click', (e) => { e.stopPropagation(); toggleFullscreen(); });
  const fsChanged = () => { $('fs').classList.toggle('on', !!fsElement()); setTimeout(() => map && map.resize(), 200); };
  document.addEventListener('fullscreenchange', fsChanged);
  document.addEventListener('webkitfullscreenchange', fsChanged);

  $('wake').addEventListener('click', keepAwake);
  // Browsers only start the video after a touch, so the first touch anywhere does it.
  document.addEventListener('click', () => { if (!wakeOk) keepAwake(); }, { once: true });
  document.addEventListener('visibilitychange', () => { if (!document.hidden && wakeOk && 'wakeLock' in navigator && window.isSecureContext) navigator.wakeLock.request('screen').catch(() => {}); });

  // ---------- map ----------
  let map = null, marker = null, mapReady = false, destMarker = null;

  // ---------- destination (from TruckSim Maps' place list) ----------
  // The game only gives the destination's names, so look the company up by
  // city + company name; fall back to the city itself.
  let places = null, destKey = '', destLL = null, destAt = 0;
  fetch('places.geojson').then((r) => r.json()).then((d) => { places = d.features; }).catch(() => {});
  const norm = (s) => String(s || '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z0-9]/g, '');
  function findDest(job) {
    if (!places || !job || !job.to) return null;
    const city = norm(job.to), co = norm(job.toCo);
    const inCity = places.filter((f) => f.properties.city && norm(f.properties.city.name) === city);
    const company = inCity.find((f) => f.properties.type === 'company' && (norm(f.properties.label) === co || norm(f.properties.sprite) === co))
      || inCity.find((f) => f.properties.type === 'company' && co && (norm(f.properties.label).includes(co) || co.includes(norm(f.properties.label))));
    const cityPt = places.find((f) => f.properties.type === 'city' && norm(f.properties.label) === city);
    const hit = company || cityPt || inCity[0];
    return hit ? hit.geometry.coordinates : null;
  }
  let follow = store.get('follow', 'heading'); // heading | north | free
  let trail = [], trailAt = 0;
  const followIcons = { heading: '⬆', north: 'N' };

  function mapStyle() {
    const origin = location.origin;
    const area = ['match', ['get', 'color'],
      0, 'hsl(210, 6%, 30%)', 1, 'hsl(38, 18%, 24%)', 2, 'hsl(38, 18%, 19%)', 3, 'hsl(143, 18%, 19%)',
      4, 'hsl(0, 70%, 25%)', 5, 'hsl(107, 40%, 24%)', 6, 'hsl(201, 45%, 28%)', 7, 'hsl(53, 60%, 33%)', 8, 'hsl(267, 35%, 32%)',
      '#333'];
    const roadColor = ['match', ['get', 'roadType'],
      'freeway', '#c9a227', 'divided', '#8d96a3', 'local', '#6c737d', 'no_vehicles', '#4a4f57', '#6c737d'];
    const caseColor = ['match', ['get', 'roadType'],
      'freeway', '#5a4712', 'divided', '#2f343b', 'local', '#24282e', '#24282e'];
    const width = ['interpolate', ['exponential', 1.6], ['zoom'],
      5, 0.6, 8, 1.4, 10, 2.6, 12, 5, 14, 11, 16, 26, 18, 60];
    const isRoad = ['all', ['==', ['geometry-type'], 'LineString'], ['==', ['get', 'type'], 'road'],
      ['!=', ['get', 'roadType'], 'train'], ['!=', ['get', 'hidden'], true]];
    return {
      version: 8,
      glyphs: 'https://fonts.openmaptiles.org/{fontstack}/{range}.pbf',
      sources: {
        world: { type: 'vector', url: `pmtiles://${origin}/tiles/world.pmtiles` },
        ets2: { type: 'vector', url: `pmtiles://${origin}/tiles/ets2.pmtiles` },
        trail: { type: 'geojson', data: { type: 'Feature', geometry: { type: 'LineString', coordinates: [] } } },
        dest: { type: 'geojson', data: { type: 'FeatureCollection', features: [] } },
      },
      layers: [
        { id: 'bg', type: 'background', paint: { 'background-color': '#16191e' } },
        { id: 'water', type: 'fill', source: 'world', 'source-layer': 'water', paint: { 'fill-color': '#1f2c45' } },
        { id: 'areas', type: 'fill', source: 'ets2', 'source-layer': 'ets2',
          filter: ['all', ['==', ['geometry-type'], 'Polygon'], ['==', ['get', 'type'], 'mapArea']],
          layout: { 'fill-sort-key': ['get', 'zIndex'] }, paint: { 'fill-color': area } },
        { id: 'prefabs', type: 'fill', source: 'ets2', 'source-layer': 'ets2',
          filter: ['all', ['==', ['geometry-type'], 'Polygon'], ['==', ['get', 'type'], 'prefab']],
          layout: { 'fill-sort-key': ['get', 'zIndex'] }, paint: { 'fill-color': area } },
        { id: 'countries', type: 'line', source: 'world', 'source-layer': 'countries',
          paint: { 'line-color': '#3a4150', 'line-width': 1.5 } },
        { id: 'roads-case', type: 'line', source: 'ets2', 'source-layer': 'ets2', filter: isRoad,
          layout: { 'line-join': 'round', 'line-cap': 'round' },
          paint: { 'line-color': caseColor, 'line-gap-width': width, 'line-width': ['interpolate', ['linear'], ['zoom'], 8, 0.5, 14, 2] } },
        { id: 'roads', type: 'line', source: 'ets2', 'source-layer': 'ets2', filter: isRoad,
          layout: { 'line-join': 'round', 'line-cap': 'round' },
          paint: { 'line-color': roadColor, 'line-width': width } },
        { id: 'ferries', type: 'line', source: 'ets2', 'source-layer': 'ets2',
          filter: ['all', ['==', ['geometry-type'], 'LineString'], ['==', ['get', 'type'], 'ferry']],
          paint: { 'line-color': '#3b5a8f', 'line-width': 1, 'line-dasharray': [3, 3] } },
        { id: 'dest-line', type: 'line', source: 'dest', layout: { 'line-cap': 'round' },
          paint: { 'line-color': '#ff5fa2', 'line-width': 4, 'line-opacity': 0.9, 'line-dasharray': [1, 1.6] } },
        { id: 'trail', type: 'line', source: 'trail', layout: { 'line-cap': 'round', 'line-join': 'round' },
          paint: { 'line-color': '#ffcc33', 'line-opacity': 0.55, 'line-width': ['interpolate', ['linear'], ['zoom'], 6, 2, 14, 6] } },
        { id: 'cities', type: 'symbol', source: 'ets2', 'source-layer': 'ets2',
          filter: ['all', ['==', ['geometry-type'], 'Point'], ['==', ['get', 'type'], 'city']],
          layout: { 'text-field': ['get', 'name'], 'text-font': ['Klokantech Noto Sans Bold'],
            'text-size': ['interpolate', ['linear'], ['zoom'], 5, 11, 9, 15, 12, 18], 'symbol-sort-key': ['get', 'scaleRank'] },
          paint: { 'text-color': '#e9edf2', 'text-halo-color': '#0b0d10', 'text-halo-width': 1.6 } },
        { id: 'country-names', type: 'symbol', source: 'ets2', 'source-layer': 'ets2', maxzoom: 7,
          filter: ['all', ['==', ['geometry-type'], 'Point'], ['==', ['get', 'type'], 'country']],
          layout: { 'text-field': ['get', 'name'], 'text-font': ['Klokantech Noto Sans Regular'], 'text-size': 14,
            'text-transform': 'uppercase', 'text-letter-spacing': 0.2 },
          paint: { 'text-color': '#8a94a3', 'text-halo-color': '#0b0d10', 'text-halo-width': 1.2 } },
      ],
    };
  }

  function ensureMap() {
    if (map) return;
    const protocol = new pmtiles.Protocol();
    maplibregl.addProtocol('pmtiles', protocol.tile);
    map = new maplibregl.Map({
      container: 'map', style: mapStyle(), center: [10, 50], zoom: Number(new URLSearchParams(location.search).get('z') || store.get('zoom', 9.5)) || 9.5,
      attributionControl: { compact: true, customAttribution: 'TruckSim Maps' },
      pitchWithRotate: false, dragRotate: false, fadeDuration: 0,
    });
    window.__map = map;
    window.__dbg = () => ({ follow, view, mapReady, pos: last && last.pos });
    map.touchZoomRotate.disableRotation();
    const el = document.createElement('div');
    el.className = 'truck-marker';
    el.innerHTML = '<svg viewBox="0 0 40 40" width="34" height="34"><circle cx="20" cy="20" r="18" fill="rgba(255,204,51,.18)"/><path d="M20 5 L31 33 L20 26 L9 33 Z" fill="#ffcc33" stroke="#111" stroke-width="2" stroke-linejoin="round"/></svg>';
    marker = new maplibregl.Marker({ element: el, rotationAlignment: 'map' }).setLngLat([10, 50]).addTo(map);
    const flag = document.createElement('div');
    flag.className = 'dest-flag';
    flag.textContent = '🏁';
    destMarker = new maplibregl.Marker({ element: flag, anchor: 'bottom' }).setLngLat([10, 50]);
    // 'style.load' comes as soon as the style is parsed; 'load' waits for every
    // tile and never comes while the trail keeps updating.
    map.on('style.load', () => { mapReady = true; if (last) updateMap(last, true); });
    map.on('dragstart', () => { follow = 'free'; $('recenter').hidden = false; });
    map.on('zoomend', () => store.set('zoom', map.getZoom().toFixed(2)));
    $('follow').textContent = followIcons[follow] || '⬆';
  }

  function bearingOf(t) { return ((1 - (t.heading || 0)) * 360) % 360; }

  function updateMap(t, force) {
    if (!map || view === 'dash' || !t.pos) return;
    if (!mapReady) return;
    const ll = ets2ToLngLat(t.pos[0], t.pos[2]);
    const brg = bearingOf(t);
    marker.setLngLat(ll).setRotation(brg);

    const lastPt = trail[trail.length - 1];
    if (!lastPt || Math.hypot(lastPt[0] - ll[0], lastPt[1] - ll[1]) > 0.0004) {
      trail.push(ll);
      if (trail.length > 600) trail.shift();
    }
    if (Date.now() - trailAt > 1000 && trail.length > 1) {
      trailAt = Date.now();
      const src = map.getSource('trail');
      if (src) src.setData({ type: 'Feature', geometry: { type: 'LineString', coordinates: trail } });
    }

    const j = t.job;
    const key = j ? j.to + '|' + j.toCo : '';
    if (key !== destKey && places) {
      destKey = key;
      destLL = findDest(j);
      if (destLL) destMarker.setLngLat(destLL).addTo(map); else destMarker.remove();
    }
    const dsrc = map.getSource('dest');
    if (dsrc && Date.now() - destAt > 1000) {  // once a second is plenty
      destAt = Date.now();
      dsrc.setData({ type: 'FeatureCollection', features: destLL
        ? [{ type: 'Feature', geometry: { type: 'LineString', coordinates: [ll, destLL] } }] : [] });
    }

    if (follow === 'free' && !force) return;
    const h = map.getContainer().clientHeight;
    const padding = follow === 'heading' ? { top: h * 0.4, bottom: 0, left: 0, right: 0 } : { top: 0, bottom: 0, left: 0, right: 0 };
    map.jumpTo({ center: ll, bearing: follow === 'heading' ? brg : 0, padding });
  }

  $('zin').addEventListener('click', () => map && map.zoomTo(map.getZoom() + 1, { duration: 250 }));
  $('zout').addEventListener('click', () => map && map.zoomTo(map.getZoom() - 1, { duration: 250 }));
  $('follow').addEventListener('click', () => {
    follow = follow === 'heading' ? 'north' : 'heading';
    store.set('follow', follow);
    $('follow').textContent = followIcons[follow];
    $('recenter').hidden = true;
    if (last) updateMap(last, true);
  });
  $('recenter').addEventListener('click', () => {
    follow = store.get('follow', 'heading'); if (follow === 'free') follow = 'heading';
    $('recenter').hidden = true;
    if (last) updateMap(last, true);
  });

  // ---------- mirror: live piece of the game screen from MirrorCam (:8801) ----------
  const MIRROR = `${location.protocol}//${location.hostname}:8801`;
  let side = store.get('mside', 'left');
  let flips = {};
  try { flips = JSON.parse(store.get('mflip', '{}')) || {}; } catch {}
  const mimg = $('mirrorImg');
  let regions = {};
  async function loadRegions() {
    try { regions = await (await fetch(MIRROR + '/regions', { cache: 'no-store' })).json(); } catch { regions = null; }
  }
  async function showSide() {
    for (const b of document.querySelectorAll('.mirror-bar [data-side]')) b.classList.toggle('on', b.dataset.side === side);
    mimg.classList.toggle('flip', !!flips[side]);
    await loadRegions();
    const empty = $('mirrorEmpty');
    if (regions === null) {
      mimg.removeAttribute('src');
      empty.hidden = false;
      empty.firstElementChild.textContent = 'برنامج المراية مش شغّال عالماك.';
      empty.lastElementChild.textContent = 'شغّله من الكراج (مفتاح شاشة الموبايل).';
    } else if (!regions[side]) {
      mimg.removeAttribute('src');
      empty.hidden = false;
      empty.firstElementChild.textContent = 'ما حدّدت مكان هالمراية لسا.';
      empty.lastElementChild.textContent = 'وقّف اللعبة (Esc) وإنت بكاميرا الكابينة، وبعدين اكبس «حدّد».';
    } else {
      empty.hidden = true;
      mimg.src = `${MIRROR}/stream/${side}.mjpg?t=${Date.now()}`;
    }
  }
  function mirrorView(on) {
    if (on) showSide(); else { mimg.removeAttribute('src'); $('picker').hidden = true; }
  }
  // the stream sometimes drops (game restarted, Mac asleep): retry
  mimg.addEventListener('error', () => { if (view === 'mirror' && mimg.getAttribute('src')) setTimeout(showSide, 2000); });
  document.querySelector('.mirror-bar').addEventListener('click', (e) => {
    const b = e.target.closest('button'); if (!b) return;
    if (b.dataset.side) { side = b.dataset.side; store.set('mside', side); showSide(); }
  });
  // tap the picture to show the buttons for a few seconds
  let barTimer = 0;
  $('mirror').addEventListener('click', (e) => {
    const bar = document.querySelector('.mirror-bar');
    bar.classList.add('show'); clearTimeout(barTimer);
    barTimer = setTimeout(() => bar.classList.remove('show'), 4000);
  });
  $('mflip').addEventListener('click', () => { flips[side] = !flips[side]; store.set('mflip', JSON.stringify(flips)); mimg.classList.toggle('flip', !!flips[side]); });
  $('mback').addEventListener('click', () => setView(store.get('lastView', 'dash')));

  // picking the region on a snapshot of the game screen
  let selStart = null, selRect = null;
  const snap = $('snap'), sel = $('sel');
  async function takeSnapshot() {
    $('psave').disabled = true; sel.hidden = true; selRect = null;
    snap.src = `${MIRROR}/snapshot.jpg?t=${Date.now()}`;
  }
  snap.addEventListener('error', () => { $('picker').querySelector('.picker-head').textContent = 'ما قدرت آخد صورة للشاشة: اسمح لـ MirrorCam بتسجيل الشاشة عالماك.'; });
  snap.addEventListener('load', () => { $('picker').querySelector('.picker-head').textContent = 'اسحب بإصبعك مستطيل حوالين المراية'; });
  $('mpick').addEventListener('click', (e) => { e.stopPropagation(); mimg.removeAttribute('src'); $('picker').hidden = false; takeSnapshot(); });
  $('pretake').addEventListener('click', takeSnapshot);
  $('pcancel').addEventListener('click', () => { $('picker').hidden = true; showSide(); });
  const stage = $('pstage');
  const rel = (e) => {
    const r = snap.getBoundingClientRect();
    return { x: Math.min(1, Math.max(0, (e.clientX - r.left) / r.width)), y: Math.min(1, Math.max(0, (e.clientY - r.top) / r.height)), r };
  };
  stage.addEventListener('pointerdown', (e) => { selStart = rel(e); stage.setPointerCapture(e.pointerId); });
  stage.addEventListener('pointermove', (e) => {
    if (!selStart) return;
    const p = rel(e), r = p.r, sr = stage.getBoundingClientRect();
    const x = Math.min(selStart.x, p.x), y = Math.min(selStart.y, p.y), w = Math.abs(p.x - selStart.x), h = Math.abs(p.y - selStart.y);
    selRect = { x, y, w, h };
    Object.assign(sel.style, { left: (r.left - sr.left + x * r.width) + 'px', top: (r.top - sr.top + y * r.height) + 'px', width: w * r.width + 'px', height: h * r.height + 'px' });
    sel.hidden = false;
  });
  stage.addEventListener('pointerup', () => { selStart = null; $('psave').disabled = !(selRect && selRect.w > 0.01 && selRect.h > 0.01); });
  $('psave').addEventListener('click', async () => {
    if (!selRect) return;
    const q = new URLSearchParams({ x: selRect.x.toFixed(4), y: selRect.y.toFixed(4), w: selRect.w.toFixed(4), h: selRect.h.toFixed(4) });
    try { await fetch(`${MIRROR}/region/${side}?${q}`, { method: 'POST' }); } catch {}
    $('picker').hidden = true;
    showSide();
  });

  setView(view);
  connect();
})();

// ?debug: show map internals on screen (for headless testing)
if (new URLSearchParams(location.search).has('debug')) {
  const pre = document.createElement('pre');
  pre.style.cssText = 'position:fixed;left:60px;top:50px;z-index:99;background:#000c;color:#0f0;font-size:11px;margin:0;padding:6px;direction:ltr;max-width:70vw;white-space:pre-wrap';
  document.body.appendChild(pre);
  const errs = [];
  setTimeout(() => window.__map && window.__map.on('error', (e) => errs.push(String(e.error && e.error.message))), 100);
  setInterval(() => {
    const m = window.__map; if (!m) return;
    let f = {}; try { for (const x of m.querySourceFeatures('ets2', { sourceLayer: 'ets2' })) f[x.properties.type] = (f[x.properties.type] || 0) + 1; } catch (e) { f = String(e); }
    pre.textContent = JSON.stringify({ layers: (m.getStyle().layers||[]).map(l=>l.id).join(','), ...window.__dbg(), z: m.getZoom().toFixed(2), c: m.getCenter(), style: m.isStyleLoaded(), tiles: m.areTilesLoaded(), f, errs }, null, 0);
  }, 500);
}
