from unittest.mock import AsyncMock
from uuid import uuid4

import pytest

from app.services import fcm_service, push_service
from tests.conftest import register_verified

ROOT = "/api/v1/notifications"


@pytest.mark.parametrize("kind", ["app", "browser"])
async def test_device_test_only_targets_current_owner(admin_client, monkeypatch, kind):
    send = AsyncMock(return_value=1)
    if kind == "app":
        monkeypatch.setattr(fcm_service, "send_fcm_to_users", send)
        response = await admin_client.post(
            ROOT + "/device-token",
            json={"platform": "ios", "token": str(uuid4()), "explicit_opt_in": True},
        )
    else:
        monkeypatch.setattr(push_service, "vapid_configured", lambda _: True)
        monkeypatch.setattr(push_service, "send_push_to_users", send)
        response = await admin_client.post(ROOT + "/push/subscribe", json={
            "endpoint": "https://fcm.googleapis.com/test",
            "keys": {"auth": "test", "p256dh": "test"},
        })
    assert response.status_code == 200
    devices = (await admin_client.get(ROOT + "/devices")).json()["items"]
    device = devices[0]
    path = f"{ROOT}/devices/{kind}/{device['id']}/test"
    result = await admin_client.post(path)
    assert result.json() == {"accepted": True}
    assert str(send.await_args.kwargs["destination_id"]) == device["id"]
    admin_client.cookies.clear()
    await register_verified(admin_client, name="Other", email="test-other@example.org")
    assert (await admin_client.post(path)).status_code == 404
    send.assert_awaited_once()
