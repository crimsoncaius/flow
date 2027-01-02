# Calendar

Open **Calendar** from the main navigation or go to `/history`. Month opens first. Weeks start on Monday.

## Check dates and plans

1. For `chronicle.planned-day`, save a block on a future date using [Day planning](day-planning.md). For `chronicle.empty-day`, choose a date without activity.
2. Open `/history?date=YYYY-MM-DD`. Compare the selected date's bars and preview with the matching entry in `GET /api/days/calendar?view=month&date=YYYY-MM-DD`. The response includes empty dates. For the future plan, expand **Planned blocks** and check its name.
3. Select a different date by its accessible name, then return to the original one. The preview should change while Calendar stays open. Choose **Open Day** in **Day preview** and check the URL `/day/YYYY-MM-DD`, date heading and saved plan.
4. For `chronicle.adjacent-day`, open the contributing days for a recording spanning July 31 at 23:20 through August 1 at 00:30. Check that August 1 announces 30 minutes. Select **Previous month** and check that July 31 announces 40 minutes. Month only shows dates in its loaded month. Select **July 31** before switching to **Week**. Use a year such as 2040 when both dates fall in the same Monday–Sunday week.

## Check shared selections

On Android and iPhone, open **Display settings** beside Month and Week. Toggle Planned, Actual, Habits and Time Goals individually. Close with Done, change the period and reopen settings. Check that the same layers are visible and the individual tracker choices are intact.

1. With at least four tracked Habits and two Time Goals, use **Choose Habits** to select all. Search for one name and clear the matches. Check that unrelated selections remain. Repeat with **Choose Time Goals**.
2. Hide **Actual**, switch to **Week** and check the same date, selections and hidden layer. Re-enable **Actual** and select a goal to check its credited blocks. Compare the weekly cells with `GET /api/days/calendar?view=week&date=YYYY-MM-DD`.
3. Return to **Month**. Check that a selected Habit shows its daily status and a selected Time Goal shows credited time. Reload and confirm the individual selections persist.
