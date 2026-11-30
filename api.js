/* Soul Sushi – Browser-Backend (nur GitHub Pages + Supabase, kein Server).
   Fängt alle fetch('/api/...')-Aufrufe ab und leitet sie an die gesicherten
   Supabase-Funktionen (api_*) weiter. Die Tabellen selbst sind von außen nicht lesbar;
   Passwörter/PINs liegen nur als Hash in der Datenbank. */
(function () {
  const CFG = window.SOUL_CONFIG;
  // Adresse bereinigen: Leerzeichen, Schrägstriche am Ende und ein versehentliches "/rest/v1" entfernen
  CFG.SUPABASE_URL = String(CFG.SUPABASE_URL || '').trim().replace(/\/+$/, '').replace(/\/rest\/v1$/i, '').replace(/\/+$/, '');
  CFG.SUPABASE_KEY = String(CFG.SUPABASE_KEY || '').trim();
  const realFetch = window.fetch.bind(window);
  const HEAD = { apikey: CFG.SUPABASE_KEY, 'Content-Type': 'application/json' };
  const TOKEN_KEY = 'soulStaffToken';
  const isStaffPage = /staff/i.test(location.pathname);

  const getToken = () => { try { return sessionStorage.getItem(TOKEN_KEY); } catch (e) { return null; } };
  const setToken = t => { try { t ? sessionStorage.setItem(TOKEN_KEY, t) : sessionStorage.removeItem(TOKEN_KEY); } catch (e) {} };

  async function rpc(name, args) {
    const r = await realFetch(CFG.SUPABASE_URL + '/rest/v1/rpc/' + name, {
      method: 'POST', headers: HEAD, body: JSON.stringify(args || {})
    });
    const txt = await r.text();
    let data = null;
    try { data = txt ? JSON.parse(txt) : null; } catch (e) { data = { message: txt }; }
    if (!r.ok) throw new Error((data && (data.message || data.hint)) || ('Supabase-Fehler ' + r.status));
    return data;
  }

  const out = (data, ok) => new Response(JSON.stringify(data), { status: ok || 200, headers: { 'Content-Type': 'application/json' } });
  // Ergebnis der SQL-Funktion -> HTTP-Antwort (Fehler kommen als {error, status})
  const wrap = d => (d && d.error) ? out({ error: d.error }, d.status || 400) : out(d);

  // Mitarbeiter-Aktion (braucht Login-Token)
  const staff = (action, payload) => async () => {
    const token = getToken();
    if (!token) return out({ error: 'Nicht angemeldet' }, 401);
    const d = await rpc('api_staff_do', { p_token: token, p_action: action, p: payload() });
    if (d && d.status === 401) setToken(null);
    return wrap(d);
  };

  const routes = [];
  const route = (method, pattern, fn) => routes.push({ method, re: new RegExp('^' + pattern.replace(/:id/g, '([^/]+)') + '$'), fn });

  route('GET', '/api/state', async () => {
    const token = getToken();
    if (token) {
      const d = await rpc('api_staff_state', { p_token: token });
      if (!(d && d.error)) return out(d);
      setToken(null); // Sitzung abgelaufen -> öffentliche Sicht
    }
    return out(await rpc('api_public_state'));
  });

  route('POST', '/api/staff/login', async (b) => {
    const d = await rpc('api_staff_login', { p_name: b.name, p_pin: b.pin });
    if (d && d.token) setToken(d.token);
    return wrap(d);
  });
  route('POST', '/api/staff/logout', async () => {
    const t = getToken(); setToken(null);
    if (t) await rpc('api_staff_logout', { p_token: t });
    return out({ success: true });
  });

  route('POST', '/api/customer/register', async b => wrap(await rpc('api_customer_register', { p_username: b.username, p_password: b.password })));
  // Ehren-VIP (nur von Mitarbeitern vergeben): Rabatt und Anzeige beim Login ergänzen
  async function addSpecialVip(d, b) {
    try {
      if (!d || d.error || !d.customer) return;
      const sv = await rpc('api_special_vip_state', { p_username: b.username, p_password: b.password });
      if (!sv || !sv.active) return;
      const c = d.customer;
      c.specialVip = sv;
      c.discount = Math.max(Number(c.discount) || 0, Number(sv.discount) || 0);
      if (!c.vipStatus || c.vipStatus === 'Kein') { c.vipStatus = sv.tier; if (sv.expiresAt) c.vipUntil = sv.expiresAt; }
    } catch (e) { /* SQL noch nicht eingespielt: normales Verhalten */ }
  }
  route('POST', '/api/customer/login', async b => {
    const d = await rpc('api_customer_login', { p_username: b.username, p_password: b.password });
    await addSpecialVip(d, b);
    return wrap(d);
  });
  // VIP-Anträge laufen jetzt über den Chat-Weg (api_vip_request_create) + Discord-Bot; die alte api_vip_apply wird nicht mehr genutzt.
  route('POST', '/api/vip/apply', async b => wrap(await rpc('api_vip_request_create', { p_username: b.username, p_password: b.password, p_phone: b.phone, p_tier: b.tier })));
  route('POST', '/api/vip/requests/mine', async b => wrap(await rpc('api_vip_requests_mine', { p_username: b.username, p_password: b.password })));
  route('POST', '/api/vip/chat/send', async b => wrap(await rpc('api_vip_chat_send', { p_username: b.username, p_password: b.password, p_request_id: Number(b.requestId), p_body: b.body })));
  route('POST', '/api/staff/vipchat', async () => {
    const token = getToken(); if (!token) return out({ error: 'Nicht angemeldet' }, 401);
    return wrap(await rpc('api_staff_vip_requests', { p_token: token }));
  });
  route('POST', '/api/staff/vipchat/send', async b => {
    const token = getToken(); if (!token) return out({ error: 'Nicht angemeldet' }, 401);
    return wrap(await rpc('api_staff_vip_chat_send', { p_token: token, p_request_id: Number(b.requestId), p_body: b.body, p_by: b.by || '' }));
  });
  route('POST', '/api/staff/vipchat/decide', async b => {
    const token = getToken(); if (!token) return out({ error: 'Nicht angemeldet' }, 401);
    return wrap(await rpc('api_staff_vip_decide', { p_token: token, p_request_id: Number(b.requestId), p_status: b.status, p_by: b.by || '' }));
  });

  route('POST', '/api/staff/vipchat/delete', async b => {
    const token = getToken(); if (!token) return out({ error: 'Nicht angemeldet' }, 401);
    return wrap(await rpc('api_staff_vip_delete', { p_token: token, p_request_id: b.requestId ? Number(b.requestId) : null, p_only_rejected: !!b.onlyRejected }));
  });

  // Termine (Kunde: anfragen / eigene ansehen)
  route('POST', '/api/appointments', async b => wrap(await rpc('api_appointment_create', { p_username: b.username || '', p_password: b.password || '', p: b })));
  route('POST', '/api/appointments/mine', async b => wrap(await rpc('api_my_appointments', { p_username: b.username, p_password: b.password })));

  // Kasse (Mitarbeiter) bzw. Online-Bestellung (Kunde)
  route('POST', '/api/orders', async b => isStaffPage && getToken() ? staff('order_create', () => b)() : wrap(await rpc('api_place_order', { p: b })));
  route('POST', '/api/tables/taken', async b => wrap(await rpc('api_taken_tables', { p_date: b.date || '', p_time: b.time || '' })));
  route('POST', '/api/reservations', async b => wrap(await rpc('api_place_reservation', { p: b })));

  route('POST', '/api/status', async b => staff('status', () => b)());
  route('POST', '/api/shop/toggle', async () => staff('shop_toggle', () => ({}))());
  route('POST', '/api/staff/toggle', async b => staff('toggle', () => ({ id: String(b.id) }))());
  route('POST', '/api/staff/add', async b => staff('staff_add', () => b)());
  route('PUT', '/api/staff/:id', async (b, [id]) => staff('staff_update', () => Object.assign({}, b, { id }))());
  route('DELETE', '/api/staff/:id', async (b, [id]) => staff('staff_delete', () => ({ id }))());
  route('POST', '/api/roles/add', async b => staff('role_add', () => b)());
  route('DELETE', '/api/roles/:id', async (b, [id]) => staff('role_delete', () => ({ id }))());
  route('POST', '/api/discounts/add', async b => staff('discount_add', () => b)());
  route('PUT', '/api/discounts/:id', async (b, [id]) => staff('discount_update', () => Object.assign({}, b, { id }))());
  route('DELETE', '/api/discounts/:id', async (b, [id]) => staff('discount_delete', () => ({ id }))());
  route('POST', '/api/news/add', async b => staff('news_add', () => b)());
  route('PUT', '/api/news/:id', async (b, [id]) => staff('news_update', () => Object.assign({}, b, { id }))());
  route('DELETE', '/api/news/:id', async (b, [id]) => staff('news_delete', () => ({ id }))());
  route('POST', '/api/jobs/add', async b => staff('job_add', () => b)());
  route('PUT', '/api/jobs/:id', async (b, [id]) => staff('job_update', () => Object.assign({}, b, { id }))());
  route('DELETE', '/api/jobs/:id', async (b, [id]) => staff('job_delete', () => ({ id }))());
  route('POST', '/api/menu/add', async b => staff('menu_add', () => b)());
  route('PUT', '/api/menu/:id', async (b, [id]) => staff('menu_update', () => Object.assign({}, b, { id }))());
  route('DELETE', '/api/menu/:id', async (b, [id]) => staff('menu_delete', () => ({ id }))());
  route('POST', '/api/orders/:id/status', async (b, [id]) => staff('order_status', () => ({ id, status: b.status }))());
  route('POST', '/api/orders/:id/archive', async (b, [id]) => staff('order_archive', () => ({ id }))());
  route('DELETE', '/api/orders/:id', async (b, [id]) => staff('order_delete', () => ({ id }))());
  route('DELETE', '/api/reservations/:id', async (b, [id]) => staff('reservation_delete', () => ({ id }))());
  route('POST', '/api/vip/applications/:id/action', async (b, [id]) => staff('vip_action', () => ({ id, action: b.action }))());
  route('DELETE', '/api/vip/applications/:id', async (b, [id]) => staff('vip_delete', () => ({ id }))());
  route('POST', '/api/vip/applications-delete-rejected', async () => staff('vip_delete_rejected', () => ({}))());
  route('POST', '/api/appointments/:id/action', async (b, [id]) => staff('appointment_action', () => ({ id, action: b.action, date: b.date, time: b.time }))());
  route('DELETE', '/api/appointments/:id', async (b, [id]) => staff('appointment_delete', () => ({ id }))());
  route('PUT', '/api/admin/customer/:id', async (b, [id]) => staff('customer_update', () => Object.assign({}, b, { id }))());
  route('DELETE', '/api/admin/customer/:id', async (b, [id]) => staff('customer_delete', () => ({ id }))());


  // Adventskalender (Kunde) + Gewinn-Übersicht (Mitarbeiter)
  route('POST', '/api/advent/state', async b => wrap(await rpc('api_advent_state', { p_username: b.username, p_password: b.password })));
  route('POST', '/api/advent/open', async b => wrap(await rpc('api_advent_open', { p_username: b.username, p_password: b.password, p_day: Number(b.day) })));
  route('POST', '/api/staff/advent', async () => {
    const token = getToken();
    if (!token) return out({ error: 'Nicht angemeldet' }, 401);
    return wrap(await rpc('api_staff_advent', { p_token: token }));
  });
  route('POST', '/api/staff/advent/redeem', async b => {
    const token = getToken();
    if (!token) return out({ error: 'Nicht angemeldet' }, 401);
    return wrap(await rpc('api_staff_advent_redeem', { p_token: token, p_id: Number(b.id), p_redeemed: !!b.redeemed }));
  });

  route('POST', '/api/staff/svip', async () => {
    const token = getToken(); if (!token) return out({ error: 'Nicht angemeldet' }, 401);
    return wrap(await rpc('api_staff_special_vip', { p_token: token }));
  });
  route('POST', '/api/staff/svip/grant', async b => {
    const token = getToken(); if (!token) return out({ error: 'Nicht angemeldet' }, 401);
    return wrap(await rpc('api_staff_special_vip_grant', { p_token: token, p_username: b.username, p_tier: b.tier, p_discount: Number(b.discount), p_days: Number(b.days) || 0, p_by: b.by || '' }));
  });
  route('POST', '/api/staff/svip/revoke', async b => {
    const token = getToken(); if (!token) return out({ error: 'Nicht angemeldet' }, 401);
    return wrap(await rpc('api_staff_special_vip_revoke', { p_token: token, p_id: Number(b.id) }));
  });

  window.fetch = function (input, init) {
    const url = typeof input === 'string' ? input : input.url;
    const m = url.match(/\/api\/[^?#]*/);
    if (!m || (/^https?:\/\//.test(url) && !url.startsWith(location.origin))) return realFetch(input, init);
    const path = m[0];
    const method = ((init && init.method) || 'GET').toUpperCase();
    let body = {};
    try { body = init && init.body ? JSON.parse(init.body) : {}; } catch (e) {}
    for (const r of routes) {
      if (r.method !== method) continue;
      const mm = path.match(r.re);
      if (!mm) continue;
      return Promise.resolve().then(() => r.fn(body, mm.slice(1))).catch(err => {
        console.error(err);
        return out({ error: err.message }, 500);
      });
    }
    return Promise.resolve(out({ error: 'Unbekannte Route ' + path }, 404));
  };
})();
