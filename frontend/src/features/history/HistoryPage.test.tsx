import { render, screen, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { MemoryRouter } from 'react-router-dom'
import { beforeEach, afterEach, expect, it, vi } from 'vitest'
import type { CalendarPeriod, CalendarTracker, CalendarTrackerDay } from '../../lib/api'
import { addDaysIso, addMonthsIso, firstOfMonthIso } from '../../lib/time'
import { captureAssistantScreen } from '../assistant/assistantScreen'
import { HistoryPage } from './HistoryPage'
import { WorkoutProvider } from '../workouts/WorkoutProvider'
import type { Snapshot } from '../workouts/workoutModel'

const today = '1980-02-27'
const data = { state: 'met', count: 1, minutes: 0, summary: '3 / 4 sessions · Feb 25 – Mar 2', progress: .75 } satisfies CalendarTrackerDay
const trackers: CalendarTracker[] = [
  ...['Read', 'Run', 'Morning walk', 'Evening walk', 'Stretch'].map((name, index): CalendarTracker => ({
    id: `habit:${index}`, kind: 'habit', name, cadence: 'Daily', days: { [today]: index === 1 ? { ...data, count: 2 } : data },
  })),
  {
    id: 'goal:9', kind: 'goal', name: 'Focus', cadence: '4h per week',
    days: { [today]: { state: 'recorded', count: 0, minutes: 90, summary: '2h / 4h · Feb 25 – Mar 2', progress: .5 } },
  },
]

const block = { id: 1, name: 'Outline session', start_minute: 60, end_minute: 150, minutes: 90, goal_ids: ['goal:9'] }
const record = { date: today, planned: [{ ...block, id: 2, name: 'Tomorrow notes', goal_ids: [] }],
  actual: [block, { ...block, id: 3, start_minute: 1320, end_minute: 1380, minutes: 60, name: 'Evening reading', goal_ids: [] }],
  completed: ['Team review'] }

const json = (data: unknown) => new Response(JSON.stringify(data), { headers: { 'Content-Type': 'application/json' } })
let requests: URLSearchParams[]
let calendarUnavailable: boolean
let withTrendData: boolean
let workoutSnapshot: Snapshot | undefined

beforeEach(() => {
  localStorage.clear()
  requests = []
  calendarUnavailable = false
  withTrendData = false
  workoutSnapshot = undefined
  vi.stubGlobal('fetch', vi.fn(async (input: string) => {
    const { pathname, searchParams } = new URL(input, 'http://localhost')
    if (pathname.endsWith('/health')) return json({ status: 'ok', today, timezone: 'Pacific/Kiritimati' })
    if (pathname.endsWith('/activity/workouts') && workoutSnapshot) return json(workoutSnapshot)
    if (pathname.endsWith('/trends')) {
      const days = { [today]: 5400 }
      const types = withTrendData
        ? [{ path: 'Focus', name: 'Focus', duration_seconds: 5400, direct_seconds: 5400, days, direct_days: days, children: [] }]
        : []
      return json({ start: '1980-02-25', end: '1980-03-02', today, timezone: 'UTC', captured_at: `${today}T00:00:00Z`, duration_seconds: withTrendData ? 5400 : 0, types })
    }
    if (pathname.endsWith('/days/calendar')) {
      requests.push(searchParams)
      if (calendarUnavailable) return new Response('', { status: 503 })
      const date = searchParams.get('date') ?? today
      const week = searchParams.get('view') === 'week'
      const start = week ? addDaysIso(date, -((new Date(`${date}T00:00:00Z`).getUTCDay() + 6) % 7)) : firstOfMonthIso(date)
      const end = week ? addDaysIso(start, 6) : addDaysIso(addMonthsIso(start, 1), -1)
      const days: CalendarPeriod['days'] = []
      for (let day = start; day <= end; day = addDaysIso(day, 1)) {
        if (day === '1980-02-26') {
          const actual = Array.from({ length: 4 }, (_, i) => ({
            ...block, id: 10 + i, minutes: .75, start_minute: i, end_minute: i + .75,
          }))
          days.push({ date: day, planned: [], actual, completed: [] })
        } else days.push(day === today ? record : { date: day, planned: [], actual: [], completed: [] })
      }
      return json({ today, start, end, days, trackers } satisfies CalendarPeriod)
    }
    throw new Error(`Unexpected request: GET ${input}`)
  }))
})
afterEach(() => vi.unstubAllGlobals())

function renderHistory(path = '/history') {
  return render(<MemoryRouter initialEntries={[path]}><HistoryPage /></MemoryRouter>)
}

it('selects reporting dates in place, previews completions and opens the corresponding Day', async () => {
  const user = userEvent.setup()
  renderHistory()
  await screen.findByRole('heading', { name: 'February 1980' })
  const preview = screen.getByRole('complementary', { name: 'Day preview' })
  const day = screen.getByRole('button', { name: /Wed, Feb 27, planned 1h 30m, actual 2h 30m/ })
  expect(day).toHaveAttribute('aria-current', 'date')
  expect(day).toHaveAttribute('aria-pressed', 'true')
  expect(within(preview).getByText('Team review')).toBeVisible()
  await user.click(within(preview).getByText('Actual blocks · 2'))
  expect(within(preview).getByText('Outline session')).toBeVisible()
  expect(within(preview).getByText('Evening reading')).toBeVisible()
  await user.click(screen.getByRole('button', { name: /Thu, Feb 28, planned/ }))
  expect(within(preview).getByRole('link', { name: 'Open Day' })).toHaveAttribute('href', '/day/1980-02-28')
  expect(captureAssistantScreen({ pathname: '/history', search: '' })).toEqual({ page: 'chronicle', date: '1980-02-28' })
  expect(requests.map(query => query.toString())).toEqual(['view=month'])
})

it('adds short recordings before formatting and only announces loaded dates', async () => {
  renderHistory()
  const day = await screen.findByRole('button', { name: 'Tue, Feb 26, planned 0m, actual 3m' })
  expect(screen.queryByRole('button', { name: /Sat, Mar 1/ })).not.toBeInTheDocument()
  await userEvent.setup().click(day)
  expect(within(screen.getByRole('complementary', { name: 'Day preview' })).getByText('3m')).toBeVisible()
})

it('opens an Assistant-linked date, pages into the future and returns to Today', async () => {
  const user = userEvent.setup()
  renderHistory('/history?date=1980-01-17')
  await screen.findByRole('heading', { name: 'January 1980' })
  expect(await screen.findByRole('link', { name: 'Open Day' })).toHaveAttribute('href', '/day/1980-01-17')
  await user.click(screen.getByRole('button', { name: 'Next month' }))
  await screen.findByRole('heading', { name: 'February 1980' })
  await user.click(screen.getByRole('button', { name: 'Next month' }))
  await screen.findByRole('heading', { name: 'March 1980' })
  expect(await screen.findByText('Upcoming')).toBeVisible()
  await user.click(screen.getByRole('button', { name: 'Today' }))
  expect(await screen.findByRole('link', { name: 'Open Day' })).toHaveAttribute('href', `/day/${today}`)
})

it('preserves layer settings and date selection between Month and Week, and highlights credited blocks', async () => {
  const user = userEvent.setup()
  renderHistory()
  await screen.findByRole('heading', { name: 'February 1980' })
  await user.click(screen.getByRole('button', { name: 'Planned' }))
  await user.click(screen.getByRole('button', { name: /Focus, 1h 30m/ }))
  expect(screen.getByRole('progressbar', { name: 'Focus progress' })).toHaveValue(.5)
  expect(within(screen.getByRole('complementary', { name: 'Day preview' })).getByText('Outline session')).toBeVisible()
  expect(screen.queryByText('Evening reading')).not.toBeInTheDocument()
  await user.click(screen.getByRole('button', { name: 'Week' }))
  await screen.findByRole('heading', { name: 'Feb 25 – Mar 2' })
  expect(await screen.findByRole('button', { name: 'Planned' })).toHaveAttribute('aria-pressed', 'false')
  expect(screen.getByRole('button', { name: 'Wed, Feb 27, Run, Done · 2 sessions' })).toHaveTextContent('2')
  await user.click(screen.getByRole('button', { name: 'Wed, Feb 27, Read, Done' }))
  const preview = screen.getByRole('complementary', { name: 'Day preview' })
  expect(within(preview).getByText('Read · Done')).toBeVisible()
  expect(within(preview).getByRole('link', { name: 'Open Day' })).toHaveAttribute('href', `/day/${today}`)
  expect(requests.map(query => query.toString())).toEqual(['view=month', 'view=week&date=1980-02-27'])
})

it('searches, changes only matching trackers in bulk and keeps an empty choice after reloading', async () => {
  const user = userEvent.setup()
  const view = renderHistory()
  const choose = await screen.findByRole('button', { name: 'Choose Habits' })
  await user.click(choose)
  const dialog = within(screen.getByRole('dialog', { name: 'Show on Calendar' }))
  expect(dialog.getByRole('switch', { name: 'Read' })).toBeChecked()
  expect(dialog.getByRole('switch', { name: 'Morning walk' })).not.toBeChecked()
  await user.type(dialog.getByRole('searchbox'), 'walk')
  await user.click(dialog.getByRole('button', { name: 'Select matches' }))
  expect(dialog.getByRole('status')).toHaveTextContent('4 of 5 selected')
  await user.click(dialog.getByRole('button', { name: 'Done' }))
  await user.click(screen.getByRole('button', { name: 'Show 1 more' }))
  expect(screen.getByRole('button', { name: 'Show fewer' })).toHaveAttribute('aria-expanded', 'true')
  await user.click(choose)
  const reopened = within(screen.getByRole('dialog', { name: 'Show on Calendar' }))
  await user.click(reopened.getByRole('button', { name: 'Clear' }))
  await user.click(reopened.getByRole('button', { name: 'Done' }))
  view.unmount()
  renderHistory()
  await user.click(await screen.findByRole('button', { name: 'Choose Habits' }))
  expect(within(screen.getByRole('dialog')).getByRole('status')).toHaveTextContent('0 of 5 selected')
})

it('opens a workout linked to an Actual Block from its Calendar preview', async () => {
  workoutSnapshot = {
    enabled: true, revision: 1, timezone: 'UTC', current: null, types: [], habits: [], plans: [], library: {},
    settings: { task_type_ids: [], unit: 'kg', names: [], rest_seconds: 60, auto_rest: false, rest_overrides: {},
      increment: 2.5, habit_id: null, habit_minutes: 15, habit_time_only: false },
    workouts: { push: { id: 'push', name: 'Push', notes: '', partial: false, status: 'finished',
      start: `${today}T01:00:00Z`, end: `${today}T02:30:00Z`, activity: block.id, activity_name: block.name,
      task_type_id: null, intervals: [], duration_seconds: 5400, resumable: false, exercises: [] } },
  }
  render(<MemoryRouter initialEntries={['/history']}><WorkoutProvider><HistoryPage /></WorkoutProvider></MemoryRouter>)
  expect(await screen.findByRole('link', { name: `Open workout Push on ${today}` })).toHaveAttribute('href', '/workouts?workout=push')
})

it('keeps the date from an Assistant link when visiting Trends and returning to Calendar', async () => {
  const user = userEvent.setup()
  renderHistory('/history?date=1980-01-17')
  const pages = screen.getByRole('navigation', { name: 'Pages' })
  await user.click(within(pages).getByRole('link', { name: 'Trends' }))
  await screen.findByText('No recorded time in this range.')
  await user.click(within(pages).getByRole('link', { name: 'Calendar' }))
  expect(await screen.findByRole('link', { name: 'Open Day' })).toHaveAttribute('href', '/day/1980-01-17')
})

it.each(['Retry', 'This month'])('recovers a failed Calendar read via %s', async action => {
  calendarUnavailable = true
  const user = userEvent.setup()
  renderHistory()
  const error = await screen.findByRole('alert')
  calendarUnavailable = false
  expect(screen.queryByRole('link', { name: 'Open Day' })).not.toBeInTheDocument()
  await user.click(within(error).getByRole('button', { name: action }))
  expect(await screen.findByRole('heading', { name: 'February 1980' })).toBeVisible()
})

it('opens the Assistant range directly in a custom Trends report without loading Calendar', async () => {
  renderHistory('/history?view=trends&start=1980-02-20&end=1980-02-26')
  expect(await screen.findByText('No recorded time in this range.')).toBeVisible()
  expect(screen.getByRole('button', { name: 'Custom' })).toHaveAttribute('aria-pressed', 'true')
  expect(globalThis.fetch).toHaveBeenCalledWith(expect.stringContaining('/trends?period=custom&start=1980-02-20&end=1980-02-26'), expect.anything())
  expect(requests).toHaveLength(0)
})

it('opens contributing days and returns to the source report', async () => {
  withTrendData = true
  const user = userEvent.setup()
  renderHistory()
  await screen.findByRole('heading', { name: 'February 1980' })
  await user.click(screen.getByRole('link', { name: 'Trends' }))
  await user.click(await screen.findByRole('button', { name: 'Show contributing days for Focus' }))
  expect(await screen.findByRole('button', { name: /Wed, Feb 27, .*Focus, 1h 30m/ })).toBeVisible()
  expect(requests).toHaveLength(2)
  await user.click(within(screen.getByRole('navigation', { name: 'Highlight source' })).getByRole('button', { name: 'Trends' }))
  expect(await screen.findByRole('button', { name: 'Show contributing days for Focus' })).toBeVisible()
})
