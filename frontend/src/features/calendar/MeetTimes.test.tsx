import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, expect, it, vi } from 'vitest'
import { MeetTimes } from './MeetTimes'

afterEach(() => vi.unstubAllGlobals())

it('records only the chosen range after explicit confirmation', async () => {
  const requests: unknown[] = []
  vi.stubGlobal('fetch', vi.fn(async (_url: unknown, init: RequestInit) => {
    const body = JSON.parse(String(init.body))
    requests.push(body)
    return Response.json(body.preview ? { message: 'Recorded' } : { message: 'Review',
      choices: [{ label: 'first', preview: 'a' }, { label: 'second', preview: 'b' }] })
  }))
  const changed = vi.fn()
  render(<MeetTimes blockId={3} onChanged={changed} />)
  fireEvent.click(screen.getByText('Review Meet times'))
  fireEvent.click(await screen.findByText('Cancel'))
  expect(requests).toEqual([{ block_id: 3 }])
  fireEvent.click(screen.getByText('Review Meet times'))
  fireEvent.click(await screen.findByText('Record second'))
  await waitFor(() => expect(changed).toHaveBeenCalledWith('Recorded'))
  expect(requests[2]).toEqual({ block_id: 3, preview: 'b' })
})
