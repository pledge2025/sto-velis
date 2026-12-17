-- Dashboard v0.5.3: metadata only; no changes to saved drafts, sessions or votes.
-- Compatible with v0.5.1+ and earlier library clients.
begin;
create or replace function public.sv_library() returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();
begin
 if u is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then
  raise exception 'Prijavi se kao voditelj.';
 end if;
 return jsonb_build_object(
 'drafts',coalesce((select jsonb_agg(jsonb_build_object('body',d.body,'revision',d.revision,'updated_at',d.updated_at) order by d.updated_at desc) from sv_private.drafts d where d.owner=u),'[]'::jsonb),
 'recent',coalesce((select jsonb_agg(to_jsonb(r) order by r.created_at desc) from (
  select x.code,x.title,x.phase,x.created_at,(select count(*) from sv_private.players p where p.code=x.code) as people
  from (select code,title,case when phase='open' and deadline is not null and deadline<=now() then 'closed' else phase end as phase,created_at from sv_private.rooms where owner=u order by created_at desc limit 200) x
 ) r),'[]'::jsonb));
end $$;
revoke all on function public.sv_library() from public,anon,authenticated;
grant execute on function public.sv_library() to authenticated;
commit;
