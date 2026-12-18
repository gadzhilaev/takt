from uuid import uuid4

import pytest

from app.core.config import get_settings


@pytest.mark.parametrize("platform", ["ios", "android", "mobile"])
async def test_history_after_logout(client, platform):
    settings = get_settings()
    creds = {"email": settings.ADMIN_EMAIL, "password": settings.ADMIN_PASSWORD}
    login = "/api/v1/auth/login"
    me = "/api/v1/auth/me"
    headers = {"X-Client-Platform": platform, "X-Client-Device-ID": str(uuid4())}
    assert (await client.post(login, headers=headers, json=creds)).status_code == 200
    sessions = (await client.get("/api/v1/auth/sessions")).json()["items"]
    current = next(s for s in sessions if s["is_current"])
    assert current["is_mobile"]
    path = f"/api/v1/notifications/mobile-consent/{current['id']}"
    assert (await client.post(path)).status_code == 200
    assert (await client.post("/api/v1/auth/logout")).is_success
    client.cookies.clear()
    assert (await client.post(login, json=creds)).status_code == 200
    assert (await client.get(me)).json()["has_mobile_login"] is True


async def test_web_only_account(client):
    from tests.conftest import register_verified

    await register_verified(client, name="Web Only", email="webonly@example.com")
    assert (await client.get("/api/v1/auth/me")).json()["has_mobile_login"] is False
