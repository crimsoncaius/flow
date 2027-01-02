package com.timebox.android.ui.calendar

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Test

class MeetTimesTest {
    @Test fun noRecordingUntilOneRangeIsChosen() {
        val review = Json.parseToJsonElement("""{"choices":[{"preview":"first"},{"preview":"second"}]}""").jsonObject
        assertEquals("""{"block_id":17}""", meetRequest(17, null).toString())
        val chosen = review.objects("choices")[1].s("preview")
        assertEquals("""{"block_id":17,"preview":"second"}""", meetRequest(17, chosen).toString())
    }
}
