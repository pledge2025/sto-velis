-- Što veliš? 0.1.3. Run after 0.1.2 in the same Supabase project.
-- Adds a separate, owner-only atomic action. No existing rows or RPCs changed.
begin;
create or replace function public.sv_advance(p_code text,p_idx int)
returns void language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; q jsonb; sec int;
begin
 select * into r from sv_private.rooms where code=p_code and owner=auth.uid() for update;
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if p_idx is null or r.idx<>p_idx or r.phase='ended' then raise exception 'Pitanje je već promijenjeno.'; end if;
 q:=r.questions->greatest(0,r.idx);
 if q->>'type' is distinct from 'poll' or q->>'live' is distinct from 'true' then raise exception 'Ova radnja je dostupna samo za ankete uživo.'; end if;
 if r.idx+1<jsonb_array_length(r.questions) then
  sec:=coalesce((r.questions->(r.idx+1)->>'seconds')::int,0);
  update sv_private.rooms set idx=r.idx+1,phase='open',deadline=case when sec>0 then clock_timestamp()+make_interval(secs=>sec) else null end where code=p_code;
 else
  update sv_private.rooms set phase='ended',deadline=null where code=p_code;
 end if;
end $$;
revoke all on function public.sv_advance(text,int) from public, anon, authenticated;
grant execute on function public.sv_advance(text,int) to authenticated;
notify pgrst, 'reload schema';
commit;
