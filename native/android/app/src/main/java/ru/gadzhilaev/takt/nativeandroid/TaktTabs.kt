package ru.gadzhilaev.takt.nativeandroid

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun TaktTabs(model: Workspace) {
    val profile = model.screen == Screen.Profile
    val inProject = model.project != null
    val density = LocalDensity.current
    val scale = density.fontScale
    val width = LocalWindowInfo.current.containerSize.width / density.density
    // Flutter keeps the caption inside its own tap target as system text grows.
    val maxScale = (width / (if (inProject) 5 else 2) / 51f).coerceIn(1f, 1.5f)
    val ratio = minOf(scale, maxScale) / scale
    val twoLines = scale > 1.24f && inProject
    val caption = if (twoLines) with(density) { (25f * ratio).sp.toDp() } else 0.dp
    Surface(color = MaterialTheme.colorScheme.surface) {
        Column(Modifier.navigationBarsPadding()) {
            HorizontalDivider(thickness = .5.dp, color = MaterialTheme.colorScheme.outline)
            Row(Modifier.fillMaxWidth().selectableGroup().heightIn(min = if (scale > 1.24f) 72.dp else 56.dp),
                verticalAlignment = Alignment.CenterVertically) {
                @Composable
                fun RowScope.item(label: String, icon: Int, active: Boolean, click: () -> Unit) {
                    val tint = if (active) Accent else Muted
                    Column(Modifier.weight(1f).selectable(selected = active, enabled = !model.busy,
                        role = Role.Tab, onClick = click).heightIn(min = if (scale > 1.24f) 72.dp else 56.dp)
                        .padding(vertical = 5.dp), horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center) {
                        Icon(painterResource(icon), null, Modifier.size(22.dp), tint = tint)
                        Spacer(Modifier.height(4.dp))
                        Text(label, modifier = Modifier.heightIn(min = caption), color = tint, textAlign = TextAlign.Center,
                            maxLines = if (inProject && label == Section.Mine.title) 2 else 1, fontSize = (10.5f * ratio).sp,
                            lineHeight = (12f * ratio).sp, letterSpacing = 0.sp,
                            fontWeight = if (active) FontWeight.Bold else FontWeight.Medium)
                    }
                }
                item("Главная", R.drawable.nav_home, !profile && !inProject) { model.toProjects() }
                if (inProject) {
                    item(Section.Board.title, R.drawable.nav_board, !profile && model.section == Section.Board) {
                        model.tab(Section.Board)
                    }
                    item(Section.Mine.title, R.drawable.nav_mine, !profile && model.section == Section.Mine) {
                        model.tab(Section.Mine)
                    }
                    item(Section.Summary.title, R.drawable.nav_digest, !profile && model.section == Section.Summary) {
                        model.tab(Section.Summary)
                    }
                }
                item("Профиль", R.drawable.nav_profile, profile) { if (!profile) model.openProfile() }
            }
        }
    }
}

@Composable
internal fun ProfileScreen(model: Workspace) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        model.account?.let {
            Text(it.name, style = MaterialTheme.typography.titleMedium)
            Text(it.email, color = Muted)
        }
        if (!model.busy && model.account == null) {
            TextButton(onClick = model::openProfile) { Text("Обновить профиль") }
        }
        TextButton(onClick = model::logout, enabled = !model.busy) {
            Text("Выйти из аккаунта", color = MaterialTheme.colorScheme.error)
        }
    }
}
