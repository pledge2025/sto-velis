-- Što veliš? v0.5.0; requires v0.4.2. No deletion of existing survey results.
begin;
alter table sv_private.rooms add column if not exists explain_idx integer;
create table if not exists sv_private.explain_votes(code text not null,idx int not null,player text not null,primary key(code,idx,player),foreign key(code,player) references sv_private.players(code,player) on delete cascade);
alter table sv_private.explain_votes enable row level security;
revoke all on table sv_private.explain_votes from public,anon,authenticated;
create or replace function sv_private.clear_explain_on_advance() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.idx is distinct from old.idx or (old.phase='reveal' and new.phase<>'reveal') then
  delete from sv_private.explain_votes where code=old.code;
  new.explain_idx:=null;
 end if;
 return new;
end $$;
revoke all on function sv_private.clear_explain_on_advance() from public,anon,authenticated;
drop trigger if exists sv_clear_explain on sv_private.rooms;
create trigger sv_clear_explain before update of idx,phase on sv_private.rooms for each row execute function sv_private.clear_explain_on_advance();
create or replace function sv_private.validate_question(q jsonb) returns void language plpgsql set search_path='' as $$
declare o jsonb; n int;
begin
 if jsonb_typeof(q) is distinct from 'object' then raise exception 'Neispravno pitanje.'; end if;
  if q ? 'repeatOf' then raise exception 'Krug se pokreće tokom sesije.'; end if;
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
create or replace function public.sv_create(p_code text,p_title text,p_questions jsonb,p_leaderboard boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare q jsonb; o jsonb; n int;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then raise exception 'Prijavi se kao voditelj.'; end if;
 if p_code is null or p_code !~ '^[0-9A-F]{8}$' or p_title is null or length(trim(p_title)) not between 1 and 150 or jsonb_typeof(p_questions) is distinct from 'array' or jsonb_array_length(p_questions) not between 1 and 100 then raise exception 'Neispravna sesija.'; end if;
 for q in select value from jsonb_array_elements(p_questions) loop
  perform sv_private.validate_question(q);
 end loop;
 insert into sv_private.rooms(code,owner,title,questions,leaderboard) values(p_code,auth.uid(),trim(p_title),p_questions,coalesce(p_leaderboard,true));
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
  outq:=jsonb_build_object('text',q->'text','type',q->'type','interaction',q->'interaction','categories',q->'categories','shuffle',q->'shuffle','repeatOf',q->'repeatOf','options',q->'options','maxChoices',coalesce((q->>'maxChoices')::int,1),'otherIndex',q->'otherIndex','noneIndex',q->'noneIndex','live',sv_private.result_mode(q)='live','resultsMode',sv_private.result_mode(q),'chart',q->'chart','chartOrder',q->'chartOrder','chartMetric',q->'chartMetric','correct',case when ph='reveal' and q->>'type'='quiz' then q->'correct' else null end);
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
  select jsonb_agg(jsonb_build_object('text',x.q->'text','type',x.q->'type','interaction',x.q->'interaction','categories',x.q->'categories','repeatOf',x.q->'repeatOf','options',x.q->'options','correct',case when x.q->>'type'='quiz' then x.q->'correct' else null end)||sv_private.question_result(p_code,(x.ord-1)::int,x.q,true) order by x.ord) into results from jsonb_array_elements(r.questions) with ordinality x(q,ord);
 end if;
 di:=r.display_idx;
 if di is not null and di>=0 and (di<r.idx or ph='ended' and di=r.idx) then
  display_q:=r.questions->di;
  past_result:=sv_private.question_result(p_code,di,display_q,false);
  display_result:=jsonb_build_object('idx',di,'phase','reveal','deadline',null,'question',jsonb_build_object('text',display_q->'text','type',display_q->'type','interaction',display_q->'interaction','categories',display_q->'categories','repeatOf',display_q->'repeatOf','options',display_q->'options','maxChoices',coalesce((display_q->>'maxChoices')::int,1),'chart',display_q->'chart','chartOrder',display_q->'chartOrder','chartMetric',display_q->'chartMetric','correct',case when display_q->>'type'='quiz' then display_q->'correct' else null end))||past_result;
 end if;
 return jsonb_build_object('explainEnabled',coalesce(ph='reveal' and r.explain_idx=r.idx,false),'explainCount',case when coalesce(p_host,false) and ph='reveal' and r.explain_idx=r.idx then (select count(*) from sv_private.explain_votes where code=p_code and idx=r.idx) else null end,'explainOwn',case when ph='reveal' and r.explain_idx=r.idx and p_player is not null then exists(select 1 from sv_private.explain_votes where code=p_code and idx=r.idx and player=p_player) else false end,'publicClosed',r.public_closed,'presentation',display_result,'code' ,r.code,'title',r.title,'phase',ph,'idx',r.idx,'total',jsonb_array_length(r.questions),'deadline',case when r.deadline is not null then (extract(epoch from r.deadline)*1000)::bigint else null end,'people',n,'answered',answered,'question',outq,'interactionData',current_result->'interactionData','counts',counts,'own',own,'alias',alias_name,'ranking',ranks,'leaderboard',r.leaderboard,'quizTotal',quiz_total,'questions',case when coalesce(p_host,false) then r.questions else null end,'results',results);
end $$;

revoke all on function sv_private.state_core(text,text,boolean,boolean) from public,anon,authenticated;

create or replace function public.sv_insert_quick(p_code text,p_idx int,p_question jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare r sv_private.rooms%rowtype; q jsonb;
begin
 select * into r from sv_private.rooms where code=p_code for update;
 if not found or auth.uid() is null or r.owner<>auth.uid() then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if p_idx is null or r.idx<>p_idx or (r.phase not in ('lobby','reveal') and not (sv_private.result_mode(r.questions->r.idx)='live' and (r.phase='closed' or r.phase='open' and r.deadline is not null and r.deadline<=clock_timestamp()))) or jsonb_array_length(r.questions)>=100 or exists(select 1 from sv_private.votes where code=p_code and idx>r.idx) then raise exception 'Brzo pitanje trenutno nije moguće.'; end if;
 perform sv_private.validate_question(p_question);
 if p_question->>'type'<>'poll' or coalesce(p_question->>'interaction','poll') not in ('poll','either','line','open','word') then raise exception 'Nepoznata brza interakcija.'; end if;
 q:=p_question||jsonb_build_object('resultsMode','manual','live',false,'seconds',0);
 update sv_private.rooms set questions=jsonb_insert(r.questions,array[(r.idx+1)::text],q,false),idx=r.idx+1,phase='open',display_idx=null,opened_at=clock_timestamp(),deadline=null,explain_idx=null where code=p_code;
end $$;
create or replace function public.sv_explain_open(p_code text,p_idx int,p_enabled boolean) returns void
language plpgsql security definer set search_path='' as $$
declare r sv_private.rooms%rowtype;
begin
 select * into r from sv_private.rooms where code=p_code for update;
 if not found or auth.uid() is null or r.owner<>auth.uid() then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 if p_idx is null or r.idx<>p_idx or r.phase<>'reveal' or p_enabled is null then raise exception 'Poziv nije dostupan.'; end if;
 if coalesce(r.explain_idx=r.idx,false)=p_enabled then return; end if;
 delete from sv_private.explain_votes where code=p_code and idx=p_idx;
 update sv_private.rooms set explain_idx=case when p_enabled then p_idx else null end where code=p_code;
end $$;
create or replace function public.sv_explain_vote(p_code text,p_idx int,p_player text,p_enabled boolean) returns void
language plpgsql security definer set search_path='' as $$
declare r sv_private.rooms%rowtype;
begin
 select * into r from sv_private.rooms where code=p_code for share;
 if not found or r.public_closed or p_idx is null or r.idx<>p_idx or r.phase<>'reveal' or r.explain_idx is distinct from p_idx or p_enabled is null or not exists(select 1 from sv_private.players where code=p_code and player=p_player) then raise exception 'Poziv nije otvoren.'; end if;
 if p_enabled then insert into sv_private.explain_votes(code,idx,player) values(p_code,p_idx,p_player) on conflict do nothing;
 else delete from sv_private.explain_votes where code=p_code and idx=p_idx and player=p_player; end if;
end $$;
revoke all on function public.sv_insert_quick(text,int,jsonb),public.sv_explain_open(text,int,boolean),public.sv_explain_vote(text,int,text,boolean) from public,anon,authenticated;
grant execute on function public.sv_insert_quick(text,int,jsonb),public.sv_explain_open(text,int,boolean) to authenticated;
grant execute on function public.sv_explain_vote(text,int,text,boolean) to anon,authenticated;
notify pgrst, 'reload schema';
commit;
