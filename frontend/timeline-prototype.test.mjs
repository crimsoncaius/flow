// Run with node frontend/timeline-prototype.test.mjs on the prototype branch.
import assert from 'node:assert/strict'
import { chromium } from '@playwright/test'

const browser = await chromium.launch()
try {
  const page = await browser.newPage({ viewport: { width: 384, height: 795 }, hasTouch: true })
  await page.goto(new URL('../ios/Timebox/Day/Prototype/TimelinePrototype.html', import.meta.url).href)
  for (const lane of ['plan', 'actual']) {
    const gap = await page.locator('#' + lane).boundingBox()
    await page.touchscreen.tap(gap.x + gap.width / 2, gap.y + 620 * 1.8 + (lane === 'plan' ? 36 : 0))
    await page.fill('#title', 'Reading')
    for (const target of ['#end', '#start', '#draft']) {
      const before = await page.textContent('#range')
      const rect = await page.locator(target).boundingBox()
      const x = rect.x + rect.width / 2
      const y = rect.y + rect.height / 2
      await page.mouse.move(x, y)
      await page.mouse.down()
      await page.mouse.move(x, y + 18, { steps: 6 })
      await page.waitForFunction(value => document.querySelector('#range').textContent !== value, before)
      await page.mouse.up()
    }
    await page.tap('#more')
    await page.fill('textarea', 'Draft note')
    await page.tap('#range')
    assert.equal(await page.inputValue('#title'), 'Reading')
    await page.tap('#save')
    await page.locator('#' + lane).getByText('Reading').tap()
    await page.tap('#more')
    assert.equal(await page.inputValue('textarea'), 'Draft note')
    await page.tap('#cancel')
  }
} finally {
  await browser.close()
}
