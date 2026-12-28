begin;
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
commit;
