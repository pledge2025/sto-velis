-- Što veliš? 0.3.0 — jedinstveno ažuriranje preko 0.2.1 ili 0.2.2.
-- Ne poziva funkciju za brisanje i ne briše podatke pri instalaciji.
begin;
alter table sv_private.rooms add column if not exists public_closed boolean not null default false;
create index if not exists sv_votes_code_idx on sv_private.votes(code,idx);
create index if not exists sv_rooms_owner_created on sv_private.rooms(owner,created_at desc);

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
create or replace function public.sv_public_access(p_code text,p_closed boolean) returns void language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or p_closed is null then raise exception 'Prijavi se kao voditelj.'; end if;
 update sv_private.rooms set public_closed=p_closed where code=p_code and owner=auth.uid() and phase='ended';
 if not found then raise exception 'Samo vlasnik završene sesije može promijeniti javni pristup.'; end if;
end $$;
revoke all on function public.sv_public_access(text,boolean) from public,anon,authenticated;
grant execute on function public.sv_public_access(text,boolean) to authenticated;
create or replace function public.sv_state(p_code text,p_player text,p_host boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; ph text; q jsonb; outq jsonb; counts jsonb; results jsonb; ranks jsonb:='[]'; n int; answered int; own jsonb; alias_name text; quiz_total int; display_q jsonb; display_result jsonb; di int;
begin
 select * into r from sv_private.rooms where code=p_code;
 if not found then raise exception 'Sesija nije pronađena.'; end if;
 if coalesce(p_host,false) and (auth.uid() is null or r.owner<>auth.uid()) then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if not coalesce(p_host,false) and r.public_closed then raise exception 'Javni pristup sesiji je zatvoren.'; end if;
 ph:=case when r.phase='open' and r.deadline<=clock_timestamp() then 'closed' else r.phase end;
 select count(*) into n from sv_private.players where code=p_code;
 select count(*) into answered from sv_private.votes where code=p_code and idx=r.idx;
 -- Only take an exclusive lock when automatic completion might be possible.
 if ph='open' and r.questions->r.idx->>'type'='poll' and sv_private.result_mode(r.questions->r.idx)='auto' and n>0 and answered>=n then
  select * into r from sv_private.rooms where code=p_code for update;
  select count(*) into n from sv_private.players where code=p_code;
  select count(*) into answered from sv_private.votes where code=p_code and idx=r.idx;
  if r.phase='open' and r.questions->r.idx->>'type'='poll' and sv_private.result_mode(r.questions->r.idx)='auto' and n>0 and answered>=n then
   update sv_private.rooms set phase='reveal',deadline=null where code=p_code returning * into r;
  end if;
  ph:=case when r.phase='open' and r.deadline<=clock_timestamp() then 'closed' else r.phase end;
 end if;
 select case when choices is null then to_jsonb(choice) else to_jsonb(choices) end into own from sv_private.votes where code=p_code and idx=r.idx and player=p_player;
 select alias into alias_name from sv_private.players where code=p_code and player=p_player;
 select count(*) into quiz_total from jsonb_array_elements(r.questions) x where x->>'type'='quiz';
 if r.idx>=0 and ph not in ('lobby','ended') then
  q:=r.questions->r.idx;
  outq:=jsonb_build_object('text',q->'text','type',q->'type','options',q->'options','maxChoices',coalesce((q->>'maxChoices')::int,1),'otherIndex',q->'otherIndex','noneIndex',q->'noneIndex','live',sv_private.result_mode(q)='live','resultsMode',sv_private.result_mode(q),'chart',q->'chart','chartOrder',q->'chartOrder','chartMetric',q->'chartMetric','correct',case when ph='reveal' and q->>'type'='quiz' then q->'correct' else null end);
  if ph='reveal' or (q->>'type'='poll' and sv_private.result_mode(q)='live') then select jsonb_agg((select count(*) from sv_private.votes v where v.code=p_code and v.idx=r.idx and g.i=any(coalesce(v.choices,array[v.choice]))) order by g.i) into counts from generate_series(0,jsonb_array_length(q->'options')-1) g(i); end if;
 end if;
 if ph='ended' and r.leaderboard then
  select coalesce(jsonb_agg(to_jsonb(x) order by x.score desc,x.alias),'[]') into ranks from (
   select p.alias, count(v.choice) filter(where r.questions->v.idx->>'type'='quiz' and (r.questions->v.idx->>'correct')::int=v.choice) as score
   from sv_private.players p left join sv_private.votes v on v.code=p.code and v.player=p.player
   where p.code=p_code group by p.alias order by score desc,p.alias limit 10
  ) x;
 end if;
 if coalesce(p_host,false) then
  select jsonb_agg(jsonb_build_object('text',x.q->'text','type',x.q->'type','options',x.q->'options','correct',case when x.q->>'type'='quiz' then x.q->'correct' else null end,'answered',(select count(*) from sv_private.votes v where v.code=p_code and v.idx=x.ord-1),'otherTexts',(select coalesce(jsonb_agg(v.other_text),'[]'::jsonb) from sv_private.votes v where v.code=p_code and v.idx=x.ord-1 and v.other_text is not null),'counts',(select jsonb_agg((select count(*) from sv_private.votes v where v.code=p_code and v.idx=x.ord-1 and g.i=any(coalesce(v.choices,array[v.choice]))) order by g.i) from generate_series(0,jsonb_array_length(x.q->'options')-1) g(i))) order by x.ord) into results from jsonb_array_elements(r.questions) with ordinality x(q,ord);
 end if;
 di:=r.display_idx;
 if di is not null and di>=0 and (di<r.idx or ph='ended' and di=r.idx) then
  display_q:=r.questions->di;
  display_result:=jsonb_build_object('idx',di,'phase','reveal','deadline',null,'question',jsonb_build_object('text',display_q->'text','type',display_q->'type','options',display_q->'options','maxChoices',coalesce((display_q->>'maxChoices')::int,1),'chart',display_q->'chart','chartOrder',display_q->'chartOrder','chartMetric',display_q->'chartMetric','correct',case when display_q->>'type'='quiz' then display_q->'correct' else null end),'answered',(select count(*) from sv_private.votes v where v.code=p_code and v.idx=di),'counts',(select jsonb_agg((select count(*) from sv_private.votes v where v.code=p_code and v.idx=di and g.i=any(coalesce(v.choices,array[v.choice]))) order by g.i) from generate_series(0,jsonb_array_length(display_q->'options')-1) g(i)));
 end if;
 return jsonb_build_object('publicClosed',r.public_closed,'presentation',display_result,'code' ,r.code,'title',r.title,'phase',ph,'idx',r.idx,'total',jsonb_array_length(r.questions),'deadline',case when r.deadline is not null then (extract(epoch from r.deadline)*1000)::bigint else null end,'people',n,'answered',answered,'question',outq,'counts',counts,'own',own,'alias',alias_name,'ranking',ranks,'leaderboard',r.leaderboard,'quizTotal',quiz_total,'questions',case when coalesce(p_host,false) then r.questions else null end,'results',results);
end $$;
notify pgrst, 'reload schema';
commit;
