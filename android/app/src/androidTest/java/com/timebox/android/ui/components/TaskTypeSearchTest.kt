package com.timebox.android.ui.components

import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.window.Dialog
import com.timebox.android.ui.day.TaskTypePicker
import com.timebox.android.ui.theme.TimeboxTheme
import org.junit.Rule
import org.junit.Test

class TaskTypeSearchTest {
    @get:Rule val compose = createComposeRule()

    @Test fun taskTypeSearchPreservesPathWithoutAssigningOrCreating() {
        var mutations = 0
        compose.setContent {
            TimeboxTheme(darkTheme = false) {
                Dialog(onDismissRequest = { mutations++ }) {
                    var query by remember { mutableStateOf("") }
                    TaskTypePicker(taskTypes = emptyList(), query = query, onQueryChange = { query = it },
                        onDismiss = { mutations++ }, selectedTypeId = null, onChoose = { mutations++ }, onCreate = { mutations++ })
                }
            }
        }
        compose.onNodeWithTag("task-type-search").performTextInput("work/deep")
        compose.onNodeWithContentDescription("Help: Task Type Paths").assertDoesNotExist()
        compose.onNodeWithTag("task-type-search").assertTextContains("work/deep")
        org.junit.Assert.assertEquals(0, mutations)
    }
}
