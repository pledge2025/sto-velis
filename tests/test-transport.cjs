const assert=require('node:assert/strict');
const {create}=require('../transport.js');
const valid=(access='a',refresh='r',expires=3600,owner='u')=>({access_token:access,refresh_token:refresh,expires_in:expires,expires_at:Date.now()/1000+expires,user:{id:owner}});
const response=(status,data=null)=>({status,ok:status>=200&&status<300,json:async()=>data});
(async()=>{
let token=valid('a','r',1),calls=[],refreshCount=0,chain=Promise.resolve();
const lock=fn=>{const work=chain.then(fn);chain=work.catch(()=>{});return work;};
const opts={base:'https://example.invalid',key:'sb_publishable_test',read:()=>token,write:t=>token=t,lock,fetcher:async(url,opt)=>{calls.push([url,opt]);if(url.includes('refresh_token')){refreshCount++;return response(200,valid('b','r2'));}return response(200,{ok:true});}};
let a=create(opts),b=create(opts);await Promise.all([a.request('/rest/v1/rpc/sv_state_live',{},true),b.request('/rest/v1/rpc/sv_state_live',{},true)]);assert.equal(refreshCount,1);assert(calls.filter(([x])=>x.includes('/rest/')).every(([,o])=>o.headers.Authorization==='Bearer b'));console.log('PASS: two transport instances share one refresh under lock');
let requests=0;token=valid();let c=create({...opts,fetcher:async(url,opt)=>{if(url.includes('refresh_token'))return response(200,valid('fresh','r3'));if(++requests===1)return response(401,{message:'JWT expired'});assert.equal(opt.headers.Authorization,'Bearer fresh');return response(200,{ok:true});}});await c.request('/rest/v1/rpc/sv_state_live',{},true);assert.equal(requests,2);console.log('PASS: 401 refresh and retry');
let payloads=[];c=create({...opts,fetcher:async(url,o)=>{payloads.push(o.body);if(payloads.length===1)throw Error('lost response');return response(204);}});await c.ballot('/rest/v1/rpc/sv_vote_multi',{p_idx:1,p_choices:[2,3]});assert.equal(payloads.length,2);assert.equal(payloads[0],payloads[1]);console.log('PASS: network retry uses exact same ballot');
let mutations=0;c=create({...opts,fetcher:async()=>{mutations++;throw Error('network')}});await assert.rejects(()=>c.request('/rest/v1/rpc/sv_control_checked',{},true));assert.equal(mutations,1);assert(token);console.log('PASS: no retry of arbitrary mutation after network error');
token=valid('a','r',1);c=create({...opts,fetcher:async()=>response(400,{code:'refresh_token_not_found',message:'Invalid Refresh Token'})});await assert.rejects(()=>c.request('/rest/v1/rpc/sv_state_live',{},true),e=>e.code==='reauth');assert.equal(token,null);console.log('PASS: invalid refresh requires login');
token=valid('a','r',1);c=create({...opts,fetcher:async()=>{throw Error('offline')}});await assert.rejects(()=>c.request('/rest/v1/rpc/sv_state_live',{},true));assert(token);console.log('PASS: transient failure does not sign out');
token=valid();c=create({...opts,fetcher:async(url,o)=>{assert(url.endsWith('/auth/v1/logout?scope=local'));assert.equal(o.headers.Authorization,'Bearer a');return response(204)}});await c.logout();assert.equal(token,null);console.log('PASS: server logout');
token=valid();c=create({...opts,fetcher:async()=>{throw Error('offline')}});await assert.rejects(()=>c.logout());assert(token);console.log('PASS: failed server logout not presented as successful');
})().catch(e=>{console.error(e);process.exit(1)});
