import { useState, type ReactNode } from 'react'
import { Link } from 'react-router-dom'
import type { CalendarBlock, CalendarDay, CalendarTracker, CalendarTrackerDay, CalendarTrackerKind, CalendarView } from '../../lib/api'
import { formatBlockDuration } from '../../lib/duration'
import { formatMinuteLabel24, MINUTES_PER_DAY } from '../../lib/time'
import { linkedWorkout, useWorkouts, workoutHref } from '../workouts/useWorkouts'
import { dayLabel, goalTone, HOURS, LAYER_LABELS, totalMinutes, trackerMetric, type Lane } from './calendarModel'

const minutePercent = (minutes: number) => `${Math.max(0, Math.min(100, minutes / MINUTES_PER_DAY * 100))}%`

export function TimelineBlocks({ blocks, lane, focus, vertical, single }: {
  blocks: CalendarBlock[]; lane: Lane; focus?: CalendarTracker; vertical?: boolean; single?: boolean
}) {
  return blocks.map((block, index) => {
    const start = minutePercent(block.start_minute)
    const size = minutePercent(block.end_minute - block.start_minute)
    const faded = focus?.kind === 'goal' && (lane !== 'actual' || !block.goal_ids.includes(focus.id))
    return <i key={`${block.id}/${index}`} data-layer={lane} data-single={single} data-faded={faded}
      title={`${block.name} · ${formatMinuteLabel24(block.start_minute)}`}
      style={vertical ? { top: start, height: size } : { left: start, width: size }} />
  })
}

export function TrackerGroup({ kind, members, picked, focus, date, days, view, today, onFocus, onChoose, onSelectDate }: {
  kind: CalendarTrackerKind; members: CalendarTracker[]; picked: CalendarTracker[]; focus?: string
  date: string; days: CalendarDay[]; view: CalendarView; today: string
  onFocus: (id: string) => void; onChoose: () => void; onSelectDate: (date: string, id: string) => void
}) {
  const [folded, fold] = useState(false)
  const [expanded, expand] = useState(false)
  const label = LAYER_LABELS[kind]
  const first = picked.slice(0, 3)
  const active = picked.find(item => item.id === focus)
  const rows = expanded ? picked : active && !first.includes(active) ? [...first.slice(0, 2), active] : first

  return <section className="cal-group" aria-label={label}>
    <div className="cal-row cal-group-heading">
      <button aria-expanded={!folded} onClick={() => fold(!folded)}>
        <span className="cal-fold" aria-hidden="true">›</span>{label}<small>{picked.length} of {members.length}</small>
      </button>
      <button className="cal-link" aria-label={`Choose ${label}`} aria-haspopup="dialog" onClick={onChoose}>Choose <span aria-hidden="true">›</span></button>
    </div>
    {!folded && <>
      {rows.length === 0 && <p className="cal-muted">None selected</p>}
      {rows.map(item => {
        const isFocused = focus === item.id
        const day = item.days[date]
        const hint = view === 'week' ? day?.summary : day && day.state !== 'upcoming'
          ? kind === 'goal' ? formatBlockDuration(day.minutes) : trackerMetric(item, day) : undefined
        return <div key={item.id} className="cal-tracker" data-focused={isFocused}>
          <button className="cal-row cal-tracker-name" aria-label={[item.name, hint].filter(Boolean).join(', ')} aria-pressed={isFocused} onClick={() => onFocus(item.id)}>
            <span>{item.name}</span>
            <small>{hint}{view === 'month' && <span aria-hidden="true"> ›</span>}</small>
          </button>
          {view === 'week' && <div className="cal-strip">
            <span />
            {days.map(cell => <button key={cell.date} className="cal-point"
              aria-label={`${dayLabel(cell.date)}, ${item.name}, ${trackerMetric(item, item.days[cell.date])}`}
              aria-current={cell.date === today ? 'date' : undefined}
              aria-pressed={date === cell.date} data-tone={kind === 'goal' ? goalTone(item.days[cell.date]) : undefined}
              onClick={() => onSelectDate(cell.date, item.id)}>
              <TrackerMark item={item.days[cell.date]} kind={kind} />
            </button>)}
          </div>}
        </div>
      })}
      {picked.length > 3 && <button className="cal-link cal-more" aria-expanded={expanded} onClick={() => expand(!expanded)}>
        {expanded ? 'Show fewer' : `Show ${picked.length - 3} more`}
      </button>}
    </>}
  </section>
}

export function CalendarPreview({ day, today, lanes, focus, children }: {
  day: CalendarDay; today: string; lanes: Lane[]; focus?: CalendarTracker; children?: ReactNode
}) {
  const { snapshot } = useWorkouts()
  const workouts = [...new Set(day.actual.flatMap(block => linkedWorkout(snapshot, block.id) ?? []))]
  const upcoming = day.date > today
  const focusedDay = focus?.days[day.date]
  const goal = focus?.kind === 'goal' ? focus : undefined
  const credited = goal ? day.actual.filter(block => block.goal_ids.includes(goal.id)) : []
  const detailsLane = lanes.includes('actual') && !upcoming && (day.actual.length > 0 || !lanes.includes('planned'))
    ? 'actual' : lanes.includes('planned') ? 'planned' : undefined
  return <aside className="cal-preview" aria-label="Day preview">
    <div className="cal-row">
      <h2>{dayLabel(day.date)}</h2>
      <small>{upcoming ? 'Upcoming' : day.date === today ? 'Today' : ''}</small>
    </div>
    {lanes.length > 0 && <>
      <div className="cal-stats">
        {lanes.map(lane => <div data-layer={lane} key={lane}>
          <small>{LAYER_LABELS[lane]}</small>
          {day[lane].length ? formatBlockDuration(totalMinutes(day[lane])) : '—'}
        </div>)}
      </div>
      {lanes.map(lane => <div className="cal-track" key={lane} aria-hidden="true">
        <TimelineBlocks blocks={day[lane]} lane={lane} focus={lanes.includes('actual') ? focus : undefined} />
      </div>)}
      <div className="cal-axis" aria-hidden="true">{HOURS.map(hour => <small key={hour}>{hour}</small>)}</div>
    </>}
    {children}
    {focus && focusedDay && <div className="cal-items">
      <small>{focus.name} · {trackerMetric(focus, focusedDay)}</small>
      {goal && lanes.includes('actual') && credited.length > 0 && <BlockList blocks={credited} />}
    </div>}
    {!focus && detailsLane && <details className="cal-items">
      <summary>{LAYER_LABELS[detailsLane]} blocks · {day[detailsLane].length}</summary>
      <BlockList blocks={day[detailsLane]} />
    </details>}
    {day.completed.length > 0 && <div className="cal-items">
      <small>Completed tasks</small>
      <ul>{day.completed.map((name, index) => <li key={index}><span className="cal-check" aria-hidden="true">✓</span> {name}</li>)}</ul>
    </div>}
    {lanes.includes('actual') && workouts.length > 0 && <div className="cal-items">
      {workouts.map(workout => <Link key={workout.id} className="cal-link" to={workoutHref(workout.id)}
        aria-label={`Open workout ${workout.name} on ${day.date}`}>{workout.name}</Link>)}
    </div>}
    <Link className="cal-open" to={`/day/${day.date}`}>Open Day <span aria-hidden="true">→</span></Link>
  </aside>
}

function BlockList({ blocks }: { blocks: CalendarBlock[] }) {
  return blocks.length ? <ul>{blocks.map((block, index) => <li key={`${block.id}/${index}`}>
    <small>{formatMinuteLabel24(block.start_minute)}</small>{block.name}
  </li>)}</ul> : <p className="cal-muted">No blocks</p>
}
export function TrackerMark({ item, kind }: { item?: CalendarTrackerDay; kind: CalendarTrackerKind }) {
  if (kind === 'goal') return <span className="cal-hours" aria-hidden="true">
    {item && item.state !== 'upcoming' ? item.minutes > 0 ? formatBlockDuration(item.minutes) : '–' : ''}
  </span>
  return <span aria-hidden="true" className="cal-habit-mark">
    <span className="cal-symbol" data-state={item?.state}>
      {item?.state === 'met' ? (item.count > 1 ? item.count : '✓') : item?.state === 'excused' ? '–' : ''}
    </span>
    {item && item.count > 0 && item.state !== 'met' && item.count}
  </span>
}
