-- Optional regression test after installing 0.5.0. Synthetic data; rolled back.
begin;
do $$
declare u uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid(); c text:=upper(substr(md5(gen_random_uuid()::text),1,8)); a text:=repeat('a',32); b text:=repeat('b',32); s jsonb; rejected boolean; l jsonb; e jsonb:='{"type":"poll","interaction":"either","text":"QA choice","options":["A","B"],"maxChoices":1,"seconds":0,"resultsMode":"manual"}';
begin
 select jsonb_build_object('type','poll','interaction','line','text','QA line','options',jsonb_agg((i*5)::text order by i),'maxChoices',1,'seconds',0,'resultsMode','manual') into l from generate_series(0,20) i;
 perform set_config('request.jwt.claim.sub',u::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','is_anonymous',false)::text,true);
 perform public.sv_create(c,'TEMP QA 0.5.0',jsonb_build_array(e,e||jsonb_build_object('text','QA next')),false);
 perform public.sv_join(c,a); perform public.sv_join(c,b); perform public.sv_advance(c,-1); perform public.sv_vote_multi(c,a,0,array[1],null);
 rejected:=false; begin perform public.sv_insert_quick(c,0,l); exception when raise_exception then rejected:=true; end; if not rejected then raise exception 'FAIL open guard'; end if;
 perform public.sv_reveal_now(c,0);
 perform set_config('request.jwt.claim.sub',outsider::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',outsider,'role','authenticated')::text,true);
 rejected:=false; begin perform public.sv_insert_quick(c,0,l); exception when raise_exception then rejected:=true; end; if not rejected then raise exception 'FAIL unauthorized insert'; end if;
 rejected:=false; begin perform public.sv_explain_open(c,0,true); exception when raise_exception then rejected:=true; end; if not rejected then raise exception 'FAIL unauthorized invitation'; end if;
 perform set_config('request.jwt.claim.sub',u::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
 rejected:=false; begin perform public.sv_insert_quick(c,0,l||jsonb_build_object('options',jsonb_build_array('0','100'))); exception when raise_exception then rejected:=true; end; if not rejected then raise exception 'FAIL invalid line'; end if;
 perform public.sv_explain_open(c,0,true); perform public.sv_explain_vote(c,0,a,true); perform public.sv_explain_vote(c,0,a,true);
 s:=public.sv_state_live(c,null,true); if (s->>'explainCount')::int is distinct from 1 then raise exception 'FAIL count'; end if;
 s:=public.sv_state_live(c,a,false); if s->>'explainOwn' is distinct from 'true' or s->'explainCount' is distinct from 'null'::jsonb then raise exception 'FAIL private count'; end if;
 perform public.sv_explain_vote(c,0,a,false); s:=public.sv_state_live(c,null,true); if (s->>'explainCount')::int is distinct from 0 then raise exception 'FAIL withdrawal'; end if;
 perform public.sv_explain_vote(c,0,b,true); perform public.sv_insert_quick(c,0,l);
 rejected:=false; begin perform public.sv_insert_quick(c,0,l); exception when raise_exception then rejected:=true; end; if not rejected then raise exception 'FAIL stale insert'; end if;
 s:=public.sv_state_live(c,a,false); if (s->>'idx')::int<>1 or (s->>'total')::int<>3 or s->>'explainEnabled' is distinct from 'false' or s->'counts' is distinct from 'null'::jsonb then raise exception 'FAIL new state'; end if;
 if exists(select 1 from sv_private.explain_votes where code=c) then raise exception 'FAIL ephemeral cleanup'; end if;
 perform public.sv_vote_multi(c,a,1,array[20],null); perform public.sv_vote_multi(c,b,1,array[0],null); perform public.sv_reveal_now(c,1);
 s:=public.sv_state_live(c,null,false); if s->'counts'->>0 is distinct from '1' or s->'counts'->>20 is distinct from '1' then raise exception 'FAIL distribution'; end if;
 perform public.sv_advance(c,1); s:=public.sv_state_live(c,null,true); if s->'question'->>'text' is distinct from 'QA next' then raise exception 'FAIL next question'; end if;
 s:=public.sv_state(c,null,true); if s->'results'->0->'counts'->>1 is distinct from '1' then raise exception 'FAIL previous results'; end if;
 raise notice 'PASS: v0.5.0 quick insert, owner checks, line, either, privacy, preserved votes and questions.';
end $$;
rollback;
