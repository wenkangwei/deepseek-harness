/** Guest media policy is opt-in through DSH_BROWSER_MEDIA and limited to top-frame http(s) audio/video. */
import type { MessageBoxOptions, Session, WebContents } from 'electron'
import { afterEach, expect, it, vi } from 'vitest'
import { guestMediaPolicy, installBrowserMediaPermissions } from '../src/browser-media-permissions.ts'

const native = vi.hoisted(() => ({
  getMediaAccessStatus: vi.fn(() => 'granted'),
  askForMediaAccess: vi.fn(async () => true),
  showMessageBox: vi.fn(async (_options: MessageBoxOptions) => ({ response: 0 })),
}))
vi.mock('electron', () => ({
  systemPreferences: {
    getMediaAccessStatus: native.getMediaAccessStatus,
    askForMediaAccess: native.askForMediaAccess,
  },
  dialog: { showMessageBox: native.showMessageBox },
}))
afterEach(() => { vi.unstubAllGlobals(); vi.resetAllMocks() })

function fixture(env: Record<string, string>, platform: NodeJS.Platform = 'darwin') {
  vi.stubGlobal('process', { ...process, platform })
  const setPermissionCheckHandler = vi.fn<Session['setPermissionCheckHandler']>()
  const setPermissionRequestHandler = vi.fn<Session['setPermissionRequestHandler']>()
  const browserSession = { setPermissionCheckHandler, setPermissionRequestHandler } as unknown as Session
  installBrowserMediaPermissions(browserSession, env)
  return {
    check: setPermissionCheckHandler.mock.calls[0]![0]!,
    request: setPermissionRequestHandler.mock.calls[0]![0]!,
  }
}

const world = 'http://127.0.0.1:8787'
const audio = { isMainFrame: true, requestingUrl: `${world}/`, mediaTypes: ['audio'] }
const contents = null as unknown as WebContents

it('parses the switch and defaults to prompting', () => {
  expect(guestMediaPolicy(undefined)).toEqual({ kind: 'prompt' })
  expect(guestMediaPolicy('')).toEqual({ kind: 'prompt' })
  expect(guestMediaPolicy('off')).toEqual({ kind: 'off' })
  expect(guestMediaPolicy('allow:http://localhost:8787/')).toEqual({ kind: 'allow', origins: new Set(['http://localhost:8787']) })
  expect(guestMediaPolicy('allow:http://A:1, ftp://x, dsh-app://app')).toEqual({ kind: 'allow', origins: new Set(['http://a:1']) })
})

it('denies every media request when the switch is off', () => {
  const f = fixture({ DSH_BROWSER_MEDIA: 'off' }), done = vi.fn()
  f.request(contents, 'media', done, audio)
  expect(done).toHaveBeenCalledExactlyOnceWith(false)
  expect(native.showMessageBox).not.toHaveBeenCalled()
  expect(f.check(contents, 'media', world, { isMainFrame: true, mediaType: 'audio' })).toBe(false)
})

it('prompts once per origin and media kind, then grants through macOS', async () => {
  const f = fixture({}), done = vi.fn()
  f.request(contents, 'media', done, audio)
  await vi.waitFor(() => { expect(done).toHaveBeenLastCalledWith(true) })
  expect(native.showMessageBox).toHaveBeenCalledOnce()
  expect(native.showMessageBox.mock.calls[0]![0]).toMatchObject({ message: `${world} 请求使用麦克风`, defaultId: 1 })
  expect(native.askForMediaAccess).toHaveBeenCalledExactlyOnceWith('microphone')
  expect(f.check(contents, 'media', world, { isMainFrame: true, mediaType: 'audio' })).toBe(true)
  expect(f.check(contents, 'media', world, { isMainFrame: true, mediaType: 'video' })).toBe(false)
  f.request(contents, 'media', done, audio)
  await vi.waitFor(() => { expect(done).toHaveBeenLastCalledWith(true) })
  expect(native.showMessageBox).toHaveBeenCalledOnce()
})

it('prompts again after a refusal and honors the macOS decision', async () => {
  const f = fixture({}), done = vi.fn()
  native.showMessageBox.mockResolvedValueOnce({ response: 1 })
  f.request(contents, 'media', done, audio)
  await vi.waitFor(() => { expect(done).toHaveBeenLastCalledWith(false) })
  expect(native.askForMediaAccess).not.toHaveBeenCalled()
  native.askForMediaAccess.mockResolvedValueOnce(false)
  f.request(contents, 'media', done, { ...audio, mediaTypes: ['audio', 'video'] })
  await vi.waitFor(() => { expect(done).toHaveBeenLastCalledWith(false) })
  expect(native.showMessageBox).toHaveBeenCalledTimes(2)
  native.askForMediaAccess.mockResolvedValue(true)
  f.request(contents, 'media', done, audio)
  await vi.waitFor(() => { expect(done).toHaveBeenLastCalledWith(true) })
})

it('rejects subframes, non-http origins and unsupported media types before prompting', () => {
  const f = fixture({}), done = vi.fn()
  for (const denied of [
    { ...audio, isMainFrame: false },
    { ...audio, requestingUrl: 'dsh-app://app/' },
    { ...audio, mediaTypes: ['audio', 'video', 'unknown'] },
    { ...audio, mediaTypes: [] },
    { isMainFrame: true, requestingUrl: `${world}/` },
  ]) {
    f.request(contents, 'media', done, denied)
    expect(done).toHaveBeenLastCalledWith(false)
  }
  f.request(contents, 'geolocation', done, audio)
  expect(done).toHaveBeenLastCalledWith(false)
  expect(native.showMessageBox).not.toHaveBeenCalled()
})

it('auto-allows only the listed origins in allow mode', async () => {
  const f = fixture({ DSH_BROWSER_MEDIA: `allow:${world}` }), done = vi.fn()
  f.request(contents, 'media', done, { ...audio, mediaTypes: ['audio', 'video'] })
  await vi.waitFor(() => { expect(done).toHaveBeenLastCalledWith(true) })
  expect(native.showMessageBox).not.toHaveBeenCalled()
  expect(native.askForMediaAccess).toHaveBeenCalledWith('microphone')
  expect(native.askForMediaAccess).toHaveBeenCalledWith('camera')
  expect(f.check(contents, 'media', world, { isMainFrame: true, mediaType: 'video' })).toBe(true)
  f.request(contents, 'media', done, { ...audio, requestingUrl: 'https://example.com/', mediaTypes: ['audio'] })
  await vi.waitFor(() => { expect(done).toHaveBeenLastCalledWith(false) })
  expect(f.check(contents, 'media', 'https://example.com', { isMainFrame: true, mediaType: 'audio' })).toBe(false)
  expect(native.showMessageBox).not.toHaveBeenCalled()
})

it.each(['win32', 'linux'] as const)('leaves system consent to Chromium on %s', async (platform) => {
  const f = fixture({}, platform), done = vi.fn()
  f.request(contents, 'media', done, audio)
  await vi.waitFor(() => { expect(done).toHaveBeenLastCalledWith(true) })
  expect(native.askForMediaAccess).not.toHaveBeenCalled()
})
