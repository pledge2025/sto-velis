-- Što veliš? 0.2.2 — adds an explicit owner-only session deletion action.
-- Running this migration does not call the function or delete any data.
-- Existing foreign keys cascade from rooms to players to votes.
begin;
create or replace function public.sv_delete_room(p_code text)
returns void language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();
begin
 if u is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then
  raise exception 'Prijavi se kao voditelj.';
 end if;
 if p_code is null or p_code !~ '^[0-9A-F]{8}$' then
  raise exception 'Neispravan kod sesije.';
 end if;
 delete from sv_private.rooms where code=p_code and owner=u;
 if not found then raise exception 'Sesija nije pronađena ili nemaš pristup.'; end if;
end $$;
revoke all on function public.sv_delete_room(text) from public, anon, authenticated;
grant execute on function public.sv_delete_room(text) to authenticated;
commit;
