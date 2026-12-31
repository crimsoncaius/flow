package com.timebox.android.ui.day

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import com.timebox.android.R
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.timebox.android.data.Lane
import com.timebox.android.ui.components.*
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme
import kotlinx.coroutines.launch

@OptIn(ExperimentalTextApi::class)
private val ActivityTitleFamily = FontFamily(
    Font(R.font.manrope_variable, FontWeight.Medium, variationSettings = FontVariation.Settings(FontVariation.weight(500))),
)

internal class TimelineDock(
    val name: String?,
    val onName: (String) -> Unit,
    val readout: String,
    val creating: Boolean,
    val dragging: Boolean,
    val expand: (() -> Unit)?,
    val collapse: (() -> Unit)?,
    val onHeight: (Dp) -> Unit,
    val problem: String?,
    val linkedTask: String?,
    val editTime: @Composable (start: Boolean, dismiss: () -> Unit) -> Unit,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BlockEditorSheet(
    dock: TimelineDock?, lane: Lane, kicker: String, title: String?, onDismiss: () -> Unit,
    primary: SheetPrimary, secondary: SheetSecondary, busy: Boolean, confirmDiscard: Boolean,
    subtitle: String? = null, meta: String? = null, compactHeader: Boolean = false,
    content: @Composable ColumnScope.() -> Unit,
) {
    if (dock == null) {
        TimeboxSheet(lane, kicker, title, onDismiss, primary, secondary = secondary, busy = busy,
            confirmDiscard = confirmDiscard, subtitle = subtitle, meta = meta,
            compactHeader = compactHeader, content = content)
        return
    }
    val colors = TimeboxTheme.colors
    val accent = if (lane == Lane.Planned) colors.planned else colors.actual
    val density = LocalDensity.current
    val focus = LocalFocusManager.current
    val scope = rememberCoroutineScope()
    var editingStart by remember { mutableStateOf<Boolean?>(null) }
    LaunchedEffect(dock.dragging) { if (dock.dragging) editingStart = null }
    var headerHeight by remember { mutableStateOf(186.dp) }
    val bottomInset = WindowInsets.navigationBars.exclude(WindowInsets.ime)
    val peek = headerHeight + bottomInset.asPaddingValues().calculateBottomPadding()
    LaunchedEffect(peek) { dock.onHeight(peek) }
    val saving by rememberUpdatedState(busy)
    var discarding by remember { mutableStateOf(false) }
    val dirty by rememberUpdatedState(!dock.creating && confirmDiscard)
    if (discarding) TimeboxDialog(
        title = "Discard your changes?", body = null, tone = DialogTone.Neutral,
        onDismiss = { discarding = false }, dismissLabel = "Keep editing",
        primary = SheetPrimary.Action("Discard changes", onDismiss), busy = busy,
    )
    // A draft wraps its header and only has visible and dismissed positions.
    val sheet = remember(density, dock.creating) {
        SheetState(skipPartiallyExpanded = dock.creating, density = density,
            initialValue = if (dock.creating || dock.expand == null) SheetValue.Expanded else SheetValue.PartiallyExpanded,
            confirmValueChange = { target ->
                if (target == SheetValue.Hidden && dirty && !saving) discarding = true
                !saving && (target != SheetValue.Hidden || !dirty)
            })
    }
    val expanded = !dock.creating && sheet.currentValue == SheetValue.Expanded
    LaunchedEffect(sheet.currentValue) {
        when (sheet.currentValue) {
            SheetValue.Hidden -> onDismiss()
            SheetValue.Expanded -> {
                editingStart = null
                if (!dock.creating) dock.expand?.invoke()
            }
            SheetValue.PartiallyExpanded -> {
                editingStart = null
                dock.collapse?.invoke()
            }
        }
    }
    fun collapse() {
        focus.clearFocus()
        scope.launch { sheet.partialExpand() }
    }
    fun close() {
        if (busy) return
        focus.clearFocus()
        if (dirty) discarding = true else onDismiss()
    }
    BackHandler {
        if (!busy) when {
            expanded -> collapse()
            editingStart != null -> editingStart = null
            else -> close()
        }
    }
    BottomSheetScaffold(
        modifier = Modifier.imePadding(),
        scaffoldState = rememberBottomSheetScaffoldState(bottomSheetState = sheet),
        sheetPeekHeight = if (dock.creating) 0.dp else peek,
        sheetSwipeEnabled = !busy && !dock.dragging,
        containerColor = Color.Transparent, sheetContainerColor = colors.sheet.copy(alpha = 1f),
        sheetContentColor = colors.on, sheetShape = TimeboxShapes.sheet,
        sheetDragHandle = null,
        sheetContent = {
            // Leave the saved timeline visible above long, scrollable detail forms.
            val maxHeight = if (dock.creating) Dp.Unspecified else
                (LocalConfiguration.current.screenHeightDp.dp * 0.65f).coerceAtLeast(peek + 120.dp)
            Column(Modifier.fillMaxWidth().heightIn(max = maxHeight).testTag("timeline-edit-panel")) {
                Column(Modifier.fillMaxWidth().onSizeChanged {
                    if (!expanded) headerHeight = with(density) { it.height.toDp() }
                }.padding(horizontal = 20.dp).padding(bottom = 8.dp)) {
                    if (dock.creating) {
                        Box(Modifier.align(Alignment.CenterHorizontally).testTag("timeline-edit-handle")) {
                            SheetGrabber()
                        }
                    } else Box(Modifier.fillMaxWidth().height(24.dp).testTag("timeline-edit-handle")
                        .clickable(enabled = !busy, onClickLabel = if (expanded) "Collapse" else "Expand") {
                            if (expanded) collapse() else scope.launch { sheet.expand() }
                        }, contentAlignment = Alignment.Center) {
                        Box(Modifier.size(36.dp, 4.dp).background(colors.outlineVariant, CircleShape))
                    }
                    AnimatedVisibility(
                        visible = !dock.dragging,
                        enter = expandVertically(tween(200), expandFrom = Alignment.Top) + fadeIn(tween(150)),
                        exit = shrinkVertically(tween(200), shrinkTowards = Alignment.Top) + fadeOut(tween(150)),
                    ) {
                        Column {
                            Row(Modifier.fillMaxWidth().padding(bottom = 4.dp),
                                verticalAlignment = Alignment.CenterVertically) {
                                SheetKicker(kicker, lane,
                                    Modifier.weight(1f)
                                        .semantics {
                                            heading()
                                            if (!busy) dismiss { close(); true }
                                        })
                                SheetPrimaryButton(primary, lane, Modifier.testTag("timeline-edit-save"), enabled = !busy)
                            }
                            val titleStyle = TimeboxTheme.type.screenTitle.copy(fontSize = 24.sp, lineHeight = 30.sp,
                                fontFamily = ActivityTitleFamily, letterSpacing = (-0.6).sp,
                                fontWeight = FontWeight.Medium, color = colors.on)
                            if (dock.name != null) {
                                BasicTextField(
                                    value = dock.name, onValueChange = dock.onName, enabled = !busy, singleLine = true,
                                    textStyle = titleStyle, cursorBrush = SolidColor(accent),
                                    modifier = Modifier.fillMaxWidth().testTag("timeline-edit-name")
                                        .semantics { contentDescription = "Name" },
                                ) { field ->
                                    Box(Modifier.fillMaxWidth().heightIn(min = 48.dp), contentAlignment = Alignment.CenterStart) {
                                        if (dock.name.isEmpty()) Text("Add a name", style = titleStyle, color = colors.outline)
                                        field()
                                    }
                                }
                            } else dock.linkedTask?.let {
                                Text(it, style = titleStyle, maxLines = 2, modifier = Modifier.padding(vertical = 8.dp))
                            }
                        }
                    }
                    val timeHeight by animateDpAsState(
                        if (dock.dragging) 36.dp else 48.dp, tween(200), label = "Timeline time row",
                    )
                    val range = dock.readout.substringBefore(" · ")
                    val style = when {
                        range.length > 13 -> SheetTitleStyle.copy(fontSize = 21.sp)
                        else -> SheetTitleStyle
                    }
                    Row(Modifier.fillMaxWidth().testTag(if (expanded) "timeline-detail-times" else "timeline-edit-exact"),
                        verticalAlignment = Alignment.CenterVertically) {
                        if (dock.dragging) {
                            Text(range, Modifier.heightIn(min = timeHeight).testTag("timeline-drag-time"), style = style)
                        } else {
                            @Composable fun edge(start: Boolean) {
                                Box(Modifier.heightIn(min = timeHeight)
                                    .clickable(enabled = !busy, role = Role.Button) {
                                        focus.clearFocus()
                                        editingStart = start
                                    }.semantics { contentDescription = if (start) "Start time" else "End time" },
                                    contentAlignment = Alignment.Center) {
                                    Text(if (start) range.substringBefore(" – ") else range.substringAfter(" – "), style = style)
                                }
                            }
                            edge(true)
                            Text(" – ", style = style)
                            edge(false)
                        }
                        Spacer(Modifier.weight(1f))
                        Text(dock.readout.substringAfter(" · ", ""), style = TimeboxTheme.type.body, color = colors.onVariant)
                    }
                    editingStart?.let { start -> dock.editTime(start) { editingStart = null } }
                    if (!expanded && !dock.dragging) {
                        dock.problem?.let { Text(it, color = colors.error) }
                    }
                }
                if (!dock.creating) Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    content()
                    if (secondary != SheetSecondary.None && secondary != SheetSecondary.Cancel) {
                        SheetSecondaryButton(secondary, onCancel = ::close, busy = busy)
                    }
                }
                Spacer(Modifier.windowInsetsBottomHeight(WindowInsets.navigationBars))
            }
        },
    ) {
        if (expanded) Box(Modifier.fillMaxSize().background(colors.scrim)
            .clickable(enabled = !busy, onClickLabel = "Collapse") { collapse() })
    }
    // The scaffold keeps the rest of the form laid out below the peek height.
    // Keep those rows behind an opaque inset on phones with translucent system buttons.
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
        Spacer(Modifier.fillMaxWidth().windowInsetsBottomHeight(WindowInsets.navigationBars)
            .background(colors.sheet.copy(alpha = 1f)))
    }
}
