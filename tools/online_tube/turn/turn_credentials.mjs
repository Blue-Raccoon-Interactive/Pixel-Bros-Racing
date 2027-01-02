import { createHmac, randomBytes } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { isIP } from 'node:net'
import { performance } from 'node:perf_hooks'

const secretFile = process.env.PBR_TURN_SECRET_FILE ?? '/run/secrets/turn_secret'
const secret = readFileSync(secretFile, 'utf8').replace(/\r?\n$/, '')
const ttl = Number(process.env.PBR_TURN_TTL_SECONDS ?? 3600)
if (!/^[0-9a-f]{64}$/.test(secret) || !Number.isInteger(ttl) || ttl < 5 || ttl > 3600) {
  throw new Error('Configuração de segredo ou validade TURN inválida')
}

const windowMs = 60_000
const perAddressLimit = 12
const globalLimit = 120
const addresses = new Map()
let windowStarted = performance.now()
let issued = 0

function send(response, status, data, headers = {}) {
  response.writeHead(status, {
    'Cache-Control': 'no-store',
    'Content-Type': 'application/json',
    'Connection': 'close',
    ...headers,
  })
  response.end(JSON.stringify(data))
}

const server = createServer({
  requestTimeout: 5000,
  headersTimeout: 5000,
  connectionsCheckingInterval: 1000,
  maxHeaderSize: 8192,
}, (request, response) => {
  if (request.url === '/healthz' && request.method === 'GET') {
    return send(response, 200, { status: 'ok' })
  }
  if (request.url !== '/turn/credentials') {
    return send(response, 404, { error: 'not_found' })
  }
  if (request.method !== 'POST') {
    return send(response, 405, { error: 'method_not_allowed' }, { Allow: 'POST' })
  }

  // The isolated API accepts the single address overwritten by Caddy.
  const address = request.headers['x-pbr-client-ip']
  if (typeof address !== 'string' || !isIP(address) || request.headers.origin !== undefined ||
      request.headers['transfer-encoding'] !== undefined ||
      ![undefined, '0'].includes(request.headers['content-length'])) {
    return send(response, 400, { error: 'invalid_request' })
  }

  const now = performance.now()
  if (now >= windowStarted + windowMs) {
    addresses.clear()
    issued = 0
    windowStarted = now
  }
  const count = addresses.get(address) ?? 0
  if (issued >= globalLimit || count >= perAddressLimit) {
    const retryAfter = Math.ceil((windowStarted + windowMs - now) / 1000)
    return send(response, 429, { error: 'rate_limit' }, { 'Retry-After': retryAfter })
  }

  const expiresAt = Math.floor(Date.now() / 1000) + ttl
  const username = `${expiresAt}:${randomBytes(12).toString('hex')}`
  const credential = createHmac('sha1', secret).update(username).digest('base64')
  addresses.set(address, count + 1)
  issued += 1
  return send(response, 200, { username, credential, expires_at: expiresAt })
})
server.on('checkContinue', (_request, response) => {
  send(response, 417, { error: 'expectation_failed' })
})
server.setTimeout(5000, socket => socket.destroy())
server.maxConnections = 64
server.listen(8080, '0.0.0.0')
