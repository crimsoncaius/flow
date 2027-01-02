package com.timebox.android.ui.battleplan

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Label
import androidx.compose.material.icons.automirrored.outlined.ListAlt
import androidx.compose.material.icons.automirrored.outlined.Sort
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.timebox.android.data.BattlePlanSort
import com.timebox.android.data.BlockedFilter
import com.timebox.android.data.TaskDisplay
import com.timebox.android.data.TaskGrouping
import com.timebox.android.data.TaskProperty
import com.timebox.android.data.TaskCollection
import com.timebox.android.ui.components.SheetPrimary
import com.timebox.android.ui.components.TimeboxChip
import com.timebox.android.ui.components.TimeboxDialog
import com.timebox.android.ui.theme.TimeboxDimens
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme

private enum class ViewTab { Projects, Filters, Display }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BattlePlanViewControl(
    state: BattlePlanUiState,
    filters: BattlePlanFilterActions,
    projects: BattlePlanProjectActions,
    archiveCompleted: () -> Unit,
    openRecurring: () -> Unit,
) {
    val colors = TimeboxTheme.colors
    var tab by rememberSaveable { mutableStateOf<ViewTab?>(null) }
    val count = state.activeFilterCount
    Row(
        Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            Modifier.weight(1f, fill = false).clip(TimeboxShapes.chip).background(mobileTaskCardSurface(colors))
                .clickable(role = Role.Button, onClickLabel = "Projects") { tab = ViewTab.Projects }
                .heightIn(min = 48.dp).padding(start = 16.dp, end = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(state.selectedScope.label, Modifier.weight(1f, fill = false), style = TimeboxTheme.type.label,
                fontSize = 16.sp, color = colors.on, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Icon(Icons.Outlined.KeyboardArrowDown, null, Modifier.size(18.dp), tint = colors.onVariant)
        }
        Row(Modifier.clip(TimeboxShapes.chip).background(mobileTaskCardSurface(colors)), verticalAlignment = Alignment.CenterVertically) {
            Row(
                Modifier.clickable(role = Role.Button) { tab = ViewTab.Filters }
                    .semantics {
                        contentDescription = "Filter tasks"
                        stateDescription = if (count == 1) "1 active filter" else "$count active filters"
                    }
                    .heightIn(min = 48.dp).padding(horizontal = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Icon(Icons.Outlined.FilterList, null, Modifier.size(21.dp), tint = colors.on)
                if (count > 0) Text(
                    "$count", Modifier.clip(TimeboxShapes.chip).background(colors.accent)
                        .padding(horizontal = 6.dp, vertical = 2.dp).clearAndSetSemantics {},
                    style = TimeboxTheme.type.laneLabel, color = colors.onAccent,
                )
            }
            IconButton(onClick = { tab = ViewTab.Display }) {
                Icon(Icons.Outlined.Tune, "Display", tint = colors.on)
            }
        }
    }
    val selected = tab ?: return
    val options = selected != ViewTab.Projects
    ModalBottomSheet(
        onDismissRequest = { tab = null },
        modifier = Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top)),
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = if (options) colors.raised else colors.lowest,
        scrimColor = if (options && !colors.isDark) colors.scrim.copy(alpha = .4f) else colors.scrim,
        shape = RoundedCornerShape(topStart = 26.dp, topEnd = 26.dp),
    ) {
        com.timebox.android.ui.components.SheetStatusBar()
        Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(selected.name, Modifier.weight(1f), color = colors.on, fontSize = 19.sp, style = TimeboxTheme.type.label)
            TextButton(onClick = { tab = null }, modifier = Modifier.testTag("battle-options-done")) { Text("Done") }
        }
        AnimatedContent(
            targetState = selected,
            transitionSpec = {
                (fadeIn(tween(160, delayMillis = 80)) togetherWith fadeOut(tween(100)))
                    .using(SizeTransform { _, _ -> tween(240) })
            },
            label = "Battle Plan view options",
        ) { page ->
            Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp).padding(bottom = 16.dp)) {
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(top = 16.dp)) {
                    if (page == ViewTab.Projects) {
                        ProjectOptions(state, filters, projects, archiveCompleted, openRecurring) { tab = null }
                    } else {
                        Column(
                            Modifier.fillMaxWidth().clip(TimeboxShapes.group).background(colors.low)
                                .animateContentSize(tween(240)),
                        ) {
                            if (page == ViewTab.Filters) FilterOptions(state, filters)
                            else DisplayOptions(state, filters)
                        }
                    }
                }
                if (page == ViewTab.Filters) {
                    val total = state.scopedTasks.count { it.status == state.selectedStatus }
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text("${state.count(state.selectedStatus)} of $total ${if (total == 1) "task" else "tasks"}",
                            Modifier.weight(1f).padding(start = 4.dp), color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
                        TextButton(onClick = filters.clearFilters, enabled = count > 0) { Text("Clear filters") }
                    }
                }
            }
        }
    }
}

@Composable
private fun ProjectOptions(
    state: BattlePlanUiState,
    filters: BattlePlanFilterActions,
    projects: BattlePlanProjectActions,
    archiveCompleted: () -> Unit,
    openRecurring: () -> Unit,
    dismiss: () -> Unit,
) {
    fun choose(action: () -> Unit) { dismiss(); action() }
    var archiving by remember { mutableStateOf(false) }
    val completed = state.completedForArchive.size
    val rows = state.copy(selectedScope = BattlePlanScope.All).visibleTasks

    Column(Modifier.testTag("battle-plan-scope-menu"), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        ScopeMenuInsetSection("Tasks", "battle-plan-scope-menu-tasks") {
            ScopeMenuItem("All Tasks", Icons.AutoMirrored.Outlined.ListAlt, state.selectedScope == BattlePlanScope.All, count = rows.size) {
                choose { filters.selectScope(BattlePlanScope.All) }
            }
            ScopeMenuInsetDivider()
            ScopeMenuItem("General", Icons.Outlined.Inbox, state.selectedScope == BattlePlanScope.Admin, count = rows.count { it.projectId == null }) {
                choose { filters.selectScope(BattlePlanScope.Admin) }
            }
            ScopeMenuInsetDivider()
            ScopeMenuItem("Recurring tasks", Icons.Outlined.Repeat) { choose(openRecurring) }
        }
        ScopeMenuInsetSection(if (state.projectOrderSaving) "Projects · Saving…" else "Projects", "battle-plan-scope-menu-projects") {
            ProjectNavigationList(
                projects = state.projects, selectedId = state.selectedScope.projectId, saving = state.projectOrderSaving,
                onSelect = { project -> choose { filters.selectScope(BattlePlanScope.project(project)) } },
                counts = rows.groupingBy { it.projectId }.eachCount(),
                onReorder = projects.reorder,
                onEdit = { project -> choose { projects.edit(project) } },
                onDelete = { project -> choose { projects.prepareDelete(project) } },
            )
            state.error?.let { Text(it, color = TimeboxTheme.colors.error) }
            ScopeMenuItem("New project", Icons.Outlined.Add) { choose(projects.create) }
        }
        ScopeMenuInsetSection("Library", "battle-plan-scope-menu-library") {
            ScopeMenuItem("Archive", Icons.Outlined.Archive) { choose { filters.selectCollection(TaskCollection.Archived) } }
            ScopeMenuInsetDivider()
            ScopeMenuItem("Trash", Icons.Outlined.Delete, destructive = true) { choose { filters.selectCollection(TaskCollection.Trash) } }
            if (completed > 0) {
                ScopeMenuInsetDivider()
                ScopeMenuItem("Archive completed ($completed)", Icons.Outlined.Archive) { archiving = true }
            }
        }
    }
    if (archiving && completed > 0) TimeboxDialog(
        title = "Archive $completed completed Tasks?", body = null, onDismiss = { archiving = false },
        primary = SheetPrimary.Action("Archive completed") { choose(archiveCompleted) },
    )
}

@Composable
private fun ScopeMenuInsetSection(
    label: String,
    testTag: String,
    content: @Composable () -> Unit,
) {
    val colors = TimeboxTheme.colors
    Column {
        Text(
            text = label.uppercase(),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            style = TimeboxTheme.type.laneLabel,
            color = colors.onVariant,
            modifier = Modifier
                .padding(start = 4.dp, bottom = 6.dp)
                .semantics { heading() },
        )
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(TimeboxShapes.card)
                .background(colors.low)
                .testTag(testTag),
        ) {
            content()
        }
    }
}

@Composable
private fun ScopeMenuInsetDivider() {
    HorizontalDivider(
        modifier = Modifier.padding(start = 48.dp),
        color = TimeboxTheme.colors.hairline,
    )
}

@Composable
private fun ScopeMenuItem(
    label: String,
    icon: ImageVector,
    selected: Boolean = false,
    destructive: Boolean = false,
    count: Int? = null,
    onClick: () -> Unit,
) {
    val colors = TimeboxTheme.colors
    val contentColor = if (destructive) colors.error else colors.on
    DropdownMenuItem(
        text = {
            Text(
                text = label,
                style = TimeboxTheme.type.label,
                color = contentColor,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        },
        leadingIcon = {
            Box(
                modifier = Modifier
                    .size(28.dp)
                    .clip(TimeboxShapes.chip)
                    .background(if (selected) colors.lowest else colors.raised),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = contentColor,
                    modifier = Modifier.size(17.dp),
                )
            }
        },
        trailingIcon = {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                count?.let { Text(it.toString(), color = colors.onVariant) }
                if (selected) Icon(Icons.Outlined.Check, contentDescription = "Selected", tint = colors.accent)
            }
        },
        onClick = onClick,
        contentPadding = PaddingValues(horizontal = 13.dp, vertical = 2.dp),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = TimeboxDimens.touchTarget)
            .background(if (selected) colors.selected else Color.Transparent),
    )
}

@Composable
private fun OptionRow(
    icon: ImageVector,
    title: String,
    value: String,
    expanded: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = TimeboxTheme.colors
    Row(
        Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick)
            .heightIn(min = 50.dp).padding(horizontal = 14.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, Modifier.size(18.dp), tint = colors.onVariant)
        Text(title, Modifier.weight(1f), style = TimeboxTheme.type.label, color = colors.on)
        Text(value, Modifier.widthIn(max = 128.dp), style = TimeboxTheme.type.bodySmall,
            color = colors.onVariant, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Icon(if (expanded) Icons.Outlined.KeyboardArrowUp else Icons.Outlined.KeyboardArrowDown,
            null, Modifier.size(16.dp), tint = colors.onVariant)
    }
}

private fun Set<String>.summary(): String = when (size) {
    0 -> "Any"
    1 -> first().replaceFirstChar(Char::uppercase)
    else -> "$size selected"
}

@Composable
private fun <T> FilterChips(
    options: List<T>,
    label: (T) -> String,
    selected: (T) -> Boolean,
    choose: (T) -> Unit,
) {
    BoxWithConstraints(Modifier.fillMaxWidth().padding(start = 12.dp, bottom = 12.dp, end = 12.dp)) {
        val spacing = Arrangement.spacedBy(6.dp)
        val stack = maxWidth < 104.dp * options.size * LocalDensity.current.fontScale
        @Composable
        fun chip(option: T, modifier: Modifier) {
            TimeboxChip(
                label(option), selected(option), { choose(option) },
                modifier = modifier.heightIn(min = 44.dp), shape = TimeboxShapes.field,
                contentPadding = PaddingValues(horizontal = 4.dp, vertical = 8.dp),
            )
        }
        if (stack) {
            Column(verticalArrangement = spacing) {
                options.forEach { chip(it, Modifier.fillMaxWidth()) }
            }
        } else {
            Row(horizontalArrangement = spacing) {
                options.forEach { chip(it, Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun FilterOptions(state: BattlePlanUiState, filters: BattlePlanFilterActions) {
    var expanded by rememberSaveable { mutableStateOf<String?>(null) }
    fun toggle(title: String) { expanded = title.takeUnless { expanded == title } }
    @Composable
    fun priority(icon: ImageVector, title: String, values: Set<String>, onToggle: (String) -> Unit) {
        OptionRow(icon, title, values.summary(), expanded == title) { toggle(title) }
        if (expanded == title) {
            FilterChips(listOf("low", "medium", "high"), { it.replaceFirstChar(Char::uppercase) }, values::contains, onToggle)
        }
        ScopeMenuInsetDivider()
    }
    priority(Icons.Outlined.Bolt, "Urgency", state.urgencyFilter, filters.toggleUrgency)
    priority(Icons.Outlined.Flag, "Importance", state.importanceFilter, filters.toggleImportance)
    val selected = state.taskTypeFilter
    val type = selected.singleOrNull()?.let { id -> state.taskTypes.find { it.id.toString() == id }?.name }
    OptionRow(Icons.AutoMirrored.Outlined.Label, "Task type",
        type ?: if (selected.isEmpty()) "Any" else "${selected.size} selected", expanded == "Task type") { toggle("Task type") }
    if (expanded == "Task type") {
        Box(Modifier.padding(start = 12.dp, end = 12.dp, bottom = 12.dp)) {
            TaskTypeFilterSection(
                taskTypes = state.taskTypes, tasks = state.scopedTasks,
                selected = state.taskTypeFilter, onToggle = filters.toggleTaskType,
            )
        }
    }
    ScopeMenuInsetDivider()
    OptionRow(Icons.Outlined.Block, "Blocked", state.blockedFilter.label, expanded == "Blocked") { toggle("Blocked") }
    if (expanded == "Blocked") {
        FilterChips(
            listOf(BlockedFilter.Blocked, BlockedFilter.Unblocked),
            label = { it.label },
            selected = { it == state.blockedFilter },
        ) { choice ->
            filters.setBlockedFilter(if (choice == state.blockedFilter) BlockedFilter.Any else choice)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DisplayOptions(state: BattlePlanUiState, filters: BattlePlanFilterActions) {
    val display = state.display
    fun update(next: TaskDisplay) = filters.setDisplay(state.sort, next)
    OptionChoice(Icons.Outlined.Folder, "Group by", display.grouping.label, TaskGrouping.entries.map { it.label }) {
        update(display.copy(grouping = TaskGrouping.entries[it]))
    }
    ScopeMenuInsetDivider()
    OptionChoice(Icons.AutoMirrored.Outlined.Sort, "Order by", state.sort.label, BattlePlanSort.entries.map { it.label }) {
        filters.setDisplay(BattlePlanSort.entries[it], display)
    }
    ScopeMenuInsetDivider()
    OptionChoice(Icons.Outlined.Title, "Title lines", display.lines.toString(), listOf("1", "2", "3")) {
        update(display.copy(lines = it + 1))
    }
    Row(Modifier.padding(start = 14.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("Row properties", Modifier.weight(1f), color = TimeboxTheme.colors.onVariant, style = TimeboxTheme.type.bodySmall)
        TextButton(onClick = { update(display.copy(properties = TaskDisplay.defaults)) }) { Text("Reset") }
    }
    FlowRow(Modifier.padding(start = 12.dp, end = 12.dp, bottom = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        TaskProperty.entries.forEach { prop ->
            val selected = prop in display.properties
            TimeboxChip(prop.label, selected, {
                update(display.copy(properties = if (selected) display.properties - prop else display.properties + prop))
            }, contentPadding = PaddingValues(horizontal = 10.dp, vertical = 10.dp))
        }
    }
}

@Composable
private fun OptionChoice(icon: ImageVector, title: String, value: String, options: List<String>, select: (Int) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        OptionRow(icon, title, value, expanded) { expanded = true }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            options.forEachIndexed { index, item ->
                DropdownMenuItem(
                    text = { Text(item) },
                    trailingIcon = { if (item == value) Icon(Icons.Outlined.Check, "Selected") },
                    onClick = {
                        expanded = false
                        select(index)
                    },
                )
            }
        }
    }
}
