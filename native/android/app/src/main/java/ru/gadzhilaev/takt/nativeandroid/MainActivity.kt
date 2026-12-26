package ru.gadzhilaev.takt.nativeandroid

import android.os.Bundle
import android.content.Intent
import androidx.core.net.toUri
import androidx.compose.ui.platform.LocalContext
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.viewModels
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.core.graphics.toColorInt
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

class MainActivity : ComponentActivity() {
    private val workspace: Workspace by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { TaktNativeApp(workspace) }
        handleCallback(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleCallback(intent)
    }

    private fun handleCallback(incoming: Intent) {
        if (incoming.action != Intent.ACTION_VIEW || incoming.data?.scheme != "taktnative") return
        val callback = incoming.dataString ?: return
        incoming.data = null
        setIntent(Intent(this, MainActivity::class.java))
        workspace.receiveOAuth(callback)
    }
}

internal val Ink = Color(0xFF20343A)
internal val Accent = Color(0xFF315F72)
internal val Muted = Color(0xFF536973)
private val Paper = Color(0xFFF4F7F8)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun TaktNativeApp(model: Workspace) {
    var confirmClose by remember { mutableStateOf(false) }
    val editor = model.editor
    val inBoard = model.screen == Screen.Workspace
    val canBack = inBoard || model.screen == Screen.Notices
    val title = when {
        editor != null -> if (editor.original == null) "Новая задача" else "Задача"
        inBoard -> model.project?.name ?: "Доска"
        model.screen == Screen.Notices -> "Уведомления"
        else -> "Takt"
    }
    fun back() {
        when {
            model.busy -> return
            editor?.dirty == true -> confirmClose = true
            editor != null -> model.closeEditor()
            else -> model.toProjects()
        }
    }
    BackHandler(enabled = canBack) { back() }
    MaterialTheme(colorScheme = lightColorScheme(primary = Accent, background = Paper, surface = Color.White,
        onBackground = Ink, onSurface = Ink, secondaryContainer = Color(0xFFDEEBEF))) {
        Scaffold(
            modifier = Modifier.imePadding(),
            topBar = {
                if (model.screen != Screen.Login) TopAppBar(
                    title = { Text(title, maxLines = if (LocalDensity.current.fontScale > 1.45f) 1 else 2, overflow = TextOverflow.Ellipsis,
                        style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold) },
                    navigationIcon = {
                        if (canBack) IconButton(onClick = ::back, enabled = !model.busy) {
                            Icon(painterResource(R.drawable.ic_back), contentDescription = "Назад")
                        }
                    },
                    actions = {
                        if (model.screen == Screen.Projects)
                            TextButton(onClick = model::logout, enabled = !model.busy) { Text("Выйти") }
                        if (inBoard && editor == null)
                            IconButton(onClick = { model.tab(model.section, true) }, enabled = !model.busy) {
                                Icon(painterResource(R.drawable.ic_refresh), contentDescription = "Обновить")
                            }
                        if (editor != null && model.canEdit) {
                            val valid = editor.draft.title.isNotBlank() && editor.draft.people.isNotEmpty()
                            TextButton(onClick = model::save,
                                enabled = !model.busy && valid && editor.dirty && editor.conflict == null) {
                                Text("Сохранить")
                            }
                        }
                    }
                )
            }
        ) { padding ->
            Column(Modifier.fillMaxSize().padding(padding)) {
                if (model.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                model.error?.let { message ->
                    Row(Modifier.fillMaxWidth().background(Color(0xFFFFEBE4)).padding(horizontal = 16.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(message, Modifier.weight(1f), color = Color(0xFF843C2A), maxLines = 4,
                            overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyMedium)
                        TextButton(onClick = { model.error = null }) { Text("Закрыть") }
                    }
                }
                when (model.screen) {
                    Screen.Restoring -> if (!model.busy) {
                        Button(onClick = model::restore, modifier = Modifier.padding(16.dp)) { Text("Повторить вход") }
                    }
                    Screen.Login -> if (model.action != null) EmailScreen(model) else LoginScreen(model)
                    Screen.Projects -> ProjectsScreen(model)
                    Screen.Notices -> NoticeList(model)
                    Screen.Workspace -> if (editor != null) TaskEditor(model, editor) else Board(model)
                }
            }
        }
        if (confirmClose) {
            AlertDialog(onDismissRequest = { confirmClose = false }, title = { Text("Закрыть без сохранения?") },
                text = { Text("Внесённые изменения будут потеряны.") },
                confirmButton = { TextButton(onClick = { confirmClose = false; model.closeEditor() }) { Text("Закрыть") } },
                dismissButton = { TextButton(onClick = { confirmClose = false }) { Text("Продолжить") } })
        }
    }
}

@Composable
private fun LoginScreen(model: Workspace) {
    val context = LocalContext.current
    var methodsRequest by remember { mutableIntStateOf(0) }
    LaunchedEffect(model, methodsRequest) { model.refreshMethods() }
    LaunchedEffect(model.oauthLaunch) {
        val link = model.oauthLaunch ?: return@LaunchedEffect
        val opened = runCatching {
            context.startActivity(Intent(Intent.ACTION_VIEW, link.toUri()).addCategory(Intent.CATEGORY_BROWSABLE))
        }.isSuccess
        model.browserOpened(opened)
    }
    var email by rememberSaveable { mutableStateOf(model.recipient) }
    var password by remember { mutableStateOf("") }
    val compact = LocalWindowInfo.current.containerSize.height < with(LocalDensity.current) { 420.dp.roundToPx() }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())
        .padding(horizontal = 24.dp, vertical = if (compact) 8.dp else 24.dp),
        verticalArrangement = Arrangement.spacedBy(if (compact) 8.dp else 14.dp, Alignment.CenterVertically)) {
        Text("Вход в Takt", style = if (compact) MaterialTheme.typography.titleMedium
            else MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        if (model.methods.password) {
            if (model.resetCompleted) Text("Пароль изменён. Войдите с новым паролем.", color = Accent)
            OutlinedTextField(email, { email = it }, Modifier.fillMaxWidth(), enabled = !model.busy,
                label = { Text("Электронная почта") }, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email))
            OutlinedTextField(password, { password = it }, Modifier.fillMaxWidth(), enabled = !model.busy,
                label = { Text("Пароль") }, singleLine = true, visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
            Button(onClick = { model.login(email, password) }, enabled = !model.busy && email.isNotBlank() && password.isNotBlank(),
                modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp)) { Text("Войти") }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                TextButton(onClick = { model.chooseAction(EmailAction.Register) }, enabled = !model.busy) {
                    Text("Создать аккаунт")
                }
                TextButton(onClick = { model.chooseAction(EmailAction.Reset) }, enabled = !model.busy) {
                    Text("Забыли пароль?")
                }
            }
        }
        if (model.methods.providers.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                model.methods.providers.forEach { provider ->
                    OutlinedButton(onClick = { model.beginOAuth(provider) }, enabled = !model.busy,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                        Text("Войти через " + provider.label)
                    }
                }
            }
        }
        if (model.methodsUnavailable || (!model.methods.password && model.methods.providers.isEmpty())) {
            Text(if (model.methodsUnavailable) "Не удалось обновить способы входа."
                else "Нет доступных способов входа. Обратитесь в поддержку Takt.", color = Muted)
            TextButton(onClick = { methodsRequest++ }, enabled = !model.busy) { Text("Повторить") }
        }
    }
}

@Composable
private fun ProjectsScreen(model: Workspace) {
    var adding by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                TextButton(onClick = model::notifications, enabled = !model.busy) { Text("Уведомления") }
                TextButton(onClick = model::reloadProjects, enabled = !model.busy) { Text("Обновить") }
            }
            Text("Мои проекты", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        }
        items(model.projects, key = { it.id }) { item ->
            Surface(onClick = { model.openProject(item) }, enabled = !model.busy, modifier = Modifier.fillMaxWidth(),
                shape = MaterialTheme.shapes.large) {
                Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(item.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    if (item.description.isNotBlank()) Text(item.description, color = Muted)
                    Text(if (item.canEdit(model.userId)) "Открыть доску" else "Только чтение",
                        color = Accent, style = MaterialTheme.typography.labelLarge)
                }
            }
        }
        item {
            if (adding) {
                OutlinedTextField(name, { name = it.take(200) }, Modifier.fillMaxWidth(), singleLine = true,
                    label = { Text("Название проекта") })
                FlowRow {
                    Button(onClick = { model.createProject(name) }, enabled = !model.busy && name.isNotBlank()) { Text("Создать") }
                    TextButton(onClick = { adding = false }, enabled = !model.busy) { Text("Отмена") }
                }
            } else OutlinedButton(onClick = { adding = true }, enabled = !model.busy, modifier = Modifier.fillMaxWidth()) {
                Text("Новый проект")
            }
        }
    }
}

@Composable
private fun NoticeList(model: Workspace) {
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (model.notices.isEmpty()) item { Text("Пока нет уведомлений", color = Muted) }
        items(model.notices, key = { it.id }) { entry ->
            Surface(onClick = { model.read(entry) }, enabled = !model.busy, shape = MaterialTheme.shapes.medium,
                color = if (entry.read) Color.White else Color(0xFFDCEBF0), modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(14.dp)) {
                    Text(entry.title, fontWeight = FontWeight.SemiBold)
                    Text(entry.body, style = MaterialTheme.typography.bodyMedium, color = Muted)
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Board(model: Workspace) {
    val largeText = LocalDensity.current.fontScale > 1.5f
    val buttons: @Composable () -> Unit = {
        Section.entries.forEach { section ->
            Tab(selected = section == model.section, enabled = !model.busy, onClick = { model.tab(section) },
                modifier = Modifier.heightIn(min = 48.dp).padding(horizontal = 4.dp)) {
                Text(if (section == Section.Mine && !largeText) "Мои" else section.title,
                    style = MaterialTheme.typography.labelMedium, maxLines = 1)
            }
        }
    }
    if (largeText) {
        PrimaryScrollableTabRow(selectedTabIndex = model.section.ordinal, edgePadding = 4.dp, tabs = buttons)
    } else {
        PrimaryTabRow(selectedTabIndex = model.section.ordinal, tabs = buttons)
    }
    when (model.section) {
        Section.Rhythm -> RhythmScreen(model)
        Section.Summary -> SummaryScreen(model)
        else -> BoardTasks(model)
    }
}

@Composable
private fun BoardTasks(model: Workspace) {
    var query by remember(model.project?.id) { mutableStateOf("") }
    val groups = remember(model.tasks, query, model.section, model.userId) {
        model.tasks.filter {
            (model.section != Section.Mine || model.userId in it.assignees) &&
                (it.title.contains(query.trim(), true) || it.description.contains(query.trim(), true))
        }.sortedWith(compareBy<NativeTask> { it.position }.thenBy { it.id }).groupBy { it.statusId }
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        item {
            OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text("Поиск задач") })
            if (model.canEdit && model.columns.isNotEmpty()) {
                TextButton(onClick = model::newTask, enabled = !model.busy) { Text("+ Новая задача") }
            } else if (!model.canEdit) Text("Только чтение", Modifier.padding(vertical = 10.dp), color = Muted)
        }
        model.columns.forEach { status ->
            val rows = groups[status.id].orEmpty()
            item(key = "column-${status.id}") {
                Row(Modifier.padding(vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                    val color = runCatching { Color(status.color.toColorInt()) }.getOrDefault(Accent)
                    Box(Modifier.size(10.dp).clip(MaterialTheme.shapes.small).background(color))
                    Text(status.name, Modifier.weight(1f).padding(horizontal = 10.dp),
                        fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.titleMedium)
                    Text(rows.size.toString(), color = Muted)
                }
            }
            items(rows, key = { it.id }) { task ->
                Surface(shape = MaterialTheme.shapes.medium, modifier = Modifier.fillMaxWidth()
                    .clickable(enabled = !model.busy) { model.openTask(task.id) }) {
                    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(task.title, fontWeight = FontWeight.Medium)
                        Text(priorityLabel(task.priority), color = if (task.priority == "urgent") Color(0xFFAE4029) else Muted,
                            style = MaterialTheme.typography.labelMedium)
                        if (task.blocked.isNotBlank()) Text("Застряла · ${task.blocked}", color = Color(0xFFA54920))
                        if (task.resultText.isNotBlank()) Text(task.resultText, maxLines = 2,
                            overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall, color = Muted)
                    }
                }
            }
        }
    }
}

internal fun priorityLabel(value: String) = when (value) {
    "high" -> "Важная"
    "urgent" -> "Срочная"
    "low" -> "Низкая"
    else -> "Обычная"
}
