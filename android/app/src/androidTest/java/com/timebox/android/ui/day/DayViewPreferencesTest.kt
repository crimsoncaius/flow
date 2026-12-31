package com.timebox.android.ui.day

import androidx.test.core.app.ApplicationProvider
import android.content.Context
import com.timebox.android.data.AppPreferences
import com.timebox.android.data.DayViewPreferences
import com.timebox.android.data.DayViewSection
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test

class DayViewPreferencesTest {
    @Test fun comparisonModeSurvivesReopeningWithoutChangingDay() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val preferences = AppPreferences(context)
        val original = preferences.comparisonContinuous.first()
        val day = preferences.dayViewPreferences.first()
        try {
            for (mode in listOf(false, true)) {
                preferences.setComparisonContinuous(mode)
                assertEquals(mode, AppPreferences(context).comparisonContinuous.first())
                assertEquals(day, preferences.dayViewPreferences.first())
            }
        } finally {
            preferences.setComparisonContinuous(original)
        }
    }

    @Test fun independentWritesSurviveReopeningPreferences() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val preferences = AppPreferences(context)
        val before = preferences.dayViewPreferences.first()
        assertEquals(DayViewPreferences(true, true, false), DayViewPreferences())
        try {
            listOf(
                async { preferences.setDaySectionVisible(DayViewSection.Calendar, false) },
                async { preferences.setDaySectionVisible(DayViewSection.Tracking, true) },
                async { preferences.setDaySectionVisible(DayViewSection.AppActivity, true) },
            ).awaitAll()
            assertEquals(DayViewPreferences(false, true, true), AppPreferences(context).dayViewPreferences.first())
            preferences.setDaySectionVisible(DayViewSection.Tracking, false)
            assertEquals(DayViewPreferences(false, false, true), AppPreferences(context).dayViewPreferences.first())
        } finally {
            preferences.setDaySectionVisible(DayViewSection.AppActivity, before.appActivity)
            preferences.setDaySectionVisible(DayViewSection.Calendar, before.calendar)
            preferences.setDaySectionVisible(DayViewSection.Tracking, before.tracking)
        }
    }
}
