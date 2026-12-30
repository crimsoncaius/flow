package com.timebox.android.ui.day

import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import com.timebox.android.ui.components.SheetTextField
import com.timebox.android.ui.theme.TimeboxTheme

@Composable
internal fun BlockNoteField(note: String, onChange: (String) -> Unit, enabled: Boolean, lines: Int) {
    var expanded by rememberSaveable { mutableStateOf(note.isNotEmpty()) }
    val focus = remember { FocusRequester() }
    var requestFocus by remember { mutableStateOf(false) }
    if (expanded || note.isNotEmpty()) {
        SheetTextField(note, onChange, "Note", enabled = enabled, singleLine = false,
            minLines = lines, fieldModifier = Modifier.focusRequester(focus))
        if (requestFocus) LaunchedEffect(Unit) {
            focus.requestFocus()
            requestFocus = false
        }
    } else {
        TextButton(onClick = { expanded = true; requestFocus = true }, enabled = enabled) {
            Text("Add a note", style = TimeboxTheme.type.label, color = TimeboxTheme.colors.onVariant)
        }
    }
}
