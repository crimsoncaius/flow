import { useEffect, useState, type CSSProperties, type ReactNode } from 'react'
import { api, type CalendarDay, type CalendarPeriod, type CalendarTrackerKind, type CalendarView } from '../../lib/api'
import { formatBlockDuration } from '../../lib/duration'
import { errorMessage } from '../../lib/errors'
import { addDaysIso, monthYearLabelForIso } from '../../lib/time'
import { ChronicleHighlight, type Highlight } from './ChronicleHighlight'
import { CalendarPicker } from './CalendarPicker'
import { CalendarPreview, TrackerGroup, TimelineBlocks, TrackerMark } from './CalendarDetails'
import {
  dayDate, dayLabel, defaultSelections, goalTone, HOURS, LANES, LAYER_LABELS, LAYERS, readSelections,
  saveSelections, shiftDate, shortDate, totalMinutes, TRACKER_KINDS, trackerMetric, WEEKDAYS,
  type Layer, type Selections,
} from './calendarModel'
import { trendDuration } from './trends'

type Request = { view: CalendarView; date?: string }
type Load = { request: Request; period: CalendarPeriod } | { request: Request; error: string }

type Props = {
  active: boolean
  initialDate?: string
  highlight?: Highlight
  onBackToTrends: () => void
  onClearHighlight: () => void
}

export function Calendar({ active, initialDate, highlight, onBackToTrends, onClearHighlight }: Props) {
  const [request, setRequest] = useState<Request>({ view: 'month', date: initialDate })
  const [load, setLoad] = useState<Load>()
  const [chosenDate, setChosenDate] = useState<string>()
  const [visible, setVisible] = useState<Record<Layer, boolean>>({ planned: true, actual: true, habit: true, goal: true })
  const [selections, setSelections] = useState<Selections>(readSelections)
  const [focusId, setFocusId] = useState<string>()
  const [picker, setPicker] = useState<CalendarTrackerKind>()
  const { view } = request
  const current = load?.request === request ? load : undefined
  const period = current && 'period' in current ? current.period : undefined
  const today = load && 'period' in load ? load.period.today : undefined
  const date = chosenDate ?? request.date ?? today
  const selectedDay = period?.days.find(day => day.date === date) ?? period?.days[0]
  const selected = selectedDay?.date
  const trackers = period?.trackers ?? []
  const available = trackers.filter(item => visible[item.kind] && selections[item.kind]?.includes(item.id))
  const lanes = LANES.filter(lane => visible[lane])
  const explicitFocus = available.find(item => item.id === focusId)
  const focus = explicitFocus ?? (view === 'month' && lanes.length === 0 ? available[0] : undefined)
  const focusedDay = selected && focus ? focus.days[selected] : undefined

  useEffect(() => {
    if (!active || current) return
    const controller = new AbortController()
    async function read() {
      // React Strict Mode replays effects before the first microtask.
      await Promise.resolve()
      if (controller.signal.aborted) return
      try {
        const value = await api.calendar(request.view, request.date, controller.signal)
        if (controller.signal.aborted) return
        setLoad({ request, period: value })
        setSelections(previous => defaultSelections(previous, value.trackers))
      } catch (cause) {
        if (!controller.signal.aborted) setLoad({ request, error: errorMessage(cause, 'Unable to load Calendar') })
      }
    }
    void read()
    return () => controller.abort()
  }, [active, request, current])

  useEffect(() => { saveSelections(selections) }, [selections])

  function navigate(nextView: CalendarView, nextDate?: string) {
    setChosenDate(undefined)
    setRequest({ view: nextView, date: nextDate })
  }

  function toggleLayer(layer: Layer) {
    const next = !visible[layer]
    setVisible({ ...visible, [layer]: next })
    if (!next && explicitFocus?.kind === layer) setFocusId(undefined)
  }

  function changeSelection(kind: CalendarTrackerKind, ids: string[], enabled: boolean) {
    const previous = selections[kind] ?? []
    const next = enabled ? [...new Set([...ids, ...previous])] : previous.filter(id => !ids.includes(id))
    setSelections({ ...selections, [kind]: next })
    if (!enabled && focusId && ids.includes(focusId)) setFocusId(undefined)
  }

  function chooseDay(day: string, item?: string) {
    setChosenDate(day)
    if (item) setFocusId(item)
  }

  const groups = selected && TRACKER_KINDS.filter(kind => visible[kind]).map(kind => {
    const members = trackers.filter(item => item.kind === kind)
    const picked = (selections[kind] ?? []).flatMap(id => members.find(item => item.id === id) ?? [])
    return <TrackerGroup key={kind} kind={kind} members={members} picked={picked} focus={focus?.id}
      date={selected} days={period?.days ?? []} view={view} today={period?.today ?? ''}
      onFocus={id => setFocusId(explicitFocus?.id === id ? undefined : id)} onChoose={() => setPicker(kind)}
      onSelectDate={chooseDay} />
  })

  const weekStart = date && addDaysIso(date, -((dayDate(date).getUTCDay() + 6) % 7))
  const title = view === 'month' && date ? monthYearLabelForIso(date, 'en-US')
    : weekStart ? `${shortDate(weekStart)} – ${shortDate(addDaysIso(weekStart, 6))}` : ''
  return <section className="calendar-feature" aria-label="Calendar">
    <header className="cal-row cal-header">
      <h1>Calendar</h1>
      <div className="cal-segments" role="group" aria-label="Calendar view">
        {(['month', 'week'] as const).map(option =>
          <button key={option} aria-pressed={view === option} onClick={() => {
            if (option !== view) navigate(option, date)
          }}>{option === 'month' ? 'Month' : 'Week'}</button>)}
      </div>
    </header>
    {highlight && <ChronicleHighlight highlight={highlight} onBack={onBackToTrends} onClear={onClearHighlight} />}
    {current && 'error' in current && <div role="alert" className="cal-error">
      <p>{current.error}</p>
      <div className="flex gap-4">
        <button className="cal-link" onClick={() => navigate(view, request.date)}>Retry</button>
        <button className="cal-link" onClick={() => navigate('month')}>This month</button>
      </div>
    </div>}
    {date && <div className="cal-row cal-period">
      <h2>{title}</h2>
      <div className="cal-controls">
        <button className="cal-today" disabled={!today} onClick={() => {
          if (!today) return
          if (period && today >= period.start && today <= period.end) chooseDay(today)
          else navigate(view, today)
        }}>Today</button>
        <button className="cal-arrow" aria-label={`Previous ${view}`} onClick={() => navigate(view, shiftDate(date, view, -1))}>‹</button>
        <button className="cal-arrow" aria-label={`Next ${view}`} onClick={() => navigate(view, shiftDate(date, view, 1))}>›</button>
      </div>
    </div>}
    {!current && <p className="cal-loading" role="status">Loading Calendar…</p>}
    {period && selectedDay && <div data-calendar-date={selectedDay.date}>
      <div className="cal-layout">
        <div>
          <div className="cal-layers" role="group" aria-label="Calendar layers">
            {LAYERS.map(layer => <button key={layer} data-layer={layer} aria-pressed={visible[layer]} onClick={() => toggleLayer(layer)}>
              <span aria-hidden="true">{visible[layer] ? '✓' : ''}</span>{LAYER_LABELS[layer]}
            </button>)}
          </div>
          {focus && <div className="cal-row cal-focus">
            <select aria-label="Highlight on calendar" value={focus.id} onChange={event => setFocusId(event.target.value)}>
              {available.map(item => <option key={item.id} value={item.id}>{item.name} · {item.cadence.toLowerCase()}</option>)}
            </select>
            {explicitFocus && <button aria-label="Clear focus" onClick={() => setFocusId(undefined)}>×</button>}
          </div>}
          {view === 'month' ? <>
            <div className="cal-month" aria-label={title}>
              {WEEKDAYS.map(day => <small aria-hidden="true" key={day}>{day}</small>)}
              {period.days.map((day, index) => {
                const item = focus?.days[day.date]
                const tone = focus?.kind === 'goal' ? goalTone(item) : item?.state === 'met' ? 1 : undefined
                const contribution = highlight?.days[day.date]
                return <DateButton key={day.date} day={day} today={period.today}
                  active={day.date === selected} className="cal-cell" tone={tone} onClick={() => chooseDay(day.date)}
                  label={focus ? `${focus.name}, ${trackerMetric(focus, item)}` : laneSummary(day, lanes)}
                  contribution={contribution !== undefined ? `${highlight?.name}, ${trendDuration(contribution)}` : undefined}
                  style={index === 0 ? { gridColumnStart: (dayDate(day.date).getUTCDay() + 6) % 7 + 1 } : undefined}>
                  <DateNumber date={day.date} today={period.today} />
                  {focus && <TrackerMark item={item} kind={focus.kind} />}
                  {lanes.map(lane => {
                    const total = totalMinutes(day[lane])
                    return <span key={lane} className="cal-bar" data-layer={lane} aria-hidden="true" data-empty={!total}>
                      <i style={{ width: `${Math.min(100, total / 720 * 100)}%` }} />
                    </span>
                  })}
                  {contribution !== undefined && <span className="cal-contribution" aria-hidden="true">{trendDuration(contribution)}</span>}
                </DateButton>
              })}
            </div>
            {focus ? <TrackerLegend kind={focus.kind} /> : lanes.length > 0 && <p className="cal-legend">Full bar = 12h</p>}
            {focus && focusedDay && <div className="cal-summary">
              <div className="cal-row"><span>{focus.name}</span><strong>{focusedDay.summary}</strong></div>
              {focusedDay.progress !== null && <progress aria-label={`${focus.name} progress`} max={1} value={focusedDay.progress} />}
            </div>}
          </> : <>
            <div className="cal-week" aria-label={title}>
              <div className="cal-times" aria-hidden="true">{lanes.length > 0 && HOURS.map(hour => <small key={hour}>{hour}</small>)}</div>
              {period.days.map((day, index) => {
                const contribution = highlight?.days[day.date]
                return <DateButton key={day.date} day={day} today={period.today} active={day.date === selected}
                  className="cal-column" onClick={() => chooseDay(day.date)} label={laneSummary(day, lanes)}
                  contribution={contribution !== undefined ? `${highlight?.name}, ${trendDuration(contribution)}` : undefined}>
                  <small aria-hidden="true">{WEEKDAYS[index]}</small><DateNumber date={day.date} today={period.today} />
                  {lanes.length > 0 && <span className="cal-week-track" aria-hidden="true">
                    {lanes.map(lane => <TimelineBlocks key={lane} blocks={day[lane]} lane={lane} focus={visible.actual ? focus : undefined}
                      vertical single={lanes.length === 1} />)}
                  </span>}
                  {contribution !== undefined && <span className="cal-contribution" aria-hidden="true">{trendDuration(contribution)}</span>}
                </DateButton>
              })}
            </div>
            {groups}
          </>}
        </div>
        <CalendarPreview day={selectedDay} today={period.today} lanes={lanes} focus={focus}>
          {view === 'month' && groups && <div className="cal-tracker-groups">{groups}</div>}
        </CalendarPreview>
      </div>
    </div>}
    {picker && <CalendarPicker initialKind={picker} selections={selections} trackers={trackers}
      visible={visible} onShow={toggleLayer} onChange={changeSelection} onDone={() => setPicker(undefined)} />}
  </section>
}

function laneSummary(day: CalendarDay, lanes: ('planned' | 'actual')[]) {
  return lanes.map(lane => `${LAYER_LABELS[lane].toLowerCase()} ${formatBlockDuration(totalMinutes(day[lane]))}`).join(', ')
}

function DateNumber({ date, today }: { date: string; today: string }) {
  return <time dateTime={date} className="cal-number" data-today={date === today} aria-hidden="true">{Number(date.slice(-2))}</time>
}

function DateButton({ day, today, active, className, tone, onClick, label, contribution, style, children }: {
  day: CalendarDay; today: string; active: boolean; className: string; tone?: number
  onClick: () => void; label: string; contribution?: string
  style?: CSSProperties; children: ReactNode
}) {
  return <button className={className} aria-label={[dayLabel(day.date), label, contribution].filter(Boolean).join(', ')}
    aria-current={day.date === today ? 'date' : undefined} aria-pressed={active}
    data-tone={tone} data-contribution={Boolean(contribution)} onClick={onClick} style={style}>
    {children}
  </button>
}

function TrackerLegend({ kind }: { kind: CalendarTrackerKind }) {
  return kind === 'goal' ? <div className="cal-row cal-legend">
    <span>Recorded hours</span><span>Less <span className="cal-scale" aria-hidden="true">{[1, 2, 3, 4].map(tone => <i key={tone} data-tone={tone} />)}</span> More</span>
  </div> : <div className="cal-legend cal-habit-legend">
    <span><i className="cal-symbol" data-state="met" aria-hidden="true">✓</i> Completed</span>
    <span><i className="cal-symbol" data-state="missed" aria-hidden="true" /> Missed</span>
    <span><i className="cal-symbol" data-state="open" aria-hidden="true" /> Open</span>
  </div>
}
