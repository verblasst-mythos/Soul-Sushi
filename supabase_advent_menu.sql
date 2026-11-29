-- Soul Sushi – Adventskalender-Gewinne passend zur Speisekarte (NACH supabase_advent.sql ausführen, wiederholbar).
-- Jedes Türchen verweist auf ein Produkt der Speisekarte (Spalte product / product2). Name + Wert (Preis)
-- werden beim Öffnen live aus der Speisekarte gelesen und beim Kunden eingefroren. Wird ein Produkt
-- umbenannt/gelöscht, gilt der feste Ersatztext. Rabatt- und VIP-Türchen sind fest.
-- Produkt ändern:  update public.advent_prizes set product = 'Ramen' where day = 18;

alter table public.advent_prizes add column if not exists product  text;
alter table public.advent_prizes add column if not exists product2 text;
alter table public.advent_claims add column if not exists title text;
alter table public.advent_claims add column if not exists descr text;
alter table public.advent_claims add column if not exists kind  text;
alter table public.advent_prizes drop constraint if exists advent_prizes_kind_check;

insert into public.advent_prizes (day, title, descr, kind, product, product2) values
 (1,  'Gratis Soul Matcha',            'Ein Soul Matcha aufs Haus.', 'item', 'Soul Matcha', null),
 (2,  '5 % Rabatt',                    'Einmalig 5 % auf deine nächste Bestellung.', 'discount', null, null),
 (3,  'Gratis Mochi',                  'Ein Mochi aufs Haus.', 'item', 'Mochi', null),
 (4,  'Gratis Grüntee',                'Ein Grüntee aufs Haus.', 'item', 'Grüntee', null),
 (5,  '10 % Rabatt',                   'Einmalig 10 % auf deine nächste Bestellung.', 'discount', null, null),
 (6,  'Gratis Nigiri Sushi',           'Ein Nigiri Sushi aufs Haus.', 'item', 'Nigiri Sushi', null),
 (7,  'Gratis Lebkuchen',              'Ein Lebkuchen aufs Haus.', 'item', 'Lebkuchen', null),
 (8,  '5 % Rabatt',                    'Einmalig 5 % auf deine nächste Bestellung.', 'discount', null, null),
 (9,  'Gratis Kinderpunsch',           'Ein Kinderpunsch aufs Haus.', 'item', 'Kinderpunsch', null),
 (10, 'Gratis Soul Bowl',              'Eine Soul Bowl aufs Haus.', 'item', 'Soul Bowl', null),
 (11, '10 % Rabatt',                   'Einmalig 10 % auf deine nächste Bestellung.', 'discount', null, null),
 (12, 'Silber VIP · 1 Woche',          'Eine Woche lang Silber-VIP-Vorteile (5 % Rabatt, Getränk pro Besuch). Ein Mitarbeiter trägt es dir ein.', 'vip', null, null),
 (13, 'Gratis Schokoerdbeeren',        'Schokoerdbeeren aufs Haus.', 'item', 'Schokoerdbeeren', null),
 (14, '15 % Rabatt',                   'Einmalig 15 % auf deine nächste Bestellung.', 'discount', null, null),
 (15, 'Gratis Bubble Tea',             'Ein Bubble Tea aufs Haus.', 'item', 'Bubble Tea', null),
 (16, 'Gratis Glühwein mit Schuss',    'Ein Glühwein mit Schuss aufs Haus.', 'item', 'Glühwein Mit schuss', null),
 (17, '10 % Rabatt',                   'Einmalig 10 % auf deine nächste Bestellung.', 'discount', null, null),
 (18, 'Gratis Ramen',                  'Eine Ramen aufs Haus.', 'item', 'Ramen', null),
 (19, '5 % Rabatt',                    'Einmalig 5 % auf deine nächste Bestellung.', 'discount', null, null),
 (20, 'Gratis Soul Bowl + Soul Matcha','Eine Soul Bowl und ein Soul Matcha aufs Haus.', 'item', 'Soul Bowl', 'Soul Matcha'),
 (21, '15 % Rabatt',                   'Einmalig 15 % auf deine nächste Bestellung.', 'discount', null, null),
 (22, 'Silber VIP · 1 Woche',          'Eine Woche lang Silber-VIP-Vorteile (5 % Rabatt, Getränk pro Besuch). Ein Mitarbeiter trägt es dir ein.', 'vip', null, null),
 (23, 'Gratis Gebratene Ente + Bananensaft','Gebratene Ente und ein Bananensaft aufs Haus.', 'item', 'Gebratene Ente', 'Bananensaft'),
 (24, 'HAUPTPREIS: Sushiplatte',       'Eine Sushiplatte aufs Haus.', 'grand', 'Sushiplatte', null)
on conflict (day) do update set title = excluded.title, descr = excluded.descr, kind = excluded.kind,
  product = excluded.product, product2 = excluded.product2;

create or replace function public._advent_prize(p_day int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare pr public.advent_prizes; menu jsonb; a jsonb; b jsonb; total numeric; nm text; w text;
begin
  select * into pr from public.advent_prizes where day = p_day;
  if pr.day is null then return null; end if;
  if pr.product is null then
    return jsonb_build_object('title', pr.title, 'descr', pr.descr, 'kind', pr.kind);
  end if;
  begin menu := to_jsonb(public.api_public_state())->'menu'; exception when others then menu := null; end;
  if menu is null or jsonb_typeof(menu) <> 'array' then
    return jsonb_build_object('title', pr.title, 'descr', pr.descr, 'kind', pr.kind);
  end if;
  select e into a from jsonb_array_elements(menu) e where lower(e->>'name') = lower(pr.product) limit 1;
  if a is null then return jsonb_build_object('title', pr.title, 'descr', pr.descr, 'kind', pr.kind); end if;
  nm := a->>'name'; total := coalesce((a->>'price')::numeric, 0);
  if pr.product2 is not null then
    select e into b from jsonb_array_elements(menu) e where lower(e->>'name') = lower(pr.product2) limit 1;
    if b is not null then nm := nm || ' + ' || (b->>'name'); total := total + coalesce((b->>'price')::numeric, 0); end if;
  end if;
  w := replace(to_char(total, 'FM999990.00'), '.', ',');
  return jsonb_build_object(
    'title', case when pr.kind = 'grand' then 'HAUPTPREIS: ' || nm else 'Gratis ' || nm end,
    'descr', nm || ' aufs Haus (Wert ' || w || ' €).',
    'kind', pr.kind);
end $$;

create or replace function public.api_advent_state(p_username text, p_password text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare u text; t int := public._advent_today(); res jsonb;
begin
  begin u := public._advent_auth_customer(p_username, p_password);
  exception when others then return jsonb_build_object('error', sqlerrm, 'status', 401); end;
  select jsonb_build_object('today', t, 'doors', coalesce(jsonb_agg(jsonb_build_object(
      'day', p.day,
      'canOpen', (p.day <= t and c.id is null),
      'opened', (c.id is not null),
      'title', case when c.id is not null then coalesce(c.title, p.title) end,
      'descr', case when c.id is not null then coalesce(c.descr, p.descr) end,
      'kind',  case when c.id is not null then coalesce(c.kind, p.kind) end,
      'code',  c.code,
      'redeemed', (c.redeemed_at is not null)
    ) order by p.day), '[]'::jsonb))
  into res
  from public.advent_prizes p
  left join public.advent_claims c on c.day = p.day and lower(c.username) = lower(u);
  return res;
end $$;

create or replace function public.api_advent_open(p_username text, p_password text, p_day int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare u text; t int := public._advent_today(); pz jsonb; cl public.advent_claims;
begin
  begin u := public._advent_auth_customer(p_username, p_password);
  exception when others then return jsonb_build_object('error', sqlerrm, 'status', 401); end;
  if p_day is null or p_day < 1 or p_day > 24 then return jsonb_build_object('error','Ungültiges Türchen','status',400); end if;
  if p_day > t then return jsonb_build_object('error','Dieses Türchen ist noch zu – komm am '||p_day||'. Dezember wieder!','status',403); end if;
  select * into cl from public.advent_claims where lower(username) = lower(u) and day = p_day;
  if cl.id is null then
    pz := public._advent_prize(p_day);
    insert into public.advent_claims (username, day, code, title, descr, kind)
    values (u, p_day, upper(substr(md5(random()::text || clock_timestamp()::text), 1, 6)),
            pz->>'title', pz->>'descr', pz->>'kind')
    returning * into cl;
  end if;
  return jsonb_build_object('day', p_day, 'title', cl.title, 'descr', cl.descr, 'kind', cl.kind,
                            'code', cl.code, 'redeemed', cl.redeemed_at is not null);
end $$;

create or replace function public.api_staff_advent(p_token text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  begin perform public._advent_auth_staff(p_token);
  exception when others then return jsonb_build_object('error','Nicht angemeldet','status',401); end;
  return jsonb_build_object(
    'today', public._advent_today(),
    'prizes', (select coalesce(jsonb_agg(jsonb_build_object('day', d.day, 'title', q.x->>'title', 'descr', q.x->>'descr') order by d.day), '[]'::jsonb)
               from public.advent_prizes d cross join lateral (select public._advent_prize(d.day) as x) q),
    'claims', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', c.id, 'username', c.username, 'day', c.day,
        'title', coalesce(c.title, p.title), 'descr', coalesce(c.descr, p.descr),
        'code', c.code, 'openedAt', c.opened_at, 'redeemedAt', c.redeemed_at
      ) order by c.opened_at desc), '[]'::jsonb)
      from public.advent_claims c join public.advent_prizes p on p.day = c.day));
end $$;

revoke all on function public._advent_prize(int) from public, anon, authenticated;
grant execute on function public.api_advent_state(text,text), public.api_advent_open(text,text,int), public.api_staff_advent(text) to anon, authenticated;
