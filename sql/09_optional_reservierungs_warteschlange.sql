-- NUR ausführen, wenn die Tabelle public.reservations und ein Cloudflare-Worker dafür existieren.
-- Zusammen mit 06 können Reservierungen sonst doppelt in Discord erscheinen.
-- Soul Sushi – Reparatur: Discord-Warteschlange für Reservierungen
-- Ablauf: private.state -> (sync_public_reservations) -> public.reservations -> Trigger -> public.reservation_events
--         -> Cloudflare-Worker holt per claim_reservation_events -> Discord -> finish_reservation_event
-- Sicher: löscht keine Reservierungen. Einmal im Supabase SQL Editor ausführen.
begin;

-- Warteschlange (Tabelle fehlte nach dem Zurücksetzen)
create table if not exists public.reservation_events (
  id           uuid primary key default gen_random_uuid(),
  event_type   text not null check (event_type in ('created', 'updated', 'cancelled')),
  payload      jsonb not null,
  status       text not null default 'pending' check (status in ('pending', 'processing', 'done', 'failed')),
  attempts     int  not null default 0,
  last_error   text,
  created_at   timestamptz not null default now(),
  locked_at    timestamptz,
  processed_at timestamptz
);
create index if not exists reservation_events_open_idx on public.reservation_events (status, created_at);
alter table public.reservation_events enable row level security;  -- keine Policies: nur service_role/Funktionen

-- Trigger-Funktion: neue / geänderte / gelöschte Reservierung -> Event
create or replace function public.handle_reservation_event() returns trigger
language plpgsql security definer set search_path = public as $$
declare ev text; j jsonb;
begin
  begin
    if tg_op = 'INSERT' then
      ev := 'created'; j := to_jsonb(new);
    elsif tg_op = 'UPDATE' then
      -- die Spiegelung schreibt bei jedem Speichern alle Zeilen neu: nur echte Änderungen melden
      if (old.customer_name, old.phone, old.reservation_date, old.reservation_time, old.guests, old.notes)
         is not distinct from
         (new.customer_name, new.phone, new.reservation_date, new.reservation_time, new.guests, new.notes) then
        return new;
      end if;
      ev := 'updated'; j := to_jsonb(new);
    else
      ev := 'cancelled'; j := to_jsonb(old) || jsonb_build_object('status', 'Storniert');
    end if;
    insert into public.reservation_events (event_type, payload)
    values (ev, jsonb_build_object('status', 'Bestätigt') || j);
  exception when others then
    null;  -- Discord-Probleme dürfen Reservierungen nie blockieren
  end;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;

drop trigger if exists trg_reservation_events on public.reservations;
create trigger trg_reservation_events
  after insert or update or delete on public.reservations
  for each row execute function public.handle_reservation_event();

-- Vom Worker aufgerufen: offene Events abholen (max. 5 Versuche je Event)
create or replace function public.claim_reservation_events(p_limit int default 20) returns jsonb
language plpgsql security definer set search_path = public as $$
declare res jsonb;
begin
  with c as (
    select id from public.reservation_events
     where attempts < 5
       and (status = 'pending' or (status = 'processing' and locked_at < now() - interval '5 minutes'))
     order by created_at
     limit greatest(1, least(coalesce(p_limit, 20), 50))
     for update skip locked),
  u as (
    update public.reservation_events e
       set status = 'processing', locked_at = now(), attempts = e.attempts + 1
      from c where e.id = c.id
    returning e.id, e.event_type, e.payload, e.created_at)
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'event_type', event_type, 'payload', payload) order by created_at), '[]'::jsonb)
    into res from u;
  return res;
end $$;

-- Vom Worker aufgerufen: Event als erledigt / fehlgeschlagen markieren
drop function if exists public.finish_reservation_event(uuid, text);
create function public.finish_reservation_event(p_event_id uuid, p_error text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  update public.reservation_events
     set status = case when p_error is null then 'done'
                       when attempts >= 5 then 'failed'
                       else 'pending' end,
         last_error = left(p_error, 500),
         processed_at = case when p_error is null then now() end,
         locked_at = null
   where id = p_event_id;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.claim_reservation_events(int) from public, anon, authenticated;
revoke all on function public.finish_reservation_event(uuid, text) from public, anon, authenticated;
grant execute on function public.claim_reservation_events(int) to service_role;
grant execute on function public.finish_reservation_event(uuid, text) to service_role;

commit;

