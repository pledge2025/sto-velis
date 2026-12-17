-- Što veliš? v0.1.0. Run once in Supabase SQL Editor on a dedicated project.
-- Tables live in a private schema. Public RPCs reveal only permitted data.
begin;
create schema if not exists sv_private;
revoke all on schema sv_private from public, anon, authenticated;
create table if not exists sv_private.rooms(
 code text primary key check(code ~ '^[0-9A-F]{8}$'), owner uuid not null,
 title text not null, questions jsonb not null, leaderboard boolean not null default true,
 phase text not null default 'lobby' check(phase in ('lobby','open','closed','reveal','ended')),
 idx integer not null default -1, deadline timestamptz, created_at timestamptz not null default now()
);
create table if not exists sv_private.players(
 code text references sv_private.rooms(code) on delete cascade, player text check(player ~ '^[0-9a-f]{32}$'),
 alias text not null, primary key(code,player), unique(code,alias)
);
create table if not exists sv_private.votes(
 code text, player text, idx integer, choice integer not null, created_at timestamptz default now(),
 primary key(code,player,idx), foreign key(code,player) references sv_private.players(code,player) on delete cascade
);
alter table sv_private.rooms enable row level security;
alter table sv_private.players enable row level security;
alter table sv_private.votes enable row level security;
revoke all on all tables in schema sv_private from public, anon, authenticated;

create or replace function public.sv_create(p_code text,p_title text,p_questions jsonb,p_leaderboard boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare q jsonb; o jsonb; n int;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then raise exception 'Prijavi se kao voditelj.'; end if;
 if p_code is null or p_code !~ '^[0-9A-F]{8}$' or p_title is null or length(trim(p_title)) not between 1 and 150 or jsonb_typeof(p_questions) is distinct from 'array' or jsonb_array_length(p_questions) not between 1 and 100 then raise exception 'Neispravna sesija.'; end if;
 for q in select value from jsonb_array_elements(p_questions) loop
  if coalesce(q->>'type','') not in ('quiz','poll') or length(trim(coalesce(q->>'text',''))) not between 1 and 400 or jsonb_typeof(q->'options') is distinct from 'array' or jsonb_array_length(q->'options') not between 2 and 8 then raise exception 'Neispravno pitanje.'; end if;
  n:=jsonb_array_length(q->'options');
  for o in select value from jsonb_array_elements(q->'options') loop
   if jsonb_typeof(o)<>'string' or length(trim(o#>>'{}')) not between 1 and 220 then raise exception 'Neispravan odgovor.'; end if;
  end loop;
  if coalesce(q->>'seconds','') !~ '^[0-9]{1,3}$' or (q->>'seconds')::int not between 0 and 120 then raise exception 'Neispravan tajmer.'; end if;
  if q->>'type'='quiz' and (coalesce(q->>'correct','') !~ '^[0-9]$' or (q->>'correct')::int not between 0 and n-1) then raise exception 'Označi tačan odgovor.'; end if;
 end loop;
 insert into sv_private.rooms(code,owner,title,questions,leaderboard) values(p_code,auth.uid(),trim(p_title),p_questions,coalesce(p_leaderboard,true));
end $$;

create or replace function public.sv_join(p_code text,p_player text)
returns void language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; n int;
begin
 if p_player is null or p_player !~ '^[0-9a-f]{32}$' then raise exception 'Neispravan učesnik.'; end if;
 select * into r from sv_private.rooms where code=p_code for update;
 if not found then raise exception 'Sesija nije pronađena.'; end if;
 if exists(select 1 from sv_private.players where code=p_code and player=p_player) then return; end if;
 if r.phase='ended' then raise exception 'Sesija je završena.'; end if;
 select count(*) into n from sv_private.players where code=p_code;
 if n>=150 then raise exception 'Dostignut je limit od 150 učesnika.'; end if;
 insert into sv_private.players values(p_code,p_player,'Učesnik '||lpad((n+1)::text, greatest(2,length((n+1)::text)), '0'));
end $$;

create or replace function public.sv_vote(p_code text,p_player text,p_idx int,p_choice int)
returns void language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype;
begin
 select * into r from sv_private.rooms where code=p_code for share;
 if not found or r.phase<>'open' or r.idx<>p_idx or (r.deadline is not null and clock_timestamp()>=r.deadline) then raise exception 'Glasanje nije otvoreno.'; end if;
 if p_idx is null or p_choice is null or p_choice<0 or p_choice>=jsonb_array_length(r.questions->r.idx->'options') then raise exception 'Nevažeći odgovor.'; end if;
 if not exists(select 1 from sv_private.players where code=p_code and player=p_player) then raise exception 'Prvo se pridruži sesiji.'; end if;
 insert into sv_private.votes(code,player,idx,choice) values(p_code,p_player,p_idx,p_choice) on conflict do nothing;
 if not found then raise exception 'Već si glasao/la.'; end if;
end $$;

create or replace function public.sv_control(p_code text,p_action text)
returns void language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; ph text; sec int;
begin
 select * into r from sv_private.rooms where code=p_code and owner=auth.uid() for update;
 if not found then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 ph:=case when r.phase='open' and r.deadline<=clock_timestamp() then 'closed' else r.phase end;
 if p_action='next' and ph in ('lobby','closed','reveal') and r.idx+1<jsonb_array_length(r.questions) then
  sec:=(r.questions->(r.idx+1)->>'seconds')::int;
  update sv_private.rooms set idx=r.idx+1,phase='open',deadline=case when sec>0 then clock_timestamp()+make_interval(secs=>sec) else null end where code=p_code;
 elsif p_action='close' and ph='open' then update sv_private.rooms set phase='closed',deadline=null where code=p_code;
 elsif p_action='reveal' and ph='closed' then update sv_private.rooms set phase='reveal',deadline=null where code=p_code;
 elsif p_action='end' and ph in ('closed','reveal') and r.idx=jsonb_array_length(r.questions)-1 then update sv_private.rooms set phase='ended',deadline=null where code=p_code;
 else raise exception 'Ova radnja trenutno nije dostupna.';
 end if;
end $$;

create or replace function public.sv_state(p_code text,p_player text,p_host boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r sv_private.rooms%rowtype; ph text; q jsonb; outq jsonb; counts jsonb; results jsonb; ranks jsonb:='[]'; n int; answered int; own int; alias_name text; quiz_total int;
begin
 select * into r from sv_private.rooms where code=p_code;
 if not found then raise exception 'Sesija nije pronađena.'; end if;
 if coalesce(p_host,false) and (auth.uid() is null or r.owner<>auth.uid()) then raise exception 'Nemaš pristup ovoj sesiji.'; end if;
 ph:=case when r.phase='open' and r.deadline<=clock_timestamp() then 'closed' else r.phase end;
 select count(*) into n from sv_private.players where code=p_code;
 select count(*) into answered from sv_private.votes where code=p_code and idx=r.idx;
 select choice into own from sv_private.votes where code=p_code and idx=r.idx and player=p_player;
 select alias into alias_name from sv_private.players where code=p_code and player=p_player;
 select count(*) into quiz_total from jsonb_array_elements(r.questions) x where x->>'type'='quiz';
 if r.idx>=0 and ph not in ('lobby','ended') then
  q:=r.questions->r.idx;
  outq:=jsonb_build_object('text',q->'text','type',q->'type','options',q->'options','correct',case when ph='reveal' and q->>'type'='quiz' then q->'correct' else null end);
  if ph='reveal' then select jsonb_agg((select count(*) from sv_private.votes v where v.code=p_code and v.idx=r.idx and v.choice=g.i) order by g.i) into counts from generate_series(0,jsonb_array_length(q->'options')-1) g(i); end if;
 end if;
 if ph='ended' and r.leaderboard then
  select coalesce(jsonb_agg(to_jsonb(x) order by x.score desc,x.alias),'[]') into ranks from (
   select p.alias, count(v.choice) filter(where r.questions->v.idx->>'type'='quiz' and (r.questions->v.idx->>'correct')::int=v.choice) as score
   from sv_private.players p left join sv_private.votes v on v.code=p.code and v.player=p.player
   where p.code=p_code group by p.alias order by score desc,p.alias limit 10
  ) x;
 end if;
 if coalesce(p_host,false) then
  select jsonb_agg(jsonb_build_object('text',x.q->'text','type',x.q->'type','options',x.q->'options','correct',case when x.q->>'type'='quiz' then x.q->'correct' else null end,'counts',(select jsonb_agg((select count(*) from sv_private.votes v where v.code=p_code and v.idx=x.ord-1 and v.choice=g.i) order by g.i) from generate_series(0,jsonb_array_length(x.q->'options')-1) g(i))) order by x.ord) into results from jsonb_array_elements(r.questions) with ordinality x(q,ord);
 end if;
 return jsonb_build_object('code',r.code,'title',r.title,'phase',ph,'idx',r.idx,'total',jsonb_array_length(r.questions),'deadline',case when r.deadline is not null then (extract(epoch from r.deadline)*1000)::bigint else null end,'people',n,'answered',answered,'question',outq,'counts',counts,'own',own,'alias',alias_name,'ranking',ranks,'leaderboard',r.leaderboard,'quizTotal',quiz_total,'questions',case when coalesce(p_host,false) then r.questions else null end,'results',results);
end $$;
revoke all on function public.sv_create(text,text,jsonb,boolean),public.sv_control(text,text),public.sv_state(text,text,boolean),public.sv_join(text,text),public.sv_vote(text,text,int,int) from public, anon, authenticated;
grant execute on function public.sv_create(text,text,jsonb,boolean),public.sv_control(text,text) to authenticated;
grant execute on function public.sv_state(text,text,boolean),public.sv_join(text,text),public.sv_vote(text,text,int,int) to anon, authenticated;
commit;
