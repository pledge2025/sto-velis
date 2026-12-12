/* Što veliš? — network/auth transport, v0.3.1. No external runtime dependency. */
(function(root){
  'use strict';
  class TransportError extends Error {
    constructor(message,status=0,code=''){super(message);this.name='TransportError';this.status=status;this.code=code;}
  }
  function create({base,key,read,write,lock,fetcher=fetch,timeoutMs=12000}){
    let refreshing=null;
    const owner=t=>t?.user?.id;
    const exclusive=fn=>lock?lock(fn):fn();
    async function raw(path,body,bearer){
      const headers={'apikey':key,'Content-Type':'application/json'};
      if(bearer)headers.Authorization='Bearer '+bearer;
      else if(key.startsWith('eyJ'))headers.Authorization='Bearer '+key;
      const abort=new AbortController();
      const timer=setTimeout(()=>abort.abort(),timeoutMs);
      try{
        let response;
        try{response=await fetcher(base+path,{method:'POST',headers,body:JSON.stringify(body),signal:abort.signal});}
        catch(e){throw new TransportError('Veza sa serverom nije dostupna.',0,'network');}
        const data=await response.json().catch(()=>null);
        if(!response.ok)throw new TransportError(data?.message||data?.msg||data?.error_description||'Greška pri povezivanju.',response.status,data?.error_code||data?.code||data?.error||'');
        if(response.status!==204&&data===null&&path.startsWith('/auth/v1/token'))throw new TransportError('Neispravan odgovor servera.',0,'network');
        return data;
      }finally{clearTimeout(timer);}
    }
    function normalize(x){
      if(!x?.access_token||!x?.refresh_token||!owner(x)||!Number.isFinite(Number(x.expires_in)))throw new TransportError('Neispravan odgovor autentifikacije.',0,'network');
      return {...x,expires_at:Date.now()/1000+Number(x.expires_in)};
    }
    function requireSession(expected){const t=read();if(!t||owner(t)!==expected)throw new TransportError('Prijavi se ponovo kao voditelj.',401,'reauth');return t;}
    async function refresh(expected,rejected=null){
      if(refreshing){await refreshing;let t=requireSession(expected);if(t.access_token!==rejected&&t.expires_at>Date.now()/1000+90)return t;}
      const work=exclusive(async()=>{
        let old=requireSession(expected);
        if(old.expires_at>Date.now()/1000+90&&old.access_token!==rejected)return old;
        let next;
        try{next=normalize(await raw('/auth/v1/token?grant_type=refresh_token',{refresh_token:old.refresh_token}));}
        catch(e){
          const latest=read();
          if(owner(latest)===expected&&latest.refresh_token!==old.refresh_token)return latest;
          if(latest?.refresh_token===old.refresh_token&&([401,403].includes(e.status)||e.status===400&&(/refresh_token|session_not_found|invalid_grant/i.test(e.code)||/invalid refresh token|refresh token not found/i.test(e.message)))){
            write(null);throw new TransportError('Prijava je istekla. Prijavi se ponovo.',401,'reauth');
          }
          throw e;
        }
        const latest=requireSession(expected);
        if(latest.refresh_token!==old.refresh_token)return latest;
        if(owner(next)!==expected)throw new TransportError('Nalog je promijenjen.',401,'reauth');
        write(next);return next;
      });
      refreshing=work;try{return await work;}finally{if(refreshing===work)refreshing=null;}
    }
    async function request(path,body,auth=false){
      if(!auth)return raw(path,body);
      const expected=owner(read());if(!expected)throw new TransportError('Prijavi se kao voditelj.',401,'reauth');
      let t=await refresh(expected);
      try{return await raw(path,body,t.access_token);}
      catch(e){if(e.status!==401)throw e;let next=await refresh(expected,t.access_token);return raw(path,body,next.access_token);}
    }
    async function login(email,password){return exclusive(async()=>{const t=normalize(await raw('/auth/v1/token?grant_type=password',{email,password}));write(t);return t;});}
    async function logout(){
      const expected=owner(read());if(!expected){write(null);return;}
      await refresh(expected);
      return exclusive(async()=>{const t=requireSession(expected);await raw('/auth/v1/logout?scope=local',{},t.access_token);if(read()?.refresh_token===t.refresh_token)write(null);});
    }
    // Only repeat a ballot, never arbitrary mutations; SQL verifies exact replay.
    async function ballot(path,body){try{return await request(path,body);}catch(e){if(e.code!=='network')throw e;return request(path,body);}}
    return {request,login,logout,ballot};
  }
  root.SVTransport={create,TransportError};
  if(typeof module!=='undefined')module.exports=root.SVTransport;
})(typeof window==='undefined'?globalThis:window);
