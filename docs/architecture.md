# Архитектура Takt

Веб-приложение на Next.js 14 и мобильный клиент на Flutter работают с общим API на FastAPI. В отдельных проектах на SwiftUI и Jetpack Compose проверяем переход на нативные клиенты.

## Компоненты

| Компонент | Путь | Роль |
|-----------|------|------|
| API | `backend/` | Бизнес-правила, ACL, данные |
| Web | `frontend/` | Лендинг, workspace Kanban, platform admin |
| Mobile | `mobile/` | Релизный клиент для iOS и Android, виджеты iOS |
| iOS на SwiftUI | `native/ios/` | Экспериментальный клиент с отдельным идентификатором приложения |
| Android на Kotlin | `native/android/` | Экспериментальный клиент на Jetpack Compose с отдельным идентификатором приложения |
| Proxy | `deploy/` + Compose `proxy` | TLS; `/` → frontend, `/api` `/ws` → backend |
| MCP | `backend/app/mcp_server.py`, `backend/app/api/mcp_oauth.py` | Remote Streamable HTTP tools at `/mcp`; OAuth 2.1 + PKCE for ChatGPT, project ACL |
| DB | PostgreSQL 16 | Volumes с legacy-префиксом `track_*` |

```mermaid
flowchart LR
  subgraph Clients
    Web[Next.js Web]
    Mobile[Flutter Mobile]
  end
  subgraph Edge
    Proxy[Caddy / nginx]
  end
  subgraph App
    API[FastAPI /api/v1]
    WS[WebSocket /ws]
  end
  DB[(PostgreSQL)]
  Push[Web Push / FCM]

  Web --> Proxy
  Mobile --> API
  Mobile --> Push
  Proxy --> Web
  Proxy --> API
  Proxy --> WS
  API --> DB
  WS --> API
  API --> Push
```

```mermaid
sequenceDiagram
  participant U as User
  participant W as Next.js / Flutter
  participant A as FastAPI
  participant D as PostgreSQL
  U->>W: UI action
  W->>A: REST /api/v1 (+ CSRF or Bearer)
  A->>D: SQLAlchemy async
  D-->>A: rows
  A-->>W: JSON envelope
  opt Realtime
    A-->>W: WebSocket /ws event
  end
```

## Принятые решения (кратко)

| Тема | Решение |
|------|---------|
| Бренд vs infra | Продукт **Takt**; Docker/БД ids `track` / `track_*` сохранены ради volumes |
| Auth | Один JWT: web — httpOnly cookies + CSRF; mobile — Bearer в secure storage |
| RBAC | Три оси: `ProjectMemberRole` · legacy `UserRole.admin` · `platform_role` (`/admin`) |
| Workspace | Список `/projects` — **только членство** (даже для legacy admin) |
| UI | Основной продукт = проекты + Kanban; report/dashboard UI не возвращать без запроса |
| Apple | Sign in with Apple — только mobile (см. [oauth.md](oauth.md)) |

## Потоки данных

1. **Auth web:** login → cookies + CSRF → mutating requests с заголовком CSRF.
2. **Auth mobile:** login/OAuth → токены в secure storage → `Authorization: Bearer`.
3. **Доска:** проекты → statuses → tasks → move/PATCH; realtime через `/ws`.
4. **MCP:** `/mcp` exposes project/task tools over Streamable HTTP; it checks the caller's Takt access JWT or short-lived MCP OAuth token and reuses existing project ACL. OAuth uses authorization code + PKCE and rotating refresh tokens. See [mcp.md](mcp.md).
5. **Уведомления:** `notify_service` → in-app + опционально Web Push / FCM.
6. **Демо:** `projects.is_demo` / `users.is_demo`; системный admin без membership demo не видит.

## Границы ответственности

- UI **не** граница безопасности. ACL — `project_service.ensure_project_access` и platform deps.
- Бизнес-правила (позиция задачи, soft-delete только автором, demo) — в `backend/app/services/`.
- Клиенты дублируют DTO для UX, но не «вторую правду» по ACL.

## Backend (FastAPI)

```text
backend/app/
├── main.py              # lifespan: migrate + bootstrap, CORS, headers
├── api/deps.py          # JWT user, CSRF, platform RBAC
├── api/v1/              # HTTP routes
├── services/            # application logic
├── models/ · schemas/   # SQLAlchemy 2 · Pydantic v2
└── core/ · db/
```

Поток: **Route → Service → ORM**.  
Depends: `get_db`, `get_current_user` (cookie или Bearer), `verify_csrf` (пропуск при Bearer / `ENV=test`), `require_platform_*`.

| Router | Назначение |
|--------|------------|
| `auth` | login, register OTP, forgot-password, refresh, me |
| `oauth` | start/callback/mobile, identities |
| `users` | профиль, `DELETE /users/me` (удаление аккаунта) |
| `projects` | CRUD, members, leave, invites |
| `tasks` | CRUD, move, comments, checklist (+ project ACL) |
| `settings` | столбцы проекта |
| `notifications` | in-app + device tokens / Web Push |
| `digest` | сводка проекта `GET /projects/{id}/digest?period=day|week|month&date=`, подписка `PUT /projects/{id}/digest-subscription` |
| `rhythm` | ежедневный чек-ин: текущий (+ `startable_project_ids`), ручной запуск `POST /checkins/start?project_id=` (тот же отбор и уникальность, без push), ответ, история, ответ из push по токену |
| `admin` | legacy workspace admin users |
| `platform` | platform console API |
| `reports` | агрегаты / Excel (API есть; web UI упрощён) |
| `files` | avatars / logo |
| `ws` | realtime (вне `/api/v1`) |

Ограничения: login lockout — **in-memory** (не multi-worker); pytest поднимает схему через ORM, не Alembic.

## API v1

Базовый префикс: **`/api/v1`**. Swagger/ReDoc: `/docs`, `/redoc`. Health: `GET /health`. WS: `WS /ws`.

| Клиент | Механизм |
|--------|----------|
| Web | httpOnly `access_token` / `refresh_token` + `csrf_token`; CSRF на POST/PATCH/DELETE |
| Mobile | JSON-токены; `Authorization: Bearer …` (CSRF не нужен) |

Основные ресурсы: `/auth/*`, `/projects`, `/settings/statuses`, `/tasks` (+ `/move`), `/invites`, `/notifications`, `/users/me`, `/platform/*`, `/admin/*`.

Списки задач **без** `project_id` ограничены доступными проектами. Доступ к задаче — через membership её проекта.

Пагинация: `page`, `page_size` (доска часто `page_size=1000`) → `{ items, total, page, page_size }`.

Ошибки:

```json
{ "detail": { "error": { "code": "forbidden", "message": "…" } } }
```

Контракт **v1** — ломающие изменения без миграции клиентов не допускаются.

### Изменения задач

- При повторной отправке одной формы создания используйте прежний `request_id`. При редактировании и переносе передавайте исходный `updated_at` в поле `expected_updated_at`. При ответе 409 сохраните черновик, загрузите актуальную карточку и предложите пользователю сверить изменения.
- Для срока нужен часовой пояс. Значение `null` в `due_date` или `description` очищает поле. Пропущенное поле сохраняет своё значение.
- Читать результат могут участники с доступом к задаче. Изменять текст и файлы результата могут участники с правом записи, пока задача завершена. После повторного открытия результат остаётся доступен для чтения.
- Файлы задания приходят в `attachments`, файлы результата в `result_attachments`. Для `GET /tasks/{id}/attachments.zip` параметр `is_result=true` выбирает результат, `false` выбирает задание. Без параметра API сохраняет поведение старых клиентов и возвращает все файлы.

## Frontend (Next.js 14)

| URL | Назначение |
|-----|------------|
| `/` | Лендинг; authed → `/app/projects` |
| `/login`, `/register`, `/forgot-password` | Auth + OAuth (VK / Яндекс) |
| `/account-delete` | Удаление аккаунта (в т.ч. для магазинов) |
| `/app/*` | Workspace |
| `/admin/*` | Platform admin (`platform_role`) |
| `/app/admin` | Workspace users (`/api/v1/admin`) — **не** platform |

Канон путей: `frontend/src/lib/paths.ts`. Состояние: TanStack Query. API: cookies + CSRF. UI-токены: `globals.css`, акцент `#315F72`.

## Mobile (Flutter)

```text
mobile/lib/
├── main.dart / app.dart
├── core/          # ApiClient, router, theme, FCM
├── features/      # auth, board, projects, my_tasks, notifications, profile, widget_sync
└── shared/
```

- `AuthCubit`, `BoardCubit` глобально; HTTP в репозиториях.
- Bearer; OAuth deep link `takt://oauth/callback`; Apple только mobile.
- Widgets: App Group `group.ru.gadzhilaev.takt`; **JWT в виджет не пишется**.
- `--dart-define=API_BASE=…` (Android emulator: `http://10.0.2.2:8000`).

Подробнее: [`../mobile/docs/MOBILE_SETUP.md`](../mobile/docs/MOBILE_SETUP.md), [release.md](release.md).

## Нативные клиенты

Клиенты в `native/` используют общий HTTP API. Оба поддерживают регистрацию и восстановление пароля по коду из письма, вход по email и паролю, обновление сессии, ленту уведомлений, проекты, доску, сроки, выбор исполнителей, редактирование и перенос задач, результаты и файлы, чек-ин и сводку. Создание задачи использует один `request_id` на форму. При конфликте изменения сначала сравниваются с актуальной версией. Отдельные архивы задания и результата сохраняются через системные механизмы работы с файлами.

- **iOS** — откройте `native/ios/TaktNative.xcodeproj`. Конфигурация XcodeGen хранится в `project.yml`. SwiftUI, URLSession, Keychain. Команда `bash native/ios/check.sh` проверяет Swift Package и типы с SDK симулятора iOS.
- **Android** — откройте `native/android/` в Android Studio. Kotlin, Jetpack Compose, OkHttp, Android Keystore. Для автономных тестов нужны JDK 17+, Android SDK 36 и Gradle 9.3.1. Запустите `gradle -p native/android :app:compileDebugKotlin :app:testDebugUnitTest`. При таком запуске тест с живым API пропускается.
- **Связка с сервером** проверяется на временной базе по [инструкции для нативных тестов](../native/qa/README.md).

Для входа через VK ID и Яндекс ID нативные клиенты используют [отдельный адрес возврата](oauth.md#возврат-в-приложение). В iOS набор способов входа зависит также от настроек Apple для конкретной сборки.

Релизный клиент для магазинов остаётся в `mobile/`. Нативные проекты используют отдельные идентификаторы. До замены опубликованного приложения нужно перенести системные уведомления и виджеты, проверить реальный вход с каждым провайдером, подпись, обновление установленной версии и поведение на физических устройствах.

## Продуктовая модель

- **Проект:** создатель → `ProjectMemberRole.admin`; роли admin / member / viewer; 4 стартовых столбца; `is_demo`.
- **Задача:** title, description, priority, **исполнители ≥1**, labels, due date, checklist, comments. Создание: `position = min(column) − 1024`. Soft-delete только автором.
- **Приглашения:** in-app (email или открытая ссылка); SMTP не имитировать, если не настроен.
- **Уведомления:** assignment / completion / invites; Web Push (VAPID), FCM.
- **Ритм (чек-ин):** настройки на проекте (`rhythm_enabled`, время, часовой пояс, дни; существующие проекты — выкл., новые — вкл.; меняет только admin). Фоновый цикл `rhythm_loop` → `run_rhythm_pass` (своя сессия на проект) в окне `RHYTHM_WINDOW_HOURS` после времени чек-ина создаёт один чек-ин в день на человека и проект (unique `user+project+date`), до 5 задач: просроченные → ближайший срок → срочность. Ответ: `done` → столбец «Готово» (`is_done`), `in_progress` → из первого во второй, `blocked` → флаг «Застряла» + причина (снимается при движении / `in_progress` / `done`). Всё пишется в историю (`action=checkin`) и шлёт обычные уведомления/WS.
- **Сводка:** периоды скользящие (день / 7 дней / 30 дней до `date`) в часовом поясе ритма проекта. Сделано — `closed_at` в периоде; застряло — `blocked_at`; просрочено / скоро срок (48 ч) — текущее состояние; узкое место — столбец с наибольшим средним временем стоянки (история переносов + `status_entered_at`, «Готово» и удалённые столбцы не учитываются); участие в ритме — `rhythm_checkins` answered vs pending/skipped. Подробности по людям — только admin. Рассылка `digest_loop` → `run_digest_pass` (своя сессия на проект): ежедневно и/или в пятницу в `digest_time`, получатели — admin + подписавшиеся; уникальность `digest_deliveries(project, period, period_end, recipient)`; in-app + push всегда, email — только при `DIGEST_EMAIL_ENABLED=true`.
- **Кнопки в push чек-ина:** iOS — категории `TAKT_CHECKIN_ONE/MANY`, ответ шлёт `AppDelegate.swift`; Android — data-сообщение, уведомление с кнопками рисует `flutter_local_notifications`. Авторизация ответа — одноразовый `action_token` из push (sha256 в `rhythm_checkins.push_token_hash`), только этот чек-ин и только сегодня → `POST /rhythm/push-answer`.
- **Админки:** platform `/admin` ≠ project admin ≠ `/app/admin`.

## База данных

PostgreSQL 16. Технические имена по умолчанию: `track` / `track`. Хост-порт Docker: **5433**.  
Миграции лежат в `backend/alembic/versions/`. Ревизия `030` объединяет ветви `029` и `027_results`. При включённом `AUTO_MIGRATE` API применяет `alembic upgrade head` при запуске.

| Rev | Суть |
|-----|------|
| 001–002 | Initial + projects |
| 003 | Invites |
| 004 | Web Push |
| 005–006 | `is_demo` |
| 007 | FCM device tokens |
| 008–009 | Цвета статусов |
| 010 | Leave requests |
| 011 | Email OTP |
| 012 | `platform_role`, OAuth, moderation |
| 013 | Forgot-password codes |
| 014 | Invite email nullable (open link) |
| 015 | OAuth `return_path` |
| 016 | `tasks.status_entered_at` |
| 017–018 | Превью вложений; обновление текста уведомлений |
| 019–020 | Напоминания и автосрочность задач |
| 021 | Ежедневные чек-ины |
| 022–023 | Сводки и подписка участников |
| 024–026 | Сессии устройств, привязка Push и OAuth для MCP |
| 027, 028, 028a, 029 | Повтор создания задачи, очередь напоминаний, согласие на Push и очередь уведомлений о задачах |
| 027_results | Текст и вложения результата задачи |
| 030 | Сведение двух ветвей без изменения ранее применённых ревизий |

```mermaid
erDiagram
  users ||--o{ project_members : membership
  projects ||--o{ project_members : has
  projects ||--o{ task_statuses : columns
  projects ||--o{ tasks : contains
  tasks ||--o{ task_assignees : assignees
  users ||--o{ oauth_identities : links
  users ||--o{ notifications : receives
```

См. также [security.md](security.md), [development.md](development.md).
