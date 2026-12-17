-- Što veliš? 0.4.0 — after 0.3.1; no data deletion.
begin;
create or replace function public.sv_create(p_code text,p_title text,p_questions jsonb,p_leaderboard boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare q jsonb; o jsonb; n int;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then raise exception 'Prijavi se kao voditelj.'; end if;
 if p_code is null or p_code !~ '^[0-9A-F]{8}$' or p_title is null or length(trim(p_title)) not between 1 and 150 or jsonb_typeof(p_questions) is distinct from 'array' or jsonb_array_length(p_questions) not between 1 and 100 then raise exception 'Neispravna sesija.'; end if;
 for q in select value from jsonb_array_elements(p_questions) loop
  if coalesce(q->>'type','') not in ('quiz','poll') or length(trim(coalesce(q->>'text',''))) not between 1 and 400 or jsonb_typeof(q->'options') is distinct from 'array' or jsonb_array_length(q->'options') not between (case when q->>'interaction' in ('word','open') then 1 else 2 end) and 24 then raise exception 'Neispravno pitanje.'; end if;
  n:=jsonb_array_length(q->'options');
  if q->>'interaction' is not null then
   if q->>'type'<>'poll' or q->>'interaction' not in ('word','open','scale','rank') then raise exception 'Nepoznata interakcija.'; end if;
   if q->>'interaction' in ('word','open') and (n<>1 or q->>'otherIndex' is distinct from '0' or coalesce(q->>'maxChoices','1')<>'1' or q->>'noneIndex' is not null) then raise exception 'Neispravno tekstualno pitanje.'; end if;
   if q->>'interaction'='rank' and (n not between 2 and 10 or q->>'maxChoices' is distinct from n::text or q->>'otherIndex' is not null or q->>'noneIndex' is not null) then raise exception 'Neispravno rangiranje.'; end if;
   if q->>'interaction'='scale' and (n not in (5,10) or coalesce(q->>'maxChoices','1')<>'1' or q->>'otherIndex' is not null or q->>'noneIndex' is not null or exists(select 1 from jsonb_array_elements_text(q->'options') with ordinality x(v,i) where v<>i::text)) then raise exception 'Neispravna skala.'; end if;
  end if;
  if q->>'type'='poll' then
   if coalesce(q->>'maxChoices','1') !~ '^[0-9]{1,2}$' or coalesce((q->>'maxChoices')::int,1) not between 1 and n then raise exception 'Neispravan broj izbora.'; end if;
   if q->>'otherIndex' is not null and (q->>'otherIndex' !~ '^[0-9]{1,2}$' or (q->>'otherIndex')::int not between 0 and n-1) then raise exception 'Neispravna opcija Drugo.'; end if;
   if q->>'noneIndex' is not null and (q->>'noneIndex' !~ '^[0-9]{1,2}$' or (q->>'noneIndex')::int not between 0 and n-1 or q->>'noneIndex'=q->>'otherIndex') then raise exception 'Neispravna isključiva opcija.'; end if;
  end if;
  for o in select value from jsonb_array_elements(q->'options') loop
   if jsonb_typeof(o)<>'string' or length(trim(o#>>'{}')) not between 1 and 220 then raise exception 'Neispravan odgovor.'; end if;
  end loop;
  if coalesce(q->>'seconds','') !~ '^[0-9]{1,3}$' or (q->>'seconds')::int not between 0 and 120 then raise exception 'Neispravan tajmer.'; end if;
  if q->>'type'='quiz' and (coalesce(q->>'correct','') !~ '^[0-9]{1,2}$' or (q->>'correct')::int not between 0 and n-1) then raise exception 'Označi tačan odgovor.'; end if;
 end loop;
 insert into sv_private.rooms(code,owner,title,questions,leaderboard) values(p_code,auth.uid(),trim(p_title),p_questions,coalesce(p_leaderboard,true));
end $$;

create or replace function sv_private.interaction_result(p_code text,p_idx int,p_q jsonb) returns jsonb
language plpgsql stable set search_path='' as $$
declare k text:=p_q->>'interaction'; n int:=jsonb_array_length(p_q->'options'); outdata jsonb;
begin
 if k='word' then
  select jsonb_build_object('words',coalesce(jsonb_agg(jsonb_build_object('text',word,'count',cnt) order by cnt desc,word),'[]'::jsonb)) into outdata from (select lower(trim(other_text)) word,count(*) cnt from sv_private.votes where code=p_code and idx=p_idx and other_text is not null group by lower(trim(other_text))) a;
 elsif k='open' then
  select jsonb_build_object('texts',coalesce(jsonb_agg(other_text order by created_at,player) filter(where other_text is not null),'[]'::jsonb)) into outdata from sv_private.votes where code=p_code and idx=p_idx;
 elsif k='rank' then
  with scores as (select a.i,sum(n-a.pos+1) points,count(*) filter(where a.pos=1) first_count from sv_private.votes v cross join lateral unnest(v.choices) with ordinality a(i,pos) where v.code=p_code and v.idx=p_idx group by a.i)
  select jsonb_build_object('scores',jsonb_agg(coalesce(s.points,0) order by g.i),'first',jsonb_agg(coalesce(s.first_count,0) order by g.i)) into outdata from generate_series(0,n-1) g(i) left join scores s on g.i=s.i;
 elsif k='scale' then
  select jsonb_build_object('average',avg(choice+1)) into outdata from sv_private.votes where code=p_code and idx=p_idx;
 end if;
 return outdata;
end $$;
revoke all on function sv_private.interaction_result(text,int,jsonb) from public,anon,authenticated;
create or replace function sv_private.question_result(p_code text,p_idx int,p_q jsonb,p_full boolean) returns jsonb
language sql stable set search_path='' as $$
 with ballot as materialized (select choice,choices,other_text from sv_private.votes where code=p_code and idx=p_idx),
 totals as (select count(*) as n,case when p_full then coalesce(jsonb_agg(other_text) filter(where other_text is not null),'[]'::jsonb) else '[]'::jsonb end as texts from ballot),
 grouped as (select a.i,count(*) as n from ballot b cross join lateral unnest(coalesce(b.choices,array[b.choice])) a(i) group by a.i)
 select jsonb_build_object('interactionData',sv_private.interaction_result(p_code,p_idx,p_q),'answered',totals.n,'counts',(select jsonb_agg(coalesce(grouped.n,0) order by g.i) from generate_series(0,jsonb_array_length(p_q->'options')-1) g(i) left join grouped on grouped.i=g.i))
 || case when p_full then jsonb_build_object('otherTexts',totals.texts) else '{}'::jsonb end from totals
$$;
revoke all on function sv_private.question_result(text,int,jsonb,boolean) from public,anon,authenticated;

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
 if q->>'interaction'='rank' and cardinality(p_choices)<>n then raise exception 'Rangiraj sve opcije.'; end if;
 if q->>'interaction'='word' and (p_other is null or length(trim(p_other)) not between 1 and 40 or trim(p_other) ~ '[[:space:]]') then raise exception 'Unesi jednu riječ do 40 znakova.'; end if;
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
  outq:=jsonb_build_object('text',q->'text','type',q->'type','interaction',q->'interaction','options',q->'options','maxChoices',coalesce((q->>'maxChoices')::int,1),'otherIndex',q->'otherIndex','noneIndex',q->'noneIndex','live',sv_private.result_mode(q)='live','resultsMode',sv_private.result_mode(q),'chart',q->'chart','chartOrder',q->'chartOrder','chartMetric',q->'chartMetric','correct',case when ph='reveal' and q->>'type'='quiz' then q->'correct' else null end);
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
  select jsonb_agg(jsonb_build_object('text',x.q->'text','type',x.q->'type','interaction',x.q->'interaction','options',x.q->'options','correct',case when x.q->>'type'='quiz' then x.q->'correct' else null end)||sv_private.question_result(p_code,(x.ord-1)::int,x.q,true) order by x.ord) into results from jsonb_array_elements(r.questions) with ordinality x(q,ord);
 end if;
 di:=r.display_idx;
 if di is not null and di>=0 and (di<r.idx or ph='ended' and di=r.idx) then
  display_q:=r.questions->di;
  past_result:=sv_private.question_result(p_code,di,display_q,false);
  display_result:=jsonb_build_object('idx',di,'phase','reveal','deadline',null,'question',jsonb_build_object('text',display_q->'text','type',display_q->'type','interaction',display_q->'interaction','options',display_q->'options','maxChoices',coalesce((display_q->>'maxChoices')::int,1),'chart',display_q->'chart','chartOrder',display_q->'chartOrder','chartMetric',display_q->'chartMetric','correct',case when display_q->>'type'='quiz' then display_q->'correct' else null end))||past_result;
 end if;
 return jsonb_build_object('publicClosed',r.public_closed,'presentation',display_result,'code' ,r.code,'title',r.title,'phase',ph,'idx',r.idx,'total',jsonb_array_length(r.questions),'deadline',case when r.deadline is not null then (extract(epoch from r.deadline)*1000)::bigint else null end,'people',n,'answered',answered,'question',outq,'interactionData',current_result->'interactionData','counts',counts,'own',own,'alias',alias_name,'ranking',ranks,'leaderboard',r.leaderboard,'quizTotal',quiz_total,'questions',case when coalesce(p_host,false) then r.questions else null end,'results',results);
end $$;

revoke all on function sv_private.state_core(text,text,boolean,boolean) from public,anon,authenticated;
revoke all on function public.sv_create(text,text,jsonb,boolean),public.sv_vote_multi(text,text,int,int[],text) from public,anon,authenticated;
grant execute on function public.sv_create(text,text,jsonb,boolean) to authenticated;
grant execute on function public.sv_vote_multi(text,text,int,int[],text) to anon,authenticated;
notify pgrst, 'reload schema';
commit;
