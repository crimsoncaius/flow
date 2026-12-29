// Run through stdin from the installed serve-emu dist directory. See t3-wsl-video.md.
// No emulator required. All Android commands use the fixture in the private PATH.
import assert from 'node:assert/strict'
import http2 from 'node:http2'
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { once } from 'node:events'
const dir = mkdtempSync(tmpdir() + '/flow-capture-')
process.on('exit', () => rmSync(dir, { recursive: true, force: true }))
process.env.HOME = dir
process.env.PATH = dir + ':/usr/bin:/bin'
writeFileSync(
  dir + '/adb',
  `#!/bin/sh
echo "$*" >> "$HOME/commands"
case "$*" in
 devices) echo 'List of devices attached'; echo 'emulator-5588 device';;
 *"wm size") if [ "$SLOW" = 1 ]; then exec sleep 8; fi; echo 'Physical size: 64x64';;
 *"dumpsys power") if [ "$POWER" = 1 ]; then exec sleep 8; fi; echo mWakefulness=Awake;;
 *"exec-out screencap"*) echo iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII= | base64 -d;;
 *) exit 1;;
esac
`,
  { mode: 0o700 },
)
const { execText, getExecSnapshot } = await import('./exec.js')
const { createRouter, createApp } = await import('./middleware.js')
const { startGrpcSession } = await import('./grpc-session.js')
const { ensureEmulatorGrpcEndpoint } = await import('./emulator-grpc.js')
// gRPC envelope and protobuf Image header for 64 x 64 RGB888 pixels.
const frame = Buffer.concat([
  Buffer.from('000000300b0a06080218402040228060', 'hex'),
  Buffer.alloc(64 * 64 * 3, 120),
])
const server = http2.createServer()
let scenario, calls
server.on('stream', (s, h) => {
  s.on('error', () => {})
  s.resume()
  const stream = h[':path'].endsWith('/streamScreenshot')
  calls.push(stream ? 'stream' : 'probe')
  s.respond({
    ':status': 200,
    'content-type': 'application/grpc',
    'grpc-status': '0',
  })
  if (scenario.includes('silent')) return
  if (!stream) return s.end(frame)
  if (scenario === 'no-frame') return
  const timer = setInterval(() => s.write(frame), 60)
  s.on('close', () => clearInterval(timer))
})
server.listen(0, '127.0.0.1')
await once(server, 'listening')
const serial = 'emulator-5588'
const runtime = {
  ensureEndpoint: async (id, signal) =>
    scenario === 'missing'
      ? ensureEmulatorGrpcEndpoint(id, signal, {
          discoveryDirs: () => [],
          portIsReachable: async () => false,
          runAdb: async () => ({ status: 0, stdout: 'OK', stderr: '' }),
        })
      : { port: server.address().port, token: 'test', avdName: 'fixture' },
}
const cases = {
  healthy: null,
  slow: null,
  'slow-adb': /power state/,
  queued: /power state/,
  silent: /getScreenshot: timed out/,
  'slow-silent': /getScreenshot: timed out/,
  'no-frame': /first emulator frame/,
  missing: /no usable endpoint/,
}

async function request(router, label, expectedError) {
  const t = Date.now()
  // The transport calls ensure before upgrading the video socket.
  const video = router.ensure(serial).then(
    ({ app }) => app.isStreaming(),
    (error) => error.message,
  )
  const response = await router.handleRequest(
    new Request('http://localhost/api/screenshot?device=' + serial, {
      method: 'POST',
    }),
  )
  const stream = await video
  const message = response.ok ? 'ready' : (await response.json()).error
  console.log(
    label,
    response.status,
    Date.now() - t,
    'ms',
    calls.join(','),
    message,
  )
  assert.equal(response.status, expectedError ? 503 : 200)
  if (expectedError) {
    assert.match(message, expectedError)
    assert.equal(stream, message)
  } else {
    assert.equal(stream, true)
    assert.ok(calls.includes('stream'))
  }
}

for (const [name, expectedError] of Object.entries(cases)) {
  scenario = name
  calls = []
  process.env.SLOW = name.includes('slow') ? '1' : '0'
  process.env.POWER = name === 'slow-adb' ? '1' : '0'
  writeFileSync(dir + '/commands', '')
  let blockers = []
  const router = createRouter(
    {
      serial,
      streamMode: 'grpc-screenshot',
      encoder: 'software',
      grpcImageMode: 'rgb888',
      inputSource: 'grpc',
    },
    {
      createApp: (opts) =>
        createApp(opts, {
          startSession: (options) => {
            // Occupy the private executor only after discovery has succeeded.
            if (scenario === 'queued') {
              const { active } = getExecSnapshot().limits
              blockers = Array.from({ length: active }, () => execText('sleep', ['11']))
            }
            return startGrpcSession(options, { runtime })
          },
        }),
    },
  )
  try {
    await request(router, name, expectedError)
    if (name === 'queued') {
      const commands = readFileSync(dir + '/commands', 'utf8')
      assert.match(commands, /^devices$/m)
      assert.doesNotMatch(commands, /wm size|dumpsys power/)
      assert.deepEqual(calls, [])
      await Promise.all(blockers)
    }
    if (expectedError) {
      process.env.SLOW = process.env.POWER = '0'
      scenario = 'healthy'
      calls = []
      await request(router, 'immediate', /cooling down/)
      await new Promise((resolve) => setTimeout(resolve, 5200))
      await request(router, 'retry', null)
    }
  } finally {
    await router.stopAll()
  }
}
server.close()
