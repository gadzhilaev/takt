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
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ru.gadzhilaev.takt.nativeandroid.feature.pullrefresh.PullRefreshContainer
import ru.gadzhilaev.takt.nativeandroid.feature.board.ui.ProjectColumnsDialog

class MainActivity : ComponentActivity() {
    private val workspace: Workspace by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { TaktNativeApp(workspace) }
        handleCallback(intent)
    }

    override fun onStart() {
        super.onStart()
        workspace.setRealtimeForeground(true)
    }

    override fun onStop() {
        workspace.setRealtimeForeground(false)
        workspace.flushDraft()
        super.onStop()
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

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun TaktNativeApp(model: Workspace) {
    var confirmClose by remember { mutableStateOf(false) }
    var showProject by remember(model.project?.id) { mutableStateOf(false) }
    var showColumns by remember(model.project?.id) { mutableStateOf(false) }
    var pullingRefresh by remember { mutableStateOf(false) }
    val editor = model.editor
    val inBoard = model.screen == Screen.Workspace
    val canBack = inBoard || model.screen == Screen.Notices || model.screen == Screen.Profile
    val title = when {
        editor != null -> if (editor.original == null) "Новая задача" else "Задача"
        inBoard -> model.project?.name ?: "Доска"
        model.screen == Screen.Notices -> "Уведомления"
        model.screen == Screen.Profile -> "Профиль"
        else -> "Takt"
    }
    fun back() {
        when {
            model.busy || model.deletingTaskId != null -> return
            editor?.dirty == true -> confirmClose = true
            editor != null -> model.closeEditor()
            model.screen == Screen.Profile -> model.closeProfile()
            inBoard && model.section != Section.Board -> model.tab(Section.Board)
            else -> model.toProjects()
        }
    }
    BackHandler(enabled = canBack) { back() }
    val screens = key(model.userId, model.project?.id) { rememberSaveableStateHolder() }
    MaterialTheme(colorScheme = taktColors(),
        shapes = Shapes(small = RoundedCornerShape(8.dp), medium = RoundedCornerShape(8.dp), large = RoundedCornerShape(16.dp))) {
        Scaffold(
            modifier = Modifier.imePadding(),
            bottomBar = {
                if (editor == null && (inBoard || model.screen == Screen.Projects || model.screen == Screen.Profile)) {
                    TaktTabs(model)
                }
            },
            topBar = {
                if (model.screen != Screen.Login) TopAppBar(
                    title = {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            androidx.compose.foundation.Image(
                                painterResource(R.drawable.takt_mark), contentDescription = null,
                                modifier = Modifier.size(20.dp)
                            )
                            Spacer(Modifier.width(8.dp))
                            val showDetails = inBoard && editor == null
                            Text(title, maxLines = if (showDetails) 2 else 1, overflow = TextOverflow.Ellipsis,
                                modifier = if (showDetails) Modifier.clickable(onClickLabel = "О проекте") { showProject = true } else Modifier,
                                style = if (showDetails) MaterialTheme.typography.titleSmall.copy(lineHeight = 17.sp)
                                    else MaterialTheme.typography.titleMedium.copy(letterSpacing = (-0.2).sp),
                                fontWeight = FontWeight.SemiBold)
                        }
                    },
                    navigationIcon = {
                        if (canBack) IconButton(onClick = ::back, enabled = !model.busy) {
                            Icon(painterResource(R.drawable.ic_back), contentDescription = "Назад")
                        }
                    },
                    actions = {
                        if (inBoard && model.section == Section.Board && editor == null && model.canEdit) {
                            TextButton(onClick = { showColumns = true }, enabled = !model.busy) { Text("Столбцы") }
                        }
                        if (model.screen == Screen.Projects) {
                            IconButton(onClick = model::reloadProjects, enabled = !model.busy) {
                                Icon(painterResource(R.drawable.ic_refresh), contentDescription = "Обновить")
                            }
                            IconButton(onClick = model::notifications, enabled = !model.busy) {
                                Icon(painterResource(R.drawable.ic_notifications), contentDescription = "Уведомления")
                            }
                        }
                        if (inBoard && editor == null)
                            IconButton(onClick = { model.tab(model.section, true) }, enabled = !model.busy) {
                                Icon(painterResource(R.drawable.ic_refresh), contentDescription = "Обновить")
                            }
                        if (editor != null && model.canEdit) {
                            val enabled = !model.busy && editor.canSubmit(model.columns)
                            val text = if (editor.original == null) "Создать" else "Сохранить"
                            val compact = LocalWindowInfo.current.containerSize.width <
                                with(LocalDensity.current) { (340.dp * fontScale).roundToPx() }
                            if (compact) {
                                IconButton(onClick = model::save, enabled = enabled) {
                                    Icon(painterResource(R.drawable.ic_done), "$text задачу",
                                        tint = if (enabled) Accent else Muted.copy(alpha = 0.45f))
                                }
                            } else {
                                TextButton(onClick = model::save, enabled = enabled) { Text(text) }
                            }
                        }
                    }
                )
            }
        ) { padding ->
            Column(Modifier.fillMaxSize().padding(padding)) {
                if (model.busy && !pullingRefresh) LinearProgressIndicator(Modifier.fillMaxWidth())
                model.error?.let { message ->
                    Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.errorContainer).padding(horizontal = 16.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(message, Modifier.weight(1f), color = MaterialTheme.colorScheme.onErrorContainer, maxLines = 4,
                            overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyMedium)
                        TextButton(onClick = { model.error = null }) { Text("Закрыть") }
                    }
                }
                when (model.screen) {
                    Screen.Restoring -> if (!model.busy) {
                        Button(onClick = model::restore, modifier = Modifier.padding(16.dp)) { Text("Повторить вход") }
                    }
                    Screen.Login -> if (model.action != null) EmailScreen(model) else LoginScreen(model)
                    Screen.Projects -> screens.SaveableStateProvider("projects") { ProjectsScreen(model) { pullingRefresh = it } }
                    Screen.Profile -> ProfileScreen(model)
                    Screen.Notices -> NoticeList(model)
                    Screen.Workspace -> if (editor != null) TaskEditor(model, editor)
                        else screens.SaveableStateProvider(model.section.name) {
                            if (model.section == Section.Board || model.section == Section.Mine) {
                                PullRefreshContainer(enabled = !model.busy, isLoading = { model.busy },
                                    onRefresh = { model.tab(model.section, true) },
                                    onPullingChanged = { pullingRefresh = it }, modifier = Modifier.fillMaxSize()) {
                                    Column(Modifier.fillMaxSize()) { Board(model) }
                                }
                            } else Board(model)
                        }
                }
            }
        }
        if (showProject) model.project?.let { project ->
            AlertDialog(onDismissRequest = { showProject = false }, title = { Text("О проекте") },
                text = {
                    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(project.name, fontWeight = FontWeight.SemiBold)
                        if (project.description.isNotBlank()) Text(project.description)
                        if (project.members.isNotEmpty()) Text("Участники", color = Muted)
                        for (person in project.members) {
                            val role = when (person.role) {
                                "admin" -> "Администратор"
                                "member" -> "Участник"
                                else -> "Наблюдатель"
                            }
                            Text("${person.name} · $role")
                        }
                    }
                }, confirmButton = { TextButton(onClick = { showProject = false }) { Text("Готово") } })
        }
        if (showColumns && model.project != null && model.canEdit) {
            ProjectColumnsDialog(model) { showColumns = false }
        }
        if (confirmClose) {
            AlertDialog(
                onDismissRequest = { confirmClose = false },
                title = { Text("Оставить черновик?") },
                text = {
                    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
                        Text(if (editor?.original == null) "Откройте создание в этом же столбце, чтобы продолжить."
                            else "Правки останутся на этом устройстве до следующего открытия задачи.")
                        TextButton(onClick = { confirmClose = false; model.saveDraftAndClose() }) {
                            Text("Сохранить черновик")
                        }
                        TextButton(onClick = { confirmClose = false; model.discardAndClose() }) {
                            Text("Удалить черновик", color = MaterialTheme.colorScheme.error)
                        }
                    }
                },
                confirmButton = { TextButton(onClick = { confirmClose = false }) { Text("Продолжить") } }
            )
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
    var passwordVisible by rememberSaveable { mutableStateOf(false) }
    val compact = LocalWindowInfo.current.containerSize.height < with(LocalDensity.current) { 670.dp.roundToPx() }
    Column(Modifier.fillMaxSize().background(authBackground()).verticalScroll(rememberScrollState())
        .padding(horizontal = if (compact) 12.dp else 20.dp, vertical = if (compact) 12.dp else 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center) {
        androidx.compose.foundation.Image(
            painterResource(R.drawable.takt_logo), contentDescription = "Takt",
            modifier = Modifier.height(if (compact) 32.dp else 40.dp).aspectRatio(425f / 160f)
        )
        Spacer(Modifier.height(if (compact) 8.dp else 24.dp))
        Surface(
            modifier = Modifier.widthIn(max = 420.dp).fillMaxWidth(),
            shape = MaterialTheme.shapes.large,
            color = authPanel(),
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
        ) {
            Column(Modifier.padding(horizontal = if (compact) 14.dp else 22.dp, vertical = if (compact) 14.dp else 24.dp),
                verticalArrangement = Arrangement.spacedBy(if (compact) 6.dp else 12.dp)) {
                Text("Вход", modifier = Modifier.fillMaxWidth(), textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                    style = MaterialTheme.typography.headlineSmall.copy(letterSpacing = (-0.3).sp),
                    fontWeight = FontWeight.SemiBold)
                Text("Войдите, чтобы открыть доску команды", modifier = Modifier.fillMaxWidth(),
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center, color = Muted,
                    style = MaterialTheme.typography.bodyMedium)
                if (model.methods.password) {
                    if (model.resetCompleted) Text("Пароль изменён. Войдите с новым паролем.", color = Accent)
                    OutlinedTextField(email, { email = it }, Modifier.fillMaxWidth(), enabled = !model.busy,
                        label = { Text("Email") }, singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email),
                        shape = MaterialTheme.shapes.small)
                    OutlinedTextField(password, { password = it }, Modifier.fillMaxWidth(), enabled = !model.busy,
                        label = { Text("Пароль") }, singleLine = true,
                        visualTransformation = if (passwordVisible) androidx.compose.ui.text.input.VisualTransformation.None
                            else PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                        trailingIcon = {
                            IconButton(onClick = { passwordVisible = !passwordVisible }, enabled = !model.busy) {
                                Icon(painterResource(if (passwordVisible) R.drawable.ic_visibility_off else R.drawable.ic_visibility),
                                    contentDescription = if (passwordVisible) "Скрыть пароль" else "Показать пароль")
                            }
                        }, shape = MaterialTheme.shapes.small)
                    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterEnd) {
                        TextButton(onClick = { model.chooseAction(EmailAction.Reset) }, enabled = !model.busy) {
                            Text("Забыли пароль?")
                        }
                    }
                    Button(onClick = { model.login(email, password) }, enabled = !model.busy && email.isNotBlank() && password.isNotBlank(),
                        modifier = Modifier.fillMaxWidth().heightIn(min = 46.dp), shape = MaterialTheme.shapes.small) {
                        Text("Войти")
                    }
                }
                if (model.methods.providers.isNotEmpty()) {
                    if (model.methods.password) Text("или", modifier = Modifier.fillMaxWidth(), textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                        color = Muted, style = MaterialTheme.typography.bodySmall)
                    model.methods.providers.forEach { provider ->
                        OutlinedButton(onClick = { model.beginOAuth(provider) }, enabled = !model.busy,
                            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp), shape = CircleShape,
                            colors = ButtonDefaults.outlinedButtonColors(contentColor = Ink),
                            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 7.dp)) {
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center,
                                verticalAlignment = Alignment.CenterVertically) {
                                androidx.compose.foundation.Image(painterResource(when (provider) {
                                    OAuthProvider.VK -> R.drawable.oauth_vk
                                    OAuthProvider.Yandex -> R.drawable.oauth_yandex
                                }), contentDescription = null, modifier = Modifier.size(22.dp))
                                Spacer(Modifier.width(10.dp))
                                Text("Продолжить с " + provider.label, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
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
        if (model.methods.password) {
            TextButton(onClick = { model.chooseAction(EmailAction.Register) }, enabled = !model.busy,
                modifier = Modifier.padding(top = 4.dp)) {
                Text("Создать аккаунт")
            }
        }
    }
}

@Composable
private fun ProjectsScreen(model: Workspace, onPullingChanged: (Boolean) -> Unit) {
    var adding by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    PullRefreshContainer(enabled = !model.busy, isLoading = { model.busy },
        onRefresh = model::reloadProjects, onPullingChanged = onPullingChanged, modifier = Modifier.fillMaxSize()) {
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(0.dp)) {
        item {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 8.dp, bottom = 4.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text("Мои проекты", Modifier.weight(1f), color = Muted, maxLines = 1,
                    style = MaterialTheme.typography.labelLarge.copy(letterSpacing = 0.2.sp),
                    fontWeight = FontWeight.SemiBold)
                IconButton(onClick = { adding = true }, enabled = !model.busy,
                    modifier = Modifier.semantics { contentDescription = "Создать проект" }) {
                    Text("+", style = MaterialTheme.typography.titleLarge, color = Accent)
                }
            }
        }
        if (model.projectListState == ProjectListState.Unavailable) item {
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("Не удалось обновить проекты", style = MaterialTheme.typography.titleSmall)
                Text(if (model.projects.isEmpty()) "Проверьте соединение и попробуйте ещё раз."
                    else "Показан последний загруженный список.", color = Muted,
                    style = MaterialTheme.typography.bodyMedium)
                Button(onClick = model::reloadProjects, enabled = !model.busy,
                    shape = MaterialTheme.shapes.small) { Text("Повторить") }
            }
        }
        items(model.projects, key = { it.id }) { item ->
            Column {
                Surface(onClick = { model.openProject(item) }, enabled = !model.busy,
                    modifier = Modifier.fillMaxWidth(), color = Color.Transparent) {
                    Row(Modifier.padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 14.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(item.name, style = MaterialTheme.typography.titleMedium.copy(letterSpacing = (-0.2).sp),
                                fontWeight = FontWeight.Medium)
                            if (item.description.isNotBlank()) Text(item.description, color = Muted,
                                style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        }
                        Icon(painterResource(R.drawable.ic_chevron_right), contentDescription = null,
                            tint = Muted, modifier = Modifier.padding(start = 8.dp).size(18.dp))
                    }
                }
            }
        }
        if (model.projects.isEmpty() && model.projectListState == ProjectListState.Ready) item {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("Начните с проекта", style = MaterialTheme.typography.titleMedium)
                Text("Создайте доску, добавьте первую задачу и назначьте исполнителя.", color = Muted)
                Button(onClick = { adding = true }, enabled = !model.busy) { Text("Создать проект") }
            }
        }
    }
    }
    if (adding) {
        AlertDialog(onDismissRequest = { if (!model.busy) adding = false },
            title = { Text("Новый проект") },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    OutlinedTextField(name, { name = it.take(200) }, Modifier.fillMaxWidth(), singleLine = true,
                        enabled = !model.busy, label = { Text("Название проекта") })
                    model.error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    model.createProject(name) { adding = false; name = "" }
                }, enabled = !model.busy && name.isNotBlank()) {
                    Text("Создать")
                }
            },
            dismissButton = { TextButton(onClick = { adding = false }, enabled = !model.busy) { Text("Отмена") } })
    }
}

@Composable
private fun NoticeList(model: Workspace) {
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (model.notices.isEmpty()) item { Text("Пока нет уведомлений", color = Muted) }
        items(model.notices, key = { it.id }) { entry ->
            Surface(onClick = { model.read(entry) }, enabled = !model.busy, shape = MaterialTheme.shapes.medium,
                color = if (entry.read) MaterialTheme.colorScheme.surface else MaterialTheme.colorScheme.secondaryContainer, modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(14.dp)) {
                    Text(entry.title, fontWeight = FontWeight.SemiBold)
                    Text(entry.body, style = MaterialTheme.typography.bodyMedium, color = Muted)
                }
            }
        }
    }
}

@Composable
private fun Board(model: Workspace) {
    when (model.section) {
        Section.Rhythm -> RhythmScreen(model)
        Section.Summary -> SummaryScreen(model)
        else -> BoardTasks(model)
    }
}

internal fun priorityLabel(value: String) = when (value) {
    "high" -> "Важная"
    "urgent" -> "Срочная"
    "low" -> "Низкая"
    else -> "Обычная"
}

@Composable
internal fun NativeTaskCard(task: NativeTask, done: Boolean, enabled: Boolean, project: NativeProject, onClick: () -> Unit) {
    val urgency = when (task.priority) {
        "urgent" -> Color(0xFFC63F3F)
        "high" -> Color(0xFFC47A12)
        else -> Color(0xFF326E8B)
    }
    val dark = isSystemInDarkTheme()
    val badge = if (dark) when (task.priority) {
        "urgent" -> Color(0xFF562D34) to Color(0xFFFFAAAA)
        "high" -> Color(0xFF49391F) to Color(0xFFF9C879)
        else -> Color(0xFF244253) to Color(0xFFA6D7EF)
    } else when (task.priority) {
        "urgent" -> Color(0xFFFCE8E8) to Color(0xFFB53636)
        "high" -> Color(0xFFFFF0D4) to Color(0xFF995B08)
        else -> Color(0xFFE4F0F6) to Color(0xFF326E8B)
    }
    Surface(
        modifier = Modifier.fillMaxWidth().clickable(enabled = enabled, onClick = onClick),
        shape = MaterialTheme.shapes.small,
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)
    ) {
        Row(Modifier.height(IntrinsicSize.Min)) {
            Box(Modifier.width(3.dp).fillMaxHeight().background(urgency))
            Column(Modifier.weight(1f).padding(horizontal = 9.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(verticalAlignment = Alignment.Top) {
                    if (done) {
                        Icon(painterResource(R.drawable.ic_done), contentDescription = "Выполнено",
                            tint = if (dark) Color(0xFF80D9AF) else Color(0xFF2F6B4F), modifier = Modifier.padding(end = 4.dp, top = 1.dp).size(14.dp))
                    }
                    Text(task.title, modifier = Modifier.weight(1f),
                        style = MaterialTheme.typography.bodyMedium.copy(fontSize = 12.5.sp, lineHeight = 16.25.sp,
                            letterSpacing = (-0.12).sp), fontWeight = FontWeight.SemiBold,
                        color = if (done) Muted else Ink)
                }
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Surface(shape = MaterialTheme.shapes.extraLarge, color = badge.first) {
                        Text(priorityLabel(task.priority), Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                            color = badge.second, style = MaterialTheme.typography.labelSmall.copy(fontSize = 11.sp),
                            fontWeight = FontWeight.Medium)
                    }
                    if (task.due.isNotBlank()) Text(task.due.take(10), color = Muted,
                        style = MaterialTheme.typography.labelSmall)
                }
                if (task.blocked.isNotBlank() && !done) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.width(2.dp).heightIn(min = 16.dp).background(Color(0xFFA54920)))
                        Text(task.blocked, Modifier.padding(start = 6.dp), maxLines = 2, overflow = TextOverflow.Ellipsis,
                            color = Muted, style = MaterialTheme.typography.bodySmall)
                    }
                }
                if (task.description.isNotBlank()) Text(task.description, maxLines = 2,
                    overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall,
                    color = Muted)
                if (task.resultText.isNotBlank()) Text(task.resultText, maxLines = 2,
                    overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall, color = Muted)
                val fileCount = task.files.size + task.resultFiles.size
                if (task.assignees.isNotEmpty() || fileCount > 0) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        for (id in task.assignees.take(3)) {
                            val name = project.members.firstOrNull { it.id == id }?.name.orEmpty()
                            if (name.isNotBlank()) {
                                Box(Modifier.clip(CircleShape).background(Color(0xFF315F72)).sizeIn(minWidth = 24.dp, minHeight = 24.dp)
                                    .semantics { contentDescription = name }, contentAlignment = Alignment.Center) {
                                    Text(name.take(1).uppercase(), style = MaterialTheme.typography.labelSmall, color = Color.White)
                                }
                            }
                        }
                        if (task.assignees.size > 3) Text("+${task.assignees.size - 3}", style = MaterialTheme.typography.labelSmall)
                        if (fileCount > 0) Text("Файлы · $fileCount", style = MaterialTheme.typography.labelSmall, color = Muted)
                    }
                }
            }
        }
    }
}
