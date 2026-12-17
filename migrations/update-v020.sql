-- Što veliš? v0.2.0 — migration after 0.1.3. Existing data is retained.
begin;
alter table sv_private.rooms add column if not exists display_idx integer;
create or replace function sv_private.result_mode(q jsonb) returns text language sql immutable set search_path='' as $$
 select case when q->>'type'='poll' then case when q->>'resultsMode' in ('live','manual','auto') then q->>'resultsMode' when q->>'live'='true' then 'live' else 'manual' end else 'manual' end
$$;
revoke all on function sv_private.result_mode(jsonb) from public, anon, authenticated;
create or replace function public.sv_present(p_code text,p_idx int) returns void language plpgsql security definer set search_path='' as $$
declare r sv_private.rooms%rowtype;
begin
 select * into r from sv_private.rooms where code=p_code and owner=auth.uid() for update;
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if p_idx is not null and (p_idx<0 or p_idx>r.idx or (p_idx=r.idx and r.phase<>'ended')) then raise exception 'Rezultat još nije dostupan.'; end if;
 update sv_private.rooms set display_idx=p_idx where code=p_code;
end $$;
revoke all on function public.sv_present(text,int) from public, anon, authenticated;
grant execute on function public.sv_present(text,int) to authenticated;
create or replace function public.sv_reveal_now(p_code text,p_idx int) returns void language plpgsql security definer set search_path='' as $$
declare r sv_private.rooms%rowtype;
begin
 select * into r from sv_private.rooms where code=p_code and owner=auth.uid() for update;
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if p_idx is null or r.idx<>p_idx or r.phase not in ('open','closed') then raise exception 'Pitanje je već promijenjeno.'; end if;
 update sv_private.rooms set display_idx=null,phase='reveal',deadline=null where code=p_code;
end $$;
revoke all on function public.sv_reveal_now(text,int) from public, anon, authenticated;
grant execute on function public.sv_reveal_now(text,int) to authenticated;
create or replace function public.sv_advance(p_code text,p_idx int)
returns void language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; q jsonb; sec int;
begin
 select * into r from sv_private.rooms where code=p_code and owner=auth.uid() for update;
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if p_idx is null or r.idx<>p_idx or r.phase='ended' then raise exception 'Pitanje je već promijenjeno.'; end if;
 q:=r.questions->greatest(0,r.idx);
 if q->>'type' is distinct from 'poll' or (r.idx>=0 and sv_private.result_mode(q)<>'live' and r.phase<>'reveal') then raise exception 'Ova radnja je dostupna za ankete sa dostupnim rezultatima.'; end if;
 if r.idx+1<jsonb_array_length(r.questions) then
  sec:=coalesce((r.questions->(r.idx+1)->>'seconds')::int,0);
  update sv_private.rooms set display_idx=null,idx=r.idx+1,phase='open',deadline=case when sec>0 then clock_timestamp()+make_interval(secs=>sec) else null end where code=p_code;
 else
  update sv_private.rooms set display_idx=null,phase='ended',deadline=null where code=p_code;
 end if;
end $$;
revoke all on function public.sv_advance(text,int) from public, anon, authenticated;
grant execute on function public.sv_advance(text,int) to authenticated;
create or replace function public.sv_control(p_code text,p_action text)
returns void language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; ph text; sec int;
begin
 select * into r from sv_private.rooms where code=p_code and owner=auth.uid() for update;
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 ph:=case when r.phase='open' and r.deadline<=clock_timestamp() then 'closed' else r.phase end;
 if p_action='next' and ph in ('lobby','closed','reveal') and r.idx+1<jsonb_array_length(r.questions) then
  sec:=(r.questions->(r.idx+1)->>'seconds')::int;
  update sv_private.rooms set display_idx=null,idx=r.idx+1,phase='open',deadline=case when sec>0 then clock_timestamp()+make_interval(secs=>sec) else null end where code=p_code;
 elsif p_action='close' and ph='open' then update sv_private.rooms set phase='closed',deadline=null where code=p_code;
 elsif p_action='reveal' and ph='closed' then update sv_private.rooms set display_idx=null,phase='reveal',deadline=null where code=p_code;
 elsif p_action='end' and ph in ('closed','reveal') and r.idx=jsonb_array_length(r.questions)-1 then update sv_private.rooms set display_idx=null,phase='ended',deadline=null where code=p_code;
 else raise exception 'Ova radnja trenutno nije dostupna.';
 end if;
end $$;

create or replace function public.sv_state(p_code text,p_player text,p_host boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; ph text; q jsonb; outq jsonb; counts jsonb; results jsonb; ranks jsonb:='[]'; n int; answered int; own jsonb; alias_name text; quiz_total int; display_q jsonb; display_result jsonb; di int;
begin
 select * into r from sv_private.rooms where code=p_code;
 if not found then raise exception 'Sesija nije pronađena.'; end if;
 if coalesce(p_host,false) and (auth.uid() is null or r.owner<>auth.uid()) then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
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
  outq:=jsonb_build_object('text',q->'text','type',q->'type','options',q->'options','maxChoices',coalesce((q->>'maxChoices')::int,1),'otherIndex',q->'otherIndex','noneIndex',q->'noneIndex','live',sv_private.result_mode(q)='live','resultsMode',sv_private.result_mode(q),'correct',case when ph='reveal' and q->>'type'='quiz' then q->'correct' else null end);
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
  display_result:=jsonb_build_object('idx',di,'phase','reveal','deadline',null,'question',jsonb_build_object('text',display_q->'text','type',display_q->'type','options',display_q->'options','maxChoices',coalesce((display_q->>'maxChoices')::int,1),'correct',case when display_q->>'type'='quiz' then display_q->'correct' else null end),'answered',(select count(*) from sv_private.votes v where v.code=p_code and v.idx=di),'counts',(select jsonb_agg((select count(*) from sv_private.votes v where v.code=p_code and v.idx=di and g.i=any(coalesce(v.choices,array[v.choice]))) order by g.i) from generate_series(0,jsonb_array_length(display_q->'options')-1) g(i)));
 end if;
 return jsonb_build_object('presentation',display_result,'code' ,r.code,'title',r.title,'phase',ph,'idx',r.idx,'total',jsonb_array_length(r.questions),'deadline',case when r.deadline is not null then (extract(epoch from r.deadline)*1000)::bigint else null end,'people',n,'answered',answered,'question',outq,'counts',counts,'own',own,'alias',alias_name,'ranking',ranks,'leaderboard',r.leaderboard,'quizTotal',quiz_total,'questions',case when coalesce(p_host,false) then r.questions else null end,'results',results);
end $$;


notify pgrst, 'reload schema';
commit;
