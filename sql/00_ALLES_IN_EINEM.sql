-- Enthält 01 bis 08 in einer Transaktion: Bei einem Fehler ändert sich nichts.
begin;
-- ===== 01_grundeinrichtung.sql =====
-- Soul Sushi – sichere Supabase-Einrichtung
-- Supabase Dashboard -> SQL Editor -> New query -> alles einfügen -> Run
--
-- Sicherheitskonzept:
--  * Alle Daten liegen in Tabellen im Schema "private" -> von außen nicht erreichbar.
--  * Die Webseite darf nur die api_*-Funktionen unten aufrufen.
--  * Kundenpasswörter und Mitarbeiter-PINs werden als bcrypt-Hash gespeichert
--    und niemals ausgegeben.
--  * Verwaltung nur mit Mitarbeiter-Login (Token, 12 h gültig).
--  * Login-Sperre: 6 Fehlversuche -> 10 Minuten gesperrt.
-- ============================================================================

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;

-- Alte, unsichere Tabelle aus der ersten Version entfernen (falls vorhanden)
-- drop table if exists public.app_state;  -- auskommentiert: es wird nichts gelöscht

create table if not exists private.state (
  id   text primary key,
  data jsonb not null
);
create table if not exists private.sessions (
  token      text primary key,
  staff_id   text not null,
  created_at timestamptz not null default now()
);
create table if not exists private.attempts (
  key text not null,
  at  timestamptz not null default now()
);
create index if not exists attempts_key_at on private.attempts (key, at);

alter table private.state    enable row level security;
alter table private.sessions enable row level security;
alter table private.attempts enable row level security;
revoke all on schema private from public, anon, authenticated;
revoke all on all tables in schema private from public, anon, authenticated;

-- ---------------------------------------------------------------- Hilfsfunktionen

create or replace function private.load() returns jsonb
language plpgsql as $$
declare d jsonb; k text;
begin
  select data into d from private.state where id = 'main' for update;
  if d is null then
    d := jsonb_build_object('status', '{"isOpen":true,"workload":"Niedrig","discordWebhook":""}'::jsonb);
  end if;
  foreach k in array array['roles','staff','menu','orders','reservations','customers','vipApplications'] loop
    if d->k is null then d := jsonb_set(d, array[k], '[]'::jsonb); end if;
  end loop;
  return d;
end $$;

create or replace function private.save(d jsonb) returns void
language sql as $$
  insert into private.state (id, data) values ('main', d)
  on conflict (id) do update set data = excluded.data;
$$;

create or replace function private.arr_get(arr jsonb, p_id text) returns jsonb
language sql stable as $$
  select e from jsonb_array_elements(arr) e where e->>'id' = p_id limit 1;
$$;

create or replace function private.arr_patch(arr jsonb, p_id text, patch jsonb) returns jsonb
language sql stable as $$
  select coalesce(jsonb_agg(case when e->>'id' = p_id then e || patch else e end order by o), '[]'::jsonb)
  from jsonb_array_elements(arr) with ordinality t(e, o);
$$;

create or replace function private.arr_del(arr jsonb, p_id text) returns jsonb
language sql stable as $$
  select coalesce(jsonb_agg(e order by o), '[]'::jsonb)
  from jsonb_array_elements(arr) with ordinality t(e, o) where e->>'id' <> p_id;
$$;

create or replace function private.now_id() returns bigint
language sql as $$ select (extract(epoch from clock_timestamp()) * 1000)::bigint $$;

create or replace function private.hhmm() returns text
language sql as $$ select to_char(now() at time zone 'Europe/Berlin', 'HH24:MI') $$;

-- Sichten ohne Geheimnisse
create or replace function private.staff_public(arr jsonb) returns jsonb
language sql stable as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', e->'id', 'name', e->'name', 'role', e->'role',
         'avatar', e->'avatar', 'onDuty', e->'onDuty', 'clockIn', e->'clockIn') order by o), '[]'::jsonb)
  from jsonb_array_elements(arr) with ordinality t(e, o);
$$;

create or replace function private.staff_view(arr jsonb) returns jsonb
language sql stable as $$
  select coalesce(jsonb_agg(e - 'pin' - 'pinHash' order by o), '[]'::jsonb)
  from jsonb_array_elements(arr) with ordinality t(e, o);
$$;

create or replace function private.customer_view(arr jsonb) returns jsonb
language sql stable as $$
  select coalesce(jsonb_agg(e - 'password' - 'passHash' order by o), '[]'::jsonb)
  from jsonb_array_elements(arr) with ordinality t(e, o);
$$;

-- Login-Sperre
create or replace function private.is_locked(p_key text) returns boolean
language sql as $$
  select count(*) >= 6 from private.attempts where key = p_key and at > now() - interval '10 minutes'
$$;
create or replace function private.add_fail(p_key text) returns void
language sql as $$
  delete from private.attempts where at < now() - interval '1 day';
  insert into private.attempts (key) values (p_key);
$$;

-- Token -> Mitarbeiter (oder null)
create or replace function private.auth(p_token text) returns jsonb
language plpgsql as $$
declare sid text; m jsonb;
begin
  if p_token is null then return null; end if;
  select staff_id into sid from private.sessions
   where token = p_token and created_at > now() - interval '12 hours';
  if sid is null then return null; end if;
  select e into m from private.state s, jsonb_array_elements(s.data->'staff') e
   where s.id = 'main' and e->>'id' = sid limit 1;
  return m;
end $$;

create or replace function private.is_mgmt(m jsonb, d jsonb) returns boolean
language sql stable as $$
  select (m->>'role') in ('Geschäftsführung', 'Manager', 'Serviceleitung')
      or exists (select 1 from jsonb_array_elements(d->'roles') r
                  where r->>'name' = m->>'role' and coalesce((r->>'isManagement')::boolean, false))
$$;

create or replace function private.discount_of(tier text) returns int
language sql immutable as $$
  select case tier when 'Silver VIP' then 5 when 'Gold VIP' then 10 when 'Black VIP' then 15 else 0 end
$$;

-- ---------------------------------------------------------------- ÖFFENTLICHE API

create or replace function public.api_public_state() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb;
begin
  select data into d from private.state where id = 'main';
  d := coalesce(d, '{}'::jsonb);
  return jsonb_build_object(
    'status',  jsonb_build_object('isOpen', case when exists (select 1 from jsonb_array_elements(coalesce(d->'staff', '[]'::jsonb)) st where coalesce((st->>'onDuty')::boolean, false)) then coalesce(d->'status'->'isOpen', 'true'::jsonb) else 'false'::jsonb end,
                                  'workload', coalesce(d->'status'->'workload', '"Niedrig"'::jsonb),
                                  'discordInvite', coalesce(d->'status'->'discordInvite', '""'::jsonb)),
    'roles',   coalesce(d->'roles', '[]'::jsonb),
    'staff',   private.staff_public(coalesce(d->'staff', '[]'::jsonb)),
    'menu',    coalesce(d->'menu', '[]'::jsonb),
    'orders', '[]'::jsonb, 'reservations', '[]'::jsonb, 'customers', '[]'::jsonb, 'vipApplications', '[]'::jsonb);
end $$;

create or replace function public.api_customer_register(p_username text, p_password text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; c jsonb; u text := btrim(coalesce(p_username, ''));
begin
  if u = '' or coalesce(p_password, '') = '' then
    return jsonb_build_object('error', 'Benutzername und Passwort erforderlich', 'status', 400);
  end if;
  if length(u) > 30 or length(p_password) > 100 then
    return jsonb_build_object('error', 'Benutzername oder Passwort zu lang', 'status', 400);
  end if;
  if length(p_password) < 4 then
    return jsonb_build_object('error', 'Passwort muss mindestens 4 Zeichen haben', 'status', 400);
  end if;
  d := private.load();
  if exists (select 1 from jsonb_array_elements(d->'customers') e where lower(e->>'username') = lower(u)) then
    return jsonb_build_object('error', 'Benutzername bereits vergeben', 'status', 400);
  end if;
  c := jsonb_build_object('id', private.now_id(), 'username', u,
        'passHash', extensions.crypt(p_password, extensions.gen_salt('bf')),
        'vipStatus', 'Kein', 'isStammkunde', false, 'hasHausverbot', false, 'discount', 0);
  d := jsonb_set(d, '{customers}', d->'customers' || jsonb_build_array(c));
  perform private.save(d);
  return jsonb_build_object('success', true, 'customer', c - 'passHash');
end $$;

create or replace function public.api_customer_login(p_username text, p_password text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; c jsonb; k text := 'c:' || lower(coalesce(p_username, ''));
begin
  if private.is_locked(k) then
    return jsonb_build_object('error', 'Zu viele Versuche. Bitte 10 Minuten warten.', 'status', 429);
  end if;
  select data into d from private.state where id = 'main';
  select e into c from jsonb_array_elements(coalesce(d->'customers', '[]'::jsonb)) e
   where lower(e->>'username') = lower(coalesce(p_username, '')) limit 1;
  if c is null or c->>'passHash' is null or extensions.crypt(coalesce(p_password, ''), c->>'passHash') <> c->>'passHash' then
    perform private.add_fail(k);
    return jsonb_build_object('error', 'Ungültiger Benutzername oder Passwort', 'status', 401);
  end if;
  delete from private.attempts where key = k;
  return jsonb_build_object('success', true, 'customer', c - 'passHash');
end $$;

create or replace function public.api_place_order(p jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; o jsonb;
begin
  if jsonb_typeof(p->'items') <> 'array' or jsonb_array_length(p->'items') = 0 or jsonb_array_length(p->'items') > 100 then
    return jsonb_build_object('error', 'Ungültige Bestellung', 'status', 400);
  end if;
  d := private.load();
  o := jsonb_build_object('id', floor(1000 + random() * 9000)::int, 'staffId', null,
        'customer', left(coalesce(nullif(p->>'customer', ''), 'Tisch / Laufkunde'), 60),
        'table', left(coalesce(nullif(p->>'table', ''), 'Abholung'), 60),
        'items', p->'items', 'total', coalesce((p->>'total')::numeric, 0),
        'status', 'In Zubereitung', 'time', private.hhmm(), 'timestamp', private.now_id());
  d := jsonb_set(d, '{orders}', jsonb_build_array(o) || (d->'orders'));
  perform private.save(d);
  return o;
end $$;

create or replace function public.api_place_reservation(p jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; r jsonb;
begin
  d := private.load();
  r := jsonb_build_object('id', private.now_id()::text, 'name', left(coalesce(p->>'name', ''), 60),
        'guests', coalesce((p->>'guests')::int, 1), 'date', left(coalesce(p->>'date', ''), 40),
        'time', left(coalesce(p->>'time', ''), 20), 'type', left(coalesce(p->>'type', ''), 40),
        'status', 'Bestätigt');
  d := jsonb_set(d, '{reservations}', jsonb_build_array(r) || (d->'reservations'));
  perform private.save(d);
  return r;
end $$;

create or replace function public.api_vip_apply(p_username text, p_phone text, p_tier text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; a jsonb;
begin
  if coalesce(p_username, '') = '' or coalesce(p_phone, '') = '' or p_tier not in ('Silver VIP', 'Gold VIP', 'Black VIP') then
    return jsonb_build_object('error', 'Fehlende Angaben', 'status', 400);
  end if;
  d := private.load();
  a := jsonb_build_object('id', private.now_id()::text, 'username', left(p_username, 30),
        'phone', left(p_phone, 40), 'tier', p_tier, 'status', 'Ausstehend', 'timestamp', private.now_id());
  d := jsonb_set(d, '{vipApplications}', jsonb_build_array(a) || (d->'vipApplications'));
  perform private.save(d);
  return jsonb_build_object('success', true, 'application', a);
end $$;

-- ---------------------------------------------------------------- MITARBEITER-API

create or replace function public.api_staff_login(p_name text, p_pin text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; m jsonb; t text; k text := 's:' || lower(coalesce(p_name, ''));
begin
  if private.is_locked(k) then
    return jsonb_build_object('error', 'Zu viele Versuche. Bitte 10 Minuten warten.', 'status', 429);
  end if;
  select data into d from private.state where id = 'main';
  select e into m from jsonb_array_elements(coalesce(d->'staff', '[]'::jsonb)) e
   where lower(e->>'name') = lower(btrim(coalesce(p_name, ''))) limit 1;
  if m is null then
    perform private.add_fail(k);
    return jsonb_build_object('error', 'Mitarbeiter nicht gefunden', 'status', 401);
  end if;
  if m->>'pinHash' is null or extensions.crypt(coalesce(p_pin, ''), m->>'pinHash') <> m->>'pinHash' then
    perform private.add_fail(k);
    return jsonb_build_object('error', 'Falscher PIN für ' || (m->>'name'), 'status', 401);
  end if;
  delete from private.attempts where key = k;
  delete from private.sessions where created_at < now() - interval '1 day';
  t := encode(extensions.gen_random_bytes(24), 'hex');
  insert into private.sessions (token, staff_id) values (t, m->>'id');
  return jsonb_build_object('success', true, 'token', t, 'member', m - 'pin' - 'pinHash');
end $$;

create or replace function public.api_staff_logout(p_token text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
begin
  delete from private.sessions where token = p_token;
  return jsonb_build_object('success', true);
end $$;

create or replace function public.api_staff_state(p_token text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare m jsonb; d jsonb;
begin
  m := private.auth(p_token);
  if m is null then return jsonb_build_object('error', 'Nicht angemeldet', 'status', 401); end if;
  select data into d from private.state where id = 'main';
  d := coalesce(d, '{}'::jsonb);
  if not exists (select 1 from jsonb_array_elements(coalesce(d->'staff', '[]'::jsonb)) st where coalesce((st->>'onDuty')::boolean, false)) then
    d := jsonb_set(d, '{status,isOpen}', 'false'::jsonb);
    perform private.save(d);
  end if;
  return jsonb_build_object(
    'status', coalesce(d->'status', '{}'::jsonb),
    'roles', coalesce(d->'roles', '[]'::jsonb),
    'staff', private.staff_view(coalesce(d->'staff', '[]'::jsonb)),
    'menu', coalesce(d->'menu', '[]'::jsonb),
    'orders', coalesce(d->'orders', '[]'::jsonb),
    'reservations', coalesce(d->'reservations', '[]'::jsonb),
    'customers', private.customer_view(coalesce(d->'customers', '[]'::jsonb)),
    'vipApplications', coalesce(d->'vipApplications', '[]'::jsonb));
end $$;

create or replace function public.api_staff_do(p_token text, p_action text, p jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare
  m jsonb; d jsonb; mg boolean; res jsonb; e jsonb; nid text; tier text; patch jsonb; on_duty boolean;
begin
  m := private.auth(p_token);
  if m is null then return jsonb_build_object('error', 'Nicht angemeldet', 'status', 401); end if;
  d := private.load();
  mg := private.is_mgmt(m, d);
  p := coalesce(p, '{}'::jsonb);

  if p_action not in ('toggle', 'order_create', 'order_status', 'reservation_delete', 'shop_toggle') and not mg then
    return jsonb_build_object('error', 'Nur Führungsebene', 'status', 403);
  end if;

  case p_action
    when 'toggle' then
      if p->>'id' <> m->>'id' and not mg then
        return jsonb_build_object('error', 'Du kannst nur dich selbst einstempeln', 'status', 403);
      end if;
      e := private.arr_get(d->'staff', p->>'id');
      if e is not null then
        on_duty := not coalesce((e->>'onDuty')::boolean, false);
        d := jsonb_set(d, '{staff}', private.arr_patch(d->'staff', p->>'id',
              jsonb_build_object('onDuty', on_duty, 'clockIn', case when on_duty then private.hhmm() else '-' end)));
      end if;
      if not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        d := jsonb_set(d, '{status,isOpen}', 'false'::jsonb);
      end if;
      res := private.staff_view(d->'staff');

    when 'shop_toggle' then
      if coalesce((d->'status'->>'isOpen')::boolean, false) = false
         and not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        return jsonb_build_object('error', 'Der Laden kann erst geöffnet werden, wenn mindestens ein Mitarbeiter eingestempelt ist.', 'status', 409);
      end if;
      d := jsonb_set(d, '{status,isOpen}', to_jsonb(not coalesce((d->'status'->>'isOpen')::boolean, false)));
      res := d->'status';

    when 'order_create' then
      if jsonb_typeof(p->'items') <> 'array' then return jsonb_build_object('error', 'Ungültige Bestellung', 'status', 400); end if;
      res := jsonb_build_object('id', floor(1000 + random() * 9000)::int, 'staffId', m->'id',
              'customer', left(coalesce(nullif(p->>'customer', ''), 'Tisch / Laufkunde'), 60),
              'table', left(coalesce(nullif(p->>'table', ''), 'Abholung'), 60),
              'items', p->'items', 'total', coalesce((p->>'total')::numeric, 0),
              'status', 'In Zubereitung', 'time', private.hhmm(), 'timestamp', private.now_id());
      d := jsonb_set(d, '{orders}', jsonb_build_array(res) || (d->'orders'));

    when 'order_status' then
      d := jsonb_set(d, '{orders}', private.arr_patch(d->'orders', p->>'id', jsonb_build_object('status', left(p->>'status', 40))));
      res := d->'orders';

    when 'order_archive' then
      d := jsonb_set(d, '{orders}', private.arr_patch(d->'orders', p->>'id', jsonb_build_object('status', 'Archiviert')));
      res := d->'orders';

    when 'order_delete' then
      d := jsonb_set(d, '{orders}', private.arr_del(d->'orders', p->>'id'));
      res := d->'orders';

    when 'reservation_delete' then
      d := jsonb_set(d, '{reservations}', private.arr_del(d->'reservations', p->>'id'));
      res := d->'reservations';

    when 'status' then
      if coalesce((p->>'isOpen')::boolean, false) and not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        return jsonb_build_object('error', 'Der Laden kann erst geöffnet werden, wenn mindestens ein Mitarbeiter eingestempelt ist.', 'status', 409);
      end if;
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('isOpen', 'workload', 'discordWebhook', 'discordInvite')), '{}'::jsonb);
      d := jsonb_set(d, '{status}', coalesce(d->'status', '{}'::jsonb) || patch);
      res := d->'status';

    when 'customer_update' then
      e := private.arr_get(d->'customers', p->>'id');
      if e is not null then
        tier := coalesce(p->>'vipStatus', e->>'vipStatus');
        patch := jsonb_build_object('vipStatus', tier,
                  'isStammkunde', coalesce((p->>'isStammkunde')::boolean, (e->>'isStammkunde')::boolean, false),
                  'hasHausverbot', coalesce((p->>'hasHausverbot')::boolean, (e->>'hasHausverbot')::boolean, false),
                  'discount', private.discount_of(tier));
        d := jsonb_set(d, '{customers}', private.arr_patch(d->'customers', p->>'id', patch));
      end if;
      res := private.customer_view(d->'customers');

    when 'customer_delete' then
      if private.arr_get(d->'customers', p->>'id') is null then
        return jsonb_build_object('error', 'Kundenkonto wurde nicht gefunden oder bereits gelöscht.', 'status', 404);
      end if;
      d := jsonb_set(d, '{customers}', private.arr_del(d->'customers', p->>'id'));
      res := private.customer_view(d->'customers');

    when 'vip_action' then
      e := private.arr_get(d->'vipApplications', p->>'id');
      if e is not null then
        d := jsonb_set(d, '{vipApplications}', private.arr_patch(d->'vipApplications', p->>'id',
              jsonb_build_object('status', left(p->>'action', 30))));
        if p->>'action' = 'Akzeptiert' then
          d := jsonb_set(d, '{customers}', (
            select coalesce(jsonb_agg(case when lower(c->>'username') = lower(e->>'username')
                   then c || jsonb_build_object('vipStatus', e->>'tier', 'discount', private.discount_of(e->>'tier')) else c end order by o), '[]'::jsonb)
            from jsonb_array_elements(d->'customers') with ordinality t(c, o)));
        end if;
      end if;
      res := d->'vipApplications';

    when 'role_add' then
      d := jsonb_set(d, '{roles}', d->'roles' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'name', left(p->>'name', 40),
            'isManagement', coalesce((p->>'isManagement')::boolean, false),
            'color', coalesce(nullif(p->>'color', ''), '#c82333'))));
      res := d->'roles';

    when 'role_delete' then
      d := jsonb_set(d, '{roles}', private.arr_del(d->'roles', p->>'id'));
      res := d->'roles';

    when 'staff_add' then
      if length(coalesce(p->>'pin', '1234')) < 4 then return jsonb_build_object('error', 'PIN zu kurz', 'status', 400); end if;
      d := jsonb_set(d, '{staff}', d->'staff' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'name', left(p->>'name', 40), 'role', p->>'role',
            'pinHash', extensions.crypt(coalesce(nullif(p->>'pin', ''), '1234'), extensions.gen_salt('bf')),
            'avatar', coalesce(nullif(p->>'avatar', ''), 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?auto=format&fit=crop&w=300&q=80'),
            'onDuty', false, 'clockIn', '-')));
      res := private.staff_view(d->'staff');

    when 'staff_update' then
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('name', 'role', 'avatar')), '{}'::jsonb);
      if p ? 'pin' then
        if length(coalesce(p->>'pin', '')) < 4 then return jsonb_build_object('error', 'PIN zu kurz', 'status', 400); end if;
        patch := patch || jsonb_build_object('pinHash', extensions.crypt(p->>'pin', extensions.gen_salt('bf')));
      end if;
      d := jsonb_set(d, '{staff}', private.arr_patch(d->'staff', p->>'id', patch));
      res := private.staff_view(d->'staff');

    when 'staff_delete' then
      d := jsonb_set(d, '{staff}', private.arr_del(d->'staff', p->>'id'));
      delete from private.sessions where staff_id = p->>'id';
      res := private.staff_view(d->'staff');

    when 'menu_add' then
      d := jsonb_set(d, '{menu}', d->'menu' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'category', left(p->>'category', 40), 'name', left(p->>'name', 80),
            'desc', left(coalesce(p->>'desc', ''), 300), 'price', coalesce((p->>'price')::numeric, 0))));
      res := d->'menu';

    when 'menu_update' then
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('name', 'category', 'desc')), '{}'::jsonb);
      if p ? 'price' then patch := patch || jsonb_build_object('price', (p->>'price')::numeric); end if;
      d := jsonb_set(d, '{menu}', private.arr_patch(d->'menu', p->>'id', patch));
      res := d->'menu';

    when 'menu_delete' then
      d := jsonb_set(d, '{menu}', private.arr_del(d->'menu', p->>'id'));
      res := d->'menu';

    else
      return jsonb_build_object('error', 'Unbekannte Aktion', 'status', 400);
  end case;

  perform private.save(d);
  return res;
end $$;

-- ---------------------------------------------------------------- RECHTE
do $$
declare f text;
begin
  foreach f in array array[
    'api_public_state()', 'api_customer_register(text,text)', 'api_customer_login(text,text)',
    'api_place_order(jsonb)', 'api_place_reservation(jsonb)', 'api_vip_apply(text,text,text)',
    'api_staff_login(text,text)', 'api_staff_logout(text)', 'api_staff_state(text)',
    'api_staff_do(text,text,jsonb)'] loop
    execute format('revoke all on function public.%s from public', f);
    execute format('grant execute on function public.%s to anon, authenticated', f);
  end loop;
end $$;

-- ---------------------------------------------------------------- STARTDATEN
-- Speisekarte, Personal (Owner / PIN 0903), Rollen, ... – nur beim ersten Mal.
-- Klartext-PINs/-Passwörter werden direkt danach gehasht.
insert into private.state (id, data)
values ('main', $json${"status": {"isOpen": true, "workload": "Niedrig", "discordWebhook": ""}, "roles": [{"id": 1, "name": "Geschäftsführung", "isManagement": true, "color": "#d4af37"}, {"id": 2, "name": "Manager", "isManagement": true, "color": "#c82333"}, {"id": 1794841924045, "name": "Serviceleitung", "isManagement": true, "color": "#5900ff"}, {"id": 1794841932999, "name": "Koch", "isManagement": false, "color": "#ffae00"}, {"id": 1794841937827, "name": "Kellner", "isManagement": false, "color": "#ffae00"}, {"id": 1794841944048, "name": "Azubi", "isManagement": false, "color": "#2c1f02"}], "staff": [{"id": 1, "name": "Kai Mueller", "role": "Geschäftsführung", "pin": "9999", "avatar": "", "onDuty": false, "clockIn": "-"}, {"id": 1794842283373, "name": "Eray Drewer", "role": "Geschäftsführung", "pin": "1111", "avatar": "", "onDuty": false, "clockIn": "-"}, {"id": 1794860000001, "name": "Owner", "role": "Geschäftsführung", "pin": "0903", "avatar": "https://images.unsplash.com/photo-1534528741775-53994a69daeb?auto=format&fit=crop&w=300&q=80", "onDuty": false, "clockIn": "-"}], "menu": [{"id": 1794842394790, "category": "Sushi", "name": "Frittiertes Sushi", "desc": "Alle Sorten frittiert", "price": 210}, {"id": 1794842409004, "category": "Sushi", "name": "Maki Sushi", "desc": "Lachs", "price": 200}, {"id": 1794842426397, "category": "Sushi", "name": "Sashimi Sushi", "desc": "Tintenfisch", "price": 190}, {"id": 1794850000001, "category": "Sushi", "name": "Nigiri Sushi", "desc": "Roher Thunfisch oder Makrele", "price": 200}, {"id": 1794842441158, "category": "Sushi", "name": "Chirashi Sushi", "desc": "Fisch + Gemüse + Pilze", "price": 200}, {"id": 1794842457307, "category": "Hauptspeisen", "name": "Soul Bowl", "desc": "Teriyaki: Mariniertes Fleisch + Toppings", "price": 210}, {"id": 1794842466910, "category": "Hauptspeisen", "name": "Ramen", "desc": "Nudelsuppe mit kräftiger Brühe", "price": 210}, {"id": 1794842488988, "category": "Hauptspeisen", "name": "Hühnchennudeln", "desc": "", "price": 210}, {"id": 1794842499691, "category": "Hauptspeisen", "name": "Gebratene Ente", "desc": "Mit Reis", "price": 190}, {"id": 1794842518498, "category": "Getränke", "name": "Grüntee", "desc": "", "price": 200}, {"id": 1794842528002, "category": "Getränke", "name": "Tequila", "desc": "", "price": 290}, {"id": 1794842541240, "category": "Getränke", "name": "Bananensaft", "desc": "", "price": 175}, {"id": 1794842549655, "category": "Getränke", "name": "Soul Matcha", "desc": "Frisch & eiskalt", "price": 250}, {"id": 1794842556623, "category": "Getränke", "name": "Cola", "desc": "", "price": 160}, {"id": 1794842594431, "category": "Nachspeise", "name": "Schokoerdbeeren", "desc": "", "price": 170}, {"id": 1794842603762, "category": "Nachspeise", "name": "Mochi", "desc": "Klebreisbällchen + süße Füllung", "price": 170}, {"id": 1794842675317, "category": "Nachspeise", "name": "SushiPlatte", "desc": "10 Chirashi, 10 Nigiri, 10 Maki, 10 Sashimi, 10 Frittierte, 5 Soul Bowl, 10 Matcha, 5 Mochis, 5 Schokoerdbeeren", "price": 15000}, {"id": 1794850000002, "category": "Halloween Spezial", "name": "Witch Kiss", "desc": "", "price": 200}, {"id": 1794850000003, "category": "Halloween Spezial", "name": "Pumpkin Spice Latte", "desc": "", "price": 180}], "orders": [{"id": 7051, "staffId": null, "customer": "Online Kunde", "table": "Lieferung / Abholung", "items": [{"id": 1794842409004, "category": "Sushi", "name": "Maki Sushi", "desc": "Sushi", "price": 200, "qty": 4}], "total": 800, "status": "Fertig", "time": "17:04", "timestamp": 1794845080229}, {"id": 8999, "customer": "Kai Mueller", "table": "Tisch 4", "items": [{"id": 1794842675317, "category": "Menü", "name": "SushiPlatte", "desc": "10 Chirachi Sushi 10 Nigiri Sushi 10 Maki sushi 10 sashimi sushi 10 Frittierte sushi 5 soul bowl 10 matcha 5 mochi 5 schokoerdbeeren", "price": 15000, "qty": 1}, {"id": 1794842603762, "category": "Dessert", "name": "Mochi", "desc": "Dessert", "price": 170, "qty": 1}, {"id": 1794842541240, "category": "Getränke", "name": "Bananensaft", "desc": "Getränke", "price": 175, "qty": 1}, {"id": 1794842488988, "category": "Hauptspeisen", "name": "Hünchen Nudeln", "desc": "Hauptspeisen", "price": 210, "qty": 1}], "total": 15555, "status": "Fertig", "time": "16:36"}, {"id": 8989, "customer": "POS Direkt", "table": "Tisch 4", "items": [{"id": 1794842441158, "category": "Sushi", "name": "Chirashi Sushi", "desc": "Sushi", "price": 200, "qty": 1}, {"id": 1794842499691, "category": "Hauptspeisen", "name": "Gebratene Ente Mit reis", "desc": "Hauptspeisen", "price": 190, "qty": 1}, {"id": 1794842549655, "category": "Getränke", "name": "Soul Matcha", "desc": "Getränke", "price": 250, "qty": 1}], "total": 640, "status": "Fertig", "time": "16:32"}], "reservations": [], "customers": [{"id": 1794845628366, "username": "Kai Mueller", "password": "Southfork1505", "vipStatus": "Black VIP", "isStammkunde": true, "discount": 15}, {"id": 1794846671881, "username": "test1", "password": "test^1", "vipStatus": "Kein", "isStammkunde": false, "hasHausverbot": false, "discount": 0}, {"id": 1794847004294, "username": "test12", "password": "test12", "vipStatus": "Kein", "isStammkunde": false, "hasHausverbot": false, "discount": 0}], "vipApplications": [{"id": "1794847379379", "username": "test1", "phone": "11111", "tier": "Black VIP", "status": "Abgelehnt", "timestamp": 1794847379379}, {"id": "1794847376233", "username": "test1", "phone": "11111", "tier": "Silver VIP", "status": "Abgelehnt", "timestamp": 1794847376233}, {"id": "1794847373415", "username": "test1", "phone": "11111", "tier": "Gold VIP", "status": "Abgelehnt", "timestamp": 1794847373415}, {"id": "1794847240309", "username": "test1", "phone": "256", "tier": "Black VIP", "status": "Abgelehnt", "timestamp": 1794847240309}]}$json$::jsonb)
on conflict (id) do nothing;

update private.state set data = jsonb_set(jsonb_set(data, '{staff}', (
    select coalesce(jsonb_agg(case when e ? 'pin'
      then (e - 'pin') || jsonb_build_object('pinHash', extensions.crypt(e->>'pin', extensions.gen_salt('bf')))
      else e end order by o), '[]'::jsonb)
    from jsonb_array_elements(data->'staff') with ordinality t(e, o))),
  '{customers}', (
    select coalesce(jsonb_agg(case when e ? 'password'
      then (e - 'password') || jsonb_build_object('passHash', extensions.crypt(e->>'password', extensions.gen_salt('bf')))
      else e end order by o), '[]'::jsonb)
    from jsonb_array_elements(data->'customers') with ordinality t(e, o)))
where id = 'main';


-- Defekte lokale Screenshot- und alte Discord-CDN-Avatare entfernen (Speisekarte bleibt unverändert).
update private.state s
set data = jsonb_set(s.data, '{staff}', (
  select coalesce(jsonb_agg(
    case when coalesce(e->>'avatar', '') like 'file:///%'
              or coalesce(e->>'avatar', '') like 'https://cdn.discordapp.com/attachments/%'
         then e || jsonb_build_object('avatar', '') else e end
    order by ord), '[]'::jsonb)
  from jsonb_array_elements(coalesce(s.data->'staff', '[]'::jsonb)) with ordinality t(e, ord)
))
where s.id = 'main';

-- ===== 02_bestellungen_lieferdaten.sql =====
-- Soul Sushi – Update: Lieferdaten bei Online-Bestellungen (Name, PLZ, Telefon, Anmerkung)
-- Sicher: ändert keine Tabellenstruktur, löscht keine Daten. Einmal im Supabase SQL Editor ausführen
-- (NACH supabase_update_termine.sql).

create or replace function public.api_place_order(p jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; o jsonb; dl jsonb; nm text; zip text; ph text;
begin
  p := coalesce(p, '{}'::jsonb);
  if jsonb_typeof(p->'items') <> 'array' or jsonb_array_length(p->'items') = 0 or jsonb_array_length(p->'items') > 100 then
    return jsonb_build_object('error', 'Ungültige Bestellung', 'status', 400);
  end if;

  nm  := left(btrim(coalesce(p->'delivery'->>'name', '')), 60);
  zip := left(btrim(coalesce(p->'delivery'->>'zip', '')), 10);
  ph  := left(btrim(coalesce(p->'delivery'->>'phone', '')), 40);
  if nm = '' or zip = '' or ph = '' then
    return jsonb_build_object('error', 'Bitte Name, PLZ und Telefonnummer angeben.', 'status', 400);
  end if;
  dl := jsonb_build_object('name', nm, 'zip', zip, 'phone', ph,
                           'notes', left(btrim(coalesce(p->'delivery'->>'notes', '')), 500));

  d := private.load();
  o := jsonb_build_object('id', floor(1000 + random() * 9000)::int, 'staffId', null,
        'customer', left(coalesce(nullif(p->>'customer', ''), nm), 60),
        'table', left(coalesce(nullif(p->>'table', ''), 'Lieferung / Abholung'), 60),
        'delivery', dl,
        'items', p->'items', 'total', coalesce((p->>'total')::numeric, 0),
        'status', 'In Zubereitung', 'time', private.hhmm(), 'timestamp', private.now_id());
  d := jsonb_set(d, '{orders}', jsonb_build_array(o) || (d->'orders'));
  perform private.save(d);
  return o;
end $$;

revoke all on function public.api_place_order(jsonb) from public;
grant execute on function public.api_place_order(jsonb) to anon, authenticated;

-- ===== 03_reservierung_tische.sql =====
-- Soul Sushi – Fix: Telefonnummer, Anmerkungen und Tischwahl werden bei Reservierungen gespeichert
-- Ursache: In der Datenbank lief noch die alte api_place_reservation (aus supabase_setup.sql), die nur
-- name/guests/date/time/type speichert. Dieses Skript legt die richtige Version (aus supabase_update_termine.sql) an.
-- Sicher: ändert keine Tabellen, löscht keine Daten. Einmal im Supabase SQL Editor ausführen.
-- WICHTIG: Danach NICHT mehr supabase_setup.sql erneut ausführen – das überschreibt die Funktion wieder mit der alten Version.

-- Tische (muss zu floorplan.js passen): Lounge-Tische N1-N11 (4 Plätze), Tische L1-L3 (4 Sitze), Barhocker B1-B15 (1)
create or replace function private.table_seats() returns jsonb
language sql immutable as $$
  select '{"N1":4,"N2":4,"N3":4,"N4":4,"N5":4,"N6":4,"N7":4,"N8":4,"N9":4,"N10":4,"N11":4,
           "L1":4,"L2":4,"L3":4,
           "B1":1,"B2":1,"B3":1,"B4":1,"B5":1,"B6":1,"B7":1,"B8":1,"B9":1,"B10":1,"B11":1,"B12":1,"B13":1,"B14":1,"B15":1}'::jsonb
$$;

-- Belegte Tische zu Datum + Uhrzeit (Reservierung blockiert 2 Stunden)
create or replace function private.taken_tables(p_date text, p_time text) returns text[]
language plpgsql as $$
declare d jsonb; res text[] := '{}'; r jsonb; t text; m int; m2 int;
begin
  if coalesce(p_time, '') !~ '^\d{1,2}:\d{2}' then return res; end if;
  m := split_part(p_time, ':', 1)::int * 60 + split_part(p_time, ':', 2)::int;
  select data into d from private.state where id = 'main';
  for r in select e from jsonb_array_elements(coalesce(d->'reservations', '[]'::jsonb)) e loop
    continue when r->>'date' is distinct from p_date;
    continue when coalesce(r->>'time', '') !~ '^\d{1,2}:\d{2}';
    m2 := split_part(r->>'time', ':', 1)::int * 60 + split_part(r->>'time', ':', 2)::int;
    continue when abs(m - m2) >= 120;
    for t in select jsonb_array_elements_text(coalesce(r->'tables', '[]'::jsonb)) loop
      res := res || t;
    end loop;
  end loop;
  return res;
end $$;

create or replace function public.api_taken_tables(p_date text, p_time text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
begin
  return jsonb_build_object('taken', to_jsonb(private.taken_tables(left(coalesce(p_date, ''), 40), left(coalesce(p_time, ''), 20))));
end $$;

-- Reservierung mit Telefonnummer, Anmerkungen und Tischwahl
create or replace function public.api_place_reservation(p jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; r jsonb; tabs jsonb := '[]'::jsonb; t text; seats int := 0; seat_map jsonb := private.table_seats();
        guests int := greatest(1, coalesce((p->>'guests')::int, 1)); area text := left(coalesce(p->>'type', ''), 40);
        has_bar boolean := false; has_other boolean := false;
begin
  d := private.load();
  for t in select distinct jsonb_array_elements_text(coalesce(p->'tables', '[]'::jsonb)) loop
    if seat_map->t is null then
      return jsonb_build_object('error', 'Unbekannter Tisch: ' || left(t, 10), 'status', 400);
    end if;
    tabs := tabs || to_jsonb(t);
    seats := seats + (seat_map->>t)::int;
    if t like 'B%' then has_bar := true; else has_other := true; end if;
  end loop;
  if has_bar and has_other then
    return jsonb_build_object('error', 'Barhocker und Tisch lassen sich nicht mischen.', 'status', 400);
  end if;
  if jsonb_array_length(tabs) > 0 then
    if jsonb_array_length(tabs) > 1 and has_other then
      return jsonb_build_object('error', 'Bitte nur einen Tisch wählen.', 'status', 400);
    end if;
    if seats < guests then
      return jsonb_build_object('error', 'Der gewählte Tisch hat zu wenig Plätze für ' || guests || ' Personen.', 'status', 400);
    end if;
    if exists (select 1 from jsonb_array_elements_text(tabs) x
               where x = any(private.taken_tables(left(coalesce(p->>'date', ''), 40), left(coalesce(p->>'time', ''), 20)))) then
      return jsonb_build_object('error', 'Dieser Tisch ist zur gewählten Zeit schon vergeben. Bitte wähle einen anderen.', 'status', 409);
    end if;
    area := case when has_bar then 'Sushi Bar' else 'Hauptraum' end;
  end if;
  r := jsonb_build_object('id', private.now_id()::text, 'name', left(coalesce(p->>'name', ''), 60),
        'guests', guests, 'date', left(coalesce(p->>'date', ''), 40),
        'time', left(coalesce(p->>'time', ''), 20), 'type', area,
        'phone', left(coalesce(p->>'phone', ''), 40), 'notes', left(coalesce(p->>'notes', ''), 500),
        'tables', tabs, 'status', 'Bestätigt');
  d := jsonb_set(d, '{reservations}', jsonb_build_array(r) || (d->'reservations'));
  perform private.save(d);
  return r;
end $$;

do $$
declare f text;
begin
  foreach f in array array['api_place_reservation(jsonb)', 'api_taken_tables(text,text)'] loop
    execute format('revoke all on function public.%s from public', f);
    execute format('grant execute on function public.%s to anon, authenticated', f);
  end loop;
end $$;


-- Kontrolle (optional, nach einer neuen Test-Reservierung auf der Website):
-- select jsonb_pretty(data->'reservations'->0) from private.state where id = 'main';
-- Dort müssen phone, notes und tables stehen.

-- ===== 04_termine_news_jobs.sql =====
-- Soul Sushi – Update: Termine + VIP-Anträge löschen
-- Sicher: ändert keine Tabellenstruktur, löscht keine Daten. Einmal im Supabase SQL Editor ausführen.

-- Liste 'appointments' im Datenspeicher anlegen
-- VIP: Laufzeit 1 Monat, danach automatisch entfernt
create or replace function private.vip_until() returns bigint
language sql stable as $$ select (extract(epoch from (now() + interval '1 month')) * 1000)::bigint $$;

create or replace function private.expire_vips(d jsonb) returns jsonb
language plpgsql as $$
declare now_ms bigint := private.now_id();
begin
  if d is null or jsonb_typeof(d->'customers') <> 'array' then return d; end if;
  return jsonb_set(d, '{customers}', (
    select coalesce(jsonb_agg(
      case
        when coalesce(c->>'vipStatus', 'Kein') = 'Kein' then c
        when (c->>'vipUntil') is null then c || jsonb_build_object('vipUntil', private.vip_until())
        when (c->>'vipUntil')::bigint < now_ms then
          c || jsonb_build_object('vipStatus', 'Kein', 'discount', 0, 'vipUntil', null::int, 'vipExpiredTier', c->>'vipStatus')
        else c end order by o), '[]'::jsonb)
    from jsonb_array_elements(d->'customers') with ordinality t(c, o)));
end $$;

create or replace function private.load() returns jsonb
language plpgsql as $$
declare d jsonb; k text;
begin
  select data into d from private.state where id = 'main' for update;
  if d is null then
    d := jsonb_build_object('status', '{"isOpen":true,"workload":"Niedrig","discordWebhook":""}'::jsonb);
  end if;
  foreach k in array array['roles','staff','menu','orders','reservations','customers','vipApplications','appointments','news','jobs','discounts'] loop
    if d->k is null then d := jsonb_set(d, array[k], '[]'::jsonb); end if;
  end loop;
  return private.expire_vips(d);
end $$;

-- Tische (muss zu floorplan.js passen): Lounge-Tische N1-N11 (4 Plätze), Tische L1-L3 (4 Sitze), Barhocker B1-B15 (1)
create or replace function private.table_seats() returns jsonb
language sql immutable as $$
  select '{"N1":4,"N2":4,"N3":4,"N4":4,"N5":4,"N6":4,"N7":4,"N8":4,"N9":4,"N10":4,"N11":4,
           "L1":4,"L2":4,"L3":4,
           "B1":1,"B2":1,"B3":1,"B4":1,"B5":1,"B6":1,"B7":1,"B8":1,"B9":1,"B10":1,"B11":1,"B12":1,"B13":1,"B14":1,"B15":1}'::jsonb
$$;

-- Belegte Tische zu Datum + Uhrzeit (Reservierung blockiert 2 Stunden)
create or replace function private.taken_tables(p_date text, p_time text) returns text[]
language plpgsql as $$
declare d jsonb; res text[] := '{}'; r jsonb; t text; m int; m2 int;
begin
  if coalesce(p_time, '') !~ '^\d{1,2}:\d{2}' then return res; end if;
  m := split_part(p_time, ':', 1)::int * 60 + split_part(p_time, ':', 2)::int;
  select data into d from private.state where id = 'main';
  for r in select e from jsonb_array_elements(coalesce(d->'reservations', '[]'::jsonb)) e loop
    continue when r->>'date' is distinct from p_date;
    continue when coalesce(r->>'time', '') !~ '^\d{1,2}:\d{2}';
    m2 := split_part(r->>'time', ':', 1)::int * 60 + split_part(r->>'time', ':', 2)::int;
    continue when abs(m - m2) >= 120;
    for t in select jsonb_array_elements_text(coalesce(r->'tables', '[]'::jsonb)) loop
      res := res || t;
    end loop;
  end loop;
  return res;
end $$;

create or replace function public.api_taken_tables(p_date text, p_time text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
begin
  return jsonb_build_object('taken', to_jsonb(private.taken_tables(left(coalesce(p_date, ''), 40), left(coalesce(p_time, ''), 20))));
end $$;

-- Reservierung mit Telefonnummer, Anmerkungen und Tischwahl
create or replace function public.api_place_reservation(p jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; r jsonb; tabs jsonb := '[]'::jsonb; t text; seats int := 0; seat_map jsonb := private.table_seats();
        guests int := greatest(1, coalesce((p->>'guests')::int, 1)); area text := left(coalesce(p->>'type', ''), 40);
        has_bar boolean := false; has_other boolean := false;
begin
  d := private.load();
  for t in select distinct jsonb_array_elements_text(coalesce(p->'tables', '[]'::jsonb)) loop
    if seat_map->t is null then
      return jsonb_build_object('error', 'Unbekannter Tisch: ' || left(t, 10), 'status', 400);
    end if;
    tabs := tabs || to_jsonb(t);
    seats := seats + (seat_map->>t)::int;
    if t like 'B%' then has_bar := true; else has_other := true; end if;
  end loop;
  if has_bar and has_other then
    return jsonb_build_object('error', 'Barhocker und Tisch lassen sich nicht mischen.', 'status', 400);
  end if;
  if jsonb_array_length(tabs) > 0 then
    if jsonb_array_length(tabs) > 1 and has_other then
      return jsonb_build_object('error', 'Bitte nur einen Tisch wählen.', 'status', 400);
    end if;
    if seats < guests then
      return jsonb_build_object('error', 'Der gewählte Tisch hat zu wenig Plätze für ' || guests || ' Personen.', 'status', 400);
    end if;
    if exists (select 1 from jsonb_array_elements_text(tabs) x
               where x = any(private.taken_tables(left(coalesce(p->>'date', ''), 40), left(coalesce(p->>'time', ''), 20)))) then
      return jsonb_build_object('error', 'Dieser Tisch ist zur gewählten Zeit schon vergeben. Bitte wähle einen anderen.', 'status', 409);
    end if;
    area := case when has_bar then 'Sushi Bar' else 'Hauptraum' end;
  end if;
  r := jsonb_build_object('id', private.now_id()::text, 'name', left(coalesce(p->>'name', ''), 60),
        'guests', guests, 'date', left(coalesce(p->>'date', ''), 40),
        'time', left(coalesce(p->>'time', ''), 20), 'type', area,
        'phone', left(coalesce(p->>'phone', ''), 40), 'notes', left(coalesce(p->>'notes', ''), 500),
        'tables', tabs, 'status', 'Bestätigt');
  d := jsonb_set(d, '{reservations}', jsonb_build_array(r) || (d->'reservations'));
  perform private.save(d);
  return r;
end $$;

-- Öffentlicher Zustand inkl. News, Stellen und Bewerbungsphase
create or replace function public.api_public_state() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb;
begin
  select data into d from private.state where id = 'main';
  d := coalesce(d, '{}'::jsonb);
  return jsonb_build_object(
    'status',  jsonb_build_object('isOpen', case when exists (select 1 from jsonb_array_elements(coalesce(d->'staff', '[]'::jsonb)) st where coalesce((st->>'onDuty')::boolean, false)) then coalesce(d->'status'->'isOpen', 'true'::jsonb) else 'false'::jsonb end,
                                  'workload', coalesce(d->'status'->'workload', '"Niedrig"'::jsonb),
                                  'discordInvite', coalesce(d->'status'->'discordInvite', '""'::jsonb),
                                  'applicationsOpen', coalesce(d->'status'->'applicationsOpen', 'false'::jsonb)),
    'roles',   coalesce(d->'roles', '[]'::jsonb),
    'staff',   private.staff_public(coalesce(d->'staff', '[]'::jsonb)),
    'menu',    coalesce(d->'menu', '[]'::jsonb),
    'news',    coalesce(d->'news', '[]'::jsonb),
    'jobs',    coalesce(d->'jobs', '[]'::jsonb),
    'orders', '[]'::jsonb, 'reservations', '[]'::jsonb, 'customers', '[]'::jsonb, 'vipApplications', '[]'::jsonb);
end $$;

-- Termin anfragen (nur eingeloggte Kunden)
create or replace function public.api_appointment_create(p_username text, p_password text, p jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; c jsonb; r jsonb; uname text := null;
begin
  p := coalesce(p, '{}'::jsonb);
  if btrim(coalesce(p->>'name', '')) = '' or btrim(coalesce(p->>'concern', '')) = ''
     or coalesce(p->>'date', '') = '' or coalesce(p->>'time', '') = '' or btrim(coalesce(p->>'phone', '')) = '' then
    return jsonb_build_object('error', 'Bitte alle Felder ausfüllen.', 'status', 400);
  end if;
  d := private.load();
  -- Login Pflicht: ohne gültiges Kundenkonto kein Termin
  select e into c from jsonb_array_elements(d->'customers') e where lower(e->>'username') = lower(coalesce(p_username, '')) limit 1;
  if c is null or c->>'passHash' is null or extensions.crypt(coalesce(p_password, ''), c->>'passHash') <> c->>'passHash' then
    return jsonb_build_object('error', 'Bitte logge dich ein, um einen Termin zu vereinbaren.', 'status', 401);
  end if;
  if coalesce((c->>'hasHausverbot')::boolean, false) then
    return jsonb_build_object('error', 'Für dieses Konto besteht ein Hausverbot.', 'status', 403);
  end if;
  uname := c->>'username';
  r := jsonb_build_object('id', private.now_id()::text, 'customerUsername', uname,
        'name', left(btrim(p->>'name'), 60), 'concern', left(btrim(p->>'concern'), 400),
        'date', left(p->>'date', 20), 'time', left(p->>'time', 10), 'phone', left(btrim(p->>'phone'), 40),
        'status', 'In Bearbeitung', 'timestamp', private.now_id());
  d := jsonb_set(d, '{appointments}', jsonb_build_array(r) || (d->'appointments'));
  perform private.save(d);
  return jsonb_build_object('success', true, 'appointment', r);
end $$;

-- Eigene Termine abrufen (Kundenkonto)
create or replace function public.api_my_appointments(p_username text, p_password text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; c jsonb; k text := 'c:' || lower(coalesce(p_username, ''));
begin
  if private.is_locked(k) then
    return jsonb_build_object('error', 'Zu viele Versuche. Bitte 10 Minuten warten.', 'status', 429);
  end if;
  select data into d from private.state where id = 'main';
  select e into c from jsonb_array_elements(coalesce(d->'customers', '[]'::jsonb)) e
   where lower(e->>'username') = lower(coalesce(p_username, '')) limit 1;
  if c is null or c->>'passHash' is null or extensions.crypt(coalesce(p_password, ''), c->>'passHash') <> c->>'passHash' then
    perform private.add_fail(k);
    return jsonb_build_object('error', 'Bitte neu einloggen.', 'status', 401);
  end if;
  return jsonb_build_object('appointments', coalesce((
    select jsonb_agg(a order by (a->>'timestamp')::bigint desc)
    from jsonb_array_elements(coalesce(d->'appointments', '[]'::jsonb)) a
    where lower(a->>'customerUsername') = lower(c->>'username')), '[]'::jsonb));
end $$;

create or replace function public.api_staff_state(p_token text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare m jsonb; d jsonb; d0 jsonb;
begin
  m := private.auth(p_token);
  if m is null then return jsonb_build_object('error', 'Nicht angemeldet', 'status', 401); end if;
  select data into d from private.state where id = 'main';
  d := coalesce(d, '{}'::jsonb);
  d0 := d;
  d := private.expire_vips(d);
  if d is distinct from d0 then perform private.save(d); end if;
  if not exists (select 1 from jsonb_array_elements(coalesce(d->'staff', '[]'::jsonb)) st where coalesce((st->>'onDuty')::boolean, false)) then
    d := jsonb_set(d, '{status,isOpen}', 'false'::jsonb);
    perform private.save(d);
  end if;
  return jsonb_build_object(
    'status', coalesce(d->'status', '{}'::jsonb),
    'roles', coalesce(d->'roles', '[]'::jsonb),
    'staff', private.staff_view(coalesce(d->'staff', '[]'::jsonb)),
    'menu', coalesce(d->'menu', '[]'::jsonb),
    'orders', coalesce(d->'orders', '[]'::jsonb),
    'reservations', coalesce(d->'reservations', '[]'::jsonb),
    'customers', private.customer_view(coalesce(d->'customers', '[]'::jsonb)),
    'vipApplications', coalesce(d->'vipApplications', '[]'::jsonb),
    'appointments', coalesce(d->'appointments', '[]'::jsonb),
    'news', coalesce(d->'news', '[]'::jsonb),
    'jobs', coalesce(d->'jobs', '[]'::jsonb),
    'discounts', coalesce(d->'discounts', '[]'::jsonb));
end $$;

create or replace function public.api_staff_do(p_token text, p_action text, p jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare
  m jsonb; d jsonb; mg boolean; res jsonb; e jsonb; nid text; tier text; patch jsonb; on_duty boolean;
begin
  m := private.auth(p_token);
  if m is null then return jsonb_build_object('error', 'Nicht angemeldet', 'status', 401); end if;
  d := private.load();
  mg := private.is_mgmt(m, d);
  p := coalesce(p, '{}'::jsonb);

  if p_action not in ('toggle', 'order_create', 'order_status', 'reservation_delete', 'shop_toggle') and not mg then
    return jsonb_build_object('error', 'Nur Führungsebene', 'status', 403);
  end if;

  case p_action
    when 'toggle' then
      if p->>'id' <> m->>'id' and not mg then
        return jsonb_build_object('error', 'Du kannst nur dich selbst einstempeln', 'status', 403);
      end if;
      e := private.arr_get(d->'staff', p->>'id');
      if e is not null then
        on_duty := not coalesce((e->>'onDuty')::boolean, false);
        d := jsonb_set(d, '{staff}', private.arr_patch(d->'staff', p->>'id',
              jsonb_build_object('onDuty', on_duty, 'clockIn', case when on_duty then private.hhmm() else '-' end)));
      end if;
      if not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        d := jsonb_set(d, '{status,isOpen}', 'false'::jsonb);
      end if;
      res := private.staff_view(d->'staff');

    when 'shop_toggle' then
      if coalesce((d->'status'->>'isOpen')::boolean, false) = false
         and not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        return jsonb_build_object('error', 'Der Laden kann erst geöffnet werden, wenn mindestens ein Mitarbeiter eingestempelt ist.', 'status', 409);
      end if;
      d := jsonb_set(d, '{status,isOpen}', to_jsonb(not coalesce((d->'status'->>'isOpen')::boolean, false)));
      res := d->'status';

    when 'order_create' then
      if jsonb_typeof(p->'items') <> 'array' then return jsonb_build_object('error', 'Ungültige Bestellung', 'status', 400); end if;
      res := jsonb_build_object('id', floor(1000 + random() * 9000)::int, 'staffId', m->'id',
              'customer', left(coalesce(nullif(p->>'customer', ''), 'Tisch / Laufkunde'), 60),
              'table', left(coalesce(nullif(p->>'table', ''), 'Abholung'), 60),
              'items', p->'items', 'total', coalesce((p->>'total')::numeric, 0),
              'status', 'In Zubereitung', 'time', private.hhmm(), 'timestamp', private.now_id());
      d := jsonb_set(d, '{orders}', jsonb_build_array(res) || (d->'orders'));

    when 'order_status' then
      d := jsonb_set(d, '{orders}', private.arr_patch(d->'orders', p->>'id', jsonb_build_object('status', left(p->>'status', 40))));
      res := d->'orders';

    when 'order_archive' then
      d := jsonb_set(d, '{orders}', private.arr_patch(d->'orders', p->>'id', jsonb_build_object('status', 'Archiviert')));
      res := d->'orders';

    when 'order_delete' then
      d := jsonb_set(d, '{orders}', private.arr_del(d->'orders', p->>'id'));
      res := d->'orders';

    when 'reservation_delete' then
      d := jsonb_set(d, '{reservations}', private.arr_del(d->'reservations', p->>'id'));
      res := d->'reservations';

    when 'status' then
      if coalesce((p->>'isOpen')::boolean, false) and not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        return jsonb_build_object('error', 'Der Laden kann erst geöffnet werden, wenn mindestens ein Mitarbeiter eingestempelt ist.', 'status', 409);
      end if;
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('isOpen', 'workload', 'discordWebhook', 'discordInvite', 'applicationsOpen')), '{}'::jsonb);
      d := jsonb_set(d, '{status}', coalesce(d->'status', '{}'::jsonb) || patch);
      res := d->'status';

    when 'customer_update' then
      e := private.arr_get(d->'customers', p->>'id');
      if e is not null then
        tier := coalesce(p->>'vipStatus', e->>'vipStatus');
        patch := jsonb_build_object('vipStatus', tier,
                  'isStammkunde', coalesce((p->>'isStammkunde')::boolean, (e->>'isStammkunde')::boolean, false),
                  'hasHausverbot', coalesce((p->>'hasHausverbot')::boolean, (e->>'hasHausverbot')::boolean, false),
                  'discount', private.discount_of(tier),
                  'vipUntil', case when tier is null or tier = 'Kein' then null::jsonb
                                   when tier is distinct from e->>'vipStatus' then to_jsonb(private.vip_until())
                                   else e->'vipUntil' end,
                  'vipExpiredTier', case when tier is null or tier = 'Kein' then e->'vipExpiredTier' else null::jsonb end);
        d := jsonb_set(d, '{customers}', private.arr_patch(d->'customers', p->>'id', patch));
      end if;
      res := private.customer_view(d->'customers');

    when 'customer_delete' then
      if private.arr_get(d->'customers', p->>'id') is null then
        return jsonb_build_object('error', 'Kundenkonto wurde nicht gefunden oder bereits gelöscht.', 'status', 404);
      end if;
      d := jsonb_set(d, '{customers}', private.arr_del(d->'customers', p->>'id'));
      res := private.customer_view(d->'customers');

    when 'vip_action' then
      e := private.arr_get(d->'vipApplications', p->>'id');
      if e is not null then
        d := jsonb_set(d, '{vipApplications}', private.arr_patch(d->'vipApplications', p->>'id',
              jsonb_build_object('status', left(p->>'action', 30))));
        if p->>'action' = 'Akzeptiert' then
          d := jsonb_set(d, '{customers}', (
            select coalesce(jsonb_agg(case when lower(c->>'username') = lower(e->>'username')
                   then (c || jsonb_build_object('vipStatus', e->>'tier', 'discount', private.discount_of(e->>'tier'), 'vipUntil', private.vip_until(), 'vipExpiredTier', null::int)) else c end order by o), '[]'::jsonb)
            from jsonb_array_elements(d->'customers') with ordinality t(c, o)));
        end if;
      end if;
      res := d->'vipApplications';

    when 'vip_delete' then
      e := private.arr_get(d->'vipApplications', p->>'id');
      if e is null then
        return jsonb_build_object('error', 'Antrag nicht gefunden oder bereits gelöscht.', 'status', 404);
      end if;
      if e->>'status' <> 'Abgelehnt' then
        return jsonb_build_object('error', 'Es können nur abgelehnte Anträge gelöscht werden.', 'status', 409);
      end if;
      d := jsonb_set(d, '{vipApplications}', private.arr_del(d->'vipApplications', p->>'id'));
      res := d->'vipApplications';

    when 'vip_delete_rejected' then
      d := jsonb_set(d, '{vipApplications}', (
        select coalesce(jsonb_agg(a order by o), '[]'::jsonb)
        from jsonb_array_elements(d->'vipApplications') with ordinality t(a, o)
        where a->>'status' <> 'Abgelehnt'));
      res := d->'vipApplications';

    when 'appointment_action' then
      e := private.arr_get(d->'appointments', p->>'id');
      if e is null then
        return jsonb_build_object('error', 'Termin nicht gefunden.', 'status', 404);
      end if;
      if p->>'action' not in ('Akzeptiert', 'Abgelehnt', 'Verschoben', 'In Bearbeitung') then
        return jsonb_build_object('error', 'Ungültiger Status', 'status', 400);
      end if;
      patch := jsonb_build_object('status', p->>'action', 'updatedAt', private.now_id());
      if p->>'action' = 'Verschoben' then
        if coalesce(p->>'date', '') = '' or coalesce(p->>'time', '') = '' then
          return jsonb_build_object('error', 'Neues Datum und neue Uhrzeit angeben.', 'status', 400);
        end if;
        patch := patch || jsonb_build_object(
          'date', left(p->>'date', 20), 'time', left(p->>'time', 10),
          'origDate', coalesce(e->>'origDate', e->>'date'), 'origTime', coalesce(e->>'origTime', e->>'time'));
      end if;
      d := jsonb_set(d, '{appointments}', private.arr_patch(d->'appointments', p->>'id', patch));
      res := d->'appointments';

    when 'appointment_delete' then
      d := jsonb_set(d, '{appointments}', private.arr_del(d->'appointments', p->>'id'));
      res := d->'appointments';

    when 'role_add' then
      d := jsonb_set(d, '{roles}', d->'roles' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'name', left(p->>'name', 40),
            'isManagement', coalesce((p->>'isManagement')::boolean, false),
            'color', coalesce(nullif(p->>'color', ''), '#c82333'))));
      res := d->'roles';

    when 'role_delete' then
      d := jsonb_set(d, '{roles}', private.arr_del(d->'roles', p->>'id'));
      res := d->'roles';

    when 'staff_add' then
      if length(coalesce(p->>'pin', '1234')) < 4 then return jsonb_build_object('error', 'PIN zu kurz', 'status', 400); end if;
      d := jsonb_set(d, '{staff}', d->'staff' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'name', left(p->>'name', 40), 'role', p->>'role',
            'pinHash', extensions.crypt(coalesce(nullif(p->>'pin', ''), '1234'), extensions.gen_salt('bf')),
            'avatar', coalesce(nullif(p->>'avatar', ''), 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?auto=format&fit=crop&w=300&q=80'),
            'onDuty', false, 'clockIn', '-')));
      res := private.staff_view(d->'staff');

    when 'staff_update' then
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('name', 'role', 'avatar')), '{}'::jsonb);
      if p ? 'pin' then
        if length(coalesce(p->>'pin', '')) < 4 then return jsonb_build_object('error', 'PIN zu kurz', 'status', 400); end if;
        patch := patch || jsonb_build_object('pinHash', extensions.crypt(p->>'pin', extensions.gen_salt('bf')));
      end if;
      d := jsonb_set(d, '{staff}', private.arr_patch(d->'staff', p->>'id', patch));
      res := private.staff_view(d->'staff');

    when 'staff_delete' then
      d := jsonb_set(d, '{staff}', private.arr_del(d->'staff', p->>'id'));
      delete from private.sessions where staff_id = p->>'id';
      res := private.staff_view(d->'staff');

    when 'discount_add' then
      if btrim(coalesce(p->>'code', '')) = '' then
        return jsonb_build_object('error', 'Bitte einen Code angeben.', 'status', 400);
      end if;
      d := jsonb_set(d, '{discounts}', coalesce(d->'discounts', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
            'id', private.now_id()::text, 'code', left(btrim(p->>'code'), 30), 'name', left(coalesce(p->>'name', ''), 120),
            'group', left(coalesce(nullif(btrim(p->>'group'), ''), 'Sonstiges'), 40))));
      res := d->'discounts';

    when 'discount_update' then
      patch := jsonb_build_object('code', left(btrim(coalesce(p->>'code', '')), 30), 'name', left(coalesce(p->>'name', ''), 120),
                                  'group', left(coalesce(nullif(btrim(p->>'group'), ''), 'Sonstiges'), 40));
      d := jsonb_set(d, '{discounts}', private.arr_patch(d->'discounts', p->>'id', patch));
      res := d->'discounts';

    when 'discount_delete' then
      d := jsonb_set(d, '{discounts}', private.arr_del(d->'discounts', p->>'id'));
      res := d->'discounts';

    when 'news_add' then
      if btrim(coalesce(p->>'title', '')) = '' then
        return jsonb_build_object('error', 'Bitte einen Titel angeben.', 'status', 400);
      end if;
      d := jsonb_set(d, '{news}', jsonb_build_array(jsonb_build_object(
            'id', private.now_id()::text, 'createdAt', private.now_id(), 'title', left(btrim(p->>'title'), 120),
            'text', left(coalesce(p->>'text', ''), 1500), 'pinned', coalesce((p->>'pinned')::boolean, false))) || coalesce(d->'news', '[]'::jsonb));
      res := d->'news';

    when 'news_update' then
      patch := jsonb_build_object('title', left(btrim(coalesce(p->>'title', '')), 120), 'text', left(coalesce(p->>'text', ''), 1500),
                                  'pinned', coalesce((p->>'pinned')::boolean, false));
      d := jsonb_set(d, '{news}', private.arr_patch(d->'news', p->>'id', patch));
      res := d->'news';

    when 'news_delete' then
      d := jsonb_set(d, '{news}', private.arr_del(d->'news', p->>'id'));
      res := d->'news';

    when 'job_add' then
      if btrim(coalesce(p->>'title', '')) = '' then
        return jsonb_build_object('error', 'Bitte eine Stellenbezeichnung angeben.', 'status', 400);
      end if;
      d := jsonb_set(d, '{jobs}', coalesce(d->'jobs', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
            'id', private.now_id()::text, 'title', left(btrim(p->>'title'), 80), 'type', left(coalesce(p->>'type', ''), 40),
            'description', left(coalesce(p->>'description', ''), 800), 'requirements', left(coalesce(p->>'requirements', ''), 800))));
      res := d->'jobs';

    when 'job_update' then
      patch := jsonb_build_object('title', left(btrim(coalesce(p->>'title', '')), 80), 'type', left(coalesce(p->>'type', ''), 40),
                                  'description', left(coalesce(p->>'description', ''), 800), 'requirements', left(coalesce(p->>'requirements', ''), 800));
      d := jsonb_set(d, '{jobs}', private.arr_patch(d->'jobs', p->>'id', patch));
      res := d->'jobs';

    when 'job_delete' then
      d := jsonb_set(d, '{jobs}', private.arr_del(d->'jobs', p->>'id'));
      res := d->'jobs';

    when 'menu_add' then
      d := jsonb_set(d, '{menu}', d->'menu' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'category', left(p->>'category', 40), 'name', left(p->>'name', 80),
            'desc', left(coalesce(p->>'desc', ''), 300), 'price', coalesce((p->>'price')::numeric, 0))));
      res := d->'menu';

    when 'menu_update' then
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('name', 'category', 'desc')), '{}'::jsonb);
      if p ? 'price' then patch := patch || jsonb_build_object('price', (p->>'price')::numeric); end if;
      d := jsonb_set(d, '{menu}', private.arr_patch(d->'menu', p->>'id', patch));
      res := d->'menu';

    when 'menu_delete' then
      d := jsonb_set(d, '{menu}', private.arr_del(d->'menu', p->>'id'));
      res := d->'menu';

    else
      return jsonb_build_object('error', 'Unbekannte Aktion', 'status', 400);
  end case;

  perform private.save(d);
  return res;
end $$;

do $$
declare f text;
begin
  foreach f in array array[
    'api_appointment_create(text,text,jsonb)', 'api_place_reservation(jsonb)', 'api_taken_tables(text,text)', 'api_public_state()', 'api_my_appointments(text,text)',
    'api_staff_state(text)', 'api_staff_do(text,text,jsonb)'] loop
    execute format('revoke all on function public.%s from public', f);
    execute format('grant execute on function public.%s to anon, authenticated', f);
  end loop;
end $$;

-- Startliste Rabattcodes (nur einmalig, solange noch keine Liste existiert)
update private.state
   set data = jsonb_set(data, '{discounts}', '[{"id": "d1", "code": "Craft", "name": "CCM", "group": "Firmen"}, {"id": "d2", "code": "NL", "name": "NextLevel", "group": "Firmen"}, {"id": "d3", "code": "RKO", "name": "Mitarbeiter (Soul Sushi Intern)", "group": "Firmen"}, {"id": "d4", "code": "JS", "name": "Justiz", "group": "Firmen"}, {"id": "d5", "code": "AN", "name": "ANRW", "group": "Firmen"}, {"id": "d6", "code": "LM", "name": "Lost MC", "group": "Firmen"}, {"id": "d7", "code": "VAS", "name": "Vagos", "group": "Firmen"}, {"id": "d8", "code": "SUSM", "name": "Smokeys", "group": "Firmen"}, {"id": "d9", "code": "SCOP", "name": "Scorpions", "group": "Firmen"}, {"id": "d10", "code": "BEFE", "name": "Berufsfeuerwehr", "group": "Firmen"}, {"id": "d11", "code": "BEDO", "name": "Belladonnas", "group": "Firmen"}, {"id": "d12", "code": "ELDO", "name": "Eldorado", "group": "Firmen"}, {"id": "d13", "code": "TAKO", "name": "Taxi Köln", "group": "Firmen"}, {"id": "d14", "code": "BLPY", "name": "Black Pytons", "group": "Firmen"}, {"id": "d15", "code": "BURH", "name": "Burger House", "group": "Firmen"}, {"id": "d16", "code": "UKK", "name": "UnfallKlinikum Köln", "group": "Firmen"}, {"id": "d17", "code": "BP", "name": "Blue Pearl", "group": "Firmen"}, {"id": "d18", "code": "DOPPEL", "name": "ab 150 Essen / Trinken", "group": "Großbestellungen"}, {"id": "d19", "code": "MAXI", "name": "ab 250 Essen / Trinken", "group": "Großbestellungen"}, {"id": "d20", "code": "ULTRA", "name": "ab 500 Essen / Trinken", "group": "Großbestellungen"}, {"id": "d21", "code": "SALE", "name": "20 % Rabatt", "group": "Aktionen"}, {"id": "d22", "code": "MISA", "name": "25 % · Mittwoch und Samstag, 20–24 Uhr", "group": "Aktionen"}]'::jsonb)
 where id = 'main' and data->'discounts' is null;

-- Login: abgelaufene VIPs vorher entfernen
create or replace function public.api_customer_login(p_username text, p_password text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; d0 jsonb; c jsonb; k text := 'c:' || lower(coalesce(p_username, ''));
begin
  if private.is_locked(k) then
    return jsonb_build_object('error', 'Zu viele Versuche. Bitte 10 Minuten warten.', 'status', 429);
  end if;
  select data into d from private.state where id = 'main';
  d0 := d;
  d := private.expire_vips(d);
  if d is distinct from d0 then perform private.save(d); end if;
  select e into c from jsonb_array_elements(coalesce(d->'customers', '[]'::jsonb)) e
   where lower(e->>'username') = lower(coalesce(p_username, '')) limit 1;
  if c is null or c->>'passHash' is null or extensions.crypt(coalesce(p_password, ''), c->>'passHash') <> c->>'passHash' then
    perform private.add_fail(k);
    return jsonb_build_object('error', 'Ungültiger Benutzername oder Passwort', 'status', 401);
  end if;
  delete from private.attempts where key = k;
  return jsonb_build_object('success', true, 'customer', c - 'passHash');
end $$;

-- Bestehende VIPs bekommen jetzt 1 Monat ab heute
update private.state set data = private.expire_vips(data) where id = 'main';

-- ===== 05_vip_stufen.sql =====
-- Soul Sushi – Update: VIP-Stufen in der Verwaltung anpassen (Name, Preis, Rabatt, Vorteile)
-- Sicher: ändert keine Tabellenstruktur, löscht keine Daten. Einmal im Supabase SQL Editor ausführen
-- (NACH supabase_update_termine.sql und supabase_update_bestellungen.sql).
-- Die bisherigen Stufen (Silver 5 %, Gold 10 %, Black 15 %) werden automatisch als Standard angelegt.

create or replace function private.default_vip_tiers() returns jsonb
language sql immutable as $$
  select '[
    {"id":"t1","name":"Silver VIP","label":"Stufe 1","price":"45.000 €","discount":5,"style":"silver",
     "perks":["5 % Rabatt auf alle Speisen","Kostenloses Getränk pro Besuch"]},
    {"id":"t2","name":"Gold VIP","label":"Stufe 2","price":"75.000 €","discount":10,"style":"gold",
     "perks":["10 % Rabatt auf alle Speisen","Kostenloses Getränk und Dessert pro Besuch"]},
    {"id":"t3","name":"Black VIP","label":"Höchste Stufe","price":"125.000 €","discount":15,"style":"black",
     "perks":["15 % Rabatt auf alle Speisen","Kostenloses VIP-Menü einmal pro Woche","Bevorzugte Bedienung","Exklusive Einladung zu VIP-Events"]}
  ]'::jsonb
$$;

-- Eingaben einer Stufe säubern und begrenzen
create or replace function private.vip_tier_clean(p jsonb, p_id text) returns jsonb
language sql stable as $$
  select jsonb_build_object(
    'id', p_id,
    'name', btrim(regexp_replace(left(coalesce(p->>'name', ''), 40), '[''"\\<>]', '', 'g')),
    'label', left(btrim(coalesce(p->>'label', '')), 30),
    'price', left(btrim(coalesce(p->>'price', '')), 30),
    'discount', least(100, case when coalesce(p->>'discount', '') ~ '^\d{1,3}$' then (p->>'discount')::int else 0 end),
    'style', case when p->>'style' in ('silver', 'gold', 'black') then p->>'style' else 'silver' end,
    'perks', (select coalesce(jsonb_agg(l), '[]'::jsonb) from (
                select left(btrim(x, E' \r\t'), 120) as l
                  from unnest(string_to_array(coalesce(p->>'perks', ''), E'\n')) x
                 where btrim(x, E' \r\t') <> '' limit 12) s))
$$;

-- Rabatt einer Stufe aus den gespeicherten Stufen lesen
create or replace function private.discount_of(tier text) returns int
language sql stable as $$
  select coalesce((
    select (t->>'discount')::int
      from private.state s, jsonb_array_elements(coalesce(s.data->'vipTiers', private.default_vip_tiers())) t
     where s.id = 'main' and t->>'name' = tier limit 1), 0)
$$;

create or replace function private.load() returns jsonb
language plpgsql as $$
declare d jsonb; k text;
begin
  select data into d from private.state where id = 'main' for update;
  if d is null then
    d := jsonb_build_object('status', '{"isOpen":true,"workload":"Niedrig","discordWebhook":""}'::jsonb);
  end if;
  foreach k in array array['roles','staff','menu','orders','reservations','customers','vipApplications','appointments','news','jobs','discounts'] loop
    if d->k is null then d := jsonb_set(d, array[k], '[]'::jsonb); end if;
  end loop;
  if d->'vipTiers' is null then d := jsonb_set(d, '{vipTiers}', private.default_vip_tiers()); end if;
  return d;
end $$;

create or replace function public.api_public_state() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb;
begin
  select data into d from private.state where id = 'main';
  d := coalesce(d, '{}'::jsonb);
  return jsonb_build_object(
    'status',  jsonb_build_object('isOpen', case when exists (select 1 from jsonb_array_elements(coalesce(d->'staff', '[]'::jsonb)) st where coalesce((st->>'onDuty')::boolean, false)) then coalesce(d->'status'->'isOpen', 'true'::jsonb) else 'false'::jsonb end,
                                  'workload', coalesce(d->'status'->'workload', '"Niedrig"'::jsonb),
                                  'discordInvite', coalesce(d->'status'->'discordInvite', '""'::jsonb),
                                  'applicationsOpen', coalesce(d->'status'->'applicationsOpen', 'false'::jsonb)),
    'roles',   coalesce(d->'roles', '[]'::jsonb),
    'staff',   private.staff_public(coalesce(d->'staff', '[]'::jsonb)),
    'menu',    coalesce(d->'menu', '[]'::jsonb),
    'news',    coalesce(d->'news', '[]'::jsonb),
    'jobs',    coalesce(d->'jobs', '[]'::jsonb),
    'vipTiers', coalesce(d->'vipTiers', private.default_vip_tiers()),
    'orders', '[]'::jsonb, 'reservations', '[]'::jsonb, 'customers', '[]'::jsonb, 'vipApplications', '[]'::jsonb);
end $$;

create or replace function public.api_staff_state(p_token text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare m jsonb; d jsonb;
begin
  m := private.auth(p_token);
  if m is null then return jsonb_build_object('error', 'Nicht angemeldet', 'status', 401); end if;
  select data into d from private.state where id = 'main';
  d := coalesce(d, '{}'::jsonb);
  if not exists (select 1 from jsonb_array_elements(coalesce(d->'staff', '[]'::jsonb)) st where coalesce((st->>'onDuty')::boolean, false)) then
    d := jsonb_set(d, '{status,isOpen}', 'false'::jsonb);
    perform private.save(d);
  end if;
  return jsonb_build_object(
    'status', coalesce(d->'status', '{}'::jsonb),
    'roles', coalesce(d->'roles', '[]'::jsonb),
    'staff', private.staff_view(coalesce(d->'staff', '[]'::jsonb)),
    'menu', coalesce(d->'menu', '[]'::jsonb),
    'orders', coalesce(d->'orders', '[]'::jsonb),
    'reservations', coalesce(d->'reservations', '[]'::jsonb),
    'customers', private.customer_view(coalesce(d->'customers', '[]'::jsonb)),
    'vipApplications', coalesce(d->'vipApplications', '[]'::jsonb),
    'appointments', coalesce(d->'appointments', '[]'::jsonb),
    'news', coalesce(d->'news', '[]'::jsonb),
    'jobs', coalesce(d->'jobs', '[]'::jsonb),
    'discounts', coalesce(d->'discounts', '[]'::jsonb),
    'vipTiers', coalesce(d->'vipTiers', private.default_vip_tiers()));
end $$;

create or replace function public.api_staff_do(p_token text, p_action text, p jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare
  m jsonb; d jsonb; mg boolean; res jsonb; e jsonb; nid text; tier text; patch jsonb; on_duty boolean; nt jsonb;
begin
  m := private.auth(p_token);
  if m is null then return jsonb_build_object('error', 'Nicht angemeldet', 'status', 401); end if;
  d := private.load();
  mg := private.is_mgmt(m, d);
  p := coalesce(p, '{}'::jsonb);

  if p_action not in ('toggle', 'order_create', 'order_status', 'reservation_delete', 'shop_toggle') and not mg then
    return jsonb_build_object('error', 'Nur Führungsebene', 'status', 403);
  end if;

  case p_action
    when 'toggle' then
      if p->>'id' <> m->>'id' and not mg then
        return jsonb_build_object('error', 'Du kannst nur dich selbst einstempeln', 'status', 403);
      end if;
      e := private.arr_get(d->'staff', p->>'id');
      if e is not null then
        on_duty := not coalesce((e->>'onDuty')::boolean, false);
        d := jsonb_set(d, '{staff}', private.arr_patch(d->'staff', p->>'id',
              jsonb_build_object('onDuty', on_duty, 'clockIn', case when on_duty then private.hhmm() else '-' end)));
      end if;
      if not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        d := jsonb_set(d, '{status,isOpen}', 'false'::jsonb);
      end if;
      res := private.staff_view(d->'staff');

    when 'shop_toggle' then
      if coalesce((d->'status'->>'isOpen')::boolean, false) = false
         and not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        return jsonb_build_object('error', 'Der Laden kann erst geöffnet werden, wenn mindestens ein Mitarbeiter eingestempelt ist.', 'status', 409);
      end if;
      d := jsonb_set(d, '{status,isOpen}', to_jsonb(not coalesce((d->'status'->>'isOpen')::boolean, false)));
      res := d->'status';

    when 'order_create' then
      if jsonb_typeof(p->'items') <> 'array' then return jsonb_build_object('error', 'Ungültige Bestellung', 'status', 400); end if;
      res := jsonb_build_object('id', floor(1000 + random() * 9000)::int, 'staffId', m->'id',
              'customer', left(coalesce(nullif(p->>'customer', ''), 'Tisch / Laufkunde'), 60),
              'table', left(coalesce(nullif(p->>'table', ''), 'Abholung'), 60),
              'items', p->'items', 'total', coalesce((p->>'total')::numeric, 0),
              'status', 'In Zubereitung', 'time', private.hhmm(), 'timestamp', private.now_id());
      d := jsonb_set(d, '{orders}', jsonb_build_array(res) || (d->'orders'));

    when 'order_status' then
      d := jsonb_set(d, '{orders}', private.arr_patch(d->'orders', p->>'id', jsonb_build_object('status', left(p->>'status', 40))));
      res := d->'orders';

    when 'order_archive' then
      d := jsonb_set(d, '{orders}', private.arr_patch(d->'orders', p->>'id', jsonb_build_object('status', 'Archiviert')));
      res := d->'orders';

    when 'order_delete' then
      d := jsonb_set(d, '{orders}', private.arr_del(d->'orders', p->>'id'));
      res := d->'orders';

    when 'reservation_delete' then
      d := jsonb_set(d, '{reservations}', private.arr_del(d->'reservations', p->>'id'));
      res := d->'reservations';

    when 'status' then
      if coalesce((p->>'isOpen')::boolean, false) and not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        return jsonb_build_object('error', 'Der Laden kann erst geöffnet werden, wenn mindestens ein Mitarbeiter eingestempelt ist.', 'status', 409);
      end if;
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('isOpen', 'workload', 'discordWebhook', 'discordInvite', 'applicationsOpen')), '{}'::jsonb);
      d := jsonb_set(d, '{status}', coalesce(d->'status', '{}'::jsonb) || patch);
      res := d->'status';

    when 'customer_update' then
      e := private.arr_get(d->'customers', p->>'id');
      if e is not null then
        tier := coalesce(p->>'vipStatus', e->>'vipStatus');
        patch := jsonb_build_object('vipStatus', tier,
                  'isStammkunde', coalesce((p->>'isStammkunde')::boolean, (e->>'isStammkunde')::boolean, false),
                  'hasHausverbot', coalesce((p->>'hasHausverbot')::boolean, (e->>'hasHausverbot')::boolean, false),
                  'discount', private.discount_of(tier));
        d := jsonb_set(d, '{customers}', private.arr_patch(d->'customers', p->>'id', patch));
      end if;
      res := private.customer_view(d->'customers');

    when 'customer_delete' then
      if private.arr_get(d->'customers', p->>'id') is null then
        return jsonb_build_object('error', 'Kundenkonto wurde nicht gefunden oder bereits gelöscht.', 'status', 404);
      end if;
      d := jsonb_set(d, '{customers}', private.arr_del(d->'customers', p->>'id'));
      res := private.customer_view(d->'customers');

    when 'vip_action' then
      e := private.arr_get(d->'vipApplications', p->>'id');
      if e is not null then
        d := jsonb_set(d, '{vipApplications}', private.arr_patch(d->'vipApplications', p->>'id',
              jsonb_build_object('status', left(p->>'action', 30))));
        if p->>'action' = 'Akzeptiert' then
          d := jsonb_set(d, '{customers}', (
            select coalesce(jsonb_agg(case when lower(c->>'username') = lower(e->>'username')
                   then c || jsonb_build_object('vipStatus', e->>'tier', 'discount', private.discount_of(e->>'tier')) else c end order by o), '[]'::jsonb)
            from jsonb_array_elements(d->'customers') with ordinality t(c, o)));
        end if;
      end if;
      res := d->'vipApplications';

    when 'vip_delete' then
      e := private.arr_get(d->'vipApplications', p->>'id');
      if e is null then
        return jsonb_build_object('error', 'Antrag nicht gefunden oder bereits gelöscht.', 'status', 404);
      end if;
      if e->>'status' <> 'Abgelehnt' then
        return jsonb_build_object('error', 'Es können nur abgelehnte Anträge gelöscht werden.', 'status', 409);
      end if;
      d := jsonb_set(d, '{vipApplications}', private.arr_del(d->'vipApplications', p->>'id'));
      res := d->'vipApplications';

    when 'vip_delete_rejected' then
      d := jsonb_set(d, '{vipApplications}', (
        select coalesce(jsonb_agg(a order by o), '[]'::jsonb)
        from jsonb_array_elements(d->'vipApplications') with ordinality t(a, o)
        where a->>'status' <> 'Abgelehnt'));
      res := d->'vipApplications';

    when 'appointment_action' then
      e := private.arr_get(d->'appointments', p->>'id');
      if e is null then
        return jsonb_build_object('error', 'Termin nicht gefunden.', 'status', 404);
      end if;
      if p->>'action' not in ('Akzeptiert', 'Abgelehnt', 'Verschoben', 'In Bearbeitung') then
        return jsonb_build_object('error', 'Ungültiger Status', 'status', 400);
      end if;
      patch := jsonb_build_object('status', p->>'action', 'updatedAt', private.now_id());
      if p->>'action' = 'Verschoben' then
        if coalesce(p->>'date', '') = '' or coalesce(p->>'time', '') = '' then
          return jsonb_build_object('error', 'Neues Datum und neue Uhrzeit angeben.', 'status', 400);
        end if;
        patch := patch || jsonb_build_object(
          'date', left(p->>'date', 20), 'time', left(p->>'time', 10),
          'origDate', coalesce(e->>'origDate', e->>'date'), 'origTime', coalesce(e->>'origTime', e->>'time'));
      end if;
      d := jsonb_set(d, '{appointments}', private.arr_patch(d->'appointments', p->>'id', patch));
      res := d->'appointments';

    when 'appointment_delete' then
      d := jsonb_set(d, '{appointments}', private.arr_del(d->'appointments', p->>'id'));
      res := d->'appointments';

    when 'role_add' then
      d := jsonb_set(d, '{roles}', d->'roles' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'name', left(p->>'name', 40),
            'isManagement', coalesce((p->>'isManagement')::boolean, false),
            'color', coalesce(nullif(p->>'color', ''), '#c82333'))));
      res := d->'roles';

    when 'role_delete' then
      d := jsonb_set(d, '{roles}', private.arr_del(d->'roles', p->>'id'));
      res := d->'roles';

    when 'staff_add' then
      if length(coalesce(p->>'pin', '1234')) < 4 then return jsonb_build_object('error', 'PIN zu kurz', 'status', 400); end if;
      d := jsonb_set(d, '{staff}', d->'staff' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'name', left(p->>'name', 40), 'role', p->>'role',
            'pinHash', extensions.crypt(coalesce(nullif(p->>'pin', ''), '1234'), extensions.gen_salt('bf')),
            'avatar', coalesce(nullif(p->>'avatar', ''), 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?auto=format&fit=crop&w=300&q=80'),
            'onDuty', false, 'clockIn', '-')));
      res := private.staff_view(d->'staff');

    when 'staff_update' then
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('name', 'role', 'avatar')), '{}'::jsonb);
      if p ? 'pin' then
        if length(coalesce(p->>'pin', '')) < 4 then return jsonb_build_object('error', 'PIN zu kurz', 'status', 400); end if;
        patch := patch || jsonb_build_object('pinHash', extensions.crypt(p->>'pin', extensions.gen_salt('bf')));
      end if;
      d := jsonb_set(d, '{staff}', private.arr_patch(d->'staff', p->>'id', patch));
      res := private.staff_view(d->'staff');

    when 'staff_delete' then
      d := jsonb_set(d, '{staff}', private.arr_del(d->'staff', p->>'id'));
      delete from private.sessions where staff_id = p->>'id';
      res := private.staff_view(d->'staff');

    when 'discount_add' then
      if btrim(coalesce(p->>'code', '')) = '' then
        return jsonb_build_object('error', 'Bitte einen Code angeben.', 'status', 400);
      end if;
      d := jsonb_set(d, '{discounts}', coalesce(d->'discounts', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
            'id', private.now_id()::text, 'code', left(btrim(p->>'code'), 30), 'name', left(coalesce(p->>'name', ''), 120),
            'group', left(coalesce(nullif(btrim(p->>'group'), ''), 'Sonstiges'), 40))));
      res := d->'discounts';

    when 'discount_update' then
      patch := jsonb_build_object('code', left(btrim(coalesce(p->>'code', '')), 30), 'name', left(coalesce(p->>'name', ''), 120),
                                  'group', left(coalesce(nullif(btrim(p->>'group'), ''), 'Sonstiges'), 40));
      d := jsonb_set(d, '{discounts}', private.arr_patch(d->'discounts', p->>'id', patch));
      res := d->'discounts';

    when 'discount_delete' then
      d := jsonb_set(d, '{discounts}', private.arr_del(d->'discounts', p->>'id'));
      res := d->'discounts';

    when 'vip_tier_add' then
      nt := private.vip_tier_clean(p, private.now_id()::text);
      if nt->>'name' = '' then
        return jsonb_build_object('error', 'Bitte einen Namen für die Stufe angeben.', 'status', 400);
      end if;
      if exists (select 1 from jsonb_array_elements(d->'vipTiers') t where lower(t->>'name') = lower(nt->>'name')) then
        return jsonb_build_object('error', 'Eine Stufe mit diesem Namen gibt es schon.', 'status', 409);
      end if;
      d := jsonb_set(d, '{vipTiers}', d->'vipTiers' || jsonb_build_array(nt));
      res := d->'vipTiers';

    when 'vip_tier_update' then
      e := private.arr_get(d->'vipTiers', p->>'id');
      if e is null then
        return jsonb_build_object('error', 'Stufe nicht gefunden.', 'status', 404);
      end if;
      nt := private.vip_tier_clean(p, p->>'id');
      if nt->>'name' = '' then
        return jsonb_build_object('error', 'Bitte einen Namen für die Stufe angeben.', 'status', 400);
      end if;
      if exists (select 1 from jsonb_array_elements(d->'vipTiers') t
                  where lower(t->>'name') = lower(nt->>'name') and t->>'id' <> p->>'id') then
        return jsonb_build_object('error', 'Eine Stufe mit diesem Namen gibt es schon.', 'status', 409);
      end if;
      d := jsonb_set(d, '{vipTiers}', private.arr_patch(d->'vipTiers', p->>'id', nt));
      -- Kunden dieser Stufe: neuer Name + neuer Rabatt
      d := jsonb_set(d, '{customers}', (
        select coalesce(jsonb_agg(case when c->>'vipStatus' = e->>'name'
               then c || jsonb_build_object('vipStatus', nt->>'name', 'discount', (nt->>'discount')::int) else c end order by o), '[]'::jsonb)
        from jsonb_array_elements(d->'customers') with ordinality t(c, o)));
      -- Anträge für diese Stufe: neuer Name
      d := jsonb_set(d, '{vipApplications}', (
        select coalesce(jsonb_agg(case when a->>'tier' = e->>'name'
               then a || jsonb_build_object('tier', nt->>'name') else a end order by o), '[]'::jsonb)
        from jsonb_array_elements(d->'vipApplications') with ordinality t(a, o)));
      res := d->'vipTiers';

    when 'vip_tier_delete' then
      e := private.arr_get(d->'vipTiers', p->>'id');
      if e is null then
        return jsonb_build_object('error', 'Stufe nicht gefunden.', 'status', 404);
      end if;
      d := jsonb_set(d, '{vipTiers}', private.arr_del(d->'vipTiers', p->>'id'));
      -- Kunden dieser Stufe verlieren den VIP-Status
      d := jsonb_set(d, '{customers}', (
        select coalesce(jsonb_agg(case when c->>'vipStatus' = e->>'name'
               then c || jsonb_build_object('vipStatus', 'Kein', 'discount', 0) else c end order by o), '[]'::jsonb)
        from jsonb_array_elements(d->'customers') with ordinality t(c, o)));
      -- offene Anträge für diese Stufe werden abgelehnt
      d := jsonb_set(d, '{vipApplications}', (
        select coalesce(jsonb_agg(case when a->>'tier' = e->>'name' and a->>'status' in ('Ausstehend', 'Warteliste')
               then a || jsonb_build_object('status', 'Abgelehnt') else a end order by o), '[]'::jsonb)
        from jsonb_array_elements(d->'vipApplications') with ordinality t(a, o)));
      res := d->'vipTiers';

    when 'news_add' then
      if btrim(coalesce(p->>'title', '')) = '' then
        return jsonb_build_object('error', 'Bitte einen Titel angeben.', 'status', 400);
      end if;
      d := jsonb_set(d, '{news}', jsonb_build_array(jsonb_build_object(
            'id', private.now_id()::text, 'createdAt', private.now_id(), 'title', left(btrim(p->>'title'), 120),
            'text', left(coalesce(p->>'text', ''), 1500), 'pinned', coalesce((p->>'pinned')::boolean, false))) || coalesce(d->'news', '[]'::jsonb));
      res := d->'news';

    when 'news_update' then
      patch := jsonb_build_object('title', left(btrim(coalesce(p->>'title', '')), 120), 'text', left(coalesce(p->>'text', ''), 1500),
                                  'pinned', coalesce((p->>'pinned')::boolean, false));
      d := jsonb_set(d, '{news}', private.arr_patch(d->'news', p->>'id', patch));
      res := d->'news';

    when 'news_delete' then
      d := jsonb_set(d, '{news}', private.arr_del(d->'news', p->>'id'));
      res := d->'news';

    when 'job_add' then
      if btrim(coalesce(p->>'title', '')) = '' then
        return jsonb_build_object('error', 'Bitte eine Stellenbezeichnung angeben.', 'status', 400);
      end if;
      d := jsonb_set(d, '{jobs}', coalesce(d->'jobs', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
            'id', private.now_id()::text, 'title', left(btrim(p->>'title'), 80), 'type', left(coalesce(p->>'type', ''), 40),
            'description', left(coalesce(p->>'description', ''), 800), 'requirements', left(coalesce(p->>'requirements', ''), 800))));
      res := d->'jobs';

    when 'job_update' then
      patch := jsonb_build_object('title', left(btrim(coalesce(p->>'title', '')), 80), 'type', left(coalesce(p->>'type', ''), 40),
                                  'description', left(coalesce(p->>'description', ''), 800), 'requirements', left(coalesce(p->>'requirements', ''), 800));
      d := jsonb_set(d, '{jobs}', private.arr_patch(d->'jobs', p->>'id', patch));
      res := d->'jobs';

    when 'job_delete' then
      d := jsonb_set(d, '{jobs}', private.arr_del(d->'jobs', p->>'id'));
      res := d->'jobs';

    when 'menu_add' then
      d := jsonb_set(d, '{menu}', d->'menu' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'category', left(p->>'category', 40), 'name', left(p->>'name', 80),
            'desc', left(coalesce(p->>'desc', ''), 300), 'price', coalesce((p->>'price')::numeric, 0))));
      res := d->'menu';

    when 'menu_update' then
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('name', 'category', 'desc')), '{}'::jsonb);
      if p ? 'price' then patch := patch || jsonb_build_object('price', (p->>'price')::numeric); end if;
      d := jsonb_set(d, '{menu}', private.arr_patch(d->'menu', p->>'id', patch));
      res := d->'menu';

    when 'menu_delete' then
      d := jsonb_set(d, '{menu}', private.arr_del(d->'menu', p->>'id'));
      res := d->'menu';

    else
      return jsonb_build_object('error', 'Unbekannte Aktion', 'status', 400);
  end case;

  perform private.save(d);
  return res;
end $$;

-- VIP-Antrag: nur für vorhandene Stufen
create or replace function public.api_vip_apply(p_username text, p_phone text, p_tier text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; a jsonb;
begin
  d := private.load();
  if coalesce(p_username, '') = '' or coalesce(p_phone, '') = '' or not exists (
       select 1 from jsonb_array_elements(d->'vipTiers') t where t->>'name' = p_tier) then
    return jsonb_build_object('error', 'Fehlende Angaben', 'status', 400);
  end if;
  a := jsonb_build_object('id', private.now_id()::text, 'username', left(p_username, 30),
        'phone', left(p_phone, 40), 'tier', p_tier, 'status', 'Ausstehend', 'timestamp', private.now_id());
  d := jsonb_set(d, '{vipApplications}', jsonb_build_array(a) || (d->'vipApplications'));
  perform private.save(d);
  return jsonb_build_object('success', true, 'application', a);
end $$;

do $$
declare f text;
begin
  foreach f in array array['api_public_state()', 'api_staff_state(text)', 'api_staff_do(text,text,jsonb)', 'api_vip_apply(text,text,text)'] loop
    execute format('revoke all on function public.%s from public', f);
    execute format('grant execute on function public.%s to anon, authenticated', f);
  end loop;
end $$;

-- ===== 06_discord_benachrichtigungen.sql =====
-- Soul Sushi – Go-live-Update
--  1) Discord-Meldungen für neue Online-Bestellungen, Reservierungen, Termine und VIP-Anträge
--     (direkt aus der Datenbank, nutzt den Webhook aus Verwaltung -> Shop & Discord)
--  2) api_staff_state: verhindert überschriebene Bestellungen beim 5-Sekunden-Abruf
--     und gibt den Discord-Webhook nur an die Führungsebene aus
-- Reihenfolge: NACH supabase_update_termine.sql und supabase_update_bestellungen.sql.
-- Mehrfach ausführbar, löscht keine Daten.

create extension if not exists pg_net;

-- ---------------------------------------------------------------- Discord
create or replace function private.dc_field(p_name text, p_value text, p_inline boolean default true) returns jsonb
language sql immutable as $$
  select jsonb_build_object('name', left(coalesce(nullif(p_name, ''), '-'), 250),
         'value', left(coalesce(nullif(btrim(p_value), ''), '-'), 900), 'inline', p_inline)
$$;

create or replace function private.discord_post(p_url text, p_title text, p_color int, p_fields jsonb) returns void
language plpgsql security definer set search_path = private, public, extensions as $$
begin
  if coalesce(p_url, '') !~ '^https://' then return; end if;
  perform net.http_post(
    url  := p_url,
    body := jsonb_build_object(
      'username', 'Soul Sushi',
      'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),   -- kein @everyone/@here aus Kundeneingaben
      'embeds', jsonb_build_array(jsonb_build_object(
        'title', left(p_title, 250), 'color', p_color, 'fields', p_fields,
        'timestamp', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))))
  );
exception when others then
  null;  -- Discord-Probleme dürfen nie eine Bestellung/Reservierung verhindern
end $$;

create or replace function private.notify_discord_on_change() returns trigger
language plpgsql security definer set search_path = private, public, extensions as $$
declare
  url text := btrim(coalesce(new.data->'status'->>'discordWebhook', ''));
  e jsonb; items text; tabs text;
begin
  if new.id <> 'main' or url !~ '^https://' then return new; end if;

  -- Neue Online-Bestellungen (Kassenbons von Mitarbeitern werden nicht gemeldet)
  for e in
    select x from jsonb_array_elements(coalesce(new.data->'orders', '[]'::jsonb)) x
     where (x->>'staffId') is null
       and not exists (select 1 from jsonb_array_elements(coalesce(old.data->'orders', '[]'::jsonb)) o where o->>'id' = x->>'id')
     limit 5
  loop
    select string_agg((i->>'qty') || '× ' || (i->>'name'), E'\n') into items
      from jsonb_array_elements(case when jsonb_typeof(e->'items') = 'array' then e->'items' else '[]'::jsonb end) i;
    perform private.discord_post(url, '🍣 Neue Bestellung #' || coalesce(e->>'id', '?'), 15158332, jsonb_build_array(
      private.dc_field('Name', coalesce(e->'delivery'->>'name', e->>'customer')),
      private.dc_field('PLZ', e->'delivery'->>'zip'),
      private.dc_field('Telefon', e->'delivery'->>'phone'),
      private.dc_field('Summe', left(coalesce(e->>'total', '0'), 12) || ' €'),
      private.dc_field('Positionen', items, false),
      private.dc_field('Anmerkung', e->'delivery'->>'notes', false)));
  end loop;

  -- Neue Reservierungen
  for e in
    select x from jsonb_array_elements(coalesce(new.data->'reservations', '[]'::jsonb)) x
     where not exists (select 1 from jsonb_array_elements(coalesce(old.data->'reservations', '[]'::jsonb)) o where o->>'id' = x->>'id')
     limit 5
  loop
    select string_agg(t, ', ') into tabs
      from jsonb_array_elements_text(case when jsonb_typeof(e->'tables') = 'array' then e->'tables' else '[]'::jsonb end) t;
    perform private.discord_post(url, '📅 Neue Reservierung', 3066993, jsonb_build_array(
      private.dc_field('Name', e->>'name'),
      private.dc_field('Personen', e->>'guests'),
      private.dc_field('Datum / Uhrzeit', coalesce(e->>'date', '') || ' ' || coalesce(e->>'time', '')),
      private.dc_field('Bereich', e->>'type'),
      private.dc_field('Tisch', tabs),
      private.dc_field('Telefon', e->>'phone'),
      private.dc_field('Anmerkung', e->>'notes', false)));
  end loop;

  -- Neue Terminanfragen
  for e in
    select x from jsonb_array_elements(coalesce(new.data->'appointments', '[]'::jsonb)) x
     where not exists (select 1 from jsonb_array_elements(coalesce(old.data->'appointments', '[]'::jsonb)) o where o->>'id' = x->>'id')
     limit 5
  loop
    perform private.discord_post(url, '🗓️ Neue Terminanfrage', 3447003, jsonb_build_array(
      private.dc_field('Name', e->>'name'),
      private.dc_field('Konto', e->>'customerUsername'),
      private.dc_field('Wunschtermin', coalesce(e->>'date', '') || ' ' || coalesce(e->>'time', '')),
      private.dc_field('Telefon', e->>'phone'),
      private.dc_field('Anliegen', e->>'concern', false)));
  end loop;

  -- Neue VIP-Anträge
  for e in
    select x from jsonb_array_elements(coalesce(new.data->'vipApplications', '[]'::jsonb)) x
     where not exists (select 1 from jsonb_array_elements(coalesce(old.data->'vipApplications', '[]'::jsonb)) o where o->>'id' = x->>'id')
     limit 5
  loop
    perform private.discord_post(url, '💎 Neuer VIP-Antrag', 15844367, jsonb_build_array(
      private.dc_field('Konto', e->>'username'),
      private.dc_field('Stufe', e->>'tier'),
      private.dc_field('Telefon', e->>'phone')));
  end loop;

  return new;
exception when others then
  return new;  -- nie das Speichern blockieren
end $$;

drop trigger if exists trg_discord_notify on private.state;
create trigger trg_discord_notify after update on private.state
  for each row when (old.data is distinct from new.data)
  execute function private.notify_discord_on_change();

revoke all on function private.dc_field(text, text, boolean) from public, anon, authenticated;
revoke all on function private.discord_post(text, text, int, jsonb) from public, anon, authenticated;
revoke all on function private.notify_discord_on_change() from public, anon, authenticated;

-- ---------------------------------------------------------------- Mitarbeiter-State (sicherer)
-- Änderungen gegenüber supabase_update_termine.sql:
--  * kein Zurückschreiben eines veralteten Gesamtstands (konnte parallel eingegangene Bestellungen löschen)
--  * discordWebhook nur für die Führungsebene
create or replace function public.api_staff_state(p_token text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare m jsonb; d jsonb; d0 jsonb; st jsonb;
begin
  m := private.auth(p_token);
  if m is null then return jsonb_build_object('error', 'Nicht angemeldet', 'status', 401); end if;
  select data into d from private.state where id = 'main';
  d := coalesce(d, '{}'::jsonb);
  d0 := d;
  d := private.expire_vips(d);
  if d is distinct from d0 then
    d := private.load();            -- gesperrt und frisch gelesen, dann speichern
    perform private.save(d);
  end if;
  if not exists (select 1 from jsonb_array_elements(coalesce(d->'staff', '[]'::jsonb)) s where coalesce((s->>'onDuty')::boolean, false)) then
    update private.state set data = jsonb_set(data, '{status,isOpen}', 'false'::jsonb)
     where id = 'main' and coalesce((data->'status'->>'isOpen')::boolean, false);
    d := jsonb_set(d, '{status,isOpen}', 'false'::jsonb);
  end if;
  st := coalesce(d->'status', '{}'::jsonb);
  if not private.is_mgmt(m, d) then st := st - 'discordWebhook'; end if;
  return jsonb_build_object(
    'status', st,
    'roles', coalesce(d->'roles', '[]'::jsonb),
    'staff', private.staff_view(coalesce(d->'staff', '[]'::jsonb)),
    'menu', coalesce(d->'menu', '[]'::jsonb),
    'orders', coalesce(d->'orders', '[]'::jsonb),
    'reservations', coalesce(d->'reservations', '[]'::jsonb),
    'customers', private.customer_view(coalesce(d->'customers', '[]'::jsonb)),
    'vipApplications', coalesce(d->'vipApplications', '[]'::jsonb),
    'appointments', coalesce(d->'appointments', '[]'::jsonb),
    'news', coalesce(d->'news', '[]'::jsonb),
    'jobs', coalesce(d->'jobs', '[]'::jsonb),
    'discounts', coalesce(d->'discounts', '[]'::jsonb));
end $$;

revoke all on function public.api_staff_state(text) from public;
grant execute on function public.api_staff_state(text) to anon, authenticated;


-- TEST (optional, einzeln ausführen): sendet eine Testmeldung an den gespeicherten Webhook
-- select private.discord_post((select data->'status'->>'discordWebhook' from private.state where id = 'main'),
--                             '✅ Soul Sushi Test', 3066993, '[]'::jsonb);
-- Antwort von Discord ansehen (204 = ok):
-- select status_code, content from net._http_response order by created desc limit 3;

-- ===== 07_avatar_bereinigung.sql =====
-- Alte lokale Screenshot- und Discord-CDN-Avatare entfernen; Speisekarte bleibt unberührt.
update private.state s
set data = jsonb_set(s.data, '{staff}', (
  select coalesce(jsonb_agg(
    case when coalesce(e->>'avatar', '') like 'file:///%'
              or coalesce(e->>'avatar', '') like 'https://cdn.discordapp.com/attachments/%'
         then e || jsonb_build_object('avatar', '') else e end
    order by ord), '[]'::jsonb)
  from jsonb_array_elements(coalesce(s.data->'staff', '[]'::jsonb)) with ordinality t(e, ord)
))
where s.id = 'main';

-- ===== 08_endstand.sql =====
-- Zusammengeführter Endstand: alle Funktionen, VIP 1 Monat, D’Antonio Special.
create or replace function private.vip_until() returns bigint
language sql stable as $$ select (extract(epoch from (now() + interval '1 month')) * 1000)::bigint $$;

create or replace function private.expire_vips(d jsonb) returns jsonb
language plpgsql as $$
declare now_ms bigint := private.now_id();
begin
  if d is null or jsonb_typeof(d->'customers') <> 'array' then return d; end if;
  return jsonb_set(d, '{customers}', (
    select coalesce(jsonb_agg(
      case
        when coalesce(c->>'vipStatus', 'Kein') = 'Kein' then c
        when (c->>'vipUntil') is null then c || jsonb_build_object('vipUntil', private.vip_until())
        when (c->>'vipUntil')::bigint < now_ms then
          c || jsonb_build_object('vipStatus', 'Kein', 'discount', 0, 'vipUntil', null::int, 'vipExpiredTier', c->>'vipStatus')
        else c end order by o), '[]'::jsonb)
    from jsonb_array_elements(d->'customers') with ordinality t(c, o)));
end $$;

create or replace function private.expire_vips(d jsonb) returns jsonb
language plpgsql as $$
declare now_ms bigint := private.now_id();
begin
  if d is null or jsonb_typeof(d->'customers') <> 'array' then return d; end if;
  return jsonb_set(d, '{customers}', (
    select coalesce(jsonb_agg(
      case
        when coalesce(c->>'vipStatus', 'Kein') = 'Kein' then c
        when (c->>'vipUntil') is null then c || jsonb_build_object('vipUntil', private.vip_until())
        when (c->>'vipUntil')::bigint < now_ms then
          c || jsonb_build_object('vipStatus', 'Kein', 'discount', 0, 'vipUntil', null::int, 'vipExpiredTier', c->>'vipStatus')
        else c end order by o), '[]'::jsonb)
    from jsonb_array_elements(d->'customers') with ordinality t(c, o)));
end $$;

create or replace function private.default_vip_tiers() returns jsonb
language sql immutable as $$
  select '[
    {"id":"t1","name":"Silver VIP","label":"Stufe 1","price":"65.000 €","discount":5,"style":"silver",
     "perks":["5 % Rabatt auf alle Speisen","Kostenloses Getränk pro Besuch"]},
    {"id":"t2","name":"Gold VIP","label":"Stufe 2","price":"95.000 €","discount":10,"style":"gold",
     "perks":["10 % Rabatt auf alle Speisen","Kostenloses Getränk und Dessert pro Besuch"]},
    {"id":"t3","name":"Black VIP","label":"Höchste Stufe","price":"150.000 €","discount":15,"style":"black",
     "perks":["15 % Rabatt auf alle Speisen","Kostenloses VIP-Menü einmal pro Woche","Bevorzugte Bedienung","Exklusive Einladung zu VIP-Events"]}
  ]'::jsonb
$$;

create or replace function private.load() returns jsonb
language plpgsql as $$
declare d jsonb; k text;
begin
  select data into d from private.state where id = 'main' for update;
  if d is null then
    d := jsonb_build_object('status', '{"isOpen":true,"workload":"Niedrig","discordWebhook":""}'::jsonb);
  end if;
  foreach k in array array['roles','staff','menu','orders','reservations','customers','vipApplications','appointments','news','jobs','discounts'] loop
    if d->k is null then d := jsonb_set(d, array[k], '[]'::jsonb); end if;
  end loop;
  if d->'vipTiers' is null then d := jsonb_set(d, '{vipTiers}', private.default_vip_tiers()); end if;
  return private.expire_vips(d);
end $$;

create or replace function public.api_public_state() returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb;
begin
  select data into d from private.state where id = 'main';
  d := coalesce(d, '{}'::jsonb);
  return jsonb_build_object(
    'status',  jsonb_build_object('isOpen', case when exists (select 1 from jsonb_array_elements(coalesce(d->'staff', '[]'::jsonb)) st where coalesce((st->>'onDuty')::boolean, false)) then coalesce(d->'status'->'isOpen', 'true'::jsonb) else 'false'::jsonb end,
                                  'workload', coalesce(d->'status'->'workload', '"Niedrig"'::jsonb),
                                  'discordInvite', coalesce(d->'status'->'discordInvite', '""'::jsonb),
                                  'applicationsOpen', coalesce(d->'status'->'applicationsOpen', 'false'::jsonb)),
    'roles',   coalesce(d->'roles', '[]'::jsonb),
    'staff',   private.staff_public(coalesce(d->'staff', '[]'::jsonb)),
    'menu',    coalesce(d->'menu', '[]'::jsonb),
    'news',    coalesce(d->'news', '[]'::jsonb),
    'jobs',    coalesce(d->'jobs', '[]'::jsonb),
    'vipTiers', coalesce(d->'vipTiers', private.default_vip_tiers()),
    'orders', '[]'::jsonb, 'reservations', '[]'::jsonb, 'customers', '[]'::jsonb, 'vipApplications', '[]'::jsonb);
end $$;

create or replace function public.api_staff_state(p_token text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare m jsonb; d jsonb; d0 jsonb; st jsonb;
begin
  m := private.auth(p_token);
  if m is null then return jsonb_build_object('error', 'Nicht angemeldet', 'status', 401); end if;
  select data into d from private.state where id = 'main';
  d := coalesce(d, '{}'::jsonb);
  d0 := d;
  d := private.expire_vips(d);
  if d is distinct from d0 then
    d := private.load();            -- gesperrt und frisch gelesen, dann speichern
    perform private.save(d);
  end if;
  if not exists (select 1 from jsonb_array_elements(coalesce(d->'staff', '[]'::jsonb)) s where coalesce((s->>'onDuty')::boolean, false)) then
    update private.state set data = jsonb_set(data, '{status,isOpen}', 'false'::jsonb)
     where id = 'main' and coalesce((data->'status'->>'isOpen')::boolean, false);
    d := jsonb_set(d, '{status,isOpen}', 'false'::jsonb);
  end if;
  st := coalesce(d->'status', '{}'::jsonb);
  if not private.is_mgmt(m, d) then st := st - 'discordWebhook'; end if;
  return jsonb_build_object(
    'status', st,
    'roles', coalesce(d->'roles', '[]'::jsonb),
    'staff', private.staff_view(coalesce(d->'staff', '[]'::jsonb)),
    'menu', coalesce(d->'menu', '[]'::jsonb),
    'orders', coalesce(d->'orders', '[]'::jsonb),
    'reservations', coalesce(d->'reservations', '[]'::jsonb),
    'customers', private.customer_view(coalesce(d->'customers', '[]'::jsonb)),
    'vipApplications', coalesce(d->'vipApplications', '[]'::jsonb),
    'appointments', coalesce(d->'appointments', '[]'::jsonb),
    'news', coalesce(d->'news', '[]'::jsonb),
    'jobs', coalesce(d->'jobs', '[]'::jsonb),
    'discounts', coalesce(d->'discounts', '[]'::jsonb),
    'vipTiers', coalesce(d->'vipTiers', private.default_vip_tiers()));
end $$;

create or replace function public.api_staff_do(p_token text, p_action text, p jsonb) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare
  m jsonb; d jsonb; mg boolean; res jsonb; e jsonb; nid text; tier text; patch jsonb; on_duty boolean; nt jsonb;
begin
  m := private.auth(p_token);
  if m is null then return jsonb_build_object('error', 'Nicht angemeldet', 'status', 401); end if;
  d := private.load();
  mg := private.is_mgmt(m, d);
  p := coalesce(p, '{}'::jsonb);

  if p_action not in ('toggle', 'order_create', 'order_status', 'reservation_delete', 'shop_toggle') and not mg then
    return jsonb_build_object('error', 'Nur Führungsebene', 'status', 403);
  end if;

  case p_action
    when 'toggle' then
      if p->>'id' <> m->>'id' and not mg then
        return jsonb_build_object('error', 'Du kannst nur dich selbst einstempeln', 'status', 403);
      end if;
      e := private.arr_get(d->'staff', p->>'id');
      if e is not null then
        on_duty := not coalesce((e->>'onDuty')::boolean, false);
        d := jsonb_set(d, '{staff}', private.arr_patch(d->'staff', p->>'id',
              jsonb_build_object('onDuty', on_duty, 'clockIn', case when on_duty then private.hhmm() else '-' end)));
      end if;
      if not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        d := jsonb_set(d, '{status,isOpen}', 'false'::jsonb);
      end if;
      res := private.staff_view(d->'staff');

    when 'shop_toggle' then
      if coalesce((d->'status'->>'isOpen')::boolean, false) = false
         and not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        return jsonb_build_object('error', 'Der Laden kann erst geöffnet werden, wenn mindestens ein Mitarbeiter eingestempelt ist.', 'status', 409);
      end if;
      d := jsonb_set(d, '{status,isOpen}', to_jsonb(not coalesce((d->'status'->>'isOpen')::boolean, false)));
      res := d->'status';

    when 'order_create' then
      if jsonb_typeof(p->'items') <> 'array' then return jsonb_build_object('error', 'Ungültige Bestellung', 'status', 400); end if;
      res := jsonb_build_object('id', floor(1000 + random() * 9000)::int, 'staffId', m->'id',
              'customer', left(coalesce(nullif(p->>'customer', ''), 'Tisch / Laufkunde'), 60),
              'table', left(coalesce(nullif(p->>'table', ''), 'Abholung'), 60),
              'items', p->'items', 'total', coalesce((p->>'total')::numeric, 0),
              'status', 'In Zubereitung', 'time', private.hhmm(), 'timestamp', private.now_id());
      d := jsonb_set(d, '{orders}', jsonb_build_array(res) || (d->'orders'));

    when 'order_status' then
      d := jsonb_set(d, '{orders}', private.arr_patch(d->'orders', p->>'id', jsonb_build_object('status', left(p->>'status', 40))));
      res := d->'orders';

    when 'order_archive' then
      d := jsonb_set(d, '{orders}', private.arr_patch(d->'orders', p->>'id', jsonb_build_object('status', 'Archiviert')));
      res := d->'orders';

    when 'order_delete' then
      d := jsonb_set(d, '{orders}', private.arr_del(d->'orders', p->>'id'));
      res := d->'orders';

    when 'reservation_delete' then
      d := jsonb_set(d, '{reservations}', private.arr_del(d->'reservations', p->>'id'));
      res := d->'reservations';

    when 'status' then
      if coalesce((p->>'isOpen')::boolean, false) and not exists (select 1 from jsonb_array_elements(d->'staff') st where coalesce((st->>'onDuty')::boolean, false)) then
        return jsonb_build_object('error', 'Der Laden kann erst geöffnet werden, wenn mindestens ein Mitarbeiter eingestempelt ist.', 'status', 409);
      end if;
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('isOpen', 'workload', 'discordWebhook', 'discordInvite', 'applicationsOpen')), '{}'::jsonb);
      d := jsonb_set(d, '{status}', coalesce(d->'status', '{}'::jsonb) || patch);
      res := d->'status';

    when 'customer_update' then
      e := private.arr_get(d->'customers', p->>'id');
      if e is not null then
        tier := coalesce(p->>'vipStatus', e->>'vipStatus');
        if tier is distinct from e->>'vipStatus'
           and (tier = 'D’Antonio Special' or e->>'vipStatus' = 'D’Antonio Special')
           and coalesce(m->>'role', '') not in ('Geschäftsführung', 'Manager', 'Developer') then
          return jsonb_build_object('error', 'D’Antonio Special vergeben nur Geschäftsführung, Manager oder Developer.', 'status', 403);
        end if;
        patch := jsonb_build_object('vipStatus', tier,
                  'isStammkunde', coalesce((p->>'isStammkunde')::boolean, (e->>'isStammkunde')::boolean, false),
                  'hasHausverbot', coalesce((p->>'hasHausverbot')::boolean, (e->>'hasHausverbot')::boolean, false),
                  'discount', private.discount_of(tier),
                  'vipUntil', case when tier is null or tier = 'Kein' then null::jsonb
                                   when tier is distinct from e->>'vipStatus' then to_jsonb(private.vip_until())
                                   else e->'vipUntil' end,
                  'vipExpiredTier', case when tier is null or tier = 'Kein' then e->'vipExpiredTier' else null::jsonb end);
        d := jsonb_set(d, '{customers}', private.arr_patch(d->'customers', p->>'id', patch));
      end if;
      res := private.customer_view(d->'customers');

    when 'customer_delete' then
      if private.arr_get(d->'customers', p->>'id') is null then
        return jsonb_build_object('error', 'Kundenkonto wurde nicht gefunden oder bereits gelöscht.', 'status', 404);
      end if;
      d := jsonb_set(d, '{customers}', private.arr_del(d->'customers', p->>'id'));
      res := private.customer_view(d->'customers');

    when 'vip_action' then
      e := private.arr_get(d->'vipApplications', p->>'id');
      if e is not null then
        d := jsonb_set(d, '{vipApplications}', private.arr_patch(d->'vipApplications', p->>'id',
              jsonb_build_object('status', left(p->>'action', 30))));
        if p->>'action' = 'Akzeptiert' then
          d := jsonb_set(d, '{customers}', (
            select coalesce(jsonb_agg(case when lower(c->>'username') = lower(e->>'username') and coalesce(c->>'vipStatus', '') <> 'D’Antonio Special'
                   then (c || jsonb_build_object('vipStatus', e->>'tier', 'discount', private.discount_of(e->>'tier'), 'vipUntil', private.vip_until(), 'vipExpiredTier', null::int)) else c end order by o), '[]'::jsonb)
            from jsonb_array_elements(d->'customers') with ordinality t(c, o)));
        end if;
      end if;
      res := d->'vipApplications';

    when 'vip_delete' then
      e := private.arr_get(d->'vipApplications', p->>'id');
      if e is null then
        return jsonb_build_object('error', 'Antrag nicht gefunden oder bereits gelöscht.', 'status', 404);
      end if;
      if e->>'status' <> 'Abgelehnt' then
        return jsonb_build_object('error', 'Es können nur abgelehnte Anträge gelöscht werden.', 'status', 409);
      end if;
      d := jsonb_set(d, '{vipApplications}', private.arr_del(d->'vipApplications', p->>'id'));
      res := d->'vipApplications';

    when 'vip_delete_rejected' then
      d := jsonb_set(d, '{vipApplications}', (
        select coalesce(jsonb_agg(a order by o), '[]'::jsonb)
        from jsonb_array_elements(d->'vipApplications') with ordinality t(a, o)
        where a->>'status' <> 'Abgelehnt'));
      res := d->'vipApplications';

    when 'appointment_action' then
      e := private.arr_get(d->'appointments', p->>'id');
      if e is null then
        return jsonb_build_object('error', 'Termin nicht gefunden.', 'status', 404);
      end if;
      if p->>'action' not in ('Akzeptiert', 'Abgelehnt', 'Verschoben', 'In Bearbeitung') then
        return jsonb_build_object('error', 'Ungültiger Status', 'status', 400);
      end if;
      patch := jsonb_build_object('status', p->>'action', 'updatedAt', private.now_id());
      if p->>'action' = 'Verschoben' then
        if coalesce(p->>'date', '') = '' or coalesce(p->>'time', '') = '' then
          return jsonb_build_object('error', 'Neues Datum und neue Uhrzeit angeben.', 'status', 400);
        end if;
        patch := patch || jsonb_build_object(
          'date', left(p->>'date', 20), 'time', left(p->>'time', 10),
          'origDate', coalesce(e->>'origDate', e->>'date'), 'origTime', coalesce(e->>'origTime', e->>'time'));
      end if;
      d := jsonb_set(d, '{appointments}', private.arr_patch(d->'appointments', p->>'id', patch));
      res := d->'appointments';

    when 'appointment_delete' then
      d := jsonb_set(d, '{appointments}', private.arr_del(d->'appointments', p->>'id'));
      res := d->'appointments';

    when 'role_add' then
      d := jsonb_set(d, '{roles}', d->'roles' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'name', left(p->>'name', 40),
            'isManagement', coalesce((p->>'isManagement')::boolean, false),
            'color', coalesce(nullif(p->>'color', ''), '#c82333'))));
      res := d->'roles';

    when 'role_delete' then
      d := jsonb_set(d, '{roles}', private.arr_del(d->'roles', p->>'id'));
      res := d->'roles';

    when 'staff_add' then
      if length(coalesce(p->>'pin', '1234')) < 4 then return jsonb_build_object('error', 'PIN zu kurz', 'status', 400); end if;
      d := jsonb_set(d, '{staff}', d->'staff' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'name', left(p->>'name', 40), 'role', p->>'role',
            'pinHash', extensions.crypt(coalesce(nullif(p->>'pin', ''), '1234'), extensions.gen_salt('bf')),
            'avatar', coalesce(nullif(p->>'avatar', ''), 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?auto=format&fit=crop&w=300&q=80'),
            'onDuty', false, 'clockIn', '-')));
      res := private.staff_view(d->'staff');

    when 'staff_update' then
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('name', 'role', 'avatar')), '{}'::jsonb);
      if p ? 'pin' then
        if length(coalesce(p->>'pin', '')) < 4 then return jsonb_build_object('error', 'PIN zu kurz', 'status', 400); end if;
        patch := patch || jsonb_build_object('pinHash', extensions.crypt(p->>'pin', extensions.gen_salt('bf')));
      end if;
      d := jsonb_set(d, '{staff}', private.arr_patch(d->'staff', p->>'id', patch));
      res := private.staff_view(d->'staff');

    when 'staff_delete' then
      d := jsonb_set(d, '{staff}', private.arr_del(d->'staff', p->>'id'));
      delete from private.sessions where staff_id = p->>'id';
      res := private.staff_view(d->'staff');

    when 'discount_add' then
      if btrim(coalesce(p->>'code', '')) = '' then
        return jsonb_build_object('error', 'Bitte einen Code angeben.', 'status', 400);
      end if;
      d := jsonb_set(d, '{discounts}', coalesce(d->'discounts', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
            'id', private.now_id()::text, 'code', left(btrim(p->>'code'), 30), 'name', left(coalesce(p->>'name', ''), 120),
            'group', left(coalesce(nullif(btrim(p->>'group'), ''), 'Sonstiges'), 40))));
      res := d->'discounts';

    when 'discount_update' then
      patch := jsonb_build_object('code', left(btrim(coalesce(p->>'code', '')), 30), 'name', left(coalesce(p->>'name', ''), 120),
                                  'group', left(coalesce(nullif(btrim(p->>'group'), ''), 'Sonstiges'), 40));
      d := jsonb_set(d, '{discounts}', private.arr_patch(d->'discounts', p->>'id', patch));
      res := d->'discounts';

    when 'discount_delete' then
      d := jsonb_set(d, '{discounts}', private.arr_del(d->'discounts', p->>'id'));
      res := d->'discounts';

    when 'vip_tier_add' then
      nt := private.vip_tier_clean(p, private.now_id()::text);
      if lower(nt->>'name') like '%antonio%' then
        return jsonb_build_object('error', 'D’Antonio Special ist nicht käuflich und keine Stufe.', 'status', 409);
      end if;
      if nt->>'name' = '' then
        return jsonb_build_object('error', 'Bitte einen Namen für die Stufe angeben.', 'status', 400);
      end if;
      if exists (select 1 from jsonb_array_elements(d->'vipTiers') t where lower(t->>'name') = lower(nt->>'name')) then
        return jsonb_build_object('error', 'Eine Stufe mit diesem Namen gibt es schon.', 'status', 409);
      end if;
      d := jsonb_set(d, '{vipTiers}', d->'vipTiers' || jsonb_build_array(nt));
      res := d->'vipTiers';

    when 'vip_tier_update' then
      e := private.arr_get(d->'vipTiers', p->>'id');
      if e is null then
        return jsonb_build_object('error', 'Stufe nicht gefunden.', 'status', 404);
      end if;
      nt := private.vip_tier_clean(p, p->>'id');
      if nt->>'name' = '' then
        return jsonb_build_object('error', 'Bitte einen Namen für die Stufe angeben.', 'status', 400);
      end if;
      if exists (select 1 from jsonb_array_elements(d->'vipTiers') t
                  where lower(t->>'name') = lower(nt->>'name') and t->>'id' <> p->>'id') then
        return jsonb_build_object('error', 'Eine Stufe mit diesem Namen gibt es schon.', 'status', 409);
      end if;
      d := jsonb_set(d, '{vipTiers}', private.arr_patch(d->'vipTiers', p->>'id', nt));
      -- Kunden dieser Stufe: neuer Name + neuer Rabatt
      d := jsonb_set(d, '{customers}', (
        select coalesce(jsonb_agg(case when c->>'vipStatus' = e->>'name'
               then c || jsonb_build_object('vipStatus', nt->>'name', 'discount', (nt->>'discount')::int) else c end order by o), '[]'::jsonb)
        from jsonb_array_elements(d->'customers') with ordinality t(c, o)));
      -- Anträge für diese Stufe: neuer Name
      d := jsonb_set(d, '{vipApplications}', (
        select coalesce(jsonb_agg(case when a->>'tier' = e->>'name'
               then a || jsonb_build_object('tier', nt->>'name') else a end order by o), '[]'::jsonb)
        from jsonb_array_elements(d->'vipApplications') with ordinality t(a, o)));
      res := d->'vipTiers';

    when 'vip_tier_delete' then
      e := private.arr_get(d->'vipTiers', p->>'id');
      if e is null then
        return jsonb_build_object('error', 'Stufe nicht gefunden.', 'status', 404);
      end if;
      d := jsonb_set(d, '{vipTiers}', private.arr_del(d->'vipTiers', p->>'id'));
      -- Kunden dieser Stufe verlieren den VIP-Status
      d := jsonb_set(d, '{customers}', (
        select coalesce(jsonb_agg(case when c->>'vipStatus' = e->>'name'
               then c || jsonb_build_object('vipStatus', 'Kein', 'discount', 0) else c end order by o), '[]'::jsonb)
        from jsonb_array_elements(d->'customers') with ordinality t(c, o)));
      -- offene Anträge für diese Stufe werden abgelehnt
      d := jsonb_set(d, '{vipApplications}', (
        select coalesce(jsonb_agg(case when a->>'tier' = e->>'name' and a->>'status' in ('Ausstehend', 'Warteliste')
               then a || jsonb_build_object('status', 'Abgelehnt') else a end order by o), '[]'::jsonb)
        from jsonb_array_elements(d->'vipApplications') with ordinality t(a, o)));
      res := d->'vipTiers';

    when 'news_add' then
      if btrim(coalesce(p->>'title', '')) = '' then
        return jsonb_build_object('error', 'Bitte einen Titel angeben.', 'status', 400);
      end if;
      d := jsonb_set(d, '{news}', jsonb_build_array(jsonb_build_object(
            'id', private.now_id()::text, 'createdAt', private.now_id(), 'title', left(btrim(p->>'title'), 120),
            'text', left(coalesce(p->>'text', ''), 1500), 'pinned', coalesce((p->>'pinned')::boolean, false))) || coalesce(d->'news', '[]'::jsonb));
      res := d->'news';

    when 'news_update' then
      patch := jsonb_build_object('title', left(btrim(coalesce(p->>'title', '')), 120), 'text', left(coalesce(p->>'text', ''), 1500),
                                  'pinned', coalesce((p->>'pinned')::boolean, false));
      d := jsonb_set(d, '{news}', private.arr_patch(d->'news', p->>'id', patch));
      res := d->'news';

    when 'news_delete' then
      d := jsonb_set(d, '{news}', private.arr_del(d->'news', p->>'id'));
      res := d->'news';

    when 'job_add' then
      if btrim(coalesce(p->>'title', '')) = '' then
        return jsonb_build_object('error', 'Bitte eine Stellenbezeichnung angeben.', 'status', 400);
      end if;
      d := jsonb_set(d, '{jobs}', coalesce(d->'jobs', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
            'id', private.now_id()::text, 'title', left(btrim(p->>'title'), 80), 'type', left(coalesce(p->>'type', ''), 40),
            'description', left(coalesce(p->>'description', ''), 800), 'requirements', left(coalesce(p->>'requirements', ''), 800))));
      res := d->'jobs';

    when 'job_update' then
      patch := jsonb_build_object('title', left(btrim(coalesce(p->>'title', '')), 80), 'type', left(coalesce(p->>'type', ''), 40),
                                  'description', left(coalesce(p->>'description', ''), 800), 'requirements', left(coalesce(p->>'requirements', ''), 800));
      d := jsonb_set(d, '{jobs}', private.arr_patch(d->'jobs', p->>'id', patch));
      res := d->'jobs';

    when 'job_delete' then
      d := jsonb_set(d, '{jobs}', private.arr_del(d->'jobs', p->>'id'));
      res := d->'jobs';

    when 'menu_add' then
      d := jsonb_set(d, '{menu}', d->'menu' || jsonb_build_array(jsonb_build_object(
            'id', private.now_id(), 'category', left(p->>'category', 40), 'name', left(p->>'name', 80),
            'desc', left(coalesce(p->>'desc', ''), 300), 'price', coalesce((p->>'price')::numeric, 0))));
      res := d->'menu';

    when 'menu_update' then
      patch := coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) t(k, v)
                          where k in ('name', 'category', 'desc')), '{}'::jsonb);
      if p ? 'price' then patch := patch || jsonb_build_object('price', (p->>'price')::numeric); end if;
      d := jsonb_set(d, '{menu}', private.arr_patch(d->'menu', p->>'id', patch));
      res := d->'menu';

    when 'menu_delete' then
      d := jsonb_set(d, '{menu}', private.arr_del(d->'menu', p->>'id'));
      res := d->'menu';

    else
      return jsonb_build_object('error', 'Unbekannte Aktion', 'status', 400);
  end case;

  perform private.save(d);
  return res;
end $$;

create or replace function public.api_vip_apply(p_username text, p_phone text, p_tier text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; a jsonb;
begin
  d := private.load();
  if coalesce(p_username, '') = '' or coalesce(p_phone, '') = '' or not exists (
       select 1 from jsonb_array_elements(d->'vipTiers') t where t->>'name' = p_tier) then
    return jsonb_build_object('error', 'Fehlende Angaben', 'status', 400);
  end if;
  a := jsonb_build_object('id', private.now_id()::text, 'username', left(p_username, 30),
        'phone', left(p_phone, 40), 'tier', p_tier, 'status', 'Ausstehend', 'timestamp', private.now_id());
  d := jsonb_set(d, '{vipApplications}', jsonb_build_array(a) || (d->'vipApplications'));
  perform private.save(d);
  return jsonb_build_object('success', true, 'application', a);
end $$;

create or replace function public.api_customer_login(p_username text, p_password text) returns jsonb
language plpgsql security definer set search_path = private, public as $$
declare d jsonb; d0 jsonb; c jsonb; k text := 'c:' || lower(coalesce(p_username, ''));
begin
  if private.is_locked(k) then
    return jsonb_build_object('error', 'Zu viele Versuche. Bitte 10 Minuten warten.', 'status', 429);
  end if;
  select data into d from private.state where id = 'main';
  d0 := d;
  d := private.expire_vips(d);
  if d is distinct from d0 then perform private.save(d); end if;
  select e into c from jsonb_array_elements(coalesce(d->'customers', '[]'::jsonb)) e
   where lower(e->>'username') = lower(coalesce(p_username, '')) limit 1;
  if c is null or c->>'passHash' is null or extensions.crypt(coalesce(p_password, ''), c->>'passHash') <> c->>'passHash' then
    perform private.add_fail(k);
    return jsonb_build_object('error', 'Ungültiger Benutzername oder Passwort', 'status', 401);
  end if;
  delete from private.attempts where key = k;
  return jsonb_build_object('success', true, 'customer', c - 'passHash');
end $$;

revoke all on function private.vip_until(), private.expire_vips(jsonb), private.load(), private.default_vip_tiers() from public, anon, authenticated;
revoke all on function public.api_public_state() from public;
grant execute on function public.api_public_state() to anon, authenticated;
revoke all on function public.api_staff_state(text) from public;
grant execute on function public.api_staff_state(text) to anon, authenticated;
revoke all on function public.api_staff_do(text,text,jsonb) from public;
grant execute on function public.api_staff_do(text,text,jsonb) to anon, authenticated;
revoke all on function public.api_vip_apply(text,text,text) from public;
grant execute on function public.api_vip_apply(text,text,text) to anon, authenticated;
revoke all on function public.api_customer_login(text,text) from public;
grant execute on function public.api_customer_login(text,text) to anon, authenticated;
commit;
