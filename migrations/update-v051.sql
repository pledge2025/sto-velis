-- Što veliš? v0.5.1. Requires 0.5.0. No deletion of survey data.
begin;
alter table sv_private.rooms add column if not exists line_style text not null default 'people' check(line_style in ('people','smile'));
create table if not exists sv_private.moderator_notes(code text primary key references sv_private.rooms(code) on delete cascade, notes text not null check(length(notes)<=20000));
alter table sv_private.moderator_notes enable row level security;
revoke all on table sv_private.moderator_notes from public,anon,authenticated;
create or replace function sv_private.validate_question(q jsonb) returns void language plpgsql set search_path='' as $$
declare o jsonb; n int;
begin
 if jsonb_typeof(q) is distinct from 'object' then raise exception 'Neispravno pitanje.'; end if;
  if q ?| array['repeatOf','guessOf','argumentGroup','argumentPart'] then raise exception 'Krug se pokreće tokom sesije.'; end if;
  if coalesce(q->>'type','') not in ('quiz','poll') or length(trim(coalesce(q->>'text',''))) not between 1 and 400 or jsonb_typeof(q->'options') is distinct from 'array' or jsonb_array_length(q->'options') not between (case when q->>'interaction' in ('word','open') then 1 else 2 end) and 24 then raise exception 'Neispravno pitanje.'; end if;
  n:=jsonb_array_length(q->'options');
  if q->>'interaction' is not null then
   if q->>'type'<>'poll' or q->>'interaction' not in ('word','open','scale','rank','sort','line','either') then raise exception 'Nepoznata interakcija.'; end if;
   if q->>'interaction' in ('word','open') and (n<>1 or q->>'otherIndex' is distinct from '0' or coalesce(q->>'maxChoices','1')<>'1' or q->>'noneIndex' is not null) then raise exception 'Neispravno tekstualno pitanje.'; end if;
   if q->>'interaction'='sort' then
    if n not between 2 and 20 or q->>'maxChoices' is distinct from n::text or q->>'otherIndex' is not null or q->>'noneIndex' is not null or jsonb_typeof(q->'categories') is distinct from 'array' then raise exception 'Neispravno razvrstavanje.'; end if;
    if jsonb_array_length(q->'categories') not between 2 and 5 or exists(select 1 from jsonb_array_elements(q->'categories') x(v) where jsonb_typeof(v)<>'string' or length(trim(v#>>'{}')) not between 1 and 60) or (select count(distinct lower(trim(v))) from jsonb_array_elements_text(q->'categories') x(v))<>jsonb_array_length(q->'categories') or (q ? 'shuffle' and jsonb_typeof(q->'shuffle') is distinct from 'boolean') then raise exception 'Neispravne kategorije.'; end if;
   end if;
   if q->>'interaction'='rank' and (n not between 2 and 10 or q->>'maxChoices' is distinct from n::text or q->>'otherIndex' is not null or q->>'noneIndex' is not null) then raise exception 'Neispravno rangiranje.'; end if;
   if q->>'interaction'='line' and (n<>21 or coalesce(q->>'maxChoices','1')<>'1' or q->>'otherIndex' is not null or q->>'noneIndex' is not null or exists(select 1 from jsonb_array_elements_text(q->'options') with ordinality x(v,i) where v<>((i-1)*5)::text)) then raise exception 'Neispravna linija.'; end if;
   if q->>'interaction'='either' and (n<>2 or coalesce(q->>'maxChoices','1')<>'1' or q->>'otherIndex' is not null or q->>'noneIndex' is not null or trim(q->'options'->>0)=trim(q->'options'->>1)) then raise exception 'Neispravne dvije opcije.'; end if;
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

end $$;
revoke all on function sv_private.validate_question(jsonb) from public,anon,authenticated;
create or replace function sv_private.base_result_051(p_code text,p_idx int,p_q jsonb,p_full boolean) returns jsonb
language sql stable set search_path='' as $$
 with ballot as materialized (select choice,choices,other_text from sv_private.votes where code=p_code and idx=p_idx),
 totals as (select count(*) as n,case when p_full then coalesce(jsonb_agg(other_text) filter(where other_text is not null),'[]'::jsonb) else '[]'::jsonb end as texts from ballot),
 grouped as (select a.i,count(*) as n from ballot b cross join lateral unnest(coalesce(b.choices,array[b.choice])) a(i) group by a.i)
 select jsonb_build_object('interactionData',sv_private.interaction_result(p_code,p_idx,p_q),'answered',totals.n,'counts',(select jsonb_agg(case when p_q->>'interaction'='sort' then totals.n else coalesce(grouped.n,0) end order by g.i) from generate_series(0,jsonb_array_length(p_q->'options')-1) g(i) left join grouped on grouped.i=g.i))
 || case when p_full then jsonb_build_object('otherTexts',totals.texts) else '{}'::jsonb end from totals
$$;
revoke all on function sv_private.base_result_051(text,int,jsonb,boolean) from public,anon,authenticated;
create or replace function sv_private.question_result(p_code text,p_idx int,p_q jsonb,p_full boolean) returns jsonb
language plpgsql stable set search_path='' as $$
declare res jsonb; d jsonb; b jsonb; questions jsonb; bi int; args jsonb;
begin
 res:=sv_private.base_result_051(p_code,p_idx,p_q,p_full);
 d:=coalesce(nullif(res->'interactionData','null'::jsonb),'{}'::jsonb);
 if (p_q->>'repeatOf' is not null and p_q->>'interaction' is distinct from 'sort') or p_q->>'guessOf' is not null then
  bi:=coalesce((p_q->>'repeatOf')::int,(p_q->>'guessOf')::int);
  if bi between 0 and p_idx-1 then
   select r.questions into questions from sv_private.rooms r where r.code=p_code;
   b:=sv_private.base_result_051(p_code,bi,questions->bi,false);
   d:=d||jsonb_build_object('baseline',coalesce(nullif(b->'interactionData','null'::jsonb),'{}'::jsonb)||jsonb_build_object('counts',b->'counts','answered',b->'answered'));
   res:=res||jsonb_build_object('interactionData',d);
  end if;
 end if;
 if p_q->>'argumentGroup' is not null and p_q->>'argumentPart'='2' then
  select r.questions into questions from sv_private.rooms r where r.code=p_code;
  select coalesce(jsonb_agg(jsonb_build_object('part',(x.q->>'argumentPart')::int,'answered',ar.result->'answered','texts',ar.result->'interactionData'->'texts') order by (x.q->>'argumentPart')::int),'[]'::jsonb) into args
   from jsonb_array_elements(questions) with ordinality x(q,ord)
   cross join lateral (select sv_private.base_result_051(p_code,(x.ord-1)::int,x.q,false) result) ar
   where x.q->>'argumentGroup'=p_q->>'argumentGroup' and x.ord<=p_idx+1;
  res:=res||jsonb_build_object('interactionData',d||jsonb_build_object('arguments',args));
 end if;
 return res;
end $$;
revoke all on function sv_private.question_result(text,int,jsonb,boolean) from public,anon,authenticated;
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
 select count(*) into quiz_total from jsonb_array_elements(r.questions) x where x->>'type'='quiz' and x->>'repeatOf' is null;
 if r.idx>=0 and ph not in ('lobby','ended') then
  q:=r.questions->r.idx;
  outq:=jsonb_build_object('text',q->'text','type',q->'type','interaction',q->'interaction','categories',q->'categories','shuffle',q->'shuffle','repeatOf',q->'repeatOf','guessOf',q->'guessOf','argumentGroup',q->'argumentGroup','argumentPart',q->'argumentPart','options',q->'options','maxChoices',coalesce((q->>'maxChoices')::int,1),'otherIndex',q->'otherIndex','noneIndex',q->'noneIndex','live',sv_private.result_mode(q)='live','resultsMode',sv_private.result_mode(q),'chart',q->'chart','chartOrder',q->'chartOrder','chartMetric',q->'chartMetric','correct',case when ph='reveal' and q->>'type'='quiz' then q->'correct' else null end);
  if ph='reveal' or (q->>'type'='poll' and sv_private.result_mode(q)='live') then
   current_result:=sv_private.question_result(p_code,r.idx,q,false);
   counts:=current_result->'counts'; answered:=(current_result->>'answered')::int;
  end if;
 end if;
 if ph='ended' and r.leaderboard then
  select coalesce(jsonb_agg(to_jsonb(x) order by x.score desc,x.alias),'[]') into ranks from (
   select p.alias, count(v.choice) filter(where r.questions->v.idx->>'type'='quiz' and r.questions->v.idx->>'repeatOf' is null and (r.questions->v.idx->>'correct')::int=v.choice) as score
   from sv_private.players p left join sv_private.votes v on v.code=p.code and v.player=p.player
   where p.code=p_code group by p.alias order by score desc,p.alias limit 10
  ) x;
 end if;
 if coalesce(p_host,false) and coalesce(p_full,false) then
  select jsonb_agg(jsonb_build_object('text',x.q->'text','type',x.q->'type','interaction',x.q->'interaction','categories',x.q->'categories','repeatOf',x.q->'repeatOf','guessOf',x.q->'guessOf','argumentGroup',x.q->'argumentGroup','argumentPart',x.q->'argumentPart','options',x.q->'options','correct',case when x.q->>'type'='quiz' then x.q->'correct' else null end)||sv_private.question_result(p_code,(x.ord-1)::int,x.q,true) order by x.ord) into results from jsonb_array_elements(r.questions) with ordinality x(q,ord);
 end if;
 di:=r.display_idx;
 if di is not null and di>=0 and (di<r.idx or ph='ended' and di=r.idx) then
  display_q:=r.questions->di;
  past_result:=sv_private.question_result(p_code,di,display_q,false);
  display_result:=jsonb_build_object('idx',di,'phase','reveal','deadline',null,'question',jsonb_build_object('text',display_q->'text','type',display_q->'type','interaction',display_q->'interaction','categories',display_q->'categories','repeatOf',display_q->'repeatOf','guessOf',display_q->'guessOf','argumentGroup',display_q->'argumentGroup','argumentPart',display_q->'argumentPart','options',display_q->'options','maxChoices',coalesce((display_q->>'maxChoices')::int,1),'chart',display_q->'chart','chartOrder',display_q->'chartOrder','chartMetric',display_q->'chartMetric','correct',case when display_q->>'type'='quiz' then display_q->'correct' else null end))||past_result;
 end if;
 return jsonb_build_object('lineStyle',r.line_style,'explainEnabled',coalesce(ph='reveal' and r.explain_idx=r.idx,false),'explainCount',case when coalesce(p_host,false) and ph='reveal' and r.explain_idx=r.idx then (select count(*) from sv_private.explain_votes where code=p_code and idx=r.idx) else null end,'explainOwn',case when ph='reveal' and r.explain_idx=r.idx and p_player is not null then exists(select 1 from sv_private.explain_votes where code=p_code and idx=r.idx and player=p_player) else false end,'publicClosed',r.public_closed,'presentation',display_result,'code' ,r.code,'title',r.title,'phase',ph,'idx',r.idx,'total',jsonb_array_length(r.questions),'deadline',case when r.deadline is not null then (extract(epoch from r.deadline)*1000)::bigint else null end,'people',n,'answered',answered,'question',outq,'interactionData',current_result->'interactionData','counts',counts,'own',own,'alias',alias_name,'ranking',ranks,'leaderboard',r.leaderboard,'quizTotal',quiz_total,'questions',case when coalesce(p_host,false) then r.questions else null end,'results',results);
end $$;

revoke all on function sv_private.state_core(text,text,boolean,boolean) from public,anon,authenticated;

create or replace function public.sv_repeat_question(p_code text,p_idx int) returns void
language plpgsql security definer set search_path='' as $$
declare r sv_private.rooms%rowtype; q jsonb; copy_q jsonb; new_questions jsonb;
begin
 select * into r from sv_private.rooms where code=p_code for update;
 if not found or auth.uid() is null or r.owner<>auth.uid() then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 q:=r.questions->r.idx;
 if p_idx is null or r.idx<>p_idx or not (r.phase='reveal' or sv_private.result_mode(q)='live' and (r.phase='closed' or r.phase='open' and r.deadline is not null and r.deadline<=clock_timestamp())) or q is null or q ? 'guessOf' or q ? 'argumentGroup' or jsonb_array_length(r.questions)>=100 then raise exception 'Vježba trenutno ne može biti ponovljena.'; end if;
 if exists(select 1 from sv_private.votes where code=p_code and idx>r.idx) then raise exception 'Naredna pitanja već imaju odgovore.'; end if;
 copy_q:=q||jsonb_build_object('repeatOf',coalesce((q->>'repeatOf')::int,r.idx),'resultsMode','manual','live',false);
 new_questions:=jsonb_insert(r.questions,array[(r.idx+1)::text],copy_q,false);
 update sv_private.rooms set questions=new_questions,idx=r.idx+1,phase='open',display_idx=null,opened_at=clock_timestamp(),deadline=case when (copy_q->>'seconds')::int>0 then clock_timestamp()+make_interval(secs=>(copy_q->>'seconds')::int) else null end where code=p_code;
end $$;
revoke all on function public.sv_repeat_question(text,int) from public,anon,authenticated;
grant execute on function public.sv_repeat_question(text,int) to authenticated;
create or replace function public.sv_guess_majority(p_code text,p_idx int) returns void language plpgsql security definer set search_path='' as $$
declare r sv_private.rooms%rowtype; q jsonb; nq jsonb;
begin
 select * into r from sv_private.rooms where code=p_code and owner=auth.uid() for update;
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 q:=r.questions->r.idx;
 if p_idx is null or r.idx<>p_idx or r.phase not in ('open','closed') or q->>'type' is distinct from 'poll' or coalesce(q->>'interaction','poll') not in ('poll','either') or coalesce(q->>'maxChoices','1')<>'1' or sv_private.result_mode(q)<>'manual' or q ?| array['repeatOf','guessOf','argumentGroup'] or jsonb_array_length(r.questions)>=100 or not exists(select 1 from sv_private.votes where code=p_code and idx=p_idx) or exists(select 1 from sv_private.votes where code=p_code and idx>p_idx) then raise exception 'Procjena većine nije dostupna.'; end if;
 nq:=jsonb_build_object('type','poll','text',q->>'text','options',q->'options','seconds',0,'maxChoices',1,'resultsMode','manual','live',false,'chart','bar','chartOrder','original');
 perform sv_private.validate_question(nq);
 nq:=nq||jsonb_build_object('guessOf',p_idx);
 update sv_private.rooms set questions=jsonb_insert(r.questions,array[(p_idx+1)::text],nq,false),idx=p_idx+1,phase='open',display_idx=null,opened_at=clock_timestamp(),deadline=null,explain_idx=null where code=p_code;
end $$;
create or replace function public.sv_present(p_code text,p_idx int) returns void language plpgsql security definer set search_path='' as $$
declare r sv_private.rooms%rowtype;
begin
 select * into r from sv_private.rooms where code=p_code and owner=auth.uid() for update;
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if p_idx is not null and (p_idx<0 or p_idx>r.idx or (p_idx=r.idx and r.phase<>'ended') or (r.questions->r.idx->>'guessOf'=p_idx::text and r.phase not in ('reveal','ended'))) then raise exception 'Rezultat još nije dostupan.'; end if;
 update sv_private.rooms set display_idx=p_idx where code=p_code;
end $$;
create or replace function public.sv_insert_arguments(p_code text,p_idx int,p_topic text,p_group text) returns void language plpgsql security definer set search_path='' as $$
declare r sv_private.rooms%rowtype; qs jsonb; q jsonb; j int; labels text[]:=array['Argumenti ZA','Argumenti PROTIV','Uslovi / nedoumice'];
begin
 select * into r from sv_private.rooms where code=p_code and owner=auth.uid() for update;
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if p_idx is null or r.idx<>p_idx or (r.phase not in ('lobby','reveal') and not (sv_private.result_mode(r.questions->r.idx)='live' and (r.phase='closed' or r.phase='open' and r.deadline is not null and r.deadline<=clock_timestamp()))) or jsonb_array_length(r.questions)>97 or exists(select 1 from sv_private.votes where code=p_code and idx>r.idx) then raise exception 'Mapa argumenata trenutno nije dostupna.'; end if;
 if p_topic is null or length(trim(p_topic)) not between 1 and 300 or p_group is null or p_group !~ '^[0-9a-f]{32}$' or exists(select 1 from jsonb_array_elements(r.questions) x where x->>'argumentGroup'=p_group) then raise exception 'Neispravna tema ili grupa.'; end if;
 qs:=r.questions;
 for j in 0..2 loop
  q:=jsonb_build_object('type','poll','interaction','open','text',labels[j+1]||' · '||trim(p_topic),'options',jsonb_build_array('Tekstualni odgovor'),'otherIndex',0,'maxChoices',1,'seconds',0,'resultsMode','manual','live',false);
  perform sv_private.validate_question(q);
  q:=q||jsonb_build_object('argumentGroup',p_group,'argumentPart',j);
  qs:=jsonb_insert(qs,array[(p_idx+1+j)::text],q,false);
 end loop;
 update sv_private.rooms set questions=qs,idx=p_idx+1,phase='open',display_idx=null,opened_at=clock_timestamp(),deadline=null,explain_idx=null where code=p_code;
end $$;
create or replace function public.sv_notes_read(p_code text) returns text language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from sv_private.rooms where code=p_code and owner=auth.uid()) then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 return coalesce((select notes from sv_private.moderator_notes where code=p_code),'');
end $$;
create or replace function public.sv_notes_save(p_code text,p_notes text) returns void language plpgsql security definer set search_path='' as $$
begin
 perform 1 from sv_private.rooms where code=p_code and owner=auth.uid() for share;
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if p_notes is null or length(p_notes)>20000 then raise exception 'Neispravne bilješke.'; end if;
 insert into sv_private.moderator_notes(code,notes) values(p_code,p_notes) on conflict(code) do update set notes=excluded.notes;
end $$;
create or replace function public.sv_line_style(p_code text,p_style text) returns void language plpgsql security definer set search_path='' as $$
begin
 if p_style is null or p_style not in ('people','smile') then raise exception 'Nepoznat prikaz.'; end if;
 update sv_private.rooms set line_style=p_style where code=p_code and owner=auth.uid();
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
end $$;
revoke all on function public.sv_guess_majority(text,int),public.sv_insert_arguments(text,int,text,text),public.sv_notes_read(text),public.sv_notes_save(text,text),public.sv_line_style(text,text),public.sv_present(text,int) from public,anon,authenticated;
grant execute on function public.sv_guess_majority(text,int),public.sv_insert_arguments(text,int,text,text),public.sv_notes_read(text),public.sv_notes_save(text,text),public.sv_line_style(text,text),public.sv_present(text,int) to authenticated;
notify pgrst, 'reload schema';
commit;
