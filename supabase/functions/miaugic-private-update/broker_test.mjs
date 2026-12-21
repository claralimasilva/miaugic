import {test} from 'node:test';
import {handler} from './broker.mjs';
const user = '3bd70ef3-a901-4eca-ba2a-dd78ff0cb220';
const cfg = {allowed:user, url:'https://fixture.supabase.co', token:'test',key:'test'};
const req = new Request('https://fixture.example/?tag=v1.2.3',{headers:{Authorization:'Bearer fixture'}});
const asset = {name:'miaugic.apk',id:1,state:'uploaded',size:3,digest:'sha256:'+'a'.repeat(64)};
const release = {tag_name:'v1.2.3',draft:false,prerelease:false,assets:[asset]};
function eq(a,b){if(a!==b)throw new Error('Expected '+b+' got '+a);}
test('denies non-entitled users before GitHub',async()=>{
  let calls=0;
  eq((await handler(cfg,async()=>{calls++;return Response.json({id:'not-entitled'});})(req)).status,403);
  eq(calls,1);
});
for(const [label, metadata, target, status] of [
   ['wrong tag',{...release,tag_name:'v1.2.4'},null,404],
   ['draft',{...release,draft:true},null,404],
   ['invalid digest',{...release,assets:[{...asset,digest:'wrong'}]},null,502],
   ['foreign redirect',release,'https://example.invalid/',502],
   ['release CDN',release,'https://release-assets.githubusercontent.com/file',200],
]){
  test(label,async()=>{
    const out=await handler(cfg,async(url,init)=>{
      const u=new URL(url);
      if(u.host==='fixture.supabase.co')return Response.json({id:user});
      if(u.pathname.endsWith('/latest'))return Response.json(metadata);
      if(u.host==='api.github.com')return Response.redirect(target,302);
      eq(u.host,'release-assets.githubusercontent.com');
      eq(init.headers,undefined);
      return new Response('apk',{headers:{'Content-Type':'application/octet-stream'}});
    })(req);
    eq(out.status,status);
    if(status===200){eq(out.headers.get('X-Miaugic-SHA256'),'a'.repeat(64));eq(await out.text(),'apk');}
  });
}
