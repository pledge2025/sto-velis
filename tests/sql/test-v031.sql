-- OPTIONAL: Run AFTER update-v031.sql. Synthetic data only, transaction always rolls back.
-- Run in Supabase SQL Editor as the database administrator, with no live seminar in progress.
begin;
do $$
declare
 u uuid:=gen_random_uuid(); c text:=upper(substr(md5(gen_random_uuid()::text),1,8));
 a text:=repeat('a',32); b text:=repeat('b',32); s jsonb; rejected boolean;
 qs jsonb:='[{"type":"poll","text":"TEST — manual","options":["A","B","C"],"maxChoices":2,"seconds":0,"correct":0,"resultsMode":"manual"},{"type":"poll","text":"TEST — auto","options":["A","B"],"maxChoices":1,"seconds":0,"correct":0,"resultsMode":"auto"}]';
begin
 perform set_config('request.jwt.claim.sub',u::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','is_anonymous',false)::text,true);
 if exists(select 1 from sv_private.rooms where code=c) then raise exception 'Test collision; run again.'; end if;
 perform public.sv_create(c,'TEMPORARY QA 0.3.1',qs,false);
 perform public.sv_join(c,a); perform public.sv_join(c,b);
 perform public.sv_control_checked(c,'next',-1);
 perform public.sv_vote_multi(c,a,0,array[0,1],null);
 perform public.sv_vote_multi(c,a,0,array[0,1],null);
 s:=public.sv_state_live(c,a,false);
 if s->>'phase'<>'open' or (s->>'answered')::int<>1 or s->'counts' is distinct from 'null'::jsonb then raise exception 'FAIL: duplicate or hidden results'; end if;
 rejected:=false;
 begin perform public.sv_vote_multi(c,a,0,array[2],null); exception when raise_exception then rejected:=true; end;
 if not rejected then raise exception 'FAIL: changed ballot accepted'; end if;
 perform public.sv_vote_multi(c,b,0,array[1],null);
 perform public.sv_reveal_now(c,0);
 s:=public.sv_state_live(c,null,false);
 if s->'counts' is distinct from '[1,2,0]'::jsonb or (s->>'answered')::int<>2 then raise exception 'FAIL: reveal totals'; end if;
 s:=public.sv_state_live(c,null,true);
 if s->'results' is distinct from 'null'::jsonb or jsonb_array_length(s->'questions')<>2 then raise exception 'FAIL: lightweight host'; end if;
 s:=public.sv_state(c,null,true);
 if jsonb_array_length(s->'results')<>2 then raise exception 'FAIL: report'; end if;
 perform public.sv_advance(c,0);
 rejected:=false;
 begin perform public.sv_control_checked(c,'close',0); exception when raise_exception then rejected:=true; end;
 if not rejected then raise exception 'FAIL: stale host command'; end if;
 perform public.sv_vote_multi(c,a,1,array[0],null);
 perform public.sv_vote_multi(c,b,1,array[1],null);
 s:=public.sv_state_live(c,null,false);
 if s->>'phase'<>'open' or s->'counts' is distinct from 'null'::jsonb then raise exception 'FAIL: premature auto reveal'; end if;
 -- Advance the clock for this synthetic room only.
 update sv_private.rooms set opened_at=clock_timestamp()-interval '20 seconds' where code=c;
 update sv_private.players set joined_at=clock_timestamp()-interval '20 seconds' where code=c;
 s:=public.sv_state_live(c,null,false);
 if s->>'phase'<>'reveal' or s->'counts' is distinct from '[1,1]'::jsonb then raise exception 'FAIL: automatic reveal'; end if;
 perform public.sv_present(c,0);
 s:=public.sv_state_live(c,null,false);
 if (s->'presentation'->>'idx')::int<>0 or (s->>'idx')::int<>1 then raise exception 'FAIL: review navigation'; end if;
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 rejected:=false;
 begin perform public.sv_state(c,null,true); exception when raise_exception then rejected:=true; end;
 if not rejected then raise exception 'FAIL: owner check'; end if;
 raise notice 'PASS: synthetic SQL smoke tests. Rolling back all test records.';
end $$;
rollback;
