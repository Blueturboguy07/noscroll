// Answers like /api/report. Writes each report to out/got-N.json and its pictures to out/got-N-K.jpg.
import http from 'node:http'; import fs from 'node:fs'
const dir = process.argv[2]; let n = 0
http.createServer(async (req, res) => {
  const chunks = []; for await (const c of req) chunks.push(c)
  const body = Buffer.concat(chunks), out = (s, o) => { res.writeHead(s, { 'content-type': 'application/json' }); res.end(JSON.stringify(o)) }
  const mode = req.url.split('?')[1]; n++
  const form = await new Request('http://x/', { method: 'POST', headers: { 'content-type': req.headers['content-type'] }, body }).formData()
  const got = { n, method: req.method, path: req.url, auth: req.headers.authorization ?? null, cookie: req.headers.cookie ?? null, fields: [], bytes: body.length }
  let k = 0
  for (const [name, v] of form) { if (typeof v === 'string') got.fields.push([name, v]); else { const b = Buffer.from(await v.arrayBuffer()); fs.writeFileSync(`${dir}/got-${n}-${++k}.jpg`, b); got.fields.push([name, { name: v.name, type: v.type, size: b.length, jpeg: b[0] === 0xff && b[1] === 0xd8 }]) } }
  fs.writeFileSync(`${dir}/got-${n}.json`, JSON.stringify(got, null, 1)); console.log(new Date().toISOString(), 'GOT', JSON.stringify(got))
  if (mode === 'slow') await new Promise(r => setTimeout(r, 7000))
  if (mode === 'many') return out(429, { ok: false, error: 'That is a lot of reports in a short time. Try again in a little while.' })
  out(200, { ok: true, statusPath: '/reports/test' })
}).listen(8791, '127.0.0.1')
