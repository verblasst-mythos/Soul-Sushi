/* Soul Sushi – Kundenprofil + Adventskalender */
(function () {
  const $ = id => document.getElementById(id);
  const esc = v => String(v == null ? '' : v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const post = async (url, body) => {
    const r = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
    const d = await r.json().catch(() => ({}));
    if (!r.ok) throw new Error(d.error || 'Fehler');
    return d;
  };
  const toast = m => { const t = $('toast'); t.textContent = m; t.style.display = 'block'; setTimeout(() => t.style.display = 'none', 3500); };
  const store = {
    get: k => { try { return sessionStorage.getItem(k); } catch (e) { return null; } },
    set: (k, v) => { try { sessionStorage.setItem(k, v); } catch (e) {} },
    del: k => { try { sessionStorage.removeItem(k); } catch (e) {} }
  };

  let me = null, pw = '', advent = null, appts = [];
  const XP_DOOR = 25, XP_APPT = 50, XP_PER_LEVEL = 100;

  function fmtDate(s) { const d = new Date(s); return isNaN(d) ? esc(s) : d.toLocaleDateString('de-DE'); }

  async function start() {
    try { me = JSON.parse(store.get('soulSushiCustomer') || 'null'); } catch (e) { me = null; }
    pw = store.get('soulSushiPw') || '';
    if (!me || !pw) { $('loginBox').hidden = false; return; }
    $('loginBox').hidden = true; $('profile').hidden = false; $('logoutBtn').hidden = false;
    renderHero();
    await Promise.all([loadAdvent(), loadAppts()]);
    renderAll();
  }

  $('loginForm').addEventListener('submit', async e => {
    e.preventDefault();
    $('lErr').hidden = true;
    try {
      const d = await post('/api/customer/login', { username: $('lUser').value.trim(), password: $('lPw').value });
      store.set('soulSushiCustomer', JSON.stringify(d.customer)); store.set('soulSushiPw', $('lPw').value);
      start();
    } catch (err) { $('lErr').textContent = err.message; $('lErr').hidden = false; }
  });
  $('logoutBtn').addEventListener('click', () => { store.del('soulSushiCustomer'); store.del('soulSushiPw'); location.href = 'index.html'; });

  async function loadAdvent() {
    try { advent = await post('/api/advent/state', { username: me.username, password: pw }); }
    catch (e) { advent = null; toast('Adventskalender: ' + e.message); }
  }
  async function loadAppts() {
    try { appts = (await post('/api/appointments/mine', { username: me.username, password: pw })).appointments || []; }
    catch (e) { appts = []; }
  }

  function renderHero() {
    $('heroName').textContent = me.username;
    $('avatar').textContent = me.username.split(/[\s._-]+/).map(w => w[0]).join('').slice(0, 2).toUpperCase();
    const vip = me.vipStatus && me.vipStatus !== 'Kein' ? me.vipStatus : null;
    $('chips').innerHTML =
      (vip ? `<span class="pf-chip gold">${esc(vip)}</span>` : '') +
      (me.isStammkunde ? '<span class="pf-chip gold">Stammkunde</span>' : '') +
      (me.discount ? `<span class="pf-chip">${esc(me.discount)} % Rabatt</span>` : '') +
      (me.hasHausverbot ? '<span class="pf-chip red">Hausverbot</span>' : '');
    $('hvNote').hidden = !me.hasHausverbot;
    if (vip && me.vipUntil) {
      const days = Math.ceil((Number(me.vipUntil) - Date.now()) / 86400000);
      $('vipNote').hidden = false;
      $('vipNote').textContent = `Dein ${vip} ist gültig bis ${new Date(Number(me.vipUntil)).toLocaleDateString('de-DE')}` + (days <= 7 ? ` – noch ${Math.max(days, 0)} Tag(e).` : '.');
    }
  }

  function renderAll() {
    const doors = (advent && advent.doors) || [];
    const opened = doors.filter(d => d.opened);
    const open = opened.filter(d => !d.redeemed);
    const readyCount = doors.filter(d => d.canOpen).length;
    const accepted = appts.filter(a => a.status === 'Akzeptiert').length;

    // Level / XP
    const xp = opened.length * XP_DOOR + accepted * XP_APPT;
    const lvl = Math.floor(xp / XP_PER_LEVEL) + 1, inLvl = xp % XP_PER_LEVEL;
    $('lvlName').textContent = 'Level ' + lvl; $('lvlNum').textContent = lvl;
    $('lvlBar').style.width = inLvl + '%';
    $('lvlText').textContent = `${inLvl} / ${XP_PER_LEVEL} XP bis Level ${lvl + 1} · ${xp} XP gesamt`;

    // Kennzahlen
    const vip = me.vipStatus && me.vipStatus !== 'Kein' ? me.vipStatus : 'Kein';
    $('stats').innerHTML = [
      ['Rabatt', (me.discount || 0) + ' %', ''],
      ['VIP', esc(vip), vip !== 'Kein' ? 'gold' : ''],
      ['Türchen geöffnet', opened.length + ' / 24', ''],
      ['Gewinne offen', open.length, open.length ? 'gold' : ''],
      ['Termine', appts.length, '']
    ].map(([l, v, c]) => `<div class="pf-stat"><small>${l}</small><b class="${c}">${v}</b></div>`).join('');

    $('tileAdvent').textContent = !advent ? 'Nicht verfügbar' : advent.today === 0 ? 'Startet am 1. Dezember' : advent.today > 24 ? 'Beendet' : (readyCount ? `${readyCount} Türchen warten auf dich!` : 'Heute schon geöffnet ✓');
    $('tilePrize').textContent = opened.length ? `${open.length} offen · ${opened.length - open.length} eingelöst` : 'Noch keine';
    $('tileAppt').textContent = appts.length ? `${appts.length} Termin(e)` : 'Noch keine Termine';
    $('tileVip').textContent = vip === 'Kein' ? 'Jetzt Mitglied werden' : vip + ' aktiv';

    const ab = $('adventBadge'); ab.hidden = !readyCount; ab.textContent = readyCount;
    const pb = $('prizeBadge'); pb.hidden = !open.length; pb.textContent = open.length;

    renderDoors(doors); renderPrizes(opened); renderAppts();
  }

  function renderDoors(doors) {
    if (!advent) { $('doors').innerHTML = ''; return; }
    $('adventInfo').textContent = advent.today === 0 ? 'Der Kalender startet am 1. Dezember – dann öffnet sich jeden Tag ein neues Türchen.'
      : advent.today > 24 ? 'Der Adventskalender ist beendet. Frohe Weihnachten!'
      : 'Jedes Türchen steckt einen Gewinn. Verpasste Türchen kannst du bis zum 24. nachträglich öffnen.';
    $('doors').innerHTML = doors.map(d => {
      const cls = d.opened ? 'open' + (d.redeemed ? ' done' : '') : d.canOpen ? 'ready' : 'locked';
      const lbl = d.opened ? esc(d.title) : d.canOpen ? 'Jetzt öffnen' : 'Noch zu';
      return `<button type="button" class="pf-door ${cls}${d.kind === 'grand' ? ' grand' : ''}" data-day="${d.day}" ${d.canOpen || d.opened ? '' : 'aria-disabled="true"'}><span class="n">${d.day}</span><span class="s">${lbl}</span></button>`;
    }).join('');
  }

  function renderPrizes(opened) {
    $('prizeList').innerHTML = opened.length ? opened.slice().sort((a, b) => b.day - a.day).map(d => `
      <div class="pf-row"><div><b>${esc(d.title)}</b><small>Türchen ${d.day} · ${esc(d.descr)}</small></div>
      <div style="text-align:right"><div class="pf-codeinline">${esc(d.code)}</div>
      <span class="pf-tag ${d.redeemed ? 'ok' : 'open'}">${d.redeemed ? 'Eingelöst' : 'Offen'}</span></div></div>`).join('')
      : '<p class="pf-small">Noch keine Gewinne – öffne dein erstes Türchen im Adventskalender!</p>';
  }

  function renderAppts() {
    $('apptList').innerHTML = appts.length ? appts.map(a => `
      <div class="pf-row"><div><b>${esc(a.concern)}</b><small>📅 ${fmtDate(a.date)} · 🕒 ${esc(a.time)}</small></div>
      <span class="pf-tag ${a.status === 'Akzeptiert' ? 'ok' : ''}">${esc(a.status)}</span></div>`).join('')
      : '<p class="pf-small">Noch keine Termine.</p>';
  }

  // Türchen öffnen
  $('doors').addEventListener('click', async e => {
    const b = e.target.closest('.pf-door'); if (!b) return;
    const day = Number(b.dataset.day), d = advent.doors.find(x => x.day === day);
    if (!d || (!d.canOpen && !d.opened)) return toast(`🔒 Türchen ${day} ist noch zu.`);
    try {
      const r = d.opened ? d : await post('/api/advent/open', { username: me.username, password: pw, day });
      $('rvDay').textContent = `Türchen ${day}`; $('rvTitle').textContent = r.title;
      $('rvDescr').textContent = r.descr; document.querySelector('#reveal .pf-gift').textContent = r.kind === 'vip' ? '👑' : r.kind === 'grand' ? '🏆' : '🎁'; $('rvCode').textContent = r.code;
      $('reveal').hidden = false;
      if (!d.opened) { await loadAdvent(); renderAll(); }
    } catch (err) { toast('❌ ' + err.message); }
  });
  $('rvClose').addEventListener('click', () => $('reveal').hidden = true);
  $('reveal').addEventListener('click', e => { if (e.target === $('reveal')) $('reveal').hidden = true; });

  // Tabs
  function go(tab) {
    document.querySelectorAll('#tabs button').forEach(b => b.classList.toggle('active', b.dataset.tab === tab));
    document.querySelectorAll('.pf-panel').forEach(p => p.classList.toggle('active', p.id === 'tab-' + tab));
  }
  $('tabs').addEventListener('click', e => { const b = e.target.closest('button'); if (b) go(b.dataset.tab); });
  document.addEventListener('click', e => { const t = e.target.closest('[data-go]'); if (t) go(t.dataset.go); });
  if (location.hash === '#advent') setTimeout(() => go('advent'), 0);

  start();
})();
