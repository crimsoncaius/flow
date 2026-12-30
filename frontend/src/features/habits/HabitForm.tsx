import { useEffect, useState } from 'react'
import { api, type RecurrenceFrequency, type RecurringTemplate } from '../../lib/api'
import { errorMessage } from '../../lib/errors'
import { habitsApi, mismatchPrompt, sameSchedule, type HabitDefinition, type HabitDefinitionWrite } from './habitsApi'

const field = 'min-h-11 min-w-0 rounded-xl bg-surface-container-low px-2.5 text-on-surface dark:bg-dark-surface-container dark:text-dark-on-surface'
const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']

export function HabitForm({ today, habit, onSaved, onBusy }: {
  today: string
  habit: HabitDefinition | null
  onSaved: () => void
  onBusy: (busy: boolean) => void
}) {
  const [creationId] = useState(() => crypto.randomUUID())
  const [title, setTitle] = useState(habit?.title ?? '')
  const [mode, setMode] = useState(habit?.mode ?? 'scheduled')
  const [frequency, setFrequency] = useState(habit?.frequency ?? 'daily')
  const [interval, setInterval] = useState(habit?.interval ?? 1)
  const [count, setCount] = useState(habit?.quota_count ?? 3)
  const [start, setStart] = useState(habit?.start_date ?? today)
  const [weekdays, setWeekdays] = useState(habit?.weekdays?.length ? habit.weekdays : [(new Date(today).getUTCDay() + 6) % 7])
  const [monthDay, setMonthDay] = useState(habit?.month_day ?? Number(today.slice(-2)))
  const [ending, setEnding] = useState(habit?.end_date ? 'date' : habit?.cycle_limit ? 'cycles' : 'never')
  const [end, setEnd] = useState(habit?.end_date ?? '')
  const [limit, setLimit] = useState(habit?.cycle_limit ?? 10)
  const [linked, setLinked] = useState(habit?.linked_template_id ?? null)
  const [templates, setTemplates] = useState<RecurringTemplate[]>([])
  const [linkError, setLinkError] = useState(false)
  const [error, setError] = useState('')
  const [saving, setSaving] = useState(false)
  const quota = mode === 'quota'

  useEffect(() => {
    let active = true
    void api.listRecurringTemplates().then(rows => {
      if (active) setTemplates(rows.filter(row => row.id === habit?.linked_template_id || (!row.habit_id && !row.track_as_habit)))
    }).catch(() => { if (active) setLinkError(true) })
    return () => { active = false }
  }, [habit])

  async function save(archive = false) {
    if (saving) return
    const body: HabitDefinitionWrite = {
      title: title.trim(), mode, frequency, start_date: start, interval: quota ? 1 : interval,
      quota_count: quota ? count : null, weekdays: !quota && frequency === 'weekly' ? weekdays : [],
      month_day: !quota && frequency === 'monthly' ? monthDay : null,
      end_date: ending === 'date' ? end : null, cycle_limit: ending === 'cycles' ? limit : null,
      linked_template_id: linked, ...(!habit && { creation_id: creationId }),
    }
    if (archive) {
      if (!window.confirm('Archive this habit? Its history and any linked task will be kept.')) return
    } else {
      const task = templates.find(row => row.id === linked)
      if (task && !sameSchedule(task, body) && (!habit || linked !== habit.linked_template_id || !sameSchedule(habit, body))
        && !window.confirm(mismatchPrompt)) return
    }
    setSaving(true)
    onBusy(true)
    try {
      if (archive && habit) await habitsApi.archive(habit.id)
      else await habitsApi.save(body, habit?.id)
      onSaved()
    } catch (cause) {
      setError(errorMessage(cause, 'Could not save this habit. Try again.'))
    } finally {
      setSaving(false)
      onBusy(false)
    }
  }

  return <form onSubmit={event => { event.preventDefault(); void save() }}>
    <fieldset disabled={saving} className="mt-5 space-y-4">
      <label className="flex items-center gap-2">I want to
        <input required maxLength={500} className={`${field} flex-1`} aria-label="Habit name" placeholder="Read" value={title} onChange={e => setTitle(e.target.value)} />
      </label>
      <div className="flex flex-wrap items-center gap-2">
        <select className={field} aria-label="Repeat" value={mode} onChange={e => {
          const times = e.target.value === 'quota'
          setMode(times ? 'quota' : 'scheduled')
          if (times && frequency === 'daily') setFrequency('weekly')
        }}>
          <option value="scheduled">Every</option><option value="quota">Times per period</option>
        </select>
        {quota ? <>
          <input className={`${field} w-20`} type="number" min={1} max={100} required aria-label="Target" value={count || ''} onChange={e => setCount(Number(e.target.value))} />
          {count === 1 ? 'time' : 'times'} every
        </> : <input className={`${field} w-20`} type="number" min={1} max={365} required aria-label="Interval" value={interval || ''} onChange={e => setInterval(Number(e.target.value))} />}
        <select className={field} aria-label="Period" value={frequency} onChange={e => setFrequency(e.target.value as RecurrenceFrequency)}>
          {Object.entries({ daily: 'day', weekly: 'week', monthly: 'month' }).map(([value, name]) =>
            <option value={value} key={value}>{name}{!quota && interval > 1 ? 's' : ''}</option>)}
        </select>
      </div>
      {!quota && frequency === 'weekly' && <div className="flex flex-wrap gap-1">
        {days.map((name, index) => <button type="button" key={name} aria-pressed={weekdays.includes(index)}
          className={`${field} flex-1 px-1 text-sm aria-pressed:bg-accent aria-pressed:text-on-accent dark:aria-pressed:bg-accent-dark dark:aria-pressed:text-on-accent-dark`}
          onClick={() => setWeekdays(prev => prev.includes(index) ? prev.filter(d => d !== index) : [...prev, index].sort())}>{name}</button>)}
      </div>}
      {!quota && frequency === 'monthly' && <label>on day <input className={`${field} w-20`} required type="number" min={1} max={31} value={monthDay || ''} onChange={e => setMonthDay(Number(e.target.value))} /></label>}
      <label className="flex items-center gap-2">starting <input className={field} type="date" required value={start} onChange={e => setStart(e.target.value)} /></label>
      <details open={ending !== 'never'}>
        <summary className="cursor-pointer text-sm">End date or limit</summary>
        <div className="mt-2 flex gap-2">
          <select className={field} aria-label="Ends" value={ending} onChange={e => setEnding(e.target.value)}>
            <option value="never">Never</option><option value="date">On date</option><option value="cycles">After cycles</option>
          </select>
          {ending === 'date' && <input className={field} aria-label="End date" type="date" required min={start} value={end} onChange={e => setEnd(e.target.value)} />}
          {ending === 'cycles' && <input className={field} aria-label="Cycles" required type="number" min={1} max={10000} value={limit || ''} onChange={e => setLimit(Number(e.target.value))} />}
        </div>
      </details>
      <label className="flex items-center gap-2">Link a task
        <select className={`${field} flex-1`} value={linked ?? ''} onChange={e => setLinked(Number(e.target.value) || null)}>
          <option value="">None</option>
          {habit?.linked_template_id && !templates.some(t => t.id === habit.linked_template_id) && <option value={habit.linked_template_id}>{habit.linked_task_title}</option>}
          {templates.map(t => <option key={t.id} value={t.id}>{t.title} · {t.cadence}</option>)}
        </select>
      </label>
      {linkError && <p role="status" className="text-sm">Could not load available tasks. You can still save your habit.</p>}
      {linked && <p className="text-sm">A check also completes one due task. Linking keeps both schedules and past checkoffs.</p>}
      {error && <p role="alert" className="text-sm text-error dark:text-error-container">{error}</p>}
      <div className="flex justify-between gap-2">
        {habit && <button type="button" className="px-3 text-sm" onClick={() => void save(true)}>Archive</button>}
        <button type="submit" disabled={!title.trim() || (!quota && frequency === 'weekly' && !weekdays.length)}
          className="ml-auto min-h-11 rounded-xl bg-accent px-4 text-sm font-medium text-on-accent disabled:opacity-40 dark:bg-accent-dark dark:text-on-accent-dark">{habit ? 'Save changes' : 'Create habit'}</button>
      </div>
    </fieldset>
  </form>
}
