import { ApiHttpError, fetchJson } from '../../lib/api/client'
import { deviceFor, pushScope, setAlertPreference, storedDevice } from '../../lib/notificationDevice'
import { plannerSession } from '../../lib/plannerSession'
import type { Inbox, Notice } from './notifications'

export type Delivery = { options?: import("../settings/DeliveryOptions").Options | null; preview: string; subscribed: boolean; available: boolean; public_key?: string }
export type Tap = { binding: string; id: string; version: number; action: string }
export const supported = () => 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window
const current = () => deviceFor(plannerSession()?.accountId ?? 'local')
export async function delivery(action: string, extra: object = {}) {
  const { installation, binding } = current()
  return fetchJson<Delivery>('/assistant/delivery', {
    method: 'POST', keepalive: action === 'away',
    body: JSON.stringify({ installation, binding, platform: 'web', action, ...extra }),
  })
}

async function worker(create = false) {
  if (!supported()) return
  const reg = create ? await navigator.serviceWorker.register('/assistant-push.js', { scope: pushScope })
    : await navigator.serviceWorker.getRegistration(pushScope)
  if (!reg?.scope.endsWith(pushScope)) return
  const starting = reg.installing ?? reg.waiting
  if (!reg.active && starting) await new Promise<void>((resolve, reject) => {
    starting.addEventListener('statechange', () => {
      if (starting.state === 'activated') resolve()
      if (starting.state === 'redundant') reject(new Error('Notification worker unavailable'))
    })
  })
  return reg
}

export async function subscribePush(config: Delivery, prompt: boolean) {
  const device = current()
  const granted = prompt ? await Notification.requestPermission() : Notification.permission
  const reg = await worker(granted === 'granted')
  if (storedDevice()?.binding !== device.binding) throw new Error('Account changed')
  if (granted !== 'granted' || !reg || !config.public_key) {
    if (config.subscribed || device.wantsAlerts) await unsubscribePush()
    throw new Error('Allow notifications in browser settings. Updates stay in Flowbox.')
  }
  const key = Uint8Array.from(atob(config.public_key.replaceAll('-', '+').replaceAll('_', '/')), c => c.charCodeAt(0))
  const subscription = await reg.pushManager.getSubscription() ?? await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key })
  if (storedDevice()?.binding !== device.binding) throw new Error('Account changed')
  const result = await delivery('enable', { address: subscription.toJSON() })
  if (storedDevice()?.binding !== device.binding) throw new Error('Account changed')
  setAlertPreference(device.binding, result.subscribed)
  reg.active?.postMessage({ type: 'bind', binding: device.binding })
  return result
}

export async function unsubscribePush() {
  const device = current()
  const result = await delivery('disable')
  setAlertPreference(device.binding, false)
  const reg = await worker()
  if (storedDevice()?.binding === device.binding) reg?.active?.postMessage({ type: 'clear', binding: device.binding })
  return result
}

export function checkedAction(tap: Tap, row: Notice | undefined, binding: string) {
  if (tap.binding !== binding || !row || tap.id !== row.id || tap.version !== row.version || !row.unread) return
  if (['reply', 'undo', 'retry'].includes(tap.action) && row.actions.includes(tap.action)) return tap.action
}

export function reconcileSystem(inbox: Inbox) {
  if (!supported()) return
  const binding = storedDevice()?.binding
  if (!binding) return
  const items = inbox.channel_items ?? inbox.items.filter(n => n.unread).map(({ id, version }) => ({ id, version }))
  const badge = inbox.items.filter(n => n.section === 'attention').length
  void worker().then(reg => reg?.active?.postMessage({ type: 'sync', binding, items, badge, revision: inbox.revision })).catch(() => {})
}

export function observeDelivery(tapped: (tap: Tap) => void) {
  if (!supported() && !plannerSession() && !window.isSecureContext) return
  const { binding } = current()
  const controller = new AbortController()
  const signal = controller.signal
  const active = () => !signal.aborted && binding === storedDevice()?.binding
  let retry: number | undefined
  let generation = 0
  async function join(attempt: number, retryable: boolean) {
    const current = () => active() && !document.hidden && attempt === generation
    if (!current()) return
    try {
      const legacy = plannerSession() ? (await import('../settings/localReminders')).legacySchedules() : {}
      if (!current()) return
      const config = await delivery('join', legacy)
      if (!current() || !supported()) return
      if (config.available && (config.subscribed || storedDevice()?.wantsAlerts)) {
        await subscribePush(config, false).catch(() => {})
      }
    } catch (error) {
      if (retryable && current() && (!(error instanceof ApiHttpError) || error.status >= 500)) {
        retry = window.setTimeout(() => void join(attempt, false), 1000)
      }
    }
  }
  function visibility() {
    clearTimeout(retry)
    generation++
    if (!active()) return
    if (document.hidden) {
      void delivery('away').catch(() => {})
      return
    }
    // A click for this login may already be waiting in the worker. Receiving it
    // must not depend on the network or on renewing the push subscription.
    if (supported()) void worker().then(reg => {
      if (active() && !document.hidden) reg?.active?.postMessage({ type: 'ready', binding })
    }).catch(() => {})
    void join(generation, true)
  }
  navigator.serviceWorker?.addEventListener('message', event => {
    if (!active() || event.data?.binding !== binding || !event.source || !('scriptURL' in event.source) ||
      new URL(event.source.scriptURL).pathname !== '/assistant-push.js') return
    if (event.data.type === 'tap') tapped(event.data)
    if (event.data.type === 'display') void delivery('display', { id: event.data.id, version: event.data.version }).catch(() => {})
  }, { signal })
  document.addEventListener('visibilitychange', visibility, { signal })
  window.addEventListener('pagehide', () => { if (active()) void delivery('away').catch(() => {}) }, { signal })
  window.addEventListener('online', visibility, { signal })
  visibility()
  return () => {
    clearTimeout(retry)
    controller.abort()
  }
}
