from datetime import UTC, datetime, timedelta
from unittest.mock import AsyncMock

import pytest
from sqlalchemy import delete, select

from app.core.config import get_settings
from app.models.device_push_token import DevicePushToken
from app.models.notification import Notification, TaskDelivery
from app.models.project import ProjectMember
from app.models.task import Task, TaskAssignee
from app.services import delivery_queue, fcm_service, notify_service
from tests.conftest import TestSession
from tests.test_rhythm import _world


@pytest.mark.asyncio
@pytest.mark.parametrize(
    "event", ["assigned", "completed", "left", "removed", "reopened", "rollback"]
)
async def test_task_delivery(monkeypatch, event):
    w = await _world()
    now = datetime.now(UTC)
    completed = event in ("completed", "reopened")
    recipient = w.admin if completed else w.member
    monkeypatch.setattr(delivery_queue, "AsyncSessionLocal", TestSession)
    send = AsyncMock(side_effect=[0, 1])
    monkeypatch.setattr(fcm_service, "send_fcm_to_users", send)
    async with TestSession() as db:
        device = DevicePushToken(
            user_id=recipient.id, platform="ios", token="fixture", created_at=now, updated_at=now
        )
        db.add(device)
        await db.flush()
        task = await db.get(Task, w.tasks["overdue"])
        if completed:
            task.status_id = w.cols[3]
            task.closed_at = now
            await notify_service.notify_task_completed(db, actor=w.member, task=task)
        else:
            await notify_service.notify_assignees(
                db, actor=w.admin, task=task, new_assignee_ids=[w.member.id], all_assignees=[]
            )
        send.assert_not_awaited()
        if event == "rollback":
            await db.rollback()
            assert await delivery_queue.drain_tasks(get_settings()) == 0
            return
        await db.commit()
    at = now + timedelta(seconds=5)
    assert await delivery_queue.drain_tasks(get_settings(), now=at) == 1
    assert send.await_args.kwargs["destination_id"] == device.id
    assert send.await_args.kwargs["data"]["kind"] == (
        "task_completed" if completed else "task_assigned"
    )
    async with TestSession() as db:
        if event == "removed":
            await db.execute(delete(TaskAssignee).where(TaskAssignee.task_id == task.id))
        elif event == "left":
            await db.execute(delete(ProjectMember).where(ProjectMember.user_id == recipient.id))
        elif event == "reopened":
            reopened = await db.get(Task, task.id)
            reopened.closed_at = None
            reopened.status_id = w.cols[0]
        await db.commit()
    assert await delivery_queue.drain_tasks(get_settings(), now=at + timedelta(minutes=6)) == 1
    async with TestSession() as db:
        job = (await db.scalars(select(TaskDelivery))).one()
        assert job.status == ("accepted" if event in ("assigned", "completed") else "expired")
        assert job.next_at is None
        assert send.await_count == (2 if job.status == "accepted" else 1)
        assert len((await db.scalars(select(Notification))).all()) == 1
