import { useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import { Layout } from '../../components/Layout'
import { Calendar } from './Calendar'
import { TrendsPanel } from './TrendsPanel'
import type { Highlight } from './ChronicleHighlight'
import './calendar.css'

function validDate(value: string) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false
  const parsed = new Date(`${value}T00:00:00Z`)
  return Number.isFinite(parsed.getTime()) && parsed.toISOString().slice(0, 10) === value
}

export function HistoryPage() {
  const [params, setParams] = useSearchParams()
  const trends = params.get('view') === 'trends'
  const start = params.get('start') ?? ''
  const end = params.get('end') ?? ''
  const date = params.get('date') ?? ''
  const initialRange = trends && validDate(start) && validDate(end) && start <= end ? { start, end } : undefined
  const [drill, setDrill] = useState<{ highlight: Highlight; origin?: { start: string; end: string }; revision: number; cleared?: boolean } | null>(null)

  const trendRange = initialRange ?? drill?.origin

  return (
    <Layout mainClassName="w-full px-3 py-5 sm:px-8 lg:px-10">
      <div hidden={!trends}>
        <h1 className="mb-4 font-headline text-2xl font-medium tracking-tight">Trends</h1>
        <TrendsPanel key={trendRange ? `${trendRange.start}/${trendRange.end}` : 'default'}
          active={trends} initialRange={trendRange} onDrill={(name, days, range) => {
            const latest = Object.keys(days).sort().at(-1)
            if (!latest) return
            setDrill(previous => ({ highlight: { name, days, range }, origin: trendRange, revision: (previous?.revision ?? 0) + 1 }))
            setParams({ date: latest }, { replace: true })
          }} />
      </div>
      <div hidden={trends}><Calendar active={!trends}
        key={`${date}/${drill?.revision ?? 0}`}
        initialDate={validDate(date) ? date : undefined}
        highlight={drill?.cleared ? undefined : drill?.highlight}
        onBackToTrends={() => {
          const range = drill?.highlight.range
          setParams(current => {
            const query = new URLSearchParams(current)
            query.set('view', 'trends')
            if (range?.period === 'custom') { query.set('start', range.start); query.set('end', range.end) }
            return query
          }, { replace: true })
        }}
        onClearHighlight={() => setDrill(current => current && { ...current, cleared: true })}
      /></div>
    </Layout>
  )
}
