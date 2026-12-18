import uuid
from datetime import datetime
from typing import Annotated

from fastapi import APIRouter, Cookie, Depends, HTTPException, Request, Response, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.auth_cookies import (
    resolve_device_session_id,
    set_auth_cookies,
    set_device_id_cookie,
    user_public,
)
from app.api.deps import (
    ACCESS_COOKIE,
    REFRESH_COOKIE,
    get_current_session_id,
    get_current_user,
    verify_csrf,
)
from app.core.config import get_settings
from app.core.csrf import CSRF_COOKIE
from app.core.limiter import limiter
from app.core.security import decode_token, hash_password, verify_password
from app.db.session import get_db
from app.models.auth import MOBILE_PLATFORMS, RefreshToken
from app.models.email_code import EmailCodePurpose
from app.models.user import User, UserRole
from app.schemas.auth import (
    ChangePasswordConfirmRequest,
    ChangePasswordRequest,
    ForceChangePasswordRequest,
    ForgotPasswordConfirmRequest,
    ForgotPasswordSendRequest,
    LoginRequest,
    RegisterConfirmRequest,
    RegisterRequest,
)
from app.services import auth_service, invite_service
from app.services.email_code_service import EmailCodeError, consume_code, create_and_send_code

router = APIRouter(prefix="/auth", tags=["auth"])

# Back-compat aliases for older imports / tests
_set_auth_cookies = set_auth_cookies
_user_public = user_public


def _http_from_email_code(e: EmailCodeError) -> HTTPException:
    return HTTPException(
        status_code=e.status_code,
        detail={"error": {"code": e.code, "message": e.message}},
    )


@router.post("/register/send-code")
@limiter.limit("5/minute")
async def register_send_code(
    request: Request,
    body: RegisterRequest,
    db: Annotated[AsyncSession, Depends(get_db)],
):
    from app.services.oauth_service import load_oauth_method_flags

    if not (await load_oauth_method_flags(db)).get("email_password", True):
        raise HTTPException(
            status_code=403,
            detail={
                "error": {"code": "method_disabled", "message": "Регистрация по email отключена"}
            },
        )
    email = str(body.email).lower().strip()
    existing = await db.scalar(select(User).where(User.email == email))
    if existing:
        raise HTTPException(
            status_code=400,
            detail={"error": {"code": "email_taken", "message": "Email уже зарегистрирован"}},
        )
    try:
        result = await create_and_send_code(
            db,
            email=email,
            purpose=EmailCodePurpose.register,
            payload={
                "name": body.name.strip(),
                "password_hash": hash_password(body.password),
            },
        )
    except EmailCodeError as e:
        raise _http_from_email_code(e) from e
    await db.commit()
    return result


@router.post("/register/confirm")
@limiter.limit("10/minute")
async def register_confirm(
    request: Request,
    body: RegisterConfirmRequest,
    response: Response,
    db: Annotated[AsyncSession, Depends(get_db)],
):
    email = str(body.email).lower().strip()
    try:
        payload = await consume_code(
            db,
            email=email,
            purpose=EmailCodePurpose.register,
            code=body.code,
        )
    except EmailCodeError as e:
        raise _http_from_email_code(e) from e

    existing = await db.scalar(select(User).where(User.email == email))
    if existing:
        raise HTTPException(
            status_code=400,
            detail={"error": {"code": "email_taken", "message": "Email уже зарегистрирован"}},
        )

    name = str(payload.get("name") or "").strip()
    password_hash = str(payload.get("password_hash") or "")
    if not name or not password_hash:
        raise HTTPException(
            status_code=400,
            detail={"error": {"code": "invalid_challenge", "message": "Запросите код заново"}},
        )

    user = User(
        email=email,
        name=name,
        password_hash=password_hash,
        role=UserRole.member,
        is_active=True,
        must_change_password=False,
    )
    db.add(user)
    await db.flush()
    # Link pending email invites; membership only after explicit accept on /invite/{token}.
    await invite_service.link_pending_invites_to_user(db, user)

    session_id = resolve_device_session_id(request)
    access, refresh, _ = await auth_service.create_token_pair(
        db,
        user,
        session_id=session_id,
        user_agent=request.headers.get("user-agent"),
        platform=request.headers.get("x-client-platform"),
    )
    from app.services.activity_service import record_activity

    await record_activity(db, user.id, "register")
    await db.commit()
    set_auth_cookies(response, access, refresh)
    set_device_id_cookie(response, session_id)
    return {
        "user": user_public(user),
        "access_token": access,
        "refresh_token": refresh,
        "token_type": "bearer",
        "joined_project_id": None,
    }


@router.post("/register")
@limiter.limit("5/minute")
async def register_legacy(
    request: Request,
    body: RegisterRequest,
    db: Annotated[AsyncSession, Depends(get_db)],
):
    """Совместимость: раньше создавал пользователя сразу. Теперь только шлёт код."""
    return await register_send_code(request, body, db)


@router.post("/login")
@limiter.limit(get_settings().LOGIN_RATE_LIMIT)  # noqa: B008
async def login(
    request: Request,
    body: LoginRequest,
    response: Response,
    db: Annotated[AsyncSession, Depends(get_db)],
):
    from app.services.oauth_service import load_oauth_method_flags

    if not (await load_oauth_method_flags(db)).get("email_password", True):
        raise HTTPException(
            status_code=403,
            detail={"error": {"code": "method_disabled", "message": "Вход по email отключён"}},
        )
    settings = get_settings()
    ip = request.client.host if request.client else None
    try:
        user = await auth_service.authenticate_user(
            db,
            body.email,
            body.password,
            ip,
            settings.LOGIN_LOCKOUT_ATTEMPTS,
            settings.LOGIN_LOCKOUT_MINUTES,
        )
    except auth_service.AuthError as e:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"error": {"code": e.code, "message": e.message}},
        )
    session_id = resolve_device_session_id(request)
    access, refresh, _ = await auth_service.create_token_pair(
        db,
        user,
        session_id=session_id,
        user_agent=request.headers.get("user-agent"),
        platform=request.headers.get("x-client-platform"),
    )
    from app.services.activity_service import record_activity

    await record_activity(db, user.id, "login_email")
    await db.commit()
    set_auth_cookies(response, access, refresh)
    set_device_id_cookie(response, session_id)
    return {
        "user": user_public(user),
        "access_token": access,
        "refresh_token": refresh,
        "token_type": "bearer",
    }


@router.post("/logout")
async def logout(
    request: Request,
    response: Response,
    db: Annotated[AsyncSession, Depends(get_db)],
    refresh_token: Annotated[str | None, Cookie(alias=REFRESH_COOKIE)] = None,
):
    # No CSRF: clearing cookies must work when session/CSRF is already dead
    # (client redirect-to-login after failed refresh).
    token = refresh_token
    if not token:
        try:
            body = await request.json()
            candidate = body.get("refresh_token") if isinstance(body, dict) else None
            token = candidate.strip() if isinstance(candidate, str) and candidate.strip() else None
        except Exception:
            token = None
    payload = decode_token(token) if token else None
    if payload and payload.get("type") == "refresh" and payload.get("jti"):
        row = await db.scalar(select(RefreshToken).where(RefreshToken.jti == payload["jti"]))
        if row:
            await auth_service.revoke_session(db, row.user_id, row.session_id)
        await db.commit()
    from app.core.config import get_settings

    cookie_opts: dict = {"path": "/"}
    domain = get_settings().COOKIE_DOMAIN
    if domain:
        cookie_opts["domain"] = domain
    response.delete_cookie(ACCESS_COOKIE, **cookie_opts)
    response.delete_cookie(REFRESH_COOKIE, **cookie_opts)
    response.delete_cookie(CSRF_COOKIE, **cookie_opts)
    return {"ok": True}


@router.get("/me")
async def me(
    user: Annotated[User, Depends(get_current_user)],
    db: Annotated[AsyncSession, Depends(get_db)],
):
    # A previous app login still counts after logout or expiry.
    history = select(RefreshToken.id).where(
        RefreshToken.user_id == user.id,
        RefreshToken.platform.in_(MOBILE_PLATFORMS),
    )
    has_mobile_login = await db.scalar(select(history.exists()))
    return {"user": user_public(user), "has_mobile_login": has_mobile_login}


def _device_label(user_agent: str | None, platform: str | None) -> str:
    if platform:
        value = platform.strip().lower()
        if value == "ios":
            return "Приложение · iOS"
        if value == "android":
            return "Приложение · Android"
        if value == "mobile":
            return "Мобильное приложение"
    ua = (user_agent or "").lower()
    browser = "Браузер"
    if "edg/" in ua:
        browser = "Microsoft Edge"
    elif "firefox/" in ua:
        browser = "Firefox"
    elif "chrome/" in ua or "crios/" in ua:
        browser = "Chrome"
    elif "safari/" in ua:
        browser = "Safari"
    if "iphone" in ua or "ipad" in ua:
        os_name = " · iOS"
    elif "android" in ua:
        os_name = " · Android"
    elif "windows" in ua:
        os_name = " · Windows"
    elif "mac os" in ua or "macintosh" in ua:
        os_name = " · macOS"
    elif "linux" in ua:
        os_name = " · Linux"
    else:
        os_name = ""
    return browser + os_name


@router.get("/sessions")
async def list_sessions(
    request: Request,
    user: Annotated[User, Depends(get_current_user)],
    db: Annotated[AsyncSession, Depends(get_db)],
    refresh_token: Annotated[str | None, Cookie(alias=REFRESH_COOKIE)] = None,
):
    current_payload = decode_token(refresh_token) if refresh_token else None
    current_jti = current_payload.get("jti") if current_payload else None
    current_session_id = get_current_session_id(request)
    rows = (
        (
            await db.execute(
                select(RefreshToken)
                .where(
                    RefreshToken.user_id == user.id,
                    RefreshToken.revoked_at.is_(None),
                    RefreshToken.expires_at > func.now(),
                )
                .order_by(RefreshToken.updated_at.desc())
            )
        )
        .scalars()
        .all()
    )
    grouped: dict[uuid.UUID, tuple[RefreshToken, datetime]] = {}
    for row in rows:
        prev = grouped.get(row.session_id)
        grouped[row.session_id] = (
            row if prev is None or row.updated_at > prev[0].updated_at else prev[0],
            row.created_at if prev is None else min(prev[1], row.created_at),
        )
    items = []
    for session_id, (row, created_at) in grouped.items():
        items.append(
            {
                "id": str(session_id),
                "label": _device_label(row.user_agent, row.platform),
                "is_mobile": row.platform in MOBILE_PLATFORMS,
                "created_at": created_at,
                "last_activity_at": row.updated_at,
                "is_current": session_id == current_session_id
                or any(r.session_id == session_id and r.jti == current_jti for r in rows),
            }
        )
    return {"items": sorted(items, key=lambda item: item["last_activity_at"], reverse=True)}


@router.delete("/sessions/{session_id}", dependencies=[Depends(verify_csrf)])
async def delete_session(
    session_id: uuid.UUID,
    user: Annotated[User, Depends(get_current_user)],
    db: Annotated[AsyncSession, Depends(get_db)],
):
    if not await auth_service.revoke_session(db, user.id, session_id):
        raise HTTPException(
            status_code=404, detail={"error": {"code": "not_found", "message": "Сеанс не найден"}}
        )
    await db.commit()
    return {"ok": True}


@router.post("/refresh")
async def refresh(
    request: Request,
    response: Response,
    db: Annotated[AsyncSession, Depends(get_db)],
    refresh_token: Annotated[str | None, Cookie(alias=REFRESH_COOKIE)] = None,
):
    # Mobile may send {"refresh_token": "..."} in JSON body instead of a cookie.
    body_token: str | None = None
    try:
        payload = await request.json()
        if isinstance(payload, dict):
            raw = payload.get("refresh_token")
            if isinstance(raw, str) and raw.strip():
                body_token = raw.strip()
    except Exception:
        body_token = None
    token = refresh_token or body_token
    if not token:
        raise HTTPException(
            status_code=401,
            detail={"error": {"code": "no_refresh", "message": "Нет сессии"}},
        )
    try:
        access, new_refresh, user = await auth_service.refresh_session(db, token)
    except auth_service.AuthError as e:
        raise HTTPException(
            status_code=401, detail={"error": {"code": e.code, "message": e.message}}
        )
    await db.commit()
    set_auth_cookies(response, access, new_refresh)
    if not request.headers.get("x-client-device-id"):
        refreshed_payload = decode_token(access)
        raw_session_id = refreshed_payload.get("sid") if refreshed_payload else None
        try:
            if raw_session_id:
                set_device_id_cookie(response, uuid.UUID(raw_session_id))
        except (ValueError, TypeError):
            pass
    return {
        "user": user_public(user),
        "access_token": access,
        "refresh_token": new_refresh,
        "token_type": "bearer",
    }


@router.post("/forgot-password/send-code")
@limiter.limit("5/minute")
async def forgot_password_send_code(
    request: Request,
    body: ForgotPasswordSendRequest,
    db: Annotated[AsyncSession, Depends(get_db)],
):
    """Отправить код сброса. Если аккаунта с таким email нет — явная ошибка."""
    from app.services.oauth_service import load_oauth_method_flags

    email = str(body.email).lower().strip()

    if not (await load_oauth_method_flags(db)).get("email_password", True):
        raise HTTPException(
            status_code=403,
            detail={"error": {"code": "method_disabled", "message": "Вход по email отключён"}},
        )

    user = await db.scalar(select(User).where(User.email == email))
    if not user or not user.is_active:
        raise HTTPException(
            status_code=404,
            detail={
                "error": {
                    "code": "email_not_found",
                    "message": "Аккаунт с такой почтой не найден",
                }
            },
        )

    try:
        result = await create_and_send_code(
            db,
            email=email,
            purpose=EmailCodePurpose.reset_password,
            payload={"user_id": str(user.id)},
            user_id=user.id,
        )
    except EmailCodeError as e:
        raise _http_from_email_code(e) from e
    await db.commit()
    result["message"] = "Код отправлен на почту"
    return result


@router.post("/forgot-password/confirm")
@limiter.limit("10/minute")
async def forgot_password_confirm(
    request: Request,
    body: ForgotPasswordConfirmRequest,
    db: Annotated[AsyncSession, Depends(get_db)],
):
    email = str(body.email).lower().strip()
    try:
        payload = await consume_code(
            db,
            email=email,
            purpose=EmailCodePurpose.reset_password,
            code=body.code,
        )
    except EmailCodeError as e:
        raise _http_from_email_code(e) from e

    user = await db.scalar(select(User).where(User.email == email))
    if not user or not user.is_active:
        raise HTTPException(
            status_code=400,
            detail={"error": {"code": "invalid_challenge", "message": "Запросите код заново"}},
        )
    payload_uid = str(payload.get("user_id") or "")
    if payload_uid and payload_uid != str(user.id):
        raise HTTPException(
            status_code=400,
            detail={"error": {"code": "invalid_challenge", "message": "Запросите код заново"}},
        )

    user.password_hash = hash_password(body.new_password)
    user.must_change_password = False
    await auth_service.revoke_all_user_tokens(db, user.id)
    await db.commit()
    return {"ok": True, "message": "Пароль обновлён. Войдите с новым паролем."}


@router.post("/change-password/send-code", dependencies=[Depends(verify_csrf)])
@limiter.limit("5/minute")
async def change_password_send_code(
    request: Request,
    body: ChangePasswordRequest,
    user: Annotated[User, Depends(get_current_user)],
    db: Annotated[AsyncSession, Depends(get_db)],
):
    if not verify_password(user.password_hash, body.current_password):
        raise HTTPException(
            status_code=400,
            detail={"error": {"code": "invalid_password", "message": "Неверный текущий пароль"}},
        )
    try:
        result = await create_and_send_code(
            db,
            email=user.email,
            purpose=EmailCodePurpose.change_password,
            payload={"new_password_hash": hash_password(body.new_password)},
            user_id=user.id,
        )
    except EmailCodeError as e:
        raise _http_from_email_code(e) from e
    await db.commit()
    return result


@router.post("/change-password/confirm", dependencies=[Depends(verify_csrf)])
@limiter.limit("10/minute")
async def change_password_confirm(
    request: Request,
    body: ChangePasswordConfirmRequest,
    user: Annotated[User, Depends(get_current_user)],
    db: Annotated[AsyncSession, Depends(get_db)],
    response: Response,
):
    try:
        payload = await consume_code(
            db,
            email=user.email,
            purpose=EmailCodePurpose.change_password,
            code=body.code,
            user_id=user.id,
        )
    except EmailCodeError as e:
        raise _http_from_email_code(e) from e

    new_hash = str(payload.get("new_password_hash") or "")
    if not new_hash:
        raise HTTPException(
            status_code=400,
            detail={"error": {"code": "invalid_challenge", "message": "Запросите код заново"}},
        )
    user.password_hash = new_hash
    user.must_change_password = False
    await auth_service.revoke_all_user_tokens(db, user.id)
    await db.commit()
    response.delete_cookie(ACCESS_COOKIE, path="/")
    response.delete_cookie(REFRESH_COOKIE, path="/")
    return {"ok": True}


@router.post("/change-password", dependencies=[Depends(verify_csrf)])
@limiter.limit("5/minute")
async def change_password_legacy(
    request: Request,
    body: ChangePasswordRequest,
    user: Annotated[User, Depends(get_current_user)],
    db: Annotated[AsyncSession, Depends(get_db)],
):
    """Совместимость: раньше менял пароль сразу. Теперь только шлёт код."""
    return await change_password_send_code(request, body, user, db)


@router.post("/force-change-password", dependencies=[Depends(verify_csrf)])
async def force_change_password(
    body: ForceChangePasswordRequest,
    user: Annotated[User, Depends(get_current_user)],
    db: Annotated[AsyncSession, Depends(get_db)],
):
    if not user.must_change_password:
        raise HTTPException(
            status_code=400,
            detail={"error": {"code": "not_required", "message": "Смена пароля не требуется"}},
        )
    user.password_hash = hash_password(body.new_password)
    user.must_change_password = False
    await auth_service.revoke_all_user_tokens(db, user.id)
    await db.commit()
    return {"ok": True}
