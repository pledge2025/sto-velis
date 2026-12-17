-- Što veliš? v0.3.1 — apply after v0.3.0. No records are deleted.
-- Run with no active live session. Existing RPC signatures remain compatible.
begin;
alter table sv_private.rooms add column if not exists opened_at timestamptz;
alter table sv_private.players add column if not exists joined_at timestamptz not null default now();
create or replace function sv_private.mark_opened() returns trigger
language plpgsql set search_path='' as $$
begin
 if new.phase='open' and (old.phase<>'open' or new.idx<>old.idx) then new.opened_at:=clock_timestamp(); end if;
 return new;
end $$;
revoke all on function sv_private.mark_opened() from public,anon,authenticated;
-- PostgreSQL 14+ supports CREATE OR REPLACE TRIGGER.
create or replace trigger sv_mark_opened before update on sv_private.rooms
for each row execute function sv_private.mark_opened();
create or replace function sv_private.auto_ready(p_code text,p_opened timestamptz) returns boolean
language sql volatile set search_path='' as $$
 select p_opened is not null and clock_timestamp()>=p_opened+interval '15 seconds'
 and not exists(select 1 from sv_private.players p where p.code=p_code and p.joined_at>clock_timestamp()-interval '15 seconds')
$$;
revoke all on function sv_private.auto_ready(text,timestamptz) from public,anon,authenticated;
create or replace function sv_private.question_result(p_code text,p_idx int,p_q jsonb,p_full boolean) returns jsonb
language sql stable set search_path='' as $$
 with ballot as materialized (select choice,choices,other_text from sv_private.votes where code=p_code and idx=p_idx),
 totals as (select count(*) as n,case when p_full then coalesce(jsonb_agg(other_text) filter(where other_text is not null),'[]'::jsonb) else '[]'::jsonb end as texts from ballot),
 grouped as (select a.i,count(*) as n from ballot b cross join lateral unnest(coalesce(b.choices,array[b.choice])) a(i) group by a.i)
 select jsonb_build_object('answered',totals.n,'counts',(select jsonb_agg(coalesce(grouped.n,0) order by g.i) from generate_series(0,jsonb_array_length(p_q->'options')-1) g(i) left join grouped on grouped.i=g.i))
 || case when p_full then jsonb_build_object('otherTexts',totals.texts) else '{}'::jsonb end from totals
$$;
revoke all on function sv_private.question_result(text,int,jsonb,boolean) from public,anon,authenticated;

create or replace function public.sv_join(p_code text,p_player text)
returns void language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; n int;
begin
 if p_player is null or p_player !~ '^[0-9a-f]{32}$' then raise exception 'Neispravan učesnik.'; end if;
 select * into r from sv_private.rooms where code=p_code for update;
 if not found then raise exception 'Sesija nije pronađena.'; end if;
 if exists(select 1 from sv_private.players where code=p_code and player=p_player) then return; end if;
 if r.public_closed or r.phase='ended' then raise exception 'Sesija je završena.'; end if;
 select count(*) into n from sv_private.players where code=p_code;
 if n>=150 then raise exception 'Dostignut je limit od 150 učesnika.'; end if;
 insert into sv_private.players(code,player,alias,joined_at) values(p_code,p_player,'Učesnik '||lpad((n+1)::text, greatest(2,length((n+1)::text)), '0'),clock_timestamp());
end $$;
create or replace function public.sv_vote(p_code text,p_player text,p_idx int,p_choice int)
returns void language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; prev_vote sv_private.votes%rowtype;
begin
 select * into r from sv_private.rooms where code=p_code for share;
 if not found then raise exception 'Sesija nije pronađena.'; end if;
 if r.public_closed then raise exception 'Javni pristup sesiji je zatvoren.'; end if;
 select * into prev_vote from sv_private.votes where code=p_code and player=p_player and idx=p_idx;
 if found then
  if prev_vote.choices is null and prev_vote.choice=p_choice then return; end if;
  raise exception 'Odgovor je već zabilježen.';
 end if;
 if r.phase<>'open' or r.idx<>p_idx or (r.deadline is not null and clock_timestamp()>=r.deadline) then raise exception 'Glasanje nije otvoreno.'; end if;
 if p_idx is null or p_choice is null or p_choice<0 or p_choice>=jsonb_array_length(r.questions->r.idx->'options') then raise exception 'Nevažeći odgovor.'; end if;
 if r.questions->r.idx->>'type' is distinct from 'quiz' then raise exception 'Osvježi aplikaciju i pošalji odgovor ponovo.'; end if;
 if not exists(select 1 from sv_private.players where code=p_code and player=p_player) then raise exception 'Prvo se pridruži sesiji.'; end if;
 insert into sv_private.votes(code,player,idx,choice) values(p_code,p_player,p_idx,p_choice) on conflict do nothing;
 if not found then
  select * into prev_vote from sv_private.votes where code=p_code and player=p_player and idx=p_idx;
  if prev_vote.choices is null and prev_vote.choice=p_choice then return; end if;
  raise exception 'Odgovor je već zabilježen.';
 end if;
end $$;
create or replace function public.sv_vote_multi(p_code text,p_player text,p_idx int,p_choices int[],p_other text)
returns void language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; q jsonb; n int; m int; oi int; ni int; prev_vote sv_private.votes%rowtype;
begin
 select * into r from sv_private.rooms where code=p_code for share;
 if not found then raise exception 'Sesija nije pronađena.'; end if;
 if r.public_closed then raise exception 'Javni pristup sesiji je zatvoren.'; end if;
 select * into prev_vote from sv_private.votes where code=p_code and player=p_player and idx=p_idx;
 if found then
  if prev_vote.choices=p_choices and prev_vote.other_text is not distinct from nullif(trim(p_other),'') then return; end if;
  raise exception 'Odgovor je već zabilježen.';
 end if;
 if r.phase<>'open' or p_idx is null or r.idx<>p_idx or (r.deadline is not null and clock_timestamp()>=r.deadline) then raise exception 'Glasanje nije otvoreno.'; end if;
 q:=r.questions->r.idx;
 if q->>'type'<>'poll' then raise exception 'Pitanje nije anketa.'; end if;
 n:=jsonb_array_length(q->'options'); m:=coalesce((q->>'maxChoices')::int,1); oi:=(q->>'otherIndex')::int; ni:=(q->>'noneIndex')::int;
 if p_choices is null or array_ndims(p_choices) is distinct from 1 or cardinality(p_choices) not between 1 and m or exists(select 1 from unnest(p_choices) x where x is null or x<0 or x>=n) or (select count(distinct x) from unnest(p_choices) x)<>cardinality(p_choices) then raise exception 'Provjeri izabrane odgovore.'; end if;
 if ni=any(p_choices) and cardinality(p_choices)>1 then raise exception 'Ovaj odgovor isključuje ostale.'; end if;
 if oi=any(p_choices) then
  if p_other is null or length(trim(p_other)) not between 1 and 220 then raise exception 'Molimo navedite drugi odgovor (do 220 znakova).'; end if;
 else p_other:=null; end if;
 if not exists(select 1 from sv_private.players where code=p_code and player=p_player) then raise exception 'Prvo se pridruži sesiji.'; end if;
 insert into sv_private.votes(code,player,idx,choice,choices,other_text) values(p_code,p_player,p_idx,p_choices[1],p_choices,nullif(trim(p_other),'')) on conflict do nothing;
 if not found then
  select * into prev_vote from sv_private.votes where code=p_code and player=p_player and idx=p_idx;
  if prev_vote.choices=p_choices and prev_vote.other_text is not distinct from nullif(trim(p_other),'') then return; end if;
  raise exception 'Odgovor je već zabilježen.';
 end if;
end $$;
create or replace function sv_private.state_core(p_code text,p_player text,p_host boolean,p_full boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; ph text; q jsonb; outq jsonb; counts jsonb; results jsonb; ranks jsonb:='[]'; n int; answered int; own jsonb; alias_name text; quiz_total int; display_q jsonb; display_result jsonb; di int; current_result jsonb; past_result jsonb;
begin
 select * into r from sv_private.rooms where code=p_code;
 if not found then raise exception 'Sesija nije pronađena.'; end if;
 if coalesce(p_host,false) and (auth.uid() is null or r.owner<>auth.uid()) then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if not coalesce(p_host,false) and r.public_closed then raise exception 'Javni pristup sesiji je zatvoren.'; end if;
 ph:=case when r.phase='open' and r.deadline<=clock_timestamp() then 'closed' else r.phase end;
 select count(*) into n from sv_private.players where code=p_code;
 select count(*) into answered from sv_private.votes where code=p_code and idx=r.idx;
 -- Only take an exclusive lock when automatic completion might be possible.
 if ph in ('open','closed') and r.phase='open' and r.questions->r.idx->>'type'='poll' and sv_private.result_mode(r.questions->r.idx)='auto' and (ph='closed' or (n>0 and answered>=n and sv_private.auto_ready(r.code,r.opened_at))) then
  select * into r from sv_private.rooms where code=p_code for update;
  if not found then raise exception 'Sesija nije pronađena.'; end if;
  if coalesce(p_host,false) and (auth.uid() is null or r.owner<>auth.uid()) then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
  if not coalesce(p_host,false) and r.public_closed then raise exception 'Javni pristup sesiji je zatvoren.'; end if;
  select count(*) into n from sv_private.players where code=p_code;
  select count(*) into answered from sv_private.votes where code=p_code and idx=r.idx;
  if r.phase='open' and r.questions->r.idx->>'type'='poll' and sv_private.result_mode(r.questions->r.idx)='auto' and ((r.deadline is not null and r.deadline<=clock_timestamp()) or (n>0 and answered>=n and sv_private.auto_ready(r.code,r.opened_at))) then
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
  if ph='reveal' or (q->>'type'='poll' and sv_private.result_mode(q)='live') then
   current_result:=sv_private.question_result(p_code,r.idx,q,false);
   counts:=current_result->'counts'; answered:=(current_result->>'answered')::int;
  end if;
 end if;
 if ph='ended' and r.leaderboard then
  select coalesce(jsonb_agg(to_jsonb(x) order by x.score desc,x.alias),'[]') into ranks from (
   select p.alias, count(v.choice) filter(where r.questions->v.idx->>'type'='quiz' and (r.questions->v.idx->>'correct')::int=v.choice) as score
   from sv_private.players p left join sv_private.votes v on v.code=p.code and v.player=p.player
   where p.code=p_code group by p.alias order by score desc,p.alias limit 10
  ) x;
 end if;
 if coalesce(p_host,false) and coalesce(p_full,false) then
  select jsonb_agg(jsonb_build_object('text',x.q->'text','type',x.q->'type','options',x.q->'options','correct',case when x.q->>'type'='quiz' then x.q->'correct' else null end)||sv_private.question_result(p_code,(x.ord-1)::int,x.q,true) order by x.ord) into results from jsonb_array_elements(r.questions) with ordinality x(q,ord);
 end if;
 di:=r.display_idx;
 if di is not null and di>=0 and (di<r.idx or ph='ended' and di=r.idx) then
  display_q:=r.questions->di;
  past_result:=sv_private.question_result(p_code,di,display_q,false);
  display_result:=jsonb_build_object('idx',di,'phase','reveal','deadline',null,'question',jsonb_build_object('text',display_q->'text','type',display_q->'type','options',display_q->'options','maxChoices',coalesce((display_q->>'maxChoices')::int,1),'chart',display_q->'chart','chartOrder',display_q->'chartOrder','chartMetric',display_q->'chartMetric','correct',case when display_q->>'type'='quiz' then display_q->'correct' else null end))||past_result;
 end if;
 return jsonb_build_object('publicClosed',r.public_closed,'presentation',display_result,'code' ,r.code,'title',r.title,'phase',ph,'idx',r.idx,'total',jsonb_array_length(r.questions),'deadline',case when r.deadline is not null then (extract(epoch from r.deadline)*1000)::bigint else null end,'people',n,'answered',answered,'question',outq,'counts',counts,'own',own,'alias',alias_name,'ranking',ranks,'leaderboard',r.leaderboard,'quizTotal',quiz_total,'questions',case when coalesce(p_host,false) then r.questions else null end,'results',results);
end $$;

revoke all on function sv_private.state_core(text,text,boolean,boolean) from public,anon,authenticated;
create or replace function public.sv_state(p_code text,p_player text,p_host boolean) returns jsonb
language sql security definer set search_path='' as $$ select sv_private.state_core(p_code,p_player,p_host,true) $$;
create or replace function public.sv_state_live(p_code text,p_player text,p_host boolean) returns jsonb
language sql security definer set search_path='' as $$ select sv_private.state_core(p_code,p_player,p_host,false) $$;
-- Protect legacy control actions against stale buttons/two presenter tabs.
create or replace function public.sv_control_checked(p_code text,p_action text,p_idx int) returns void
language plpgsql security definer set search_path='' as $$
declare r sv_private.rooms%rowtype;
begin
 select * into r from sv_private.rooms where code=p_code and owner=auth.uid() for update;
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if p_idx is null or p_idx<>r.idx then raise exception 'Pitanje je već promijenjeno.'; end if;
 perform public.sv_control(p_code,p_action);
end $$;
revoke all on function public.sv_state(text,text,boolean),public.sv_state_live(text,text,boolean),public.sv_join(text,text),public.sv_vote(text,text,int,int),public.sv_vote_multi(text,text,int,int[],text),public.sv_control_checked(text,text,int) from public,anon,authenticated;
grant execute on function public.sv_state(text,text,boolean),public.sv_state_live(text,text,boolean),public.sv_join(text,text),public.sv_vote(text,text,int,int),public.sv_vote_multi(text,text,int,int[],text) to anon,authenticated;
grant execute on function public.sv_control_checked(text,text,int) to authenticated;
notify pgrst, 'reload schema';
commit;
