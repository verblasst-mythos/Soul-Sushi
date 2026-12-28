begin;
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
