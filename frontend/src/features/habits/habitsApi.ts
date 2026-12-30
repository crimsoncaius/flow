import { fetchJson } from '../../lib/api/client'
import type { RecurrenceFrequency, RecurrenceMode, RecurrenceRuleWrite, RecurrenceStatus } from '../../lib/api/types'

export type HabitDay = {
  date: string
  state: 'not_due' | 'excused' | 'upcoming' | 'open' | 'met' | 'missed' | 'partial' | 'count' | 'empty'
  count: number
  target: number | null
  tickable: boolean
}

export type HabitTotal = {
  done: number
  target: number
  unit: 'days' | 'sessions' | 'month'
  month: string | null
  tone: 'met' | 'missed' | 'open'
}

export type HabitItem = {
  item_id: number
  title: string
  days: HabitDay[]
  total: HabitTotal
}

export type HabitDefinitionWrite = RecurrenceRuleWrite & {
  title: string
  linked_template_id: number | null
  creation_id?: string
}

export type HabitDefinition = HabitDefinitionWrite & {
  id: number
  linked_task_title: string | null
}

export function sameSchedule(a: RecurrenceRuleWrite, b: RecurrenceRuleWrite) {
  return a.mode === b.mode && a.frequency === b.frequency && a.interval === b.interval
    && (a.quota_count ?? null) === (b.quota_count ?? null) && (a.month_day ?? null) === (b.month_day ?? null)
    && [...(a.weekdays ?? [])].sort().join() === [...(b.weekdays ?? [])].sort().join()
    && a.start_date === b.start_date && (a.end_date ?? null) === (b.end_date ?? null)
    && (a.cycle_limit ?? null) === (b.cycle_limit ?? null)
}

export const mismatchPrompt = 'These schedules differ. Keep both schedules and link them? A habit check only completes a task when one is due.'

export type Habit = {
  habit_id?: number | null
  linked_template_id?: number | null
  linked_task_title?: string | null
  template_id: number
  title: string
  mode: RecurrenceMode
  status: RecurrenceStatus
  frequency: RecurrenceFrequency
  interval: number
  weekdays: number[]
  month_day: number | null
  quota_count: number | null
  days: HabitDay[]
  total: HabitTotal
  tracked: boolean
  items: HabitItem[]
}

export type HabitsWeek = {
  undo_token?: string | null
  today: string
  week_start: string
  earliest_week_start: string
  habits: Habit[]
}

export type HabitTarget = {
  templateId: number
  itemId?: number
  date: string
}

const definitions = '/habits/definitions'

export const habitsApi = {
  definitions: () => fetchJson<HabitDefinition[]>(definitions),
  definition: (id: number) => fetchJson<HabitDefinition>(`${definitions}/${id}`),
  save: (body: HabitDefinitionWrite, id?: number) =>
    fetchJson<HabitDefinition>(id ? `${definitions}/${id}` : definitions, {
      method: id ? 'PATCH' : 'POST', body: JSON.stringify(body),
    }),
  archive: (id: number) => fetchJson<void>(`${definitions}/${id}`, { method: 'DELETE' }),
  undo: (id: number, token: string) =>
    fetchJson<HabitsWeek>(`/habits/${id}/undo/${encodeURIComponent(token)}`, { method: 'POST' }),
  week: (date?: string) => fetchJson<HabitsWeek>(date ? `/habits?week=${encodeURIComponent(date)}` : '/habits'),
  record: ({ templateId, itemId, date }: HabitTarget, done: boolean) => {
    const item = itemId === undefined ? '' : `/items/${itemId}`
    return fetchJson<HabitsWeek>(`/habits/${templateId}${item}/days/${encodeURIComponent(date)}`, {
      method: done ? 'POST' : 'DELETE',
    })
  },
}
