from uuid import uuid4

from app.core.config import get_settings

BASE = "/api/v1/notifications"
PATH = f"{BASE}/device-token"


async def mobile_login(client):
    settings = get_settings()
    client.cookies.clear()
    response = await client.post(
        "/api/v1/auth/login",
        headers={"X-Client-Platform": "mobile", "X-Client-Device-ID": str(uuid4())},
        json={"email": settings.ADMIN_EMAIL, "password": settings.ADMIN_PASSWORD},
    )
    assert response.status_code == 200
    sessions = (await client.get("/api/v1/auth/sessions")).json()["items"]
    return next(s["id"] for s in sessions if s["is_current"] and s["is_mobile"])


async def test_old_mobile_needs_one_time_confirmation(client):
    sid = await mobile_login(client)
    payload = {"token": "test-installation", "platform": "ios"}
    denied = await client.post(PATH, json=payload)
    assert denied.status_code == 403
    assert denied.json()["detail"]["error"]["code"] == "push_opt_in_required"
    assert len(denied.content) == 133
    assert (await client.post(f"{BASE}/mobile-consent/{sid}")).status_code == 200
    refusal = await client.post(PATH, json={**payload, "explicit_opt_in": False})
    assert refusal.status_code == 403
    for _ in range(2):
        assert (await client.post(PATH, json=payload)).status_code == 200
    payload["token"] = "another-installation"
    assert (await client.post(PATH, json=payload)).status_code == 403
    assert (await client.post(PATH, json={**payload, "explicit_opt_in": True})).status_code == 200


async def test_grant_does_not_follow_user_to_another_session(client):
    sid = await mobile_login(client)
    assert (await client.post(f"{BASE}/mobile-consent/{sid}")).status_code == 200
    assert await mobile_login(client) != sid
    payload = {"token": "second-device", "platform": "android"}
    assert (await client.post(PATH, json=payload)).status_code == 403


async def test_consent_rejects_browser_and_unknown_sessions(admin_client):
    sessions = (await admin_client.get("/api/v1/auth/sessions")).json()["items"]
    for sid in [sessions[0]["id"], uuid4()]:
        response = await admin_client.post(f"{BASE}/mobile-consent/{sid}")
        assert response.status_code == 404
