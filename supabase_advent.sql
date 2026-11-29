-- Soul Sushi – Adventskalender (1.–24. Dezember 2026)
-- Einmal im Supabase SQL Editor ausführen. Ändert nichts an bestehenden Tabellen/Funktionen.
-- Kunden- und Mitarbeiter-Login werden über die vorhandenen Funktionen
-- api_customer_login und api_staff_state geprüft (kein eigenes Hashing nötig).

create table if not exists public.advent_prizes (
  day int primary key check (day between 1 and 24),
  title text not null,
  descr text not null default '',
  kind text not null default 'item'   -- item | discount | grand
);

create table if not exists public.advent_claims (
  id bigserial primary key,
  username text not null,
  day int not null references public.advent_prizes(day),
  opened_at timestamptz not null default now(),
  code text not null,
  redeemed_at timestamptz,
  unique (username, day)
);

alter table public.advent_prizes enable row level security;
alter table public.advent_claims enable row level security;
revoke all on public.advent_prizes, public.advent_claims from anon, authenticated;

-- Gewinne (jederzeit änderbar: update public.advent_prizes set title='…' where day=5;)
insert into public.advent_prizes (day, title, descr, kind) values
 (1,  'Gratis Miso-Suppe',            'Zu jeder Bestellung eine Miso-Suppe aufs Haus.', 'item'),
 (2,  '5 % Rabatt',                   'Einmalig 5 % auf deine nächste Bestellung.', 'discount'),
 (3,  'Gratis Edamame',               'Eine Portion Edamame zu deinem Essen.', 'item'),
 (4,  'Softgetränk aufs Haus',        'Ein Softgetränk deiner Wahl.', 'item'),
 (5,  '10 % Rabatt',                  'Einmalig 10 % auf deine nächste Bestellung.', 'discount'),
 (6,  'Gratis Gyoza',                 'Eine Portion Gyoza dazu.', 'item'),
 (7,  'Gratis Mochi',                 'Ein Mochi zum Dessert.', 'item'),
 (8,  '5 % Rabatt',                   'Einmalig 5 % auf deine nächste Bestellung.', 'discount'),
 (9,  'Gratis Wakame-Salat',          'Ein Wakame-Salat aufs Haus.', 'item'),
 (10, 'Gratis Maki-Roll',             'Eine Maki-Roll deiner Wahl.', 'item'),
 (11, '10 % Rabatt',                  'Einmalig 10 % auf deine nächste Bestellung.', 'discount'),
 (12, 'Getränk + Dessert',            'Ein Getränk und ein Dessert aufs Haus.', 'item'),
 (13, 'Gratis Tempura-Garnelen',      'Eine Portion Tempura-Garnelen dazu.', 'item'),
 (14, '15 % Rabatt',                  'Einmalig 15 % auf deine nächste Bestellung.', 'discount'),
 (15, 'Gratis Edamame + Miso',        'Edamame und Miso-Suppe aufs Haus.', 'item'),
 (16, 'Gratis Nigiri-Set',            'Ein Nigiri-Set (4 Stück) aufs Haus.', 'item'),
 (17, '10 % Rabatt',                  'Einmalig 10 % auf deine nächste Bestellung.', 'discount'),
 (18, 'Gratis Dessert',               'Ein Dessert deiner Wahl.', 'item'),
 (19, '15 % Rabatt',                  'Einmalig 15 % auf deine nächste Bestellung.', 'discount'),
 (20, 'Gratis Sushi-Roll Special',    'Eine Special-Roll des Hauses.', 'item'),
 (21, '20 % Rabatt',                  'Einmalig 20 % auf deine nächste Bestellung.', 'discount'),
 (22, 'Gratis Vorspeisen-Teller',     'Ein Vorspeisen-Teller für den Tisch.', 'item'),
 (23, 'Gratis Getränke für 2',        'Zwei Getränke deiner Wahl.', 'item'),
 (24, 'HAUPTPREIS: Sushi-Platte für 2','Eine große Sushi-Platte für zwei Personen.', 'grand')
on conflict (day) do nothing;

-- Heutiger Türchen-Tag in Berlin: 0 = noch nicht gestartet, 1–24 = Tag, 25 = vorbei
create or replace function public._advent_today() returns int
language sql stable as $$
  select case
    when (now() at time zone 'Europe/Berlin')::date < date '2026-12-01' then 0
    when (now() at time zone 'Europe/Berlin')::date > date '2026-12-24' then 25
    else extract(day from (now() at time zone 'Europe/Berlin')::date)::int end
$$;

-- Kunde prüfen -> liefert kanonischen Benutzernamen oder wirft Fehler
create or replace function public._advent_auth_customer(p_username text, p_password text) returns text
language plpgsql security definer set search_path = public as $$
declare v jsonb; u text;
begin
  v := to_jsonb(public.api_customer_login(p_username, p_password));
  if v ? 'error' then raise exception '%', coalesce(v->>'error', 'Login fehlgeschlagen'); end if;
  u := coalesce(v->'customer'->>'username', p_username);
  return u;
end $$;

create or replace function public.api_advent_state(p_username text, p_password text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare u text; t int := public._advent_today(); res jsonb;
begin
  begin u := public._advent_auth_customer(p_username, p_password);
  exception when others then return jsonb_build_object('error', sqlerrm, 'status', 401); end;
  select jsonb_build_object(
    'today', t,
    'doors', coalesce(jsonb_agg(jsonb_build_object(
      'day', p.day,
      'canOpen', (p.day <= t and c.id is null),
      'opened', (c.id is not null),
      'title', case when c.id is not null then p.title end,
      'descr', case when c.id is not null then p.descr end,
      'kind',  case when c.id is not null then p.kind end,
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
declare u text; t int := public._advent_today(); pr public.advent_prizes; cl public.advent_claims;
begin
  begin u := public._advent_auth_customer(p_username, p_password);
  exception when others then return jsonb_build_object('error', sqlerrm, 'status', 401); end;
  if p_day is null or p_day < 1 or p_day > 24 then return jsonb_build_object('error','Ungültiges Türchen','status',400); end if;
  if p_day > t then return jsonb_build_object('error','Dieses Türchen ist noch zu – komm am '||p_day||'. Dezember wieder!','status',403); end if;
  select * into pr from public.advent_prizes where day = p_day;
  select * into cl from public.advent_claims where lower(username) = lower(u) and day = p_day;
  if cl.id is null then
    insert into public.advent_claims (username, day, code)
    values (u, p_day, upper(substr(md5(random()::text || clock_timestamp()::text), 1, 6)))
    returning * into cl;
  end if;
  return jsonb_build_object('day', p_day, 'title', pr.title, 'descr', pr.descr, 'kind', pr.kind,
                            'code', cl.code, 'redeemed', cl.redeemed_at is not null);
end $$;

create or replace function public._advent_auth_staff(p_token text) returns void
language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  v := to_jsonb(public.api_staff_state(p_token));
  if v ? 'error' then raise exception 'Nicht angemeldet'; end if;
end $$;

-- Mitarbeiter: alle Türchen-Gewinne ansehen
create or replace function public.api_staff_advent(p_token text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  begin perform public._advent_auth_staff(p_token);
  exception when others then return jsonb_build_object('error','Nicht angemeldet','status',401); end;
  return jsonb_build_object(
    'today', public._advent_today(),
    'prizes', (select coalesce(jsonb_agg(to_jsonb(p) order by p.day), '[]'::jsonb) from public.advent_prizes p),
    'claims', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', c.id, 'username', c.username, 'day', c.day, 'title', p.title, 'descr', p.descr,
        'code', c.code, 'openedAt', c.opened_at, 'redeemedAt', c.redeemed_at
      ) order by c.opened_at desc), '[]'::jsonb)
      from public.advent_claims c join public.advent_prizes p on p.day = c.day));
end $$;

-- Mitarbeiter: Gewinn als eingelöst markieren / zurücknehmen
create or replace function public.api_staff_advent_redeem(p_token text, p_id bigint, p_redeemed boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  begin perform public._advent_auth_staff(p_token);
  exception when others then return jsonb_build_object('error','Nicht angemeldet','status',401); end;
  update public.advent_claims set redeemed_at = case when p_redeemed then now() else null end where id = p_id;
  return jsonb_build_object('success', true);
end $$;

revoke all on function public._advent_today(), public._advent_auth_customer(text,text), public._advent_auth_staff(text) from public, anon, authenticated;
grant execute on function public.api_advent_state(text,text), public.api_advent_open(text,text,int),
  public.api_staff_advent(text), public.api_staff_advent_redeem(text,bigint,boolean) to anon, authenticated;
