import { expect, test } from '@playwright/test'

test('Calendar reads a future plan, shares its layers across views and opens the matching Day', async ({ page, request }) => {
  const date = '2040-07-28'
  const api = `http://127.0.0.1:18001/days/${date}/blocks`
  const headers = { 'X-Timebox-Protocol': 'activity-online-v1' }
  const name = `Calendar review ${Date.now()}`
  const created = await request.post(api, { headers, data: {
    lane: 'planned', name, start_minute: 120, end_minute: 180,
  } })
  expect(created.ok(), await created.text()).toBeTruthy()
  const { time_blocks: blocks } = await created.json()
  const block = blocks.find((item: { name: string }) => item.name === name)
  try {
    const reads: string[] = []
    page.on('request', request => {
      if (new URL(request.url()).pathname === '/api/days/calendar') reads.push(request.url())
    })
    await page.goto(`/history?date=${date}`)
    await expect(page.getByRole('heading', { name: 'July 2040' })).toBeVisible()
    const preview = page.getByRole('complementary', { name: 'Day preview' })
    await expect(preview.getByText('Upcoming')).toBeVisible()
    await preview.getByText('Planned blocks · 1').click()
    await expect(preview.getByText(name)).toBeVisible()
    await page.getByRole('button', { name: 'Actual', exact: true }).click()
    await page.setViewportSize({ width: 390, height: 844 })
    await page.getByRole('button', { name: 'Week', exact: true }).click()
    await expect(page.getByRole('heading', { name: 'Jul 23 – Jul 29' })).toBeVisible()
    await expect(page.getByRole('button', { name: 'Actual', exact: true })).toHaveAttribute('aria-pressed', 'false')
    await page.getByRole('button', { name: 'Fri, Jul 27, planned 0m' }).click()
    await expect(preview.getByRole('link', { name: 'Open Day' })).toHaveAttribute('href', '/day/2040-07-27')
    await page.getByRole('button', { name: 'Sat, Jul 28, planned 1h' }).click()
    expect(reads).toHaveLength(2)
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBe(390)
    await preview.getByRole('link', { name: 'Open Day' }).click()
    await expect(page).toHaveURL(`/day/${date}`)
    await expect(page.locator('[data-block]').filter({ hasText: name })).toBeVisible()
  } finally {
    await request.delete(`${api}/${block.id}`, { headers })
  }
})
