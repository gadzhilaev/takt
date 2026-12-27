# Разработка и тестирование

## Принципы

1. Источник истины — код (`backend/`, `frontend/`, `mobile/`) и актуальные файлы в `docs/`.
2. Не ломать API-контракты и уже применённые миграции.
3. Не возвращать сложные UI (отчёты/фильтры) без запроса.
4. Не коммитить секреты.
5. Commit / push / deploy — только с разрешения владельца.

## Локальный контур

Предпосылки: Docker (Postgres), Python 3.12+, Node 20+, Flutter (для mobile).  
`.env.example` → `.env` (`SECRET_KEY`, `POSTGRES_PASSWORD`, `ADMIN_*`).

```bash
docker compose up db -d

cd backend && python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
alembic upgrade head
uvicorn app.main:app --reload --port 8000

cd frontend && npm ci && npm run dev
# опционально: BACKEND_INTERNAL_URL=http://localhost:8000 в frontend/.env.local

cd mobile && flutter pub get
flutter run --dart-define=API_BASE=http://127.0.0.1:8000
# Android emulator: API_BASE=http://10.0.2.2:8000
```

Полный стек: `docker compose up --build -d` → http://localhost.

Демо: `SEED_DEMO_DATA=true`; скрипты `backend/scripts/setup_demo_workspace.py`, `seed_college_demo.py`, `seed_readme_demo.py` (проект «Запуск продукта» для скринов README); учётка `DEMO_USER_*` (не в git).  
Аккаунт для App Review: `backend/scripts/seed_review_account.py` — идемпотентно; email/пароль только через `--email/--password` или `REVIEW_ACCOUNT_EMAIL/REVIEW_ACCOUNT_PASSWORD`. По умолчанию **dry-run** (печатает план: какие проекты удалятся, откуда ревьюер выйдет, кому перейдут права); выполнение — `--apply`. Если аккаунт состоит в проектах с другими реальными (не демо) участниками, выполнение запрещено без `--force-foreign-projects`. На `ENV=production` для `--apply` нужен `--allow-production`. На prod скрипт уже в образе backend: `docker compose -f deploy/docker-compose.prod.yml --env-file .env exec -T -e REVIEW_ACCOUNT_EMAIL=… backend python scripts/seed_review_account.py [--apply --allow-production]` (команда — в `deploy/DEPLOY.md`).  
Скриншоты продукта — только `docs/screenshots/readme/` (web: `frontend/scripts/_readme_shots.mjs`; mobile: `flutter test test/readme_ui_screenshots_test.dart --update-goldens`).

OAuth: [oauth.md](oauth.md). Mobile (Firebase, виджеты, deep links): [`../mobile/docs/MOBILE_SETUP.md`](../mobile/docs/MOBILE_SETUP.md).  
Production: [`../deploy/DEPLOY.md`](../deploy/DEPLOY.md).

Фоновые циклы (в `lifespan`): напоминания о сроках (`DUE_REMINDER_*`) ритм (`RHYTHM_ENABLED`, `RHYTHM_INTERVAL_SECONDS`, `RHYTHM_WINDOW_HOURS`, `RHYTHM_MAX_TASKS`) и сводка (`DIGEST_ENABLED`, `DIGEST_INTERVAL_SECONDS`, `DIGEST_WINDOW_HOURS`, `DIGEST_EMAIL_ENABLED=false` по умолчанию). Каждый проход пишет INFO-строку в `docker logs` (`due pass ok`, `rhythm pass ok`, `digest pass ok`) — уровень `APP_LOG_LEVEL` (по умолчанию `INFO`), без персональных данных. В pytest циклы выключены (`conftest.py`).

Backend сейчас запускается одним процессом Uvicorn. При переходе на несколько worker-процессов фоновые циклы нужно вынести в отдельный scheduler или защитить распределённой блокировкой, иначе каждый worker будет запускать свой цикл.

Push чек-ина на симуляторе iOS: `xcrun simctl push <device> ru.gadzhilaev.takt payload.apns` с `aps.category=TAKT_CHECKIN_ONE` и полями `kind=rhythm_checkin`, `checkin_id`, `task_id`, `action_token` (долгое нажатие на баннер → кнопки).

## Стиль кода

- Python: Ruff; async SQLAlchemy 2; Pydantic v2
- TypeScript: next lint
- Dart: `flutter analyze`
- EditorConfig: [`.editorconfig`](../.editorconfig)
- Коммиты на русском, без Conventional Commits; без AI co-authored trailers

## Миграции

```bash
cd backend
alembic revision -m "short_description"
alembic upgrade head
```

Уже применённые ревизии сохраняйте без изменений. Схема и ветви миграций описаны в [архитектуре](architecture.md#база-данных). Для проверки перехода к `030` используйте отдельные тестовые базы. Первую обновите с `029`, вторую с `027_results`, третью с нуля. Для каждой выполните `alembic upgrade head` и `alembic check`.

## Тесты

### Backend

```bash
docker compose up db -d
docker compose exec db psql -U track -c "CREATE DATABASE track_test;"  # при первом прогоне
cd backend && ./.venv/bin/pytest -q
./.venv/bin/ruff check app tests
```

`conftest.py` использует БД `track_test`. Схема из ORM `create_all`, не Alembic.

#### Загрузка доски

`GET /api/v1/projects/{project_id}/board?page_size=30` возвращает проект, упорядоченные столбцы и первую страницу каждого столбца в `pages[status_id]`. Доступ проверяется по членству в проекте. Размер страницы можно задавать от 1 до 50. Для широких досок сервер уменьшает его, чтобы ограничить объём ответа. Для продолжения запрашивайте `GET /api/v1/tasks` с теми же `project_id`, `status_id`, фактическим `page_size` из ответа и следующим `page`. При переходе между версиями сервера прежние методы остаются доступны.

Тест `tests/test_workspace_reads.py` проверяет права доступа, порядок, состав карточек и число запросов к БД. Для отдельного замера на тестовой базе из каталога `backend` выполните `./.venv/bin/pytest -q -s tests/bench_workspace.py tests/bench_board.py`. Сравнение на одной доске из 1 000 задач чередует вызовы старого и нового API, проверяет равенство результатов и выводит медиану. Время зависит от нагрузки на машину. Обращения к API выполняются внутри процесса без задержки мобильной сети.

### Frontend

```bash
cd frontend
npm test && npm run lint && npm run build
PW_CHANNEL=chrome npm run test:e2e   # live стек; пишет в demo / [E2E]
```

### Flutter

```bash
cd mobile && flutter analyze && flutter test
```

Не запускайте `flutter run` за пользователя и не убивайте его сессию.

### Нативные клиенты

```bash
bash native/ios/check.sh
backend/.venv/bin/python native/qa/run.py both
gradle -p native/android :app:lintDebug
```

[Локальные сценарии iOS и Android](../native/qa/README.md) проверяют оба клиента на временном сервере. Тесты сверяют первую страницу доски, пустые столбцы и результат переноса. На Android отдельные проверки охватывают поиск по незагруженным задачам, ночную тему, возврат к выбранному столбцу и переключение на прежний API. Для ручного сравнения с Flutter используйте исходные экраны в `mobile/lib`, палитру `mobile/lib/core/kanban_colors.dart` и логотипы `mobile/assets/brand`.

### CI

[Проверки GitHub Actions](../.github/workflows/ci.yml) охватывают backend, frontend, Flutter, Swift и Kotlin.
