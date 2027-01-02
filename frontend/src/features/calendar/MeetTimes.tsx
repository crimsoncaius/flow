import { useState } from 'react'
import { fetchJson } from '../../lib/api/client'
import { errorMessage } from '../../lib/errors'
import { getActivityRepository } from '../activity/activityRepository'

type Review = { message: string; choices: { label: string; preview: string }[] }
const button = 'min-h-11 rounded-lg border border-outline-variant/60 px-3 text-sm font-medium disabled:opacity-50'

export function MeetTimes({ blockId, onChanged }: { blockId: number; onChanged: (message?: string) => void }) {
  const [review, setReview] = useState<Review>()
  const [problem, setProblem] = useState('')
  const [busy, setBusy] = useState(false)

  async function submit(preview?: string) {
    if (busy) return
    setBusy(true)
    setProblem('')
    try {
      const activity = getActivityRepository().getSnapshot()
      if (activity.pending || activity.busy) throw Error('Wait for Activity Tracking to sync.')
      const result = await fetchJson<Review>('/google-calendar/meet', {
        method: 'POST', body: JSON.stringify({ block_id: blockId, preview }),
      })
      if (preview) {
        setReview(undefined)
        onChanged(result.message)
      } else setReview(result)
    } catch (cause) {
      setReview(undefined)
      setProblem(errorMessage(cause, 'Check your connection and refresh before trying again.'))
    } finally {
      setBusy(false)
    }
  }

  return <div className="flex flex-col gap-2 text-sm">
    {problem && <p role="alert">{problem}</p>}
    {review ? <>
      <p>{review.message}</p>
      {review.choices.map(choice => <button key={choice.preview} className={button} type="button"
        disabled={busy} onClick={() => void submit(choice.preview)}>Record {choice.label}</button>)}
      <button type="button" className={button} disabled={busy} onClick={() => setReview(undefined)}>Cancel</button>
    </> : <button type="button" className={button} disabled={busy} onClick={() => void submit()}>
      {busy ? 'Checking Meet…' : 'Review Meet times'}
    </button>}
  </div>
}
