-- Opcioni test v0.5.1. Pokrenuti nakon migracije. Sve promjene se poništavaju.
begin;
do $$
declare u uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid(); c text:=upper(substr(md5(gen_random_uuid()::text),1,8)); a text:=repeat('a',32); b text:=repeat('b',32); s jsonb; denied boolean; q jsonb:='{"type":"poll","text":"QA: izbor?","options":["A","B"],"maxChoices":1,"seconds":0,"resultsMode":"manual"}'; l jsonb; j int;
begin
 perform set_config('request.jwt.claim.sub',u::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','is_anonymous',false)::text,true);
 select jsonb_build_object('type','poll','interaction','line','text','QA line','options',jsonb_agg((i*5)::text order by i),'maxChoices',1,'seconds',0,'resultsMode','manual') into l from generate_series(0,20) i;
 perform public.sv_create(c,'TEMP QA 0.5.1',jsonb_build_array(q,l),true);
 perform public.sv_join(c,a);perform public.sv_join(c,b);perform public.sv_advance(c,-1);
 perform public.sv_vote_multi(c,a,0,array[1],null);perform public.sv_vote_multi(c,b,0,array[1],null);
 perform public.sv_guess_majority(c,0);
 denied:=false;begin perform public.sv_present(c,0);exception when raise_exception then denied:=true;end;if not denied then raise exception 'FAIL premature review';end if;
 denied:=false;begin perform public.sv_guess_majority(c,0);exception when raise_exception then denied:=true;end;if not denied then raise exception 'FAIL stale guess';end if;
 s:=public.sv_state_live(c,a,false);if s->'counts' is distinct from 'null'::jsonb or s->'interactionData' is distinct from 'null'::jsonb or s->'own' is distinct from 'null'::jsonb then raise exception 'FAIL hidden guess';end if;
 perform public.sv_vote_multi(c,a,1,array[0],null);perform public.sv_reveal_now(c,1);
 s:=public.sv_state_live(c,null,false);if s->'interactionData'->'baseline'->'counts'->>1 is distinct from '2' or s->'counts'->>0 is distinct from '1' then raise exception 'FAIL guess comparison';end if;
 perform public.sv_advance(c,1);perform public.sv_vote_multi(c,a,2,array[20],null);perform public.sv_reveal_now(c,2);perform public.sv_line_style(c,'smile');perform public.sv_repeat_question(c,2);
 s:=public.sv_state_live(c,null,false);if s->'interactionData' is distinct from 'null'::jsonb or s->>'lineStyle' is distinct from 'smile' then raise exception 'FAIL repeat privacy or line style';end if;
 perform public.sv_vote_multi(c,b,3,array[0],null);perform public.sv_reveal_now(c,3);
 s:=public.sv_state_live(c,null,false);if s->'interactionData'->'baseline'->'counts'->>20 is distinct from '1' or s->'counts'->>0 is distinct from '1' then raise exception 'FAIL repeat baseline';end if;
 perform public.sv_notes_save(c,'PRIVATE QA');if public.sv_notes_read(c) is distinct from 'PRIVATE QA' then raise exception 'FAIL notes read';end if;
 s:=public.sv_state_live(c,a,false);if s::text like '%PRIVATE QA%' then raise exception 'FAIL note disclosure';end if;
 perform set_config('request.jwt.claim.sub',outsider::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',outsider,'role','authenticated')::text,true);
 denied:=false;begin perform public.sv_notes_read(c);exception when raise_exception then denied:=true;end;if not denied then raise exception 'FAIL unauthorized note read';end if;
 denied:=false;begin perform public.sv_notes_save(c,'outside');exception when raise_exception then denied:=true;end;if not denied then raise exception 'FAIL unauthorized note write';end if;
 denied:=false;begin perform public.sv_line_style(c,'people');exception when raise_exception then denied:=true;end;if not denied then raise exception 'FAIL unauthorized line style';end if;
 perform set_config('request.jwt.claim.sub',u::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
 perform public.sv_insert_arguments(c,3,'QA tema',repeat('d',32));
 for j in 4..6 loop
  s:=public.sv_state_live(c,a,false);if s->'interactionData' is distinct from 'null'::jsonb then raise exception 'FAIL hidden argument';end if;
  perform public.sv_vote_multi(c,a,j,array[0],'QA argument '||j);perform public.sv_reveal_now(c,j);
  if j<6 then perform public.sv_advance(c,j);end if;
 end loop;
 s:=public.sv_state_live(c,null,false);if jsonb_array_length(s->'interactionData'->'arguments') is distinct from 3 or s->'interactionData'->'arguments'->0->'texts'->>0 is distinct from 'QA argument 4' then raise exception 'FAIL arguments';end if;
 raise notice 'PASS: guess, repeat, line, private notes, owner checks, argument map.';
end $$;
rollback;
