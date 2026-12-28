begin;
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
commit;
