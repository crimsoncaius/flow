import { useEffect, useRef, useState } from 'react'
import type { CalendarTracker, CalendarTrackerKind } from '../../lib/api'
import { TRACKER_KINDS, TRACKER_LABELS, type Layer, type Selections } from './calendarModel'

type Props = {
  initialKind: CalendarTrackerKind
  trackers: CalendarTracker[]
  selections: Selections
  visible: Record<Layer, boolean>
  onShow: (kind: CalendarTrackerKind) => void
  onChange: (kind: CalendarTrackerKind, ids: string[], enabled: boolean) => void
  onDone: () => void
}

export function CalendarPicker({ initialKind, trackers, selections, visible, onShow, onChange, onDone }: Props) {
  const dialog = useRef<HTMLDialogElement>(null)
  const results = useRef<HTMLDivElement>(null)
  const [kind, setKind] = useState(initialKind)
  const [query, setQuery] = useState('')
  useEffect(() => {
    const element = dialog.current!
    const trigger = document.activeElement
    element.showModal()
    return () => {
      element.close()
      if (trigger instanceof HTMLElement) trigger.focus()
    }
  }, [])
  const category = trackers.filter(tracker => tracker.kind === kind)
  const selected = selections[kind] ?? []
  const count = (option: CalendarTrackerKind) => trackers.filter(item => item.kind === option && selections[option]?.includes(item.id)).length
  const search = query.trim().toLowerCase()
  const matches = category.filter(tracker => tracker.name.toLowerCase().includes(search))
  const matchIds = matches.map(item => item.id)

  return <dialog className="calendar-picker" ref={dialog} aria-labelledby="calendar-picker-title" onCancel={onDone}>
    <div className="cal-row cal-picker-header">
      <h2 id="calendar-picker-title">Show on Calendar</h2>
      <button className="cal-link" onClick={onDone}>Done</button>
    </div>
    <div className="cal-segments" role="group" aria-label="Choose a category">
      {TRACKER_KINDS.map(option => <button key={option} aria-pressed={kind === option} onClick={() => {
        setKind(option)
        setQuery('')
        if (results.current) results.current.scrollTop = 0
      }}>{TRACKER_LABELS[option]} <span>{count(option)}</span></button>)}
    </div>
    {!visible[kind] && <div className="cal-row cal-picker-notice">{TRACKER_LABELS[kind]} hidden on Calendar
      <button className="cal-link" onClick={() => onShow(kind)}>Show</button>
    </div>}
    <input type="search" aria-label={`Search ${TRACKER_LABELS[kind]}`}
      placeholder={`Search ${TRACKER_LABELS[kind].toLowerCase()}`}
      value={query} onChange={event => {
        setQuery(event.target.value)
        if (results.current) results.current.scrollTop = 0
      }} />
    <div className="cal-row cal-picker-meta">
      <span role="status">{count(kind)} of {category.length} selected</span>
      {matches.length > 0 && <div>
        <button className="cal-link" disabled={matchIds.every(id => selected.includes(id))}
          onClick={() => onChange(kind, matchIds, true)}>{search ? 'Select matches' : 'Select all'}</button>
        <button className="cal-link" disabled={matchIds.every(id => !selected.includes(id))}
          onClick={() => onChange(kind, matchIds, false)}>{search ? 'Clear matches' : 'Clear'}</button>
      </div>}
    </div>
    <div className="cal-picker-results" ref={results}>
      {matches.length === 0 && <p>{search ? 'No matches. Try a different name.' : `No ${TRACKER_LABELS[kind].toLowerCase()}`}</p>}
      {matches.map(item => {
        const checked = selected.includes(item.id)
        return <button className="cal-row cal-result" key={item.id} role="switch" aria-label={item.name}
          aria-checked={checked} onClick={() => onChange(kind, [item.id], !checked)}>
          <span>{item.name}<small>{item.cadence}</small></span><span className="cal-switch" aria-hidden="true" />
        </button>
      })}
    </div>
    <p className="cal-picker-note">These choices apply to Month and Week. Tracking continues for hidden items.</p>
  </dialog>
}
