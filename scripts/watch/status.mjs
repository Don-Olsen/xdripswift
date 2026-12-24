// Single-user status mirror. No connection to treatment storage, APNs or AI.
// The only durable data is a pair of revocable token digests.
import { createServer } from 'node:http'
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto'
import { existsSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

export const digest = s => createHash('sha256').update(s).digest('hex')
const hex = /^[0-9a-f]{64}$/
const matches = (a, b) => typeof b === 'string' && hex.test(b) && timingSafeEqual(Buffer.from(a), Buffer.from(b))
const valid = (v, now) => v && typeof v === 'object' &&
  Object.keys(v).sort().join() === 'channel,mgdl,time' &&
  typeof v.channel === 'string' && hex.test(v.channel) &&
  Number.isSafeInteger(v.time) && now - v.time >= -15 && now - v.time <= 180 &&
  Number.isFinite(v.mgdl) && v.mgdl > 0 && v.mgdl <= 1000

export function statusServer({inviteHash, authFile, clock = () => Math.floor(Date.now()/1000)}) {
  if (!hex.test(inviteHash)) throw new Error('Missing provisioning configuration')
  let pair = existsSync(authFile) ? JSON.parse(readFileSync(authFile, 'utf8')) : {}
  let last, expiry
  function save(next) {
    writeFileSync(authFile+'.new', JSON.stringify(next), { mode: 0o600 })
    renameSync(authFile+'.new', authFile)
    pair = next
    clearTimeout(expiry)
    last = undefined
  }
  return createServer({requestTimeout:10000,headersTimeout:8000,maxHeaderSize:4096},async (req,res) => {
    const finish = (code, obj) => {
      res.writeHead(code, {'cache-control':'no-store','content-type':'application/json'})
      res.end(obj === undefined ? undefined : JSON.stringify(obj))
    }
    try {
      if (req.url !== '/v1/watch' || req.headers['x-forwarded-proto'] !== 'https') return finish(404)
      const input = /^Bearer ([0-9a-f]{64})$/.exec(req.headers.authorization || '')
      if (!input) return finish(401)
      const token = digest(input[1])
      if (req.method === 'POST' && matches(token, inviteHash)) {
        const read = randomBytes(32).toString('hex'), write = randomBytes(32).toString('hex')
        save({read:digest(read), write:digest(write)})
        return finish(200, {read,write})
      }
      if (req.method === 'DELETE' && (matches(token,pair.read) || matches(token,inviteHash))) {
        save({})
        return finish(204)
      }
      if (req.method === 'GET' && matches(token,pair.read)) {
        if (last && clock() - last.time > 900) last = undefined
        return last ? finish(200,last) : finish(204)
      }
      if (req.method === 'HEAD' && matches(token,pair.write)) return finish(204)
      if (req.method !== 'PUT' || !matches(token,pair.write)) return finish(401)
      let data = ''
      for await (const chunk of req) {
        data += chunk.toString()
        if (data.length > 512) return finish(413)
      }
      const v = JSON.parse(data)
      if (!valid(v,clock())) return finish(400)
      if (!matches(token,pair.write)) return finish(401)
      if (last && last.time >= v.time) return finish(409)
      last = v
      clearTimeout(expiry)
      expiry = setTimeout(()=> { last = undefined },900000).unref()
      return finish(204)
    } catch (e) { return finish(e instanceof SyntaxError ? 400 : 500) }
  })
}
if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  statusServer({inviteHash:readFileSync('/run/invite','utf8').trim(),authFile:'/state/access.json'}).listen(8788,'0.0.0.0')
}
