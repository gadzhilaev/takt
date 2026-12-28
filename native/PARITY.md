# Takt · соответствие Flutter

Каждая строка — самостоятельное действие. Для этапов 0, 10–12 дополнительно указаны проверки и требования плана. Пути указаны от корня проекта. Для дополнений к Flutter файл указывает ближайший сценарий, а требование задано планом.

Статусы `todo` и `partial` означают отсутствие реализации или неполный набор подтверждений. `done` требует всех проверок §1.1 для применимых платформ. Знак — обозначает неприменимую платформу или отсутствие свидетельства. Ограничения владельца отмечены `blocked-user`, причины указаны в [чеклисте](qa/DEVICE_CHECKLIST.md). Для `blocked-tech` указываем обе попытки. Ранее выполненные модульные тесты и отдельные снимки не заменяют полный сценарий.

Android остаётся на minSdk 26, targetSdk 36. У Flutter нижняя граница max(23, минимум SDK Flutter), на локальном SDK это 24. На устройствах API 24–25 обновление недоступно. Известно предупреждение OldTargetApi. iOS поддерживается с 15. Платформенные различия допускаются для системных шрифтов и жеста возврата.


В iOS проверен и `mobile/ios/Runner/SceneDelegate.swift`. Это пустой подкласс FlutterSceneDelegate, без отдельных пользовательских действий.

## 0. Основа

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 00.001 Зафиксировать действия и источники Flutter | `docs/codex-native-plan.md` | done | done | InventoryTests · 483 строки, 58 источников в проверке | Документация |
| 00.002 Разнести компоненты по модулям до 400 строк | `docs/codex-native-plan.md` | done | blocked-tech | 25 Swift, HTTP, типы iOS 15 · A0 | Структура исходников |
| 00.003 Включить CI для веток codex/** | `docs/codex-native-plan.md` | blocked-tech | blocked-tech | actionlint прошёл локально · A0 | Ветка отправлена, включение CI отложено |
| 00.004 Проверять длину файлов в CI | `docs/codex-native-plan.md` | blocked-tech | blocked-tech | Локальный тест порога проходит, включение в CI отложено · A0 | Статическая проверка |
| 00.005 Войти через интерфейс на устройстве с временным сервером | `docs/codex-native-plan.md` | blocked-tech | done | LoginTests · I0, NativeLoginInstrumentedTest · 2 темы | S0 |

**A0.** После разделения Kotlin первая правка восстановила сборку основного кода, но тестовые классы потеряли общие методы. После второй правки общей фикстуры и импортов не разрешился `TokenStore` в `TaktApi.kt`. Незавершённый вариант сохранён отдельно. При первой проверке выше лимита `Workspace.kt` (717), `MainActivity.kt` (511) и `NativeScreenTest.kt` (646). Лимит длины Android пока не соблюдён. Настройка CI для веток codex/** и тест ввода пароля LoginTests.swift сохранены в локальном stash. Ветка отправлена без них, прохождение этих проверок на GitHub не подтверждено.

**I0.** После добавления отсутствующего AppIcon тестовая сборка запустилась. В первом сценарии отправка пароля вместе с Return привела к отказу входа. При раздельном вводе и проверке поля XCUITest сообщил длину 18 из 32 на SE, 23 из 32 на 6,9″ и 9 из 12 на SE. Отправка не состоялась. Причина расхождения между доступным тесту значением защищённого поля и вводом не доказана. Обычный HTTP-вход в Swift прошёл.

**S0.** Локальные снимки в `~/.cache/takt-development-26/parity31/{android,ios}/<устройство>/{light,dark}/`. На Android 13 эмулятор emulator-5582 в обеих темах показал `login.png` и `projects-empty.png`. На iOS только `login.png`. Строка 00.005 описывает работу инструмента. Полная проверка пользовательской авторизации учитывается отдельно в разделе 4.

## 1. Синхронизация и хранение

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 01.001 Подключить WebSocket с авторизацией | `mobile/lib/core/board_realtime.dart` | partial | partial | BoardRealtimeTests, BoardRealtimeTest, SwiftRealtime, LocalServerTest, S1 | board-updated |
| 01.002 Ограничить события выбранным проектом | `mobile/lib/core/board_realtime.dart` | partial | partial | BoardRealtimeTests, BoardRealtimeTest · прямой и вложенный ID | — |
| 01.003 Обновить доску по task.* | `mobile/lib/core/board_realtime.dart` | partial | blocked-tech | S1 обе платформы · HTTP → WS → карточка менее 2 с, W1 | board-updated, board-web |
| 01.004 Обновить столбцы по column.* | `mobile/lib/core/board_realtime.dart` | partial | partial | S1 iOS · фактическое task.columns_changed, column.* в unit | board-reconnected |
| 01.005 Переподключиться с увеличением задержки | `mobile/lib/core/board_realtime.dart` | partial | partial | SwiftRealtime, BoardRealtimeTests, BoardRealtimeTest, S1 iOS | board-reconnected |
| 01.006 Остановить подписку при выходе | `mobile/lib/core/board_realtime.dart` | partial | partial | Контракты сессии, S1 выход после отзыва на iOS | session-expired |
| 01.007 Сохранить список проектов на диске | `mobile/lib/features/board/data/board_local_cache.dart` | partial | blocked-tech | WorkspaceCacheTests, OfflineCacheTest · A1 | projects-offline |
| 01.008 Восстановить проекты без сети | `mobile/lib/features/board/data/board_local_cache.dart` | partial | blocked-tech | S1 iOS · A1 | projects-offline |
| 01.009 Сохранить снимок доски | `mobile/lib/features/board/data/board_local_cache.dart` | partial | blocked-tech | WorkspaceCacheTests, OfflineCacheTest · A1 | board-offline |
| 01.010 Восстановить последнюю доску после холодного старта | `mobile/lib/features/board/data/board_local_cache.dart` | partial | blocked-tech | S1 iOS · завершён процесс и сервер · A1 | board-offline |
| 01.011 Открыть сохранённые «Мои задачи» | `mobile/lib/features/board/data/board_local_cache.dart` | partial | blocked-tech | WorkspaceCacheTests, S1 iOS · A1 | assigned-offline |
| 01.012 Восстановить сохранённые уведомления | `mobile/lib/features/board/data/board_local_cache.dart` | partial | blocked-tech | WorkspaceCacheTests, S1 iOS · A1 | inbox-offline |
| 01.013 Разделить кеш по пользователям | `mobile/lib/features/board/data/board_local_cache.dart` | partial | blocked-tech | WorkspaceCacheTests, OfflineCacheTest · A1 | — |
| 01.014 Удалить данные недоступного проекта | `mobile/lib/features/board/data/board_local_cache.dart` | partial | blocked-tech | Утрата членства и понижение роли · WorkspaceCacheTests, A1 | — |
| 01.015 Очистить кеш при выходе | `mobile/lib/features/board/data/board_local_cache.dart` | partial | blocked-tech | WorkspaceCacheTests, OfflineCacheTest · A1 | — |
| 01.016 Показать кеш до сетевого ответа | `mobile/lib/features/board/cubit/board_cubit.dart` | partial | blocked-tech | S1 iOS · A1 | board-offline |
| 01.017 Обновить в фоне без блокирующего индикатора | `mobile/lib/features/board/cubit/board_cubit.dart` | partial | partial | S1 живое обновление без индикатора | board-updated |
| 01.018 Проверить изменения при возврате из фона | `mobile/lib/features/board/cubit/board_cubit.dart` | partial | partial | S1 iOS · переименование в фоне, возврат на доску | board-resumed |
| 01.019 Обновить проекты вручную | `mobile/lib/features/board/cubit/board_cubit.dart` | partial | partial | S1 iOS · 503 → повтор, Android · жест в NativeBoardInstrumentedTest | projects-recovered, projects-pulled |
| 01.020 Обновить доску вручную | `mobile/lib/features/board/cubit/board_cubit.dart` | partial | partial | S1 iOS · меню после 503 и задержки, Android · жест без WS | board-recovered, board-pulled |
| 01.021 Сохранить предыдущий список при временном сбое | `mobile/lib/features/board/cubit/board_cubit.dart` | partial | partial | S1 iOS и NativeScreenTest · 503 | projects-unavailable |
| 01.022 Повторить запрос проектов после сбоя | `mobile/lib/features/board/cubit/board_cubit.dart` | partial | partial | S1 iOS и NativeScreenTest · повтор | projects-recovered |
| 01.023 Показать отсутствие сети | `mobile/lib/features/board/cubit/board_cubit.dart` | partial | blocked-tech | S1 iOS · A1 | board-offline |
| 01.024 Показать время последнего обновления | `mobile/lib/features/board/cubit/board_cubit.dart` | partial | blocked-tech | S1 iOS · A1 | assigned-offline |
| 01.025 Отбросить запоздалый ответ предыдущей сессии | `mobile/lib/features/board/cubit/board_cubit.dart` | partial | partial | SwiftWorkflow, SessionVersionTest, WorkspaceCacheTests | session-expired |

**S1.** Файлы PNG с именами из таблицы см. в каталоге S0. Для iOS сценарии `board` и `recovery` прошли в обеих темах на SE и 6,9″. Проверены горизонтальная ориентация, разрыв WebSocket, возврат из фона, обновление после 503, задержка ответа 1,5 с, истечение access и отказ в продлении, холодный старт без API, «Мои задачи» и уведомления. Отдельно в `large/` и `type-xl/` — длинные заголовки, 10 исполнителей и 1 000 карточек. На Android в рабочем варианте проверено появление задачи до 2 с на большой доске в обеих темах, включая увеличенный шрифт. В Android проверены также реальные жесты обновления списка и доски при остановленном WS. Отдельная проверка браузерного ввода описана в W1. Для всего раздела ещё не подтверждены все граничные условия §4 и совпадение оформления с Flutter по §1.1. Поэтому строки с неполным набором подтверждений остаются `partial`.

**A1.** Room хранит снимки и проверяет полномочия записи в модульных тестах. При подключении к интерфейсу первая правка выявила несовпадение типов идентификатора сессии, вторая восстановила компиляцию. Затем четыре проверки интерфейса и настройка нового теста завершились ошибкой. Снимок мог вернуть права редактора после перехода в роль наблюдателя и скрыть ошибку загрузки проектов. Сценарий запуска без сети в этой версии проходил на эмуляторе, но из-за регрессий эта версия изолирована и исключена из рабочих исходников. Снимки Android `board-offline` относятся только к ней. Требуются приоритет последней подтверждённой роли, раздельные состояния доступности и обновления, проверка стартового экрана и корректный метод настройки JUnit.

**W1.** В форме проекта [E2E] Playwright в локальном Chrome заполнены название и исполнитель. Задача появилась на iOS менее чем через 2 секунды после команды отправки на SE в светлой теме и на 6,9″ в тёмной. В Android в светлом и повторно в тёмном режиме форма отправилась, однако название не появилось в дереве Compose за 2 секунды. Место задержки не установлено. Для диагностики нужны раздельные замеры от клика до POST, получения WS, GET и показа. Порог не увеличен.

## 2. Доска и задачи

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 02.001 Открыть доску выбранного проекта | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | S1, D2 | move-before, move-after, move-relaunched |
| 02.002 Показать столбцы в заданном порядке | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | S1, D2 | move-before, move-after, move-relaunched |
| 02.003 Перелистнуть столбцы горизонтально | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | S1, D2 | move-before, move-after, move-relaunched |
| 02.004 Вернуться в выбранный столбец из редактора | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | — | — |
| 02.005 Догрузить следующую страницу карточек | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | — | — |
| 02.006 Начать перенос долгим нажатием | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | D2 · BoardMoveTests, BoardMoveTest, UI | move-before, move-after, move-relaunched |
| 02.007 Перенести карточку в другой столбец | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | D2 · BoardMoveTests, BoardMoveTest, UI | move-before, move-after, move-relaunched |
| 02.008 Изменить порядок в одном столбце | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | D2 · BoardMoveTests, BoardMoveTest, reorder | reorder-before, reorder-after, reorder-back |
| 02.009 Перенести в пустой столбец | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | D2 · BoardMoveTests, BoardMoveTest, UI | move-before, move-after, move-relaunched |
| 02.010 Рассчитать позицию между соседями | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | D2 · BoardMoveTests, BoardMoveTest, reorder | reorder-before, reorder-after, reorder-back |
| 02.011 Показать результат переноса сразу | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | D2 · BoardMoveTests, BoardMoveTest, UI | move-before, move-after, move-relaunched |
| 02.012 Откатить только свой неудачный перенос | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | D2 · BoardMoveTests, BoardMoveTest, UI | move-error, move-rollback |
| 02.013 Добавить столбец | `mobile/lib/features/board/presentation/board_page.dart` | partial | blocked-tech | C2 · ColumnSettingsTests, SwiftColumns, ColumnSettingsTest | column-new, column-edited (iOS) |
| 02.014 Отменить добавление столбца | `mobile/lib/features/board/presentation/board_page.dart` | partial | blocked-tech | C2 · ColumnSettingsTests, SwiftColumns, ColumnSettingsTest | column-new, column-edited (iOS) |
| 02.015 Искать по заголовку задачи | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | Q2 · search (1000 задач) | large/search-title, search-description, search-empty, search-closed |
| 02.016 Искать по описанию | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | Q2 · search (1000 задач) | large/search-title, search-description, search-empty, search-closed |
| 02.017 Найти карточку за пределами первой страницы | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | Q2 · search (1000 задач) | large/search-title, search-description, search-empty, search-closed |
| 02.018 Сбросить поиск | `mobile/lib/features/board/presentation/board_page.dart` | partial | partial | Q2 · search (1000 задач) | large/search-title, search-description, search-empty, search-closed |
| 02.019 Перелистнуть к краю при переносе | `mobile/lib/shared/widgets/kanban_drag_edge_scroll.dart` | partial | partial | D2 · BoardMoveTests, BoardMoveTest, UI | move-before, move-after, move-relaunched |
| 02.020 Остановить автопрокрутку при отпускании | `mobile/lib/shared/widgets/kanban_drag_edge_scroll.dart` | partial | partial | D2 · прогон смены столбца | move-after |
| 02.021 Переименовать столбец | `mobile/lib/features/board/data/board_repository.dart` | partial | blocked-tech | C2 · ColumnSettingsTests, SwiftColumns, ColumnSettingsTest | column-new, column-edited (iOS) |
| 02.022 Изменить цвет столбца | `mobile/lib/features/board/data/board_repository.dart` | partial | blocked-tech | C2 · ColumnSettingsTests, SwiftColumns, ColumnSettingsTest | column-new, column-edited (iOS) |
| 02.023 Назначить завершающий столбец | `mobile/lib/features/board/data/board_repository.dart` | partial | blocked-tech | C2 · ColumnSettingsTests, SwiftColumns, ColumnSettingsTest | column-new, column-edited (iOS) |
| 02.024 Снять признак завершения | `mobile/lib/features/board/data/board_repository.dart` | partial | blocked-tech | C2 · ColumnSettingsTests, SwiftColumns, ColumnSettingsTest | — |
| 02.025 Удалить пустой столбец | `mobile/lib/features/board/data/board_repository.dart` | partial | blocked-tech | C2 · ColumnSettingsTests, SwiftColumns, ColumnSettingsTest | — |
| 02.026 Перенести карточки при удалении столбца | `mobile/lib/features/board/data/board_repository.dart` | partial | blocked-tech | C2 · ColumnSettingsTests, SwiftColumns, ColumnSettingsTest | column-confirm, column-deleted (iOS) |
| 02.027 Исключить повторное создание задачи при повторе запроса | `mobile/lib/features/board/data/board_repository.dart` | partial | partial | — | — |
| 02.028 Проверить версию карточки перед сохранением | `mobile/lib/features/board/data/board_repository.dart` | partial | partial | — | — |
| 02.029 Отобразить счётчик карточек | `mobile/lib/shared/widgets/kanban_column.dart` | partial | partial | S1, D2 | move-before, move-after, move-relaunched |
| 02.030 Открыть создание в нужном столбце | `mobile/lib/shared/widgets/kanban_column.dart` | partial | partial | — | — |
| 02.031 Показать пустой столбец | `mobile/lib/shared/widgets/kanban_column.dart` | partial | partial | S1, D2 | move-before, move-after, move-relaunched |
| 02.032 Открыть карточку с доски | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | H2 · history, TaskActivityTests, TaskActivityTest | task-history |
| 02.033 Отобразить название | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | S1, D2, Q2 · 200 символов с эмодзи | large/search-closed, move-before, move-after |
| 02.034 Показать фрагмент описания | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | Q2 · search | large/search-description |
| 02.035 Показать срочность | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | — | — |
| 02.036 Показать исполнителей | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | — | — |
| 02.037 Показать вложения | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | — | — |
| 02.038 Показать итог работы | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | — | — |
| 02.039 Показывать время с момента создания | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | T2 · card | card-blocked, card-deadline |
| 02.040 Фиксировать длительность решения в завершённой задаче | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | T2 · search (задача № 1000) | large/search-completed |
| 02.041 Показать причину блокировки | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | T2 · card | card-blocked, card-deadline |
| 02.042 Показать оставшееся до срока время | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | T2 · card | card-blocked, card-deadline |
| 02.043 Выделить просрочку | `mobile/lib/shared/widgets/task_card.dart` | partial | partial | T2 · card | card-blocked, card-deadline |
| 02.044 Показать только задачи текущего пользователя | `mobile/lib/features/my_tasks/presentation/my_tasks_page.dart` | partial | partial | — | — |
| 02.045 Открыть карточку из личного списка | `mobile/lib/features/my_tasks/presentation/my_tasks_page.dart` | partial | partial | — | — |
| 02.046 Обновить назначенные задачи | `mobile/lib/features/my_tasks/presentation/my_tasks_page.dart` | partial | partial | — | — |
| 02.047 Показать пустой список назначений | `mobile/lib/features/my_tasks/presentation/my_tasks_page.dart` | partial | partial | — | — |
| 02.048 Просмотреть подробности задачи | `mobile/lib/features/board/presentation/task_detail_page.dart` | partial | partial | H2 · history, TaskActivityTests, TaskActivityTest | task-history |
| 02.049 Перейти к редактированию | `mobile/lib/features/board/presentation/task_detail_page.dart` | partial | partial | — | — |
| 02.050 Прочитать карточку без прав на изменение | `mobile/lib/features/board/presentation/task_detail_page.dart` | partial | partial | — | — |
| 02.051 Показать автора задачи | `mobile/lib/features/board/presentation/task_detail_page.dart` | partial | partial | H2 · history, TaskAuthorTest, TaskCreationTests | task-author |
| 02.052 Показать время создания | `mobile/lib/features/board/presentation/task_detail_page.dart` | partial | partial | H2 · history, TaskAuthorTest, TaskCreationTests | task-author |
| 02.053 Запросить удаление своей задачи | `mobile/lib/features/board/presentation/task_detail_page.dart` | partial | partial | H2 · history, GET после отмены и удаления | task-confirm, task-deleted |
| 02.054 Отменить удаление | `mobile/lib/features/board/presentation/task_detail_page.dart` | partial | partial | H2 · history, GET после отмены и удаления | task-confirm, task-deleted |
| 02.055 Подтвердить удаление | `mobile/lib/features/board/presentation/task_detail_page.dart` | partial | partial | H2 · history, GET после отмены и удаления | task-confirm, task-deleted |
| 02.056 Скрыть удаление от чужого пользователя | `mobile/lib/features/board/presentation/task_detail_page.dart` | partial | partial | TaskActivityTests, TaskActivityTest · проверка прав | — |
| 02.057 Обработать уже удалённую карточку | `mobile/lib/features/board/presentation/task_detail_page.dart` | partial | partial | H2 · remote-delete (обе платформы) | task-deleted-elsewhere, task-removed-from-board |
| 02.058 Вернуться из недоступной карточки на главную | `mobile/lib/features/board/presentation/task_detail_page.dart` | partial | partial | H2 · возврат на доску (обе платформы) | task-deleted-elsewhere, task-removed-from-board |
| 02.059 Загрузить историю изменений | `mobile/lib/shared/widgets/task_activity_section.dart` | partial | partial | H2 · history, TaskActivityTests, TaskActivityTest | task-history |
| 02.060 Показать автора и время события | `mobile/lib/shared/widgets/task_activity_section.dart` | partial | partial | H2 · history, TaskActivityTests, TaskActivityTest | task-history |
| 02.061 Показать переход между столбцами | `mobile/lib/shared/widgets/task_activity_section.dart` | partial | partial | H2 · history, TaskActivityTests, TaskActivityTest | task-history |
| 02.062 Создать задачу в начале столбца | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.063 Изменить название | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.064 Проверить обязательное название | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.065 Ввести необязательное описание | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.066 Изменить статус | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.067 Изменить срочность | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.068 Назначить дату | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.069 Выбрать время срока | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.070 Убрать срок | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.071 Сохранить отредактированную задачу | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.072 Запретить двойное сохранение | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.073 Запросить действие при выходе с правками | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.074 Отменить выход из редактора | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.075 Выйти с сохранением черновика | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.076 Отбросить черновик | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.077 Обработать устаревшие правки | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.078 Сохранить независимые изменения коллег | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.079 Выбрать версию спорного поля | `mobile/lib/features/board/presentation/task_form_page.dart` | partial | partial | — | — |
| 02.080 Выбрать исполнителя | `mobile/lib/shared/widgets/assignee_picker_dialog.dart` | partial | partial | — | — |
| 02.081 Выбрать нескольких исполнителей | `mobile/lib/shared/widgets/assignee_picker_dialog.dart` | partial | partial | — | — |
| 02.082 Снять назначение | `mobile/lib/shared/widgets/assignee_picker_dialog.dart` | partial | partial | — | — |
| 02.083 Не допустить пустого списка | `mobile/lib/shared/widgets/assignee_picker_dialog.dart` | partial | partial | — | — |
| 02.084 Учесть удалённого участника | `mobile/lib/shared/widgets/assignee_picker_dialog.dart` | partial | partial | — | — |
| 02.085 Выбрать столбец в краткой форме | `mobile/lib/features/board/presentation/task_sheet.dart` | partial | partial | — | — |
| 02.086 Сохранить изменения из формы задачи | `mobile/lib/features/board/presentation/task_sheet.dart` | partial | partial | — | — |
| 02.087 Сохранить ввод автоматически | `mobile/lib/features/board/data/task_text_draft.dart` | partial | partial | — | — |
| 02.088 Восстановить создание в исходном столбце | `mobile/lib/features/board/data/task_text_draft.dart` | partial | partial | — | — |
| 02.089 Восстановить правку конкретной карточки | `mobile/lib/features/board/data/task_text_draft.dart` | partial | partial | — | — |
| 02.090 Сохранить идентификатор повторного запроса | `mobile/lib/features/board/data/task_text_draft.dart` | partial | partial | — | — |
| 02.091 Очистить черновик после подтверждённого сохранения | `mobile/lib/features/board/data/task_text_draft.dart` | partial | partial | — | — |
| 02.092 Очистить черновики при выходе | `mobile/lib/features/board/data/task_text_draft.dart` | partial | partial | — | — |
| 02.093 Удалить черновики при отзыве прав | `mobile/lib/features/board/data/task_text_draft.dart` | partial | partial | — | — |
| 02.094 Сохранить черновики архивного проекта | `mobile/lib/features/board/data/task_text_draft.dart` | partial | partial | — | — |
| 02.095 Показать результат завершённой задачи | `mobile/lib/features/board/presentation/task_result_section.dart` | partial | partial | — | — |
| 02.096 Добавить текст результата | `mobile/lib/features/board/presentation/task_result_section.dart` | partial | partial | — | — |
| 02.097 Изменить результат | `mobile/lib/features/board/presentation/task_result_section.dart` | partial | partial | — | — |
| 02.098 Отменить изменение результата | `mobile/lib/features/board/presentation/task_result_section.dart` | partial | partial | — | — |
| 02.099 Проверить конфликт записи результата | `mobile/lib/features/board/presentation/task_result_section.dart` | partial | partial | — | — |
| 02.100 Ограничить запись результата после повторного открытия | `mobile/lib/features/board/presentation/task_result_section.dart` | partial | partial | — | — |

**D2.** В сценарии `--scenario drag` iPhone SE и Android 13 прошли удержание, переход через край в пустой соседний столбец, сверку с API, перезапуск, отключение тестового сервера и возврат карточки с сообщением в обеих темах. На Android отдельно проверено попадание в пустой столбец. В обоих клиентах проверен откат без замены всей доски. В сценарии `reorder` проверены жесты снизу вверх и обратно внутри одного столбца, позиции на экране и порядок обеих карточек в API на обеих платформах в двух темах. Нужна отдельная проверка жеста при частичной загрузке. Повторный прогон iOS в обеих темах подтвердил русское сообщение при обрыве связи. Полного покрытия §4 пока нет.

**H2.** На обеих платформах проверены имя автора и местная дата создания. Тесты разделяют «сегодня» и «вчера» в UTC и Токио. В строке автора пока показывается только инициал, загрузка фотографии здесь не реализована. На iPhone SE и Android 13 в обеих темах раскрыта история с двумя переносами, проверены отмена и подтверждение удаления, ответ API и пустая доска после удаления. По правилам Flutter в истории видны переносы и ответы на чек-ин. На обеих платформах получено адресное событие об удалении открытой задачи из второй сессии, проверен возврат к доске без неё. В проверке использовались две сессии одного тестового автора. Ограничения на удаление чужих задач пока проверены только модульными тестами.

**Q2.** На iPhone SE, iPhone 6,9″ и Android 13 в обеих темах найдена карточка № 999 по названию и метке «7351» в описании. Проверены пустая выдача и сброс. На Android первый вариант периодически сообщал о сбое связи, один снимок опередил отрисовку. После разрешения OkHttp восстановить соединение только для чтения страниц задач и ожидания обеих подписей снимки проверены заново. На SE при обычном размере текста и на Android при 200% шрифта длинный заголовок ограничен двумя строками, как во Flutter. UI-тесты находят полный текст и проверяют границы соседней карточки. Полный набор проверок раздела 4 и изменения во время пагинации не закрыты.

**T2.** На iPhone SE и Android 13 в обеих темах проверены ответ «Застряла» через API чек-ина, причина блокировки, просроченный и новый будущий срок. Видно время с создания карточки. Границы интервалов, неизменность длительности после закрытия и местная дата в UTC и Токио проверены модульными тестами. Для задачи № 1000, закрытой два часа назад, UI показывает длительность решения 5 ч. 47 мин. на обеих платформах и в обеих темах. Нет полного набора проверок из раздела 4.

**C2.** На iOS тест `columns` на SE прошёл в обеих темах. Проверены отмена добавления, создание, смена имени, цвета и признака завершения, обязательный выбор назначения и перенос карточки при удалении столбца. В отдельном тесте API проверены снятие признака, даты завершения, удаление пустого столбца. В Android модель и интерфейс компилировались, модульные тесты и lint прошли. Первая правка исправила переход в диалоге, но тест создавал дубликат «На проверке». При второй замене имени и выборе элементов внутри диалога не скомпилировались импорты onNode, onAllNodes и вызов onFirst. Тест ProjectColumnsInstrumentedTest и изменение драйвера сохранены вне рабочего дерева в каталоге S0, подкаталог `column-ui-35`. Android UI столбцов не подтверждён.

## 3. Проекты и участники

**Пауза 28.12.2026.** Проверенный код отправлен в ветку `codex/takt-native-integration`. Приёмка экрана команды остановлена на 03.029. Незавершённые экраны и тесты управления командой, создания проекта iOS и приглашений Android сохранены в локальном stash. Они не засчитываются как реализованные в ветке.

**M3** — отдельный PATCH роли участника сохраняет остальных участников и подписки. Backend проверяет членство и полномочия, отклоняет несовпадение ожидаемой роли с кодом 409. В Swift проверены поиск, изменение и конфликт роли, отклонение и одобрение запроса на выход, вступление и удаление. Подтверждение удаления в UI, два одновременных изменения ролей и проверка экрана на устройстве ещё не завершены.

**P3** — на отдельных iPhone SE и Android 13 проверены права на действия, отмена и подтверждение удаления, выход из проекта коллеги и состояние после выхода. Подтверждение на сервере получено в обоих клиентах. На Android при большой нагрузке один прогон не дождался выхода за 20 секунд, повтор на той же сборке прошёл. В каждой теме проверены пять снимков. Для `done` нужны оставшиеся проверки §4.

**I3** — тест на двух аккаунтах проверяет получателя до и после принятия приглашения, затем открытие доски. iOS SE, светлая и тёмная темы. Передача ссылки в обработчик выполняется в тестовой конфигурации. Системная привязка домена требует [подписанных устройств](qa/DEVICE_CHECKLIST.md).

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 03.001 Открыть список после входа | `mobile/lib/features/projects/presentation/projects_welcome_page.dart` | partial | partial | Сценарии board и projects | projects-empty, board-online |
| 03.002 Обновить список жестом | `mobile/lib/features/projects/presentation/projects_welcome_page.dart` | partial | partial | — | — |
| 03.003 Создать проект | `mobile/lib/features/projects/presentation/projects_welcome_page.dart` | partial | partial | — | — |
| 03.004 Отменить создание | `mobile/lib/features/projects/presentation/projects_welcome_page.dart` | partial | partial | — | — |
| 03.005 Открыть созданный проект | `mobile/lib/features/projects/presentation/projects_welcome_page.dart` | partial | partial | — | — |
| 03.006 Не создать дубль при сбое открытия | `mobile/lib/features/projects/presentation/projects_welcome_page.dart` | partial | partial | — | — |
| 03.007 Открыть выбранный проект | `mobile/lib/features/projects/presentation/projects_welcome_page.dart` | partial | partial | Сценарии board и projects | projects-empty, board-online |
| 03.008 Скрыть архивные проекты | `mobile/lib/features/projects/presentation/projects_welcome_page.dart` | partial | partial | — | — |
| 03.009 Показать число непрочитанных уведомлений | `mobile/lib/features/projects/presentation/projects_welcome_page.dart` | todo | todo | — | — |
| 03.010 Открыть список проектов из главной вкладки | `mobile/lib/shared/widgets/project_hub.dart` | partial | partial | Сценарии board и projects | projects-empty, board-online |
| 03.011 Показать пустое состояние проектов | `mobile/lib/shared/widgets/project_hub.dart` | partial | partial | P3 · ProjectAccessTests, ProjectActionsTest, сценарий projects | project-left |
| 03.012 Показать меню действий проекта | `mobile/lib/shared/widgets/project_actions.dart` | partial | partial | P3 · ProjectAccessTests, ProjectActionsTest, сценарий projects | project-members |
| 03.013 Открыть участников | `mobile/lib/shared/widgets/project_actions.dart` | partial | partial | P3 · ProjectAccessTests, ProjectActionsTest, сценарий projects | project-members |
| 03.014 Показать стек аватаров | `mobile/lib/shared/widgets/project_actions.dart` | todo | partial | P3 · Android, инициалы участников | project-members |
| 03.015 Изменить название проекта | `mobile/lib/shared/widgets/project_actions.dart` | partial | partial | P3 · ProjectAccessTests, ProjectActionsTest, сценарий projects | project-renamed |
| 03.016 Отменить изменение настроек | `mobile/lib/shared/widgets/project_actions.dart` | partial | partial | P3 · ProjectAccessTests, ProjectActionsTest, сценарий projects | project-renamed |
| 03.017 Удалить проект владельцем | `mobile/lib/shared/widgets/project_actions.dart` | partial | partial | P3 · ProjectAccessTests, ProjectActionsTest, сценарий projects | project-delete, project-deleted |
| 03.018 Отменить удаление проекта | `mobile/lib/shared/widgets/project_actions.dart` | partial | partial | P3 · ProjectAccessTests, ProjectActionsTest, сценарий projects | project-delete |
| 03.019 Покинуть проект участником | `mobile/lib/shared/widgets/project_actions.dart` | partial | partial | P3 · ProjectAccessTests, ProjectActionsTest, сценарий projects | project-left |
| 03.020 Отменить выход из проекта | `mobile/lib/shared/widgets/project_actions.dart` | partial | partial | P3 · ProjectAccessTests, ProjectActionsTest, сценарий projects | project-deleted |
| 03.021 Просмотреть список участников | `mobile/lib/features/projects/presentation/project_members_page.dart` | partial | partial | P3 · ProjectAccessTests, ProjectActionsTest, сценарий projects | project-members |
| 03.022 Показать роль участника | `mobile/lib/features/projects/presentation/project_members_page.dart` | partial | partial | P3 · ProjectAccessTests, ProjectActionsTest, сценарий projects | project-members |
| 03.023 Открыть приглашение участника | `mobile/lib/features/projects/presentation/project_members_page.dart` | partial | todo | iOS · интерфейс, нет полного подтверждения на устройстве | — |
| 03.024 Проверить email | `mobile/lib/features/projects/presentation/project_members_page.dart` | partial | todo | iOS · InvitationTests и локальный API двух аккаунтов | — |
| 03.025 Пригласить по email | `mobile/lib/features/projects/presentation/project_members_page.dart` | partial | todo | iOS · InvitationTests и локальный API двух аккаунтов | — |
| 03.026 Создать ссылку на вступление | `mobile/lib/features/projects/presentation/project_members_page.dart` | partial | todo | iOS · InvitationTests и локальный API двух аккаунтов | — |
| 03.027 Скопировать ссылку | `mobile/lib/features/projects/presentation/project_members_page.dart` | partial | todo | iOS · интерфейс, нет полного подтверждения на устройстве | — |
| 03.028 Поделиться через системное меню | `mobile/lib/features/projects/presentation/project_members_page.dart` | partial | todo | iOS · интерфейс, нет полного подтверждения на устройстве | — |
| 03.029 Открыть меню участника | `mobile/lib/features/projects/presentation/project_members_page.dart` | todo | todo | — | — |
| 03.030 Изменить роль участника | `mobile/lib/features/projects/presentation/project_members_page.dart` | partial | todo | TeamTests, test_project_role_patch, SwiftProjects · M3 | — |
| 03.031 Подтвердить удаление участника | `mobile/lib/features/projects/presentation/project_members_page.dart` | todo | todo | — | — |
| 03.032 Отменить удаление участника | `mobile/lib/features/projects/presentation/project_members_page.dart` | todo | todo | — | — |
| 03.033 Одобрить запрос на выход | `mobile/lib/features/projects/presentation/project_members_page.dart` | partial | todo | SwiftProjects · одобрение и утрата доступа · M3 | — |
| 03.034 Отклонить запрос на выход | `mobile/lib/features/projects/presentation/project_members_page.dart` | partial | todo | SwiftProjects · отклонение и повторный запрос · M3 | — |
| 03.035 Загрузить входящие приглашения | `mobile/lib/features/projects/data/projects_repository.dart` | partial | todo | iOS · InvitationTests и локальный API двух аккаунтов | — |
| 03.036 Принять приглашение | `mobile/lib/features/projects/data/projects_repository.dart` | partial | todo | iOS · InvitationTests и локальный API двух аккаунтов | — |
| 03.037 Отклонить приглашение | `mobile/lib/features/projects/data/projects_repository.dart` | partial | todo | iOS · InvitationTests и локальный API двух аккаунтов | — |
| 03.038 Найти пользователя | `mobile/lib/features/projects/data/projects_repository.dart` | partial | todo | SwiftProjects · поиск с исключением участников · M3 | — |
| 03.039 Отправить запрос на выход | `mobile/lib/features/projects/data/projects_repository.dart` | partial | todo | SwiftProjects · запрос от участника · M3 | — |
| 03.040 Загрузить запросы на выход | `mobile/lib/features/projects/data/projects_repository.dart` | partial | todo | SwiftProjects · список для администратора · M3 | — |
| 03.041 Открыть ссылку /invite/{token} | `mobile/lib/core/router.dart` | partial | todo | I3 · InvitationTests, XCUITest invite | invite-preview |
| 03.042 Сохранить приглашение до окончания входа | `mobile/lib/core/router.dart` | partial | todo | I3 · InvitationTests, XCUITest invite | invite-preview |
| 03.043 Показать доску после принятия | `mobile/lib/core/router.dart` | partial | todo | I3 · InvitationTests, XCUITest invite | invite-board |

## 4. Аккаунт и авторизация

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 04.001 Восстановить сохранённую сессию | `mobile/lib/features/auth/presentation/splash_page.dart` | partial | partial | — | — |
| 04.002 Обработать запуск без учётной записи | `mobile/lib/features/auth/presentation/splash_page.dart` | partial | partial | — | — |
| 04.003 Повторить восстановление при временном сбое | `mobile/lib/features/auth/presentation/splash_page.dart` | partial | partial | — | — |
| 04.004 Ввести email | `mobile/lib/features/auth/presentation/login_page.dart` | partial | partial | — | — |
| 04.005 Ввести пароль | `mobile/lib/features/auth/presentation/login_page.dart` | partial | partial | — | — |
| 04.006 Показать и скрыть пароль | `mobile/lib/features/auth/presentation/login_page.dart` | partial | partial | — | — |
| 04.007 Проверить поля входа | `mobile/lib/features/auth/presentation/login_page.dart` | partial | partial | — | — |
| 04.008 Войти с паролем | `mobile/lib/features/auth/presentation/login_page.dart` | partial | partial | — | — |
| 04.009 Сохранить введённый email при ошибке | `mobile/lib/features/auth/presentation/login_page.dart` | partial | partial | — | — |
| 04.010 Открыть регистрацию | `mobile/lib/features/auth/presentation/login_page.dart` | partial | partial | — | — |
| 04.011 Перейти к восстановлению пароля | `mobile/lib/features/auth/presentation/login_page.dart` | partial | partial | — | — |
| 04.012 Ввести имя | `mobile/lib/features/auth/presentation/register_page.dart` | partial | partial | — | — |
| 04.013 Указать email регистрации | `mobile/lib/features/auth/presentation/register_page.dart` | partial | partial | — | — |
| 04.014 Ввести и повторить пароль | `mobile/lib/features/auth/presentation/register_page.dart` | partial | partial | — | — |
| 04.015 Запросить код регистрации | `mobile/lib/features/auth/presentation/register_page.dart` | partial | partial | — | — |
| 04.016 Подтвердить регистрацию кодом | `mobile/lib/features/auth/presentation/register_page.dart` + `mobile/lib/features/auth/data/auth_repository.dart` | partial | partial | — | — |
| 04.017 Обработать неверный код | `mobile/lib/features/auth/presentation/register_page.dart` | partial | partial | — | — |
| 04.018 Вернуться ко входу | `mobile/lib/features/auth/presentation/register_page.dart` | partial | partial | — | — |
| 04.019 Запросить письмо для сброса пароля | `mobile/lib/features/auth/presentation/forgot_password_page.dart` | partial | partial | — | — |
| 04.020 Подтвердить код сброса | `mobile/lib/features/auth/presentation/forgot_password_page.dart` | partial | partial | — | — |
| 04.021 Задать новый пароль после сброса | `mobile/lib/features/auth/presentation/forgot_password_page.dart` | partial | partial | — | — |
| 04.022 Вернуться ко входу после смены | `mobile/lib/features/auth/presentation/forgot_password_page.dart` | partial | partial | — | — |
| 04.023 Задать первый пароль после OAuth | `mobile/lib/features/auth/presentation/forgot_password_page.dart` | todo | todo | — | — |
| 04.024 Загрузить доступные способы входа | `mobile/lib/features/auth/presentation/oauth_buttons.dart` + `mobile/lib/features/auth/data/oauth_models.dart` | partial | partial | — | — |
| 04.025 Перезапросить список провайдеров | `mobile/lib/features/auth/presentation/oauth_buttons.dart` | partial | partial | — | — |
| 04.026 Скрыть недоступные способы | `mobile/lib/features/auth/presentation/oauth_buttons.dart` | partial | partial | — | — |
| 04.027 Начать вход через VK ID | `mobile/lib/features/auth/presentation/oauth_buttons.dart` | partial | partial | — | — |
| 04.028 Начать вход через Яндекс ID | `mobile/lib/features/auth/presentation/oauth_buttons.dart` | partial | partial | — | — |
| 04.029 Начать вход через Apple | `mobile/lib/features/auth/presentation/oauth_buttons.dart` | partial | — | — | — |
| 04.030 Обработать отмену внешнего входа | `mobile/lib/features/auth/presentation/oauth_buttons.dart` | partial | partial | — | — |
| 04.031 Проверить возврат из браузера | `mobile/lib/features/auth/data/oauth_repository.dart` | partial | partial | — | — |
| 04.032 Отклонить устаревший ответ провайдера | `mobile/lib/features/auth/data/oauth_repository.dart` | partial | partial | — | — |
| 04.033 Проверить настоящий вход VK ID | `mobile/lib/features/auth/data/oauth_repository.dart` | blocked-user | blocked-user | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
| 04.034 Проверить настоящий вход Яндекс ID | `mobile/lib/features/auth/data/oauth_repository.dart` | blocked-user | blocked-user | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
| 04.035 Проверить настоящий вход Apple | `mobile/lib/features/auth/data/oauth_repository.dart` | blocked-user | — | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
| 04.036 Обновить истёкший доступ | `mobile/lib/features/auth/cubit/auth_cubit.dart` | partial | partial | — | — |
| 04.037 Вернуть на вход при отзыве сессии | `mobile/lib/features/auth/cubit/auth_cubit.dart` | partial | partial | — | — |
| 04.038 Выйти из аккаунта | `mobile/lib/features/auth/cubit/auth_cubit.dart` | partial | partial | — | — |
| 04.039 Отобразить имя | `mobile/lib/features/profile/presentation/profile_page.dart` | partial | partial | — | — |
| 04.040 Отобразить email | `mobile/lib/features/profile/presentation/profile_page.dart` | partial | partial | — | — |
| 04.041 Открыть редактирование личных данных | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.042 Изменить имя | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.043 Выбрать фото | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.044 Обрезать фото | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.045 Загрузить фото | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.046 Удалить фото | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.047 Сохранить профиль | `mobile/lib/features/profile/presentation/profile_page.dart` + `mobile/lib/features/profile/data/profile_repository.dart` | todo | todo | — | — |
| 04.048 Отменить правку профиля | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.049 Следовать системной теме | `mobile/lib/features/profile/presentation/profile_page.dart` | partial | partial | — | — |
| 04.050 Выбрать светлую тему | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.051 Выбрать тёмную тему | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.052 Вернуть системную тему | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.053 Открыть центр уведомлений из профиля | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.054 Открыть приглашение в проект из профиля | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.055 Открыть поддержку | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.056 Написать в поддержку через почту | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.057 Скопировать email поддержки | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.058 Открыть политику конфиденциальности | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.059 Подтвердить выход | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.060 Загрузить последствия удаления аккаунта | `mobile/lib/features/profile/presentation/profile_page.dart` + `mobile/lib/features/profile/data/account_delete_preview.dart` | todo | todo | — | — |
| 04.061 Показать препятствия удалению | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.062 Подтвердить безвозвратное удаление | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.063 Отменить удаление аккаунта | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.064 Вернуться ко входу после удаления | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 04.065 Показать привязанные способы входа | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | todo | — | — |
| 04.066 Привязать VK ID | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | todo | — | — |
| 04.067 Привязать Яндекс ID | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | todo | — | — |
| 04.068 Привязать Apple | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | — | — | — |
| 04.069 Отвязать VK ID | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | todo | — | — |
| 04.070 Отвязать Яндекс ID | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | todo | — | — |
| 04.071 Отвязать Apple | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | — | — | — |
| 04.072 Защитить последний способ входа | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | todo | — | — |
| 04.073 Ввести текущий пароль | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | todo | — | — |
| 04.074 Проверить повтор нового пароля | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | todo | — | — |
| 04.075 Запросить код смены пароля | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | todo | — | — |
| 04.076 Подтвердить смену пароля кодом | `mobile/lib/features/profile/presentation/sign_in_methods_section.dart` | todo | todo | — | — |

## 5. Уведомления

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 05.001 Открыть ленту из шапки | `mobile/lib/features/notifications/presentation/notifications_page.dart` | partial | partial | — | — |
| 05.002 Показать уведомления | `mobile/lib/features/notifications/presentation/notifications_page.dart` | partial | partial | — | — |
| 05.003 Отметить одно прочитанным | `mobile/lib/features/notifications/presentation/notifications_page.dart` | partial | partial | — | — |
| 05.004 Отметить все прочитанными | `mobile/lib/features/notifications/presentation/notifications_page.dart` | todo | todo | — | — |
| 05.005 Отобрать непрочитанные | `mobile/lib/features/notifications/presentation/notifications_page.dart` | todo | todo | — | — |
| 05.006 Вернуть фильтр «Все» | `mobile/lib/features/notifications/presentation/notifications_page.dart` | todo | todo | — | — |
| 05.007 Загрузить следующую страницу | `mobile/lib/features/notifications/presentation/notifications_page.dart` | partial | todo | — | — |
| 05.008 Показать пустую ленту | `mobile/lib/features/notifications/presentation/notifications_page.dart` | partial | partial | — | — |
| 05.009 Повторить загрузку при ошибке | `mobile/lib/features/notifications/presentation/notifications_page.dart` | todo | todo | — | — |
| 05.010 Перейти к проекту | `mobile/lib/features/notifications/presentation/notifications_page.dart` | partial | partial | — | — |
| 05.011 Перейти к задаче | `mobile/lib/features/notifications/presentation/notifications_page.dart` | partial | partial | — | — |
| 05.012 Перейти к чек-ину | `mobile/lib/features/notifications/presentation/notifications_page.dart` | todo | todo | — | — |
| 05.013 Перейти к сводке | `mobile/lib/features/notifications/presentation/notifications_page.dart` | todo | todo | — | — |
| 05.014 Показать уведомление внутри приложения | `mobile/lib/shared/widgets/notification_toast_host.dart` | todo | todo | — | — |
| 05.015 Не повторять уже показанное событие | `mobile/lib/shared/widgets/notification_toast_host.dart` | todo | todo | — | — |
| 05.016 Открыть карточку по всплывающему уведомлению | `mobile/lib/shared/widgets/notification_toast_host.dart` | todo | todo | — | — |
| 05.017 Объяснить пользу уведомлений | `mobile/lib/features/auth/presentation/notifications_intro_page.dart` | todo | todo | — | — |
| 05.018 Запросить системное разрешение | `mobile/lib/features/auth/presentation/notifications_intro_page.dart` | todo | todo | — | — |
| 05.019 Отложить включение | `mobile/lib/features/auth/presentation/notifications_intro_page.dart` | todo | todo | — | — |
| 05.020 Сохранить отказ | `mobile/lib/features/auth/presentation/notifications_intro_page.dart` | todo | todo | — | — |
| 05.021 Зарегистрировать устройство | `mobile/lib/features/notifications/data/notifications_repository.dart` | todo | todo | — | — |
| 05.022 Обновить токен | `mobile/lib/features/notifications/data/notifications_repository.dart` | todo | todo | — | — |
| 05.023 Не дублировать получателя | `mobile/lib/features/notifications/data/notifications_repository.dart` | todo | todo | — | — |
| 05.024 Удалить регистрацию при выходе | `mobile/lib/features/notifications/data/notifications_repository.dart` | todo | todo | — | — |
| 05.025 Показать состояние Push | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 05.026 Включить Push | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 05.027 Отключить Push | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 05.028 Открыть системные настройки после отказа | `mobile/lib/features/profile/presentation/profile_page.dart` | todo | todo | — | — |
| 05.029 Связать APNs с регистрацией устройства | `mobile/lib/core/push/fcm_bootstrap.dart` | todo | — | — | — |
| 05.030 Создать канал FCM | `mobile/lib/core/push/fcm_bootstrap.dart` | — | todo | — | — |
| 05.031 Запросить POST_NOTIFICATIONS | `mobile/lib/core/push/fcm_bootstrap.dart` | — | todo | — | — |
| 05.032 Получить событие в открытом приложении | `mobile/lib/core/push/fcm_bootstrap.dart` | todo | todo | — | — |
| 05.033 Открыть задачу из системного уведомления | `mobile/lib/core/push/fcm_bootstrap.dart` | todo | todo | — | — |
| 05.034 Открыть чек-ин из системного уведомления | `mobile/lib/core/push/fcm_bootstrap.dart` | todo | todo | — | — |
| 05.035 Обработать переход после холодного старта | `mobile/lib/core/push/fcm_bootstrap.dart` | todo | todo | — | — |
| 05.036 Проверить фоновую доставку | `mobile/lib/core/push/fcm_bootstrap.dart` | blocked-user | blocked-user | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
| 05.037 Проверить доставку на заблокированный экран | `mobile/lib/core/push/fcm_bootstrap.dart` | blocked-user | blocked-user | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
| 05.038 Зарегистрировать категории ответов | `mobile/ios/Runner/AppDelegate.swift` | todo | — | — | — |
| 05.039 Отправить «Сделал» из уведомления | `mobile/ios/Runner/AppDelegate.swift` | todo | — | — | — |
| 05.040 Отправить «В работе» из уведомления | `mobile/ios/Runner/AppDelegate.swift` | todo | — | — | — |
| 05.041 Ответить «Застрял» с текстом | `mobile/ios/Runner/AppDelegate.swift` | todo | — | — | — |
| 05.042 Открыть чек-ин из действия | `mobile/ios/Runner/AppDelegate.swift` | todo | — | — | — |
| 05.043 Раскрыть системное уведомление с действиями | `mobile/ios/Runner/AppDelegate.swift` | blocked-user | — | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
| 05.044 Отправить «Сделал» из уведомления | `mobile/lib/core/push/checkin_push.dart` | — | todo | — | — |
| 05.045 Отправить «В работе» из уведомления | `mobile/lib/core/push/checkin_push.dart` | — | todo | — | — |
| 05.046 Ввести причину блокировки из уведомления | `mobile/lib/core/push/checkin_push.dart` | — | todo | — | — |
| 05.047 Отклонить устаревший ответ | `mobile/lib/core/push/checkin_push.dart` | todo | todo | — | — |
| 05.048 Раскрыть кнопки системного уведомления | `mobile/lib/core/push/checkin_push.dart` | — | blocked-user | [Устройство](qa/DEVICE_CHECKLIST.md) | — |

## 6. Вложения

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 06.001 Выбрать вложения до создания | `mobile/lib/features/board/presentation/task_form_page.dart` | todo | todo | — | — |
| 06.002 Удалить выбранный файл из формы | `mobile/lib/features/board/presentation/task_form_page.dart` | todo | todo | — | — |
| 06.003 Загрузить файлы после создания без повторного POST | `mobile/lib/features/board/presentation/task_form_page.dart` | todo | todo | — | — |
| 06.004 Показать число файлов для повторного выбора после восстановления | `mobile/lib/features/board/presentation/task_form_page.dart` | todo | todo | — | — |
| 06.005 Показать список файлов задания | `mobile/lib/shared/widgets/task_attachments_section.dart` | partial | partial | — | — |
| 06.006 Показать список файлов результата | `mobile/lib/shared/widgets/task_attachments_section.dart` | partial | partial | — | — |
| 06.007 Добавить файл задания | `mobile/lib/shared/widgets/task_attachments_section.dart` | partial | partial | — | — |
| 06.008 Добавить файл результата | `mobile/lib/shared/widgets/task_attachments_section.dart` | partial | partial | — | — |
| 06.009 Выбрать несколько файлов | `mobile/lib/shared/widgets/task_attachments_section.dart` | todo | todo | — | — |
| 06.010 Ограничить размер одного файла | `mobile/lib/shared/widgets/task_attachments_section.dart` | todo | todo | — | — |
| 06.011 Показать ошибку превышения размера | `mobile/lib/shared/widgets/task_attachments_section.dart` | todo | todo | — | — |
| 06.012 Показать миниатюру изображения | `mobile/lib/shared/widgets/task_attachments_section.dart` | todo | todo | — | — |
| 06.013 Открыть фото на весь экран | `mobile/lib/shared/widgets/task_attachments_section.dart` | todo | todo | — | — |
| 06.014 Открыть документ внешним приложением | `mobile/lib/shared/widgets/task_attachments_section.dart` | todo | todo | — | — |
| 06.015 Скачать один оригинал | `mobile/lib/shared/widgets/task_attachments_section.dart` | partial | partial | — | — |
| 06.016 Скачать ZIP задания | `mobile/lib/shared/widgets/task_attachments_section.dart` | partial | partial | — | — |
| 06.017 Скачать ZIP результата | `mobile/lib/shared/widgets/task_attachments_section.dart` | partial | partial | — | — |
| 06.018 Выбрать место сохранения | `mobile/lib/shared/widgets/task_attachments_section.dart` | partial | partial | — | — |
| 06.019 Показать прогресс загрузки | `mobile/lib/shared/widgets/task_attachments_section.dart` | todo | todo | — | — |
| 06.020 Показать прогресс скачивания | `mobile/lib/shared/widgets/task_attachments_section.dart` | todo | todo | — | — |
| 06.021 Отменить загрузку | `mobile/lib/shared/widgets/task_attachments_section.dart` | todo | todo | — | — |
| 06.022 Отменить скачивание | `mobile/lib/shared/widgets/task_attachments_section.dart` | todo | todo | — | — |
| 06.023 Повторить прерванную передачу | `mobile/lib/shared/widgets/task_attachments_section.dart` | todo | todo | — | — |
| 06.024 Подтвердить удаление вложения | `mobile/lib/shared/widgets/task_attachments_section.dart` | partial | partial | — | — |
| 06.025 Отменить удаление вложения | `mobile/lib/shared/widgets/task_attachments_section.dart` | partial | partial | — | — |
| 06.026 Сохранить успешные вложения при частичной ошибке | `mobile/lib/features/board/data/attachment_merge.dart` | todo | todo | — | — |
| 06.027 Сохранить правки карточки при обновлении вложений | `mobile/lib/features/board/data/attachment_merge.dart` | partial | partial | — | — |

## 7. Первый запуск и Ритм

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 07.001 Открыть экран знакомства с чек-ином | `mobile/lib/features/onboarding/onboarding_page.dart` | todo | todo | — | — |
| 07.002 Показать пример сводки | `mobile/lib/features/onboarding/onboarding_page.dart` + `mobile/lib/features/onboarding/onboarding_illustrations.dart` | todo | todo | — | — |
| 07.003 Показать пример виджета | `mobile/lib/features/onboarding/onboarding_page.dart` | todo | — | — | — |
| 07.004 Показать пример действий Push | `mobile/lib/features/onboarding/onboarding_page.dart` | — | todo | — | — |
| 07.005 Пролистнуть обучающие экраны | `mobile/lib/features/onboarding/onboarding_page.dart` | todo | todo | — | — |
| 07.006 Нажать «Далее» | `mobile/lib/features/onboarding/onboarding_page.dart` | todo | todo | — | — |
| 07.007 Пропустить обучение | `mobile/lib/features/onboarding/onboarding_page.dart` | todo | todo | — | — |
| 07.008 Завершить кнопкой «Начать» | `mobile/lib/features/onboarding/onboarding_page.dart` | todo | todo | — | — |
| 07.009 Открыть подсказку установки виджета | `mobile/lib/features/onboarding/onboarding_page.dart` | todo | — | — | — |
| 07.010 Запомнить прохождение обучения | `mobile/lib/features/onboarding/onboarding_controller.dart` | todo | todo | — | — |
| 07.011 Запомнить первый ответ на чек-ин | `mobile/lib/features/onboarding/onboarding_controller.dart` | todo | todo | — | — |
| 07.012 Показать подсказку после первого ответа | `mobile/lib/features/onboarding/widget_tip_card.dart` | todo | todo | — | — |
| 07.013 Закрыть подсказку навсегда | `mobile/lib/features/onboarding/widget_tip_card.dart` | todo | todo | — | — |
| 07.014 Показать сегодняшние вопросы на главной | `mobile/lib/features/rhythm/presentation/checkin_banner.dart` | todo | todo | — | — |
| 07.015 Показать баннер на доске | `mobile/lib/features/rhythm/presentation/checkin_banner.dart` | todo | todo | — | — |
| 07.016 Показать баннер в «Моих задачах» | `mobile/lib/features/rhythm/presentation/checkin_banner.dart` | todo | todo | — | — |
| 07.017 Перейти к вопросам с баннера | `mobile/lib/features/rhythm/presentation/checkin_banner.dart` | todo | todo | — | — |
| 07.018 Обновить баннер после возврата | `mobile/lib/features/rhythm/presentation/checkin_banner.dart` | todo | todo | — | — |
| 07.019 Показать предложение включить Ритм | `mobile/lib/features/rhythm/presentation/rhythm_enable_card.dart` | todo | todo | — | — |
| 07.020 Открыть настройки по предложению | `mobile/lib/features/rhythm/presentation/rhythm_enable_card.dart` | todo | todo | — | — |
| 07.021 Включить ежедневный чек-ин | `mobile/lib/features/rhythm/presentation/rhythm_settings_card.dart` | todo | todo | — | — |
| 07.022 Выключить чек-ин | `mobile/lib/features/rhythm/presentation/rhythm_settings_card.dart` | todo | todo | — | — |
| 07.023 Изменить время | `mobile/lib/features/rhythm/presentation/rhythm_settings_card.dart` | todo | todo | — | — |
| 07.024 Выбрать часовой пояс | `mobile/lib/features/rhythm/presentation/rhythm_settings_card.dart` | todo | todo | — | — |
| 07.025 Задать дни недели | `mobile/lib/features/rhythm/presentation/rhythm_settings_card.dart` + `mobile/lib/features/rhythm/data/rhythm_options.dart` | todo | todo | — | — |
| 07.026 Открыть текущий чек-ин | `mobile/lib/features/rhythm/presentation/checkin_page.dart` | partial | partial | — | — |
| 07.027 Запустить чек-ин вручную | `mobile/lib/features/rhythm/presentation/checkin_page.dart` | partial | partial | — | — |
| 07.028 Отметить «Сделал» | `mobile/lib/features/rhythm/presentation/checkin_page.dart` | partial | partial | — | — |
| 07.029 Ответить «В работе» | `mobile/lib/features/rhythm/presentation/checkin_page.dart` | partial | partial | — | — |
| 07.030 Ответить «Застрял» | `mobile/lib/features/rhythm/presentation/checkin_page.dart` | partial | partial | — | — |
| 07.031 Указать причину блокировки | `mobile/lib/features/rhythm/presentation/checkin_page.dart` | partial | partial | — | — |
| 07.032 Изменить ответ до отправки | `mobile/lib/features/rhythm/presentation/checkin_page.dart` | partial | partial | — | — |
| 07.033 Отправить ответы | `mobile/lib/features/rhythm/presentation/checkin_page.dart` + `mobile/lib/features/rhythm/data/rhythm_repository.dart` | partial | partial | — | — |
| 07.034 Обновить доску после ответов | `mobile/lib/features/rhythm/presentation/checkin_page.dart` | partial | partial | — | — |
| 07.035 Показать отсутствие вопросов | `mobile/lib/features/rhythm/presentation/checkin_page.dart` | partial | partial | — | — |
| 07.036 Показать завершённый опрос | `mobile/lib/features/rhythm/presentation/checkin_page.dart` + `mobile/lib/features/rhythm/data/rhythm_models.dart` | partial | partial | — | — |
| 07.037 Изменить еженедельную рассылку | `mobile/lib/features/digest/presentation/digest_settings_card.dart` | todo | todo | — | — |
| 07.038 Изменить ежедневную рассылку | `mobile/lib/features/digest/presentation/digest_settings_card.dart` | todo | todo | — | — |
| 07.039 Выбрать время отправки | `mobile/lib/features/digest/presentation/digest_settings_card.dart` | todo | todo | — | — |
| 07.040 Открыть сводку | `mobile/lib/features/digest/presentation/digest_page.dart` | partial | partial | — | — |
| 07.041 Выбрать день | `mobile/lib/features/digest/presentation/digest_page.dart` | partial | partial | — | — |
| 07.042 Выбрать неделю | `mobile/lib/features/digest/presentation/digest_page.dart` | partial | partial | — | — |
| 07.043 Выбрать месяц | `mobile/lib/features/digest/presentation/digest_page.dart` | partial | partial | — | — |
| 07.044 Показать выполненные задачи | `mobile/lib/features/digest/presentation/digest_page.dart` | partial | partial | — | — |
| 07.045 Показать заблокированные задачи | `mobile/lib/features/digest/presentation/digest_page.dart` | partial | partial | — | — |
| 07.046 Показать ближайшие сроки | `mobile/lib/features/digest/presentation/digest_page.dart` | partial | partial | — | — |
| 07.047 Показать просроченные задачи | `mobile/lib/features/digest/presentation/digest_page.dart` | partial | partial | — | — |
| 07.048 Показать узкое место | `mobile/lib/features/digest/presentation/digest_page.dart` | partial | todo | — | — |
| 07.049 Показать участие в чек-ине | `mobile/lib/features/digest/presentation/digest_page.dart` + `mobile/lib/features/digest/data/digest_models.dart` | partial | partial | — | — |
| 07.050 Перейти к задаче | `mobile/lib/features/digest/presentation/digest_page.dart` | partial | partial | — | — |
| 07.051 Подписаться на сводку | `mobile/lib/features/digest/presentation/digest_page.dart` + `mobile/lib/features/digest/data/digest_repository.dart` | partial | partial | — | — |
| 07.052 Отписаться от сводки | `mobile/lib/features/digest/presentation/digest_page.dart` | partial | partial | — | — |
| 07.053 Объяснить пустую сводку | `mobile/lib/features/digest/presentation/digest_page.dart` | todo | todo | — | — |

## 8. Виджеты и системные действия

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 08.001 Опубликовать снимок доски | `mobile/lib/features/widget_sync/widget_sync.dart` | todo | todo | — | — |
| 08.002 Сортировать задачи виджета по приоритету | `mobile/lib/features/widget_sync/widget_sync.dart` | todo | todo | — | — |
| 08.003 Обновить снимок чек-ина | `mobile/lib/features/widget_sync/widget_sync.dart` | todo | todo | — | — |
| 08.004 Очистить снимки после выхода | `mobile/lib/features/widget_sync/widget_sync.dart` | todo | todo | — | — |
| 08.005 Открыть задачу по ссылке виджета | `mobile/lib/features/widget_sync/widget_sync.dart` | todo | todo | — | — |
| 08.006 Открыть доску по ссылке | `mobile/lib/features/widget_sync/widget_sync.dart` | todo | todo | — | — |
| 08.007 Открыть «Мои задачи» по ссылке | `mobile/lib/features/widget_sync/widget_sync.dart` | todo | todo | — | — |
| 08.008 Выбрать проект для экземпляра виджета | `mobile/ios/TaktHomeWidget/TaktHomeWidget.swift` | todo | — | — | — |
| 08.009 Выбрать режим «Мои задачи» | `mobile/ios/TaktHomeWidget/TaktHomeWidget.swift` | todo | — | — | — |
| 08.010 Включить все задачи проекта | `mobile/ios/TaktHomeWidget/TaktHomeWidget.swift` | todo | — | — | — |
| 08.011 Показать список на домашнем экране | `mobile/ios/TaktHomeWidget/TaktHomeWidget.swift` | todo | — | — | — |
| 08.012 Показать задачи на экране блокировки | `mobile/ios/TaktHomeWidget/TaktHomeWidget.swift` | todo | — | — | — |
| 08.013 Перейти на доску из виджета | `mobile/ios/TaktHomeWidget/TaktHomeWidget.swift` | todo | — | — | — |
| 08.014 Перейти в задачу из виджета | `mobile/ios/TaktHomeWidget/TaktHomeWidget.swift` | todo | — | — | — |
| 08.015 Обновить временную шкалу | `mobile/ios/TaktHomeWidget/TaktHomeWidget.swift` | todo | — | — | — |
| 08.016 Добавить виджет задач на экран | `mobile/ios/TaktHomeWidget/TaktHomeWidget.swift` | blocked-user | — | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
| 08.017 Показать вопросы чек-ина | `mobile/ios/TaktHomeWidget/TaktCheckinWidget.swift` | todo | — | — | — |
| 08.018 Отметить «Сделал» на iOS 17 | `mobile/ios/TaktHomeWidget/TaktCheckinWidget.swift` | todo | — | — | — |
| 08.019 Обновить отметку после успешного ответа | `mobile/ios/TaktHomeWidget/TaktCheckinWidget.swift` | todo | — | — | — |
| 08.020 Скрыть устаревший чек-ин | `mobile/ios/TaktHomeWidget/TaktCheckinWidget.swift` | todo | — | — | — |
| 08.021 Показать строчный виджет блокировки | `mobile/ios/TaktHomeWidget/TaktCheckinWidget.swift` | todo | — | — | — |
| 08.022 Показать круговой прогресс | `mobile/ios/TaktHomeWidget/TaktCheckinWidget.swift` | todo | — | — | — |
| 08.023 Показать прямоугольный виджет | `mobile/ios/TaktHomeWidget/TaktCheckinWidget.swift` | todo | — | — | — |
| 08.024 Открыть чек-ин нажатием | `mobile/ios/TaktHomeWidget/TaktCheckinWidget.swift` | todo | — | — | — |
| 08.025 Добавить интерактивный виджет | `mobile/ios/TaktHomeWidget/TaktCheckinWidget.swift` | blocked-user | — | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
| 08.026 Включить Live Activity в профиле | `mobile/ios/Runner/TaktLiveActivity.swift` | todo | — | — | — |
| 08.027 Показать текущий чек-ин | `mobile/ios/Runner/TaktLiveActivity.swift` | todo | — | — | — |
| 08.028 Показать ближайший срок | `mobile/ios/Runner/TaktLiveActivity.swift` | todo | — | — | — |
| 08.029 Обновить активность | `mobile/ios/Runner/TaktLiveActivity.swift` | todo | — | — | — |
| 08.030 Завершить активность | `mobile/ios/Runner/TaktLiveActivity.swift` | todo | — | — | — |
| 08.031 Отобразить активность на заблокированном экране | `mobile/ios/Runner/TaktActivityAttributes.swift` | todo | — | — | — |
| 08.032 Открыть связанный экран | `mobile/ios/Runner/TaktActivityAttributes.swift` | todo | — | — | — |
| 08.033 Показать компактный Dynamic Island | `mobile/ios/Runner/TaktActivityAttributes.swift` | todo | — | — | — |
| 08.034 Показать минимальный Dynamic Island | `mobile/ios/Runner/TaktActivityAttributes.swift` | todo | — | — | — |
| 08.035 Раскрыть Dynamic Island | `mobile/ios/Runner/TaktActivityAttributes.swift` | todo | — | — | — |
| 08.036 Начать чек-ин голосовой командой | `mobile/ios/Runner/TaktAppIntents.swift` | todo | — | — | — |
| 08.037 Озвучить задачи на сегодня | `mobile/ios/Runner/TaktAppIntents.swift` | todo | — | — | — |
| 08.038 Открыть сводку нужного проекта | `mobile/ios/Runner/TaktAppIntents.swift` | todo | — | — | — |
| 08.039 Настроить проект отдельно для каждого виджета | `mobile/android/app/src/main/kotlin/ru/gadzhilaev/takt/TaktWidgetConfigActivity.kt` | — | todo | — | — |
| 08.040 Выбрать все задачи | `mobile/android/app/src/main/kotlin/ru/gadzhilaev/takt/TaktWidgetConfigActivity.kt` | — | todo | — | — |
| 08.041 Выбрать мои задачи | `mobile/android/app/src/main/kotlin/ru/gadzhilaev/takt/TaktWidgetConfigActivity.kt` | — | todo | — | — |
| 08.042 Отрисовать малый виджет | `mobile/android/app/src/main/kotlin/ru/gadzhilaev/takt/TaktWidgetProvider.kt` | — | todo | — | — |
| 08.043 Отрисовать средний виджет | `mobile/android/app/src/main/kotlin/ru/gadzhilaev/takt/TaktWidgetProvider.kt` | — | todo | — | — |
| 08.044 Отрисовать большой виджет | `mobile/android/app/src/main/kotlin/ru/gadzhilaev/takt/TaktWidgetProvider.kt` | — | todo | — | — |
| 08.045 Открыть выбранную доску | `mobile/android/app/src/main/kotlin/ru/gadzhilaev/takt/TaktWidgetProvider.kt` | — | todo | — | — |
| 08.046 Открыть карточку из виджета | `mobile/android/app/src/main/kotlin/ru/gadzhilaev/takt/TaktWidgetProvider.kt` | — | todo | — | — |
| 08.047 Обновить при смене размера | `mobile/android/app/src/main/kotlin/ru/gadzhilaev/takt/TaktWidgetProvider.kt` | — | todo | — | — |
| 08.048 Добавить виджет чек-ина по плану | `mobile/android/app/src/main/kotlin/ru/gadzhilaev/takt/TaktWidgetProvider.kt` | — | todo | — | — |
| 08.049 Установить виджет на рабочий стол | `mobile/android/app/src/main/kotlin/ru/gadzhilaev/takt/TaktWidgetProvider.kt` | — | blocked-user | [Устройство](qa/DEVICE_CHECKLIST.md) | — |

## 9. Навигация и внешний вид

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 09.001 Открыть главную вкладку | `mobile/lib/features/shell/app_shell.dart` | partial | partial | — | — |
| 09.002 Открыть доску из нижней панели | `mobile/lib/features/shell/app_shell.dart` | partial | partial | — | — |
| 09.003 Открыть «Мои задачи» из нижней панели | `mobile/lib/features/shell/app_shell.dart` | partial | partial | — | — |
| 09.004 Открыть сводку из нижней панели | `mobile/lib/features/shell/app_shell.dart` | partial | partial | — | — |
| 09.005 Открыть профиль из нижней панели | `mobile/lib/features/shell/app_shell.dart` | partial | partial | — | — |
| 09.006 Скрыть вкладки проекта вне доски | `mobile/lib/features/shell/app_shell.dart` | partial | partial | — | — |
| 09.007 Сохранить шапку при переходе между вкладками | `mobile/lib/features/shell/app_shell.dart` | todo | todo | — | — |
| 09.008 Вернуться жестом от левого края | `mobile/lib/shared/widgets/swipe_back_edge.dart` | todo | todo | — | — |
| 09.009 Анимировать переход между вкладками | `mobile/lib/features/shell/sliding_branch_stack.dart` | todo | todo | — | — |
| 09.010 Показать выбранный раздел | `mobile/lib/features/shell/takt_bottom_nav.dart` | partial | partial | — | — |
| 09.011 Отобразить подписи на узком экране | `mobile/lib/features/shell/takt_bottom_nav.dart` | partial | partial | — | — |
| 09.012 Открыть выбор проекта | `mobile/lib/shared/widgets/project_picker_sheet.dart` | todo | todo | — | — |
| 09.013 Переключить активный проект | `mobile/lib/shared/widgets/project_picker_sheet.dart` | todo | todo | — | — |
| 09.014 Показать фото участника | `mobile/lib/shared/widgets/user_avatar.dart` | todo | todo | — | — |
| 09.015 Показать инициал без фото | `mobile/lib/shared/widgets/user_avatar.dart` | partial | partial | — | — |
| 09.016 Сверить цвета и типографику | `mobile/lib/core/theme.dart` | todo | todo | — | — |
| 09.017 Сверить размеры элементов и отступы | `mobile/lib/core/theme.dart` | todo | todo | — | — |
| 09.018 Проверить крупный шрифт и поворот | `mobile/lib/core/theme.dart` | todo | todo | — | — |
| 09.019 Сравнить девять экранов в светлой теме | `mobile/lib/core/theme.dart` | todo | todo | — | — |
| 09.020 Сравнить девять экранов в тёмной теме | `mobile/lib/core/theme.dart` | todo | todo | — | — |
| 09.021 Собрать страницу сравнения | `mobile/lib/core/theme.dart` | todo | todo | — | — |

## 10. Обновление поверх Flutter

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 10.001 Перенести access из Flutter | `mobile/lib/core/token_storage.dart` | todo | todo | — | — |
| 10.002 Перенести refresh | `mobile/lib/core/token_storage.dart` | todo | todo | — | — |
| 10.003 Сохранить device_id | `mobile/lib/core/token_storage.dart` | todo | todo | — | — |
| 10.004 Удалить прежние записи только после успешного переноса | `mobile/lib/core/token_storage.dart` | todo | todo | — | — |
| 10.005 Не повторять миграцию | `mobile/lib/core/token_storage.dart` | todo | todo | — | — |
| 10.006 Перенести выбранную тему | `mobile/lib/core/theme_controller.dart` | todo | todo | — | — |
| 10.007 Перенести флаг обучения | `mobile/lib/features/onboarding/onboarding_controller.dart` | todo | todo | — | — |
| 10.008 Перенести флаги первого ответа и подсказки | `mobile/lib/features/onboarding/onboarding_controller.dart` | todo | todo | — | — |
| 10.009 Перенести настройки виджетов | `mobile/lib/features/widget_sync/widget_sync.dart` | todo | todo | — | — |
| 10.010 Сохранить снимки виджетов после обновления | `mobile/lib/features/widget_sync/widget_sync.dart` | todo | todo | — | — |
| 10.011 Настроить исходный идентификатор для выпуска | `docs/codex-native-plan.md` | todo | todo | — | — |
| 10.012 Сохранить отдельный идентификатор разработки | `docs/codex-native-plan.md` | todo | todo | — | — |
| 10.013 Автоматизировать обновление тестовой сборки поверх Flutter | `docs/codex-native-plan.md` | todo | todo | — | — |
| 10.014 Проверить обновление поверх сборки из магазина | `docs/codex-native-plan.md` | blocked-user | blocked-user | [Устройство](qa/DEVICE_CHECKLIST.md) | — |

## 11. Скорость сервера

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 11.001 Измерить нагрузку 200 пользователей | `docs/codex-native-plan.md` | todo | todo | — | — |
| 11.002 Проверить план SQL-запросов | `docs/codex-native-plan.md` | todo | todo | — | — |
| 11.003 Проверить количество запросов списков | `docs/codex-native-plan.md` | todo | todo | — | — |
| 11.004 Применить условные запросы списка проектов | `docs/codex-native-plan.md` | todo | todo | — | — |
| 11.005 Применить условные запросы доски | `docs/codex-native-plan.md` | todo | todo | — | — |
| 11.006 Проверить сжатие | `docs/codex-native-plan.md` | todo | todo | — | — |
| 11.007 Проверить HTTP/2 и keep-alive | `docs/codex-native-plan.md` | todo | todo | — | — |
| 11.008 Проверить параметры рабочих процессов и пула | `docs/codex-native-plan.md` | todo | todo | — | — |
| 11.009 Сохранить измерения p50, p95 и p99 | `docs/codex-native-plan.md` | todo | todo | — | — |

## 12. Подготовка выпуска

| Действие | Источник | iOS | Android | Тесты | Снимки |
|---|---|---|---|---|---|
| 12.001 Подготовить манифест приватности | `docs/codex-native-plan.md` | todo | — | — | — |
| 12.002 Подготовить иконки | `docs/codex-native-plan.md` | todo | — | — | — |
| 12.003 Подготовить стартовый экран | `docs/codex-native-plan.md` | todo | — | — | — |
| 12.004 Локализовать описания разрешений | `docs/codex-native-plan.md` | todo | — | — | — |
| 12.005 Проверить локальный архив | `docs/codex-native-plan.md` | todo | — | — | — |
| 12.006 Настроить оптимизацию R8 | `docs/codex-native-plan.md` | — | todo | — | — |
| 12.007 Добавить правила ProGuard | `docs/codex-native-plan.md` | — | todo | — | — |
| 12.008 Подготовить baseline profile | `docs/codex-native-plan.md` | — | todo | — | — |
| 12.009 Проверить размер APK и AAB | `docs/codex-native-plan.md` | — | todo | — | — |
| 12.010 Подписать профилями владельца | `docs/codex-native-plan.md` | blocked-user | — | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
| 12.011 Подписать ключом владельца | `docs/codex-native-plan.md` | — | blocked-user | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
| 12.012 Проверить в TestFlight при отдельном разрешении | `docs/codex-native-plan.md` | blocked-user | — | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
| 12.013 Проверить внутреннее тестирование Google Play при отдельном разрешении | `docs/codex-native-plan.md` | — | blocked-user | [Устройство](qa/DEVICE_CHECKLIST.md) | — |
