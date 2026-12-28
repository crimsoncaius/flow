import type { CalendarBlock, CalendarTracker, CalendarTrackerDay, CalendarTrackerKind, CalendarView } from '../../lib/api'
import { formatBlockDuration } from '../../lib/duration'
import { plannerKey } from '../../lib/plannerSession'
import { addDaysIso, addMonthsIso } from '../../lib/time'

export const TRACKER_KINDS = ['habit', 'goal'] as const
export const TRACKER_LABELS = { habit: 'Habits', goal: 'Time Goals' }
export const LANES = ['planned', 'actual'] as const
export const LAYERS = [...LANES, ...TRACKER_KINDS] as const
export const LAYER_LABELS = { planned: 'Planned', actual: 'Actual', ...TRACKER_LABELS }
export type Layer = typeof LAYERS[number]
export type Lane = typeof LANES[number]
export type Selections = Partial<Record<CalendarTrackerKind, string[]>>

export const HOURS = [0, 6, 12, 18, 24]
export const WEEKDAYS = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
export const totalMinutes = (blocks: CalendarBlock[]) => blocks.reduce((sum, block) => sum + block.minutes, 0)
export const dayDate = (iso: string) => new Date(`${iso}T00:00:00Z`)
export const dayLabel = (iso: string) =>
  dayDate(iso).toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric', timeZone: 'UTC' })
export const shortDate = (iso: string) =>
  dayDate(iso).toLocaleDateString('en-US', { month: 'short', day: 'numeric', timeZone: 'UTC' })

export function shiftDate(iso: string, view: CalendarView, step: number) {
  if (view === 'week') return addDaysIso(iso, step * 7)
  const start = addMonthsIso(iso, step)
  const last = addDaysIso(addMonthsIso(start, 1), -1)
  return addDaysIso(start, Math.min(Number(iso.slice(-2)), Number(last.slice(-2))) - 1)
}

const selectionKey = () => plannerKey(`timebox.calendar.trackers.v1:${import.meta.env.VITE_API_BASE_URL ?? '/api'}`)

export function readSelections(): Selections {
  try {
    const saved = JSON.parse(localStorage.getItem(selectionKey()) ?? '{}') as Selections | null
    return Object.fromEntries(TRACKER_KINDS.flatMap(kind => {
      const ids = saved?.[kind]
      return Array.isArray(ids) && ids.every(id => typeof id === 'string') ? [[kind, [...new Set(ids)]]] : []
    }))
  } catch { return {} }
}

export function saveSelections(selections: Selections) {
  try { localStorage.setItem(selectionKey(), JSON.stringify(selections)) } catch { return }
}

export function defaultSelections(selections: Selections, trackers: CalendarTracker[]): Selections {
  const unset = TRACKER_KINDS.filter(kind => selections[kind] === undefined && trackers.some(tracker => tracker.kind === kind))
  if (unset.length === 0) return selections
  return { ...selections, ...Object.fromEntries(unset.map(kind => [kind, trackers.filter(tracker => tracker.kind === kind).slice(0, 2).map(tracker => tracker.id)])) }
}

const STATES = { met: 'Done', missed: 'Missed', open: 'Open', excused: 'Excused', upcoming: 'Upcoming', none: 'No session', recorded: 'Recorded' }

export function trackerMetric(tracker: CalendarTracker, day?: CalendarTrackerDay) {
  if (!day) return 'Inactive'
  if (day.state === 'upcoming') return STATES.upcoming
  if (tracker.kind === 'goal') return `${formatBlockDuration(day.minutes)} recorded`
  if (day.count > 1 || (day.count > 0 && day.state !== 'met')) {
    return `${STATES[day.state]} · ${day.count} ${day.count === 1 ? 'session' : 'sessions'}`
  }
  return STATES[day.state]
}

export function goalTone(day?: CalendarTrackerDay) {
  if (!day || day.state !== 'recorded' || day.minutes <= 0) return undefined
  return day.minutes <= 30 ? 1 : day.minutes <= 60 ? 2 : day.minutes <= 120 ? 3 : 4
}
