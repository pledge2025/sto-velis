-- OPTIONAL: run after update-v042.sql as administrator. Synthetic session only, rolled back.
begin;
do $$
declare u uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid(); c text:=upper(substr(md5(gen_random_uuid()::text),1,8)); a text:=repeat('a',32); b text:=repeat('b',32); s jsonb; rejected boolean;
qs jsonb:='[{"type":"poll","interaction":"sort","text":"TEST cards","options":["A","B","C"],"categories":["Yes","Maybe","No"],"maxChoices":3,"seconds":0,"resultsMode":"manual","shuffle":true},{"type":"poll","text":"TEST next","options":["A","B"],"maxChoices":1,"seconds":0,"resultsMode":"manual"}]';
begin
 perform set_config('request.jwt.claim.sub',u::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','is_anonymous',false)::text,true);
 perform public.sv_create(c,'TEMP QA 0.4.2',qs,false); perform public.sv_join(c,a); perform public.sv_join(c,b); perform public.sv_advance(c,-1);
 rejected:=false; begin perform public.sv_vote_multi(c,a,0,array[0,1],null); exception when raise_exception then rejected:=true; end; if not rejected then raise exception 'FAIL incomplete ballot'; end if;
 rejected:=false; begin perform public.sv_vote_multi(c,a,0,array[0,1,3],null); exception when raise_exception then rejected:=true; end; if not rejected then raise exception 'FAIL invalid category'; end if;
 perform public.sv_vote_multi(c,a,0,array[0,0,0],null); perform public.sv_vote_multi(c,a,0,array[0,0,0],null); perform public.sv_vote_multi(c,b,0,array[0,1,2],null);
 s:=public.sv_state_live(c,null,false); if s->'interactionData' is distinct from 'null'::jsonb or (s->>'answered')::int<>2 then raise exception 'FAIL hidden'; end if;
 perform public.sv_reveal_now(c,0); s:=public.sv_state_live(c,null,false);
 if s->'interactionData'->'matrix' is distinct from '[[2,0,0],[1,1,0],[1,0,1]]'::jsonb then raise exception 'FAIL first round'; end if;
 perform set_config('request.jwt.claim.sub',outsider::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',outsider,'role','authenticated')::text,true);
 rejected:=false; begin perform public.sv_repeat_sort(c,0); exception when raise_exception then rejected:=true; end; if not rejected then raise exception 'FAIL unauthorized repeat'; end if;
 perform set_config('request.jwt.claim.sub',u::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
 perform public.sv_repeat_sort(c,0); rejected:=false; begin perform public.sv_repeat_sort(c,0); exception when raise_exception then rejected:=true; end; if not rejected then raise exception 'FAIL stale repeat'; end if;
 s:=public.sv_state_live(c,a,false); if (s->>'idx')::int<>1 or (s->>'total')::int<>3 or s->'interactionData' is distinct from 'null'::jsonb or s->'own' is distinct from 'null'::jsonb then raise exception 'FAIL repeat hidden / index'; end if;
 perform public.sv_vote_multi(c,a,1,array[1,1,1],null); perform public.sv_reveal_now(c,1); s:=public.sv_state_live(c,null,false);
 if s->'interactionData'->'matrix' is distinct from '[[0,1,0],[0,1,0],[0,1,0]]'::jsonb or s->'interactionData'->'baseline'->'matrix' is distinct from '[[2,0,0],[1,1,0],[1,0,1]]'::jsonb or (s->'interactionData'->'baseline'->>'answered')::int<>2 or (s->>'answered')::int<>1 then raise exception 'FAIL comparison'; end if;
 perform public.sv_repeat_sort(c,1); s:=public.sv_state_live(c,null,true); if s->'questions'->2->>'repeatOf'<>'0' or s->'questions'->3->>'text'<>'TEST next' then raise exception 'FAIL multiple rounds or next question'; end if;
 perform public.sv_reveal_now(c,2); perform public.sv_advance(c,2); s:=public.sv_state_live(c,null,false); if s->'question'->>'text'<>'TEST next' then raise exception 'FAIL preserved next question'; end if;
 s:=public.sv_state(c,null,true); if s->'results'->1->'interactionData'->'baseline'->'matrix' is distinct from '[[2,0,0],[1,1,0],[1,0,1]]'::jsonb then raise exception 'FAIL report'; end if;
 raise notice 'PASS: card sorting SQL, owner checks, repeat, hidden results, aggregation, preserved questions.';
end $$;
rollback;
