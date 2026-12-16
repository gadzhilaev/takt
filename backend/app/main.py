import asyncio
import logging
import subprocess
import sys
import tempfile
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from slowapi.errors import RateLimitExceeded
from slowapi.middleware import SlowAPIMiddleware
from sqlalchemy import text

from app.api.mcp_oauth import router as mcp_oauth_router
from app.api.v1.router import api_router
from app.api.v1.ws import router as ws_router
from app.core.config import get_settings
from app.core.limiter import limiter
from app.db.session import AsyncSessionLocal
from app.mcp_server import create_mcp_asgi_app, mcp
from app.services.bootstrap import bootstrap_db
from app.services.delivery_queue import delivery_loop
from app.services.digest_service import digest_loop
from app.services.due_reminder_service import due_reminder_loop
from app.services.rhythm_service import rhythm_loop


def configure_app_logging(level: str) -> None:
    """app.* loggers → stdout (docker logs). Background loop passes are logged at INFO.

    Uvicorn configures only its own loggers; without this, app INFO lines are dropped.
    """
    app_logger = logging.getLogger("app")
    app_logger.setLevel(getattr(logging, (level or "INFO").upper(), logging.INFO))
    if not any(getattr(h, "_takt_app", False) for h in app_logger.handlers):
        handler = logging.StreamHandler()
        handler.setFormatter(logging.Formatter("%(levelname)s %(name)s: %(message)s"))
        handler._takt_app = True  # type: ignore[attr-defined]
        app_logger.addHandler(handler)
    app_logger.propagate = False


def run_migrations() -> None:
    backend_dir = Path(__file__).resolve().parent.parent
    # Prefer venv alembic; do not resolve() the interpreter (symlink → Homebrew breaks PATH).
    candidates = [
        Path(sys.executable).parent / "alembic",
        backend_dir / ".venv" / "bin" / "alembic",
    ]
    alembic_cmd = next((str(p) for p in candidates if p.exists()), "alembic")
    result = subprocess.run(
        [alembic_cmd, "upgrade", "head"],
        cwd=backend_dir,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        settings = get_settings()
        hint = (
            "\n\n--- Не удалось подключиться к PostgreSQL ---\n"
            f"DATABASE_URL: {settings.DATABASE_URL}\n"
            "Локально на Windows часто на :5432 уже стоит свой PostgreSQL "
            "(не пользователь track).\n"
            "1) Запустите БД проекта:  cd ..  &&  docker compose up db -d\n"
            "2) В .env используйте порт 5433 и пароль POSTGRES_PASSWORD (см. .env.example)\n"
            "3) Один раз:  alembic upgrade head\n"
            "-------------------------------------------\n"
        )
        raise RuntimeError(hint + (result.stderr or result.stdout or "alembic failed"))


@asynccontextmanager
async def lifespan(app: FastAPI):
    settings = get_settings()
    configure_app_logging(settings.APP_LOG_LEVEL)
    Path(settings.UPLOAD_DIR).mkdir(parents=True, exist_ok=True)
    if settings.AUTO_MIGRATE:
        run_migrations()
    async with AsyncSessionLocal() as db:
        await bootstrap_db(db, settings)
    if settings.SEED_DEMO_DATA:
        from app.services.seed import seed_demo

        async with AsyncSessionLocal() as db:
            await seed_demo(db)
    stop = asyncio.Event()
    reminder_task: asyncio.Task | None = None
    if (
        settings.BACKGROUND_JOBS_ENABLED
        and settings.DUE_REMINDER_ENABLED
        and settings.DUE_REMINDER_INTERVAL_SECONDS > 0
    ):
        reminder_task = asyncio.create_task(due_reminder_loop(stop))
    rhythm_task: asyncio.Task | None = None
    if (
        settings.BACKGROUND_JOBS_ENABLED
        and settings.RHYTHM_ENABLED
        and settings.RHYTHM_INTERVAL_SECONDS > 0
    ):
        rhythm_task = asyncio.create_task(rhythm_loop(stop))
    digest_task: asyncio.Task | None = None
    if (
        settings.BACKGROUND_JOBS_ENABLED
        and settings.DIGEST_ENABLED
        and settings.DIGEST_INTERVAL_SECONDS > 0
    ):
        digest_task = asyncio.create_task(digest_loop(stop))
    app.state.jobs = [t for t in (reminder_task, rhythm_task, digest_task) if t is not None]
    if settings.BACKGROUND_JOBS_ENABLED:
        app.state.jobs.append(asyncio.create_task(delivery_loop(stop, settings)))
    try:
        async with mcp.session_manager.run():
            yield
    finally:
        stop.set()
        for task in app.state.jobs:
            task.cancel()
            try:
                await task
            except asyncio.CancelledError:
                pass


settings = get_settings()

app = FastAPI(title=settings.APP_NAME, lifespan=lifespan)
app.state.limiter = limiter


async def _rate_limit_ru_handler(request: Request, exc: RateLimitExceeded):
    return JSONResponse(
        status_code=429,
        content={
            "detail": {
                "error": {
                    "code": "rate_limit",
                    "message": "Слишком много попыток. Попробуйте через минуту",
                }
            }
        },
    )


async def _validation_ru_handler(request: Request, exc: RequestValidationError):
    first = exc.errors()[0] if exc.errors() else {}
    loc = ".".join(str(x) for x in first.get("loc", ()) if x != "body")
    typ = str(first.get("type") or "")
    raw = str(first.get("msg") or "").strip()
    # Pydantic ValueError из model_validator: "Value error, Пароли не совпадают"
    if raw.startswith("Value error, "):
        raw = raw[len("Value error, ") :].strip()
    loc_l = loc.lower()
    if raw and typ == "value_error":
        message = raw
    elif typ.endswith("missing") or typ == "missing":
        message = "Заполните обязательные поля"
    elif "email" in loc_l or "email" in typ:
        message = "Введите корректный email"
    elif "password" in loc_l and ("too_short" in typ or "min_length" in typ):
        message = "Пароль не короче 8 символов"
    elif "password" in loc_l:
        message = "Проверьте пароль"
    elif "too_short" in typ or "min_length" in typ:
        message = "Слишком короткое значение"
    elif "too_long" in typ or "max_length" in typ:
        message = "Слишком длинное значение"
    elif "string_type" in typ or "type_error" in typ:
        message = "Некорректный формат данных"
    else:
        # Не отдаём сырой английский текст pydantic пользователю.
        message = "Некорректные данные запроса"
    return JSONResponse(
        status_code=422,
        content={"detail": {"error": {"code": "validation_error", "message": message}}},
    )


app.add_exception_handler(RateLimitExceeded, _rate_limit_ru_handler)
app.add_exception_handler(RequestValidationError, _validation_ru_handler)
app.add_middleware(SlowAPIMiddleware)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origin_list,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.middleware("http")
async def security_headers(request: Request, call_next):
    response = await call_next(request)
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "DENY"
    response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"
    return response


def _probe_uploads() -> None:
    with tempfile.TemporaryFile(dir=get_settings().UPLOAD_DIR) as probe:
        probe.write(b"ok")
        probe.flush()


@app.get("/health/ready", include_in_schema=False)
async def readiness():
    from app.services.job_health import stalled

    if any(t.done() for t in getattr(app.state, "jobs", [])) or stalled():
        return JSONResponse({"status": "worker_unavailable"}, status_code=503)
    try:
        async with asyncio.timeout(4):
            async with AsyncSessionLocal() as db:
                await db.execute(text("SELECT 1"))
            await asyncio.to_thread(_probe_uploads)
    except Exception:
        return JSONResponse({"status": "unavailable"}, status_code=503)
    return {"status": "ready"}


@app.get("/health")
async def health():
    return {"status": "ok"}


app.include_router(api_router)
app.include_router(ws_router)
app.include_router(mcp_oauth_router)

# Mount at the root after the product routes so `/mcp` is handled without a
# trailing-slash redirect that some MCP clients do not follow for POST.
app.mount("/", create_mcp_asgi_app(), name="mcp")


@app.exception_handler(Exception)
async def unhandled(request: Request, exc: Exception):
    if settings.DEBUG:
        raise exc
    return JSONResponse(
        status_code=500,
        content={"error": {"code": "internal", "message": "Внутренняя ошибка сервера"}},
    )
