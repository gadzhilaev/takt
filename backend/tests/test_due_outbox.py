from datetime import UTC, datetime, timedelta
from unittest.mock import AsyncMock
from uuid import UUID

import pytest
from sqlalchemy import select

from app.core.config import get_settings
from app.models.device_push_token import DevicePushToken
from app.models.notification import DueDelivery
from app.models.push_subscription import PushSubscription
from app.models.task import Task
from app.services import delivery_queue, due_reminder_service, fcm_service, push_service
from tests.conftest import TestSession, current_user_id


@pytest.mark.asyncio
@pytest.mark.parametrize("outcome", ["retry", "archive", "exhaust", "unsubscribe"])
async def test_deadline_outbox(admin_client, monkeypatch, outcome):
    client = admin_client
    user = UUID(await current_user_id(client))
    settings = get_settings()
    now = datetime.now(UTC)
    columns = (await client.get("/api/v1/settings/statuses")).json()["items"]
    response = await client.post(
        "/api/v1/tasks",
        json={
            "title": "Queue QA",
            "status_id": next(x["id"] for x in columns if not x["is_done"]),
            "assignee_ids": [str(user)],
            "due_date": (now + timedelta(hours=5)).isoformat(),
        },
    )
    task_id = UUID(response.json()["task"]["id"])
    async with TestSession() as db:
        device = DevicePushToken(
            user_id=user, platform="ios", token="fixture", created_at=now, updated_at=now
        )
        web = PushSubscription(
            user_id=user,
            endpoint="https://test.invalid",
            p256dh="fixture",
            auth="fixture",
            created_at=now,
            updated_at=now,
        )
        db.add_all([device, web])
        await db.commit()
    monkeypatch.setattr(delivery_queue, "AsyncSessionLocal", TestSession)
    monkeypatch.setattr(due_reminder_service, "AsyncSessionLocal", TestSession)
    browser = AsyncMock(return_value=1)
    phone = AsyncMock(return_value=0)
    monkeypatch.setattr(push_service, "send_push_to_users", browser)
    monkeypatch.setattr(fcm_service, "send_fcm_to_users", phone)
    for _ in range(2):
        await due_reminder_service.process_due_reminders(settings=settings, now=now)
    browser.assert_not_awaited()
    at = now + timedelta(seconds=10)
    assert await delivery_queue.drain_due(settings, now=at) == 2
    assert await delivery_queue.drain_due(settings, now=at) == 0
    assert phone.await_args.kwargs["destination_id"] == device.id
    if outcome == "archive":
        async with TestSession() as db:
            (await db.get(Task, task_id)).archived_at = at
            await db.commit()
    elif outcome == "unsubscribe":
        async with TestSession() as db:
            await db.delete(await db.get(DevicePushToken, device.id))
            await db.commit()
    elif outcome == "retry":
        phone.return_value = 1
    for minutes in (5, 15, 35, 75, 155):
        await delivery_queue.drain_due(settings, now=at + timedelta(minutes=minutes))
    browser.assert_awaited_once()
    expected = {
        "retry": ("accepted", 2),
        "archive": ("expired", 1),
        "unsubscribe": ("expired", 1),
        "exhaust": ("failed", 5),
    }[outcome]
    async with TestSession() as db:
        job = (await db.scalars(select(DueDelivery).where(DueDelivery.channel == "fcm"))).one()
        assert (job.status, phone.await_count) == expected
        assert job.next_at is None
