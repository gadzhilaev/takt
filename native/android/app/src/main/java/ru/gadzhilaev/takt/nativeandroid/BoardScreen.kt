package ru.gadzhilaev.takt.nativeandroid

import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.core.graphics.toColorInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import ru.gadzhilaev.takt.nativeandroid.feature.board.ui.BoardDragState
import ru.gadzhilaev.takt.nativeandroid.feature.board.ui.longPressBoardDrag

private data class ColumnColors(val accent: Color, val surface: Color, val border: Color)

// Same presets and legacy color aliases as mobile/lib/core/kanban_colors.dart.
private fun palette(color: String, dark: Boolean) = when (color.lowercase()) {
    "#607fa4", "#94a3b8", "#7892b2" ->
        ColumnColors(Color(0xFF607FA4), if (dark) Color(0xFF2A333D) else Color(0xFFE4EAF2),
            if (dark) Color(0xFF445363) else Color(0xFFC5D0DC))
    "#347fa4", "#315f72", "#4b8caf" ->
        ColumnColors(Color(0xFF347FA4), if (dark) Color(0xFF26343C) else Color(0xFFE0ECF3),
            if (dark) Color(0xFF3A5564) else Color(0xFFB5CBD8))
    "#9062b8", "#5c7380", "#9774bd" ->
        ColumnColors(Color(0xFF9062B8), if (dark) Color(0xFF302836) else Color(0xFFECE4F4),
            if (dark) Color(0xFF4E4258) else Color(0xFFD2C2E0))
    "#398a62", "#2f6b4f", "#4b9873" ->
        ColumnColors(Color(0xFF398A62), if (dark) Color(0xFF28352F) else Color(0xFFE2F0E8),
            if (dark) Color(0xFF3D5448) else Color(0xFFBDD4C6))
    else -> {
        val accent = runCatching { Color(color.toColorInt()) }.getOrDefault(Color(0xFF315F72))
        ColumnColors(accent, accent.copy(alpha = .08f), accent.copy(alpha = .32f))
    }
}

@Composable
internal fun BoardTasks(model: Workspace) {
    val board = model.board ?: return
    val focus = androidx.compose.ui.platform.LocalFocusManager.current
    var query by rememberSaveable(board.project.id) { mutableStateOf("") }
    val mine = model.section == Section.Mine
    Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        OutlinedTextField(
            value = query, onValueChange = { query = it }, singleLine = true,
            label = { Text("Поиск задач", style = MaterialTheme.typography.bodyMedium, maxLines = 1) },
            modifier = Modifier.weight(1f), textStyle = MaterialTheme.typography.bodyMedium,
            shape = MaterialTheme.shapes.small,
            trailingIcon = if (query.isBlank()) null else ({
                TextButton(onClick = { query = ""; focus.clearFocus() }) { Text("Сбросить") }
            })
        )
        if (model.canEdit && query.isBlank()) {
            TextButton(onClick = { focus.clearFocus(); model.tab(Section.Rhythm) }, enabled = !model.busy) {
                Text("Чек-ин", maxLines = 1)
            }
        }
    }
    if (!model.canEdit) {
        Text("Только чтение", Modifier.padding(horizontal = 12.dp), color = Muted)
    }
    when {
        board.columns.isEmpty() -> Text("В проекте пока нет столбцов", Modifier.padding(16.dp))
        mine || query.isNotBlank() -> Matches(model, board, query.trim(), mine)
        else -> key(board.project.id) {
            val pager = rememberPagerState(pageCount = { board.columns.size })
            val scope = rememberCoroutineScope()
            val drag = remember { BoardDragState() }
            val density = androidx.compose.ui.platform.LocalDensity.current
            if (board.columns.size > 1) {
                Row(Modifier.fillMaxWidth().padding(vertical = 3.dp), horizontalArrangement = Arrangement.Center) {
                    if (board.columns.size <= 12) {
                        repeat(board.columns.size) { i ->
                            Spacer(Modifier.padding(horizontal = 3.dp).height(5.dp)
                                .width(if (i == pager.currentPage) 16.dp else 5.dp).clip(CircleShape)
                                .background(if (i == pager.currentPage) Accent else Muted.copy(alpha = .35f)))
                        }
                    } else {
                        Text("${pager.currentPage + 1} из ${board.columns.size}", style = MaterialTheme.typography.labelSmall, color = Muted)
                    }
                }
            }
            LaunchedEffect(drag.active != null) {
                val edge = with(density) { 40.dp.toPx() }
                while (drag.active != null) {
                    delay(600)
                    val active = drag.active ?: break
                    val bounds = drag.viewport ?: continue
                    val next = when {
                        active.point.x <= bounds.left + edge -> pager.currentPage - 1
                        active.point.x >= bounds.right - edge -> pager.currentPage + 1
                        else -> null
                    }
                    if (next != null && next in 0 until board.columns.size) pager.animateScrollToPage(next)
                    else active.drop?.let { drag.scrollListAtEdge(it.statusId, active.point.y, edge * 1.5f) }
                }
            }
            Box(Modifier.fillMaxSize().onGloballyPositioned(drag::registerViewport)) {
                HorizontalPager(
                    state = pager, verticalAlignment = Alignment.Top, pageSpacing = 10.dp,
                    beyondViewportPageCount = if (drag.active == null) 0 else (board.columns.size - 1).coerceAtLeast(0),
                    contentPadding = PaddingValues(horizontal = 6.dp, vertical = 6.dp),
                    modifier = Modifier.fillMaxSize(), key = { board.columns[it].id }
                ) { index ->
                val status = board.columns[index]
                val data = board.pages.getValue(status.id)
                val dark = isSystemInDarkTheme()
                val colors = remember(status.color, dark) { palette(status.color, dark) }
                val isDropTarget = drag.active?.drop?.statusId == status.id
                val listState = rememberLazyListState()
                SideEffect { drag.registerList(status.id, listState) }
                Box(Modifier.fillMaxSize().onGloballyPositioned {
                    drag.registerColumn(status.id, data.items.size, it)
                }) {
                    Surface(
                        modifier = Modifier.fillMaxWidth().wrapContentHeight(),
                        shape = MaterialTheme.shapes.small, color = colors.surface,
                        border = androidx.compose.foundation.BorderStroke(if (isDropTarget) 2.dp else 1.dp,
                            if (isDropTarget) Accent else colors.border)
                    ) {
                        LazyColumn(Modifier.fillMaxWidth(), state = listState, verticalArrangement = Arrangement.spacedBy(7.dp),
                        contentPadding = PaddingValues(bottom = if (data.items.isEmpty()) 0.dp else 7.dp)) {
                        item(key = "header") {
                            Column {
                                Spacer(Modifier.fillMaxWidth().height(3.dp).background(colors.accent))
                                Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(start = 12.dp, end = 6.dp),
                                    verticalAlignment = Alignment.CenterVertically) {
                                    Text(status.name, Modifier.weight(1f).padding(end = 4.dp),
                                        fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.titleSmall)
                                    Text(data.total.toString(), Modifier.clip(CircleShape)
                                        .background(MaterialTheme.colorScheme.surface.copy(alpha = .72f)).padding(horizontal = 8.dp, vertical = 3.dp),
                                        color = Muted, style = MaterialTheme.typography.labelSmall)
                                    if (model.canEdit) {
                                        IconButton(onClick = { model.newTask(status.id) }, enabled = !model.busy,
                                            modifier = Modifier.semantics { contentDescription = "Добавить задачу в «${status.name}»" }) {
                                            Text("+", style = MaterialTheme.typography.titleLarge, color = Accent)
                                        }
                                    }
                                }
                            }
                        }
                        itemsIndexed(data.items, key = { _, task -> task.id }) { taskIndex, task ->
                            DisposableEffect(task.id) { onDispose { drag.unregisterCard(task.id) } }
                            Box(Modifier.padding(horizontal = 7.dp).graphicsLayer {
                                    alpha = if (drag.active?.taskId == task.id) .58f else 1f
                                }
                                .onGloballyPositioned { drag.registerCard(task.id, status.id, taskIndex, it) }
                                .longPressBoardDrag(task.id, model.canEdit && !model.busy, drag) { drop ->
                                    model.moveTask(task.id, drop.statusId, drop.insertion) {
                                        val pages = model.board?.columns.orEmpty()
                                        val target = pages.indexOfFirst { it.id == drop.statusId }
                                        val source = pages.indexOfFirst { it.id == status.id }
                                        if (source >= 0 && pager.currentPage == target) {
                                            scope.launch { pager.scrollToPage(source) }
                                        }
                                    }
                                }) {
                                NativeTaskCard(task, status.done, !model.busy, board.project) { model.openTask(task.id) }
                            }
                        }
                        if (data.total > data.items.size) {
                            item(key = "more") {
                                TextButton(onClick = { model.more(status.id) }, enabled = !model.busy,
                                    modifier = Modifier.fillMaxWidth()) { Text("Ещё задачи") }
                            }
                        }
                        }
                    }
                }
            }
            }
        }
    }
}

@Composable
private fun Matches(model: Workspace, board: BoardWindow, query: String, mine: Boolean) {
    val owner = model.userId
    key(board, query, mine, owner) {
        var next by remember { mutableIntStateOf(1) }
        var attempt by remember { mutableIntStateOf(0) }
        var loading by remember { mutableStateOf(board.partial) }
        var failed by remember { mutableStateOf(false) }
        var total by remember { mutableIntStateOf(0) }
        var rows by remember {
            mutableStateOf(if (board.partial) emptyList() else board.pages.values.flatMap { it.items }.filter {
                (!mine || owner in it.assignees) &&
                    (it.title.contains(query, true) || it.description.contains(query, true))
            })
        }
        // Only a partial board needs a remote search. Cancel obsolete searches on typing,
        // tab switch, logout or when returning from an edit with newer data.
        if (board.partial) LaunchedEffect(next, attempt) {
            loading = true
            failed = false
            try {
                if (query.isNotEmpty() && next == 1) delay(280)
                val result = model.matches(board, query, mine, next)
                val merged = (rows + result.items).distinctBy { it.id }
                require(merged.size == rows.size + result.items.size)
                rows = merged
                total = result.total
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                failed = true
            } finally { loading = false }
        }
        val grouped = remember(rows) { rows.sortedWith(cardOrder).groupBy { it.statusId } }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (status in board.columns) {
                val matches = grouped[status.id].orEmpty()
                if (matches.isEmpty()) continue
                item(key = "column-${status.id}") {
                    Text(status.name, style = MaterialTheme.typography.titleSmall, color = Muted)
                }
                items(matches, key = { it.id }) { task ->
                    NativeTaskCard(task, status.done, !model.busy, board.project) { model.openTask(task.id) }
                }
            }
            item {
                when {
                    loading -> LinearProgressIndicator(Modifier.fillMaxWidth())
                    failed -> Column {
                        Text("Не удалось обновить список. Проверьте соединение.")
                        TextButton(onClick = { attempt++ }) { Text("Повторить") }
                    }
                    rows.isEmpty() -> Text(if (mine && query.isEmpty()) "Вам пока не назначили задач" else "Задачи не найдены",
                        style = MaterialTheme.typography.bodyMedium, color = Muted)
                    rows.size < total -> TextButton(onClick = { next++ }) { Text("Ещё задачи") }
                }
            }
        }
    }
}
