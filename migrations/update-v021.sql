-- Što veliš? 0.2.1 — nakon 0.2.0. Ne mijenja postojeće ankete, sesije ni glasove.
begin;
create table if not exists sv_private.drafts (
 owner uuid not null, id text not null check(id ~ '^[0-9a-f]{32}$'),
 body jsonb not null, revision integer not null default 1,
 updated_at timestamptz not null default now(), primary key(owner,id)
);
alter table sv_private.drafts enable row level security;
revoke all on sv_private.drafts from public, anon, authenticated;
create or replace function public.sv_library() returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();
begin
 if u is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then raise exception 'Prijavi se kao voditelj.'; end if;
 return jsonb_build_object('drafts',coalesce((select jsonb_agg(jsonb_build_object('body',d.body,'revision',d.revision) order by d.updated_at desc) from sv_private.drafts d where d.owner=u),'[]'::jsonb),
 'recent',coalesce((select jsonb_agg(to_jsonb(r) order by r.created_at desc) from (select code,title,phase,created_at from sv_private.rooms where owner=u order by created_at desc limit 200) r),'[]'::jsonb));
end $$;
create or replace function public.sv_save_draft(p_body jsonb,p_revision int) returns int language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); k text:=p_body->>'id'; rev int; q jsonb;
begin
 if u is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then raise exception 'Prijavi se kao voditelj.'; end if;
 if k is null or k !~ '^[0-9a-f]{32}$' or p_revision is null or p_revision<0 or jsonb_typeof(p_body) is distinct from 'object' or octet_length(p_body::text)>2000000 or jsonb_typeof(p_body->'title') is distinct from 'string' or length(p_body->>'title')>150 or jsonb_typeof(p_body->'questions') is distinct from 'array' or jsonb_typeof(p_body->'leaderboard') is distinct from 'boolean' then raise exception 'Neispravna priprema.'; end if;
 if jsonb_array_length(p_body->'questions')>100 then raise exception 'Najviše 100 pitanja.'; end if;
 for q in select value from jsonb_array_elements(p_body->'questions') loop
  if jsonb_typeof(q) is distinct from 'object' or jsonb_typeof(q->'text') is distinct from 'string' or length(q->>'text')>400 or jsonb_typeof(q->'options') is distinct from 'array' then raise exception 'Neispravno pitanje.'; end if;
  if jsonb_array_length(q->'options')>24 or exists(select 1 from jsonb_array_elements(q->'options') o(v) where jsonb_typeof(v) is distinct from 'string' or length(v#>>'{}')>220) then raise exception 'Neispravni odgovori.'; end if;
 end loop;
 if p_revision=0 then
  insert into sv_private.drafts(owner,id,body) values(u,k,p_body) on conflict do nothing returning revision into rev;
 else
  update sv_private.drafts set body=p_body,revision=revision+1,updated_at=clock_timestamp() where owner=u and id=k and revision=p_revision returning revision into rev;
 end if;
 if rev is null then
  -- Safe retry when response was lost after a successful write.
  select revision into rev from sv_private.drafts where owner=u and id=k and body=p_body;
  if rev is null then raise exception 'SUKOB_VERZIJA: priprema je izmijenjena ili obrisana na drugom uređaju.'; end if;
 end if;
 return rev;
end $$;
create or replace function public.sv_delete_draft(p_id text,p_revision int) returns void language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();
begin
 if u is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then raise exception 'Prijavi se kao voditelj.'; end if;
 delete from sv_private.drafts where owner=u and id=p_id and revision=p_revision;
 if not found and exists(select 1 from sv_private.drafts where owner=u and id=p_id) then raise exception 'SUKOB_VERZIJA: priprema je izmijenjena na drugom uređaju.'; end if;
end $$;
revoke all on function public.sv_library(),public.sv_save_draft(jsonb,int),public.sv_delete_draft(text,int) from public,anon,authenticated;
grant execute on function public.sv_library(),public.sv_save_draft(jsonb,int),public.sv_delete_draft(text,int) to authenticated;
commit;
