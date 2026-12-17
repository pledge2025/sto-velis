-- Što veliš? v0.1.2 — non-destructive migration for existing database.
-- Run in SQL Editor of the existing project, not a new project.
begin;
alter table sv_private.votes add column if not exists choices int[];
alter table sv_private.votes add column if not exists other_text text;
create or replace function public.sv_create(p_code text,p_title text,p_questions jsonb,p_leaderboard boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare q jsonb; o jsonb; n int;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then raise exception 'Prijavi se kao voditelj.'; end if;
 if p_code is null or p_code !~ '^[0-9A-F]{8}$' or p_title is null or length(trim(p_title)) not between 1 and 150 or jsonb_typeof(p_questions) is distinct from 'array' or jsonb_array_length(p_questions) not between 1 and 100 then raise exception 'Neispravna sesija.'; end if;
 for q in select value from jsonb_array_elements(p_questions) loop
  if coalesce(q->>'type','') not in ('quiz','poll') or length(trim(coalesce(q->>'text',''))) not between 1 and 400 or jsonb_typeof(q->'options') is distinct from 'array' or jsonb_array_length(q->'options') not between 2 and 24 then raise exception 'Neispravno pitanje.'; end if;
  n:=jsonb_array_length(q->'options');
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

create or replace function public.sv_vote(p_code text,p_player text,p_idx int,p_choice int)
returns void language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype;
begin
 select * into r from sv_private.rooms where code=p_code for share;
 if not found or r.phase<>'open' or r.idx<>p_idx or (r.deadline is not null and clock_timestamp()>=r.deadline) then raise exception 'Glasanje nije otvoreno.'; end if;
 if p_idx is null or p_choice is null or p_choice<0 or p_choice>=jsonb_array_length(r.questions->r.idx->'options') then raise exception 'Nevažeći odgovor.'; end if;
 if r.questions->r.idx->>'type'='poll' and (coalesce((r.questions->r.idx->>'maxChoices')::int,1)>1 or r.questions->r.idx->>'otherIndex' is not null or r.questions->r.idx->>'live'='true') then raise exception 'Osvježi aplikaciju i pošalji odgovor ponovo.'; end if;
 if not exists(select 1 from sv_private.players where code=p_code and player=p_player) then raise exception 'Prvo se pridruži sesiji.'; end if;
 insert into sv_private.votes(code,player,idx,choice) values(p_code,p_player,p_idx,p_choice) on conflict do nothing;
 if not found then raise exception 'Već si glasao/la.'; end if;
end $$;

create or replace function public.sv_vote_multi(p_code text,p_player text,p_idx int,p_choices int[],p_other text)
returns void language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; q jsonb; n int; m int; oi int; ni int;
begin
 select * into r from sv_private.rooms where code=p_code for share;
 if not found or r.phase<>'open' or p_idx is null or r.idx<>p_idx or (r.deadline is not null and clock_timestamp()>=r.deadline) then raise exception 'Glasanje nije otvoreno.'; end if;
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
 if not found then raise exception 'Već si glasao/la.'; end if;
end $$;
revoke all on function public.sv_vote_multi(text,text,int,int[],text) from public, anon, authenticated;
grant execute on function public.sv_vote_multi(text,text,int,int[],text) to anon, authenticated;
create or replace function public.sv_state(p_code text,p_player text,p_host boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; ph text; q jsonb; outq jsonb; counts jsonb; results jsonb; ranks jsonb:='[]'; n int; answered int; own jsonb; alias_name text; quiz_total int;
begin
 select * into r from sv_private.rooms where code=p_code;
 if not found then raise exception 'Sesija nije pronađena.'; end if;
 if coalesce(p_host,false) and (auth.uid() is null or r.owner<>auth.uid()) then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 ph:=case when r.phase='open' and r.deadline<=clock_timestamp() then 'closed' else r.phase end;
 select count(*) into n from sv_private.players where code=p_code;
 select count(*) into answered from sv_private.votes where code=p_code and idx=r.idx;
 select case when choices is null then to_jsonb(choice) else to_jsonb(choices) end into own from sv_private.votes where code=p_code and idx=r.idx and player=p_player;
 select alias into alias_name from sv_private.players where code=p_code and player=p_player;
 select count(*) into quiz_total from jsonb_array_elements(r.questions) x where x->>'type'='quiz';
 if r.idx>=0 and ph not in ('lobby','ended') then
  q:=r.questions->r.idx;
  outq:=jsonb_build_object('text',q->'text','type',q->'type','options',q->'options','maxChoices',coalesce((q->>'maxChoices')::int,1),'otherIndex',q->'otherIndex','noneIndex',q->'noneIndex','live',coalesce(q->>'live'='true',false),'correct',case when ph='reveal' and q->>'type'='quiz' then q->'correct' else null end);
  if ph='reveal' or (q->>'type'='poll' and q->>'live'='true') then select jsonb_agg((select count(*) from sv_private.votes v where v.code=p_code and v.idx=r.idx and g.i=any(coalesce(v.choices,array[v.choice]))) order by g.i) into counts from generate_series(0,jsonb_array_length(q->'options')-1) g(i); end if;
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
 return jsonb_build_object('code',r.code,'title',r.title,'phase',ph,'idx',r.idx,'total',jsonb_array_length(r.questions),'deadline',case when r.deadline is not null then (extract(epoch from r.deadline)*1000)::bigint else null end,'people',n,'answered',answered,'question',outq,'counts',counts,'own',own,'alias',alias_name,'ranking',ranks,'leaderboard',r.leaderboard,'quizTotal',quiz_total,'questions',case when coalesce(p_host,false) then r.questions else null end,'results',results);
end $$;

notify pgrst, 'reload schema';
commit;
