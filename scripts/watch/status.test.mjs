import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { once } from 'node:events'
import { statusServer, digest } from './status.mjs'

test('private status mirror, separation, replay, expiry, rotation and revocation',async t=>{
  const folder=mkdtempSync(join(tmpdir(),'watch-test-')), authFile=join(folder,'access')
  let now=1000000000
  const secret=digest('synthetic invite')
  const s=statusServer({authFile,inviteHash:digest(secret),clock:()=>now})
  t.after(()=>{s.close();rmSync(folder,{recursive:true})})
  s.listen(0,'127.0.0.1')
  await once(s,'listening')
  const call=(method,key,obj,scheme='https')=>fetch('http://127.0.0.1:'+s.address().port+'/v1/watch',
    {method,headers:{authorization:'Bearer '+key,'x-forwarded-proto':scheme},body:JSON.stringify(obj)})
  assert.equal((await call('POST',secret,undefined,'http')).status,404)
  assert.equal((await call('POST',digest('wrong'))).status,401)
  const {read,write}=await (await call('POST',secret)).json()
  assert.equal((await call('HEAD',write)).status,204)
  assert.equal((await call('HEAD',read)).status,401)
  const msg={channel:digest('session'),mgdl:100,time:now}
  assert.equal((await call('PUT',read,msg)).status,401)
  assert.equal((await call('GET',write)).status,401)
  assert.equal((await call('GET',read)).status,204)
  for(const delta of [{time:now+50},{time:now-181},{notes:'unexpected'},{mgdl:null},{channel:54}]){
    assert.equal((await call('PUT',write,{...msg,...delta})).status,400)
  }
  assert.equal((await call('PUT',write,msg)).status,204)
  assert.equal((await call('PUT',write,msg)).status,409)
  assert.deepEqual(await (await call('GET',read)).json(),msg)
  assert.deepEqual(JSON.parse(readFileSync(authFile)),{read:digest(read),write:digest(write)})
  now+=901
  assert.equal((await call('GET',read)).status,204)
  const next=await (await call('POST',secret)).json()
  assert.equal((await call('GET',read)).status,401)
  assert.equal((await call('PUT',write,{...msg,time:now})).status,401)
  assert.equal((await call('DELETE',next.write)).status,401)
  assert.equal((await call('DELETE',next.read)).status,204)
  assert.equal((await call('GET',next.read)).status,401)
  assert.equal((await call('HEAD',next.write)).status,401)
})
