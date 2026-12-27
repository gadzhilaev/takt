package ru.gadzhilaev.takt.nativeandroid

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

@Composable
internal fun EmailScreen(model: Workspace) {
    val action = model.action ?: return
    val registering = action == EmailAction.Register
    val verifying = model.recipient.isNotBlank()
    var email by rememberSaveable { mutableStateOf("") }
    var name by rememberSaveable { mutableStateOf("") }
    var password by remember(verifying) { mutableStateOf("") }
    var repeat by remember(verifying) { mutableStateOf("") }
    var passwordVisible by rememberSaveable(verifying) { mutableStateOf(false) }
    var repeatVisible by rememberSaveable(verifying) { mutableStateOf(false) }
    var code by remember { mutableStateOf("") }
    val needsPassword = registering != verifying
    val valid = (!needsPassword || (password.length in 8..128 && password == repeat)) &&
        if (verifying) code.length in 4..12 else email.isNotBlank() && (!registering || name.isNotBlank())

    BackHandler { model.chooseAction(null) }
    key(verifying) {
    Column(Modifier.fillMaxSize().background(authBackground()).verticalScroll(rememberScrollState()).padding(horizontal = 14.dp, vertical = 16.dp),
        horizontalAlignment = androidx.compose.ui.Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center) {
        androidx.compose.foundation.Image(painterResource(R.drawable.takt_logo), contentDescription = "Takt",
            modifier = Modifier.height(40.dp).aspectRatio(425f / 160f))
        Spacer(Modifier.height(18.dp))
        Surface(modifier = Modifier.widthIn(max = 420.dp).fillMaxWidth(), shape = MaterialTheme.shapes.large,
            color = authPanel(),
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)) {
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(if (registering) "Создать аккаунт" else "Восстановить пароль",
                    modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.headlineSmall, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
                if (!verifying) {
                    if (registering) OutlinedTextField(name, { name = it.take(200) },
                        Modifier.fillMaxWidth(), enabled = !model.busy, singleLine = true, label = { Text("Имя") })
                    OutlinedTextField(email, { email = it }, Modifier.fillMaxWidth(), enabled = !model.busy,
                        singleLine = true, label = { Text("Email") },
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email))
                } else {
                    Text("Введите код из письма на ${model.recipient}", color = Muted)
                    OutlinedTextField(code, { code = it.filter(Char::isDigit).take(12) },
                        Modifier.fillMaxWidth(), enabled = !model.busy, singleLine = true, label = { Text("Код из письма") },
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword))
                }
                if (needsPassword) {
                    val keyboard = KeyboardOptions(keyboardType = KeyboardType.Password)
                    OutlinedTextField(password, { password = it.take(128) }, Modifier.fillMaxWidth(), enabled = !model.busy,
                        label = { Text(if (registering) "Пароль" else "Новый пароль") }, singleLine = true,
                        supportingText = { Text("От 8 до 128 символов") },
                        visualTransformation = if (passwordVisible) VisualTransformation.None else PasswordVisualTransformation(),
                        trailingIcon = {
                            IconButton(onClick = { passwordVisible = !passwordVisible }, enabled = !model.busy) {
                                Icon(painterResource(if (passwordVisible) R.drawable.ic_visibility_off else R.drawable.ic_visibility),
                                    contentDescription = if (passwordVisible) "Скрыть пароль" else "Показать пароль")
                            }
                        }, keyboardOptions = keyboard)
                    OutlinedTextField(repeat, { repeat = it.take(128) }, Modifier.fillMaxWidth(), enabled = !model.busy,
                        label = { Text("Повторите пароль") }, singleLine = true,
                        isError = repeat.isNotEmpty() && password != repeat,
                        visualTransformation = if (repeatVisible) VisualTransformation.None else PasswordVisualTransformation(),
                        trailingIcon = {
                            IconButton(onClick = { repeatVisible = !repeatVisible }, enabled = !model.busy) {
                                Icon(painterResource(if (repeatVisible) R.drawable.ic_visibility_off else R.drawable.ic_visibility),
                                    contentDescription = if (repeatVisible) "Скрыть пароль" else "Показать пароль")
                            }
                        }, keyboardOptions = keyboard)
                    if (repeat.isNotEmpty() && password != repeat) Text("Пароли не совпадают", color = MaterialTheme.colorScheme.error)
                }
                Button(onClick = {
                    if (verifying) model.verifyCode(code, password) else model.requestCode(email, name, password)
                }, enabled = valid && !model.busy, modifier = Modifier.fillMaxWidth().heightIn(min = 46.dp)) {
                    Text(if (!verifying) "Получить код" else if (registering) "Подтвердить регистрацию" else "Сменить пароль")
                }
                if (verifying) TextButton(onClick = { model.chooseAction(action); code = "" }, enabled = !model.busy) {
                    Text("Изменить данные или запросить новый код")
                }
                TextButton(onClick = { model.chooseAction(null) }, enabled = !model.busy) { Text("Вернуться ко входу") }
            }
        }
    }
    }
}
