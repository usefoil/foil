import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

const server = fileURLToPath(new URL('../../fixture-transcription-server.mjs', import.meta.url))

test('fixture errors keep file paths and request details out of HTTP responses', { timeout: 10000 }, async t => {
  const root = mkdtempSync(join(tmpdir(), 'foil-receipt-'))
  const receipt = join(root, 'requests', 'receipt.json')
  const child = spawn(process.execPath, [server], {
    env: { FIXTURE_TRANSCRIPTION_RECEIPT_PATH: receipt }
  })
  t.after(() => {
    child.kill()
    rmSync(root, { recursive: true, force: true })
  })

  const lines = createInterface({ input: child.stderr })
  const { value: ready } = await lines[Symbol.asyncIterator]().next()
  const baseURL = ready?.match(/http:\/\/127\.0\.0\.1:\d+\/v1$/)?.[0]
  assert.ok(baseURL, 'fixture server did not announce its loopback URL')
  const post = () => fetch(`${baseURL}/audio/transcriptions`, {
    method: 'POST',
    headers: { authorization: 'Bearer test-only' }
  })

  // The missing receipt directory forces a real write failure.
  const failed = await post()
  assert.equal(failed.status, 500)
  assert.deepEqual(await failed.json(), { error: { message: 'fixture transcription failed' } })

  mkdirSync(join(root, 'requests'))
  const invalid = await post()
  assert.equal(invalid.status, 400)
  assert.deepEqual(await invalid.json(), {
    error: { message: 'fixture transcription request did not match expected multipart WAV contract' }
  })
  assert.equal(JSON.parse(readFileSync(receipt, 'utf8')).valid, false)
})
