# Развёртывание Takt

Production: **https://taktapp.ru** · путь на сервере: **`/opt/takt`**.  
Стек: PostgreSQL 16 · FastAPI · Next.js 14 · edge nginx (или Caddy в standalone).  
Репозиторий: https://github.com/gadzhilaev/takt

Локальная разработка: [`../docs/development.md`](../docs/development.md). OAuth: [`../docs/oauth.md`](../docs/oauth.md).

---

## 1. Контуры

### Shared VPS (taktapp.ru)

`deploy/docker-compose.prod.yml`:

- сеть `gadzhilaev_internal` (external)
- secrets volume (`TAKT_SECRETS_DIR`)
- edge nginx на хосте: `deploy/docker-compose.takt-edge.yml`, конфиги в `deploy/nginx/`

Выкат:

```bash
cd /opt/takt
./deploy/scripts/server-deploy.sh
# уже на нужном commit:
# ./deploy/scripts/server-deploy.sh --no-pull
```

Скрипт: `git pull --ff-only origin main` → `docker compose -f deploy/docker-compose.prod.yml build` → `up -d`.  
Миграции Alembic (**001–023**) применяются при старте backend (`alembic upgrade head`).
SSH deploy key: `~/.ssh/takt_deploy` (read-only). Секреты (`.env`, `secrets/`) в git не входят.

### Standalone (свой VPS + Compose Caddy)

Корневой `docker-compose.yml`: `db`, `backend`, `frontend`, `proxy` (Caddy + Let's Encrypt).  
Volumes: `pgdata`, `uploads`, `caddy_*`. `COMPOSE_PROJECT_NAME=track` сохраняет `track_pgdata`.

```bash
cd /opt/takt
cp .env.example .env && chmod 600 .env
# SECRET_KEY, POSTGRES_PASSWORD, ADMIN_*, DOMAIN, ACME_EMAIL, COOKIE_SECURE=true
docker compose up --build -d
```

Технические имена БД (`POSTGRES_USER=track` и т.п.) — legacy ids, не бренд продукта.

---

## 2. Требования к серверу

| Параметр | Минимум | Рекомендуется |
|----------|---------|---------------|
| CPU | 2 vCPU | 4 vCPU |
| RAM | 2 GB | 4 GB |
| Диск | 20 GB SSD | 40+ GB |
| ОС | Ubuntu 22.04/24.04 | Ubuntu LTS |
| Порты | 80, 443 (+ 22 для SSH) | PostgreSQL **не** снаружи |

---

## 3. DNS и `.env`

A-запись домена → IP VPS. Переменные: [`.env.example`](../.env.example).

Обязательно на production:

| Переменная | Значение |
|------------|----------|
| `SECRET_KEY` | `openssl rand -hex 32` |
| `POSTGRES_PASSWORD` | сильный пароль |
| `ENV` | `production` |
| `DEBUG` | `false` |
| `COOKIE_SECURE` | `true` |
| `CORS_ORIGINS` | `https://taktapp.ru` (ваш HTTPS origin) |
| `APP_PUBLIC_URL` | `https://taktapp.ru` (OAuth discovery, issuer and MCP resource URL) |
| `SEED_DEMO_DATA` | `false` |
| `NEXT_PUBLIC_API_URL` | пусто (same-origin `/api`) |
| `NEXT_PUBLIC_WS_URL` | `wss://taktapp.ru/ws` |
| `ADMIN_*` | первый bootstrap-admin, если админов ещё нет |

Опционально: SMTP, VAPID, FCM, `OAUTH_*` — см. oauth.md и `.env.example`.

Генерация секретов:

```bash
openssl rand -hex 32    # SECRET_KEY
openssl rand -base64 24 # POSTGRES_PASSWORD
```

---

## 4. Первый запуск и проверка

```bash
cd /opt/takt
docker compose -f deploy/docker-compose.prod.yml up --build -d   # shared
# или: docker compose up --build -d                               # standalone
docker compose ps
docker compose logs -f --tail=100
```

1. Откройте HTTPS URL — страница входа.
2. Войдите `ADMIN_EMAIL` / `ADMIN_PASSWORD`, смените пароль.
3. Регистрация по email (OTP) и OAuth — если credentials настроены.
4. Создайте проект → задачу (≥1 исполнитель) → проверьте доску и WebSocket.
5. Health: `docker compose exec backend curl -sS http://localhost:8000/health`

Создание admin вручную:

```bash
docker compose exec backend python -m app.cli create-admin \
  --email you@example.com --password '…' --name 'Админ'
```

Platform role:

```bash
docker compose exec backend python -m app.cli grant-super-admin --email you@example.com
```

Аккаунт для App Review (скрипты `backend/scripts/` входят в образ backend). Сначала план, затем выполнение:

```bash
C="docker compose -f deploy/docker-compose.prod.yml --env-file .env"
$C exec -T -e REVIEW_ACCOUNT_EMAIL=store.review@taktapp.ru backend \
  python scripts/seed_review_account.py                                  # dry-run
$C exec -T -e REVIEW_ACCOUNT_EMAIL=store.review@taktapp.ru backend \
  python scripts/seed_review_account.py --apply --allow-production
```

---

## 5. Обновление

```bash
cd /opt/takt
./deploy/scripts/server-deploy.sh          # shared
# или: git pull && docker compose build && docker compose up -d
```

Rollback: `git checkout <sha>` на сервере + redeploy. DB down-migration — только при наличии; предпочтителен forward-fix.

### Blue-green на shared VPS

Параллельные слоты добавлены как отдельный Compose файл; обычный `server-deploy.sh` и текущие контейнеры не меняются. Прежде чем впервые использовать слоты на сервере, требуется одноразово установить обновлённый edge vhost и общий файл upstreams. Сначала сохраните копию текущего vhost, затем на сервере:

```bash
sudo install -d -m 755 /etc/takt/nginx
sudo cp /etc/takt/nginx/edge.conf /etc/takt/nginx/edge.conf.before-bluegreen
sudo cp deploy/nginx/taktapp.conf /etc/takt/nginx/edge.conf
printf '%s\n' 'upstream takt_api { server takt-backend:8000; }' \
  'upstream takt_web { server takt-frontend:3000; }' | sudo tee /etc/takt/nginx/active-upstreams.conf >/dev/null
printf '%s\n' legacy | sudo tee /etc/takt/nginx/active-slot >/dev/null
```

В `deploy/docker-compose.takt-edge.yml` добавлено монтирование каталога `/etc/takt/nginx` в edge-контейнер. Примените overlay из `/opt/gadzhilaev` к уже работающему общему nginx и проверьте конфигурацию до перезагрузки:

```bash
cd /opt/gadzhilaev
docker compose -f docker-compose.prod.yml -f docker-compose.smile-edge.yml \
  -f docker-compose.tarazpay-edge.yml -f docker-compose.aspect-edge.yml \
  -f docker-compose.takt-edge.yml up -d nginx
docker exec gadzhilaev-nginx-1 nginx -t
```

При первой установке поднимите и проверьте blue через docker-compose.bluegreen.yml, направьте оба upstream на takt-backend-blue и takt-frontend-blue, проверьте nginx -t и reload, затем запишите blue в active-slot. На рабочей системе с blue или green этот шаг пропускайте.

Из /opt/takt после резервной копии и проверки ветки выполните

```bash
./deploy/scripts/server-switch-slot.sh auto --build
sudo install -m644 deploy/takt-watch.{timer,service} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now takt-watch.timer
journalctl -u takt-watch.service -n 20
```

Сборка идёт в неактивном слоте. Worker takt-backend использует образ API выбранного слота с включёнными заданиями. Передача трафика требует здоровых контейнеров, после reload проверяются /login (200) и /api/v1/auth/me (401). При ошибке возвращаются прежние worker и upstream. Маркер pending восстанавливает прерванное переключение. Таймер проверяет каждые 30 секунд. После трёх ошибок подряд он однократно возвращает проверенный резерв. Повторный автоматический переход на сбойный слот отключён до следующей успешной выкладки. Если резерв недоступен, проверьте журнал и состояние обоих слотов. Ручное переключение на уже подготовленный резерв выполняется командой `./deploy/scripts/server-switch-slot.sh blue` или `green` без --build. Скрипт server-deploy.sh обновляет текущую ветку и выбирает свободный слот автоматически.

Оба слота используют общие БД и uploads. Только обратно совместимые миграции. Схема БД не откатывается. Перед изменениями проверяйте резервную копию.

---

## 6. Backup и restore

```bash
# dump
docker compose -f deploy/docker-compose.prod.yml exec -T db \
  pg_dump -U track -d track --format=custom > backup_$(date +%F).dump

# uploads volume (имя может быть track_uploads — проверьте docker volume ls)
docker run --rm -v track_uploads:/data -v "$PWD/backups":/backup alpine \
  tar czf /backup/uploads_$(date +%F).tar.gz -C /data .
```

Restore перезапишет данные — остановите backend/frontend перед `pg_restore` / `dropdb`.

---

## 7. Логи и типичные проблемы

```bash
docker compose logs backend -f --tail=200
docker compose logs frontend -f --tail=200
```

| Симптом | Что проверить |
|---------|----------------|
| 502 | логи backend/frontend, healthcheck |
| Cookie не держится | `COOKIE_SECURE=true`, `CORS_ORIGINS` = HTTPS origin |
| WebSocket | `NEXT_PUBLIC_WS_URL=wss://…/ws`, пересборка frontend |
| HTTPS / ACME | DNS, порт 80, firewall |
| Пустая БД после «миграции» | не переименовывали volume `track_pgdata` |

---

## 8. Чеклист production

- [ ] DNS на IP сервера
- [ ] Уникальные `SECRET_KEY`, `POSTGRES_PASSWORD`
- [ ] `ENV=production`, `DEBUG=false`, `COOKIE_SECURE=true`
- [ ] `SEED_DEMO_DATA=false`
- [ ] `NEXT_PUBLIC_WS_URL` с `wss://`
- [ ] Firewall: 22 / 80 / 443; БД не снаружи
- [ ] Cron / внешний backup `pg_dump`
- [ ] `.env` права `600`, не в git
- [ ] OAuth / FCM / SMTP — только при реальных credentials
