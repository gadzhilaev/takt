"""At-least-once deadline push delivery. Each destination commits separately."""

import asyncio
import logging
import time
from datetime import UTC, datetime, timedelta

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.db.session import AsyncSessionLocal
from app.models.auth import RefreshToken
from app.models.device_push_token import DevicePushToken
from app.models.notification import DueDelivery, Notification
from app.models.project import Project, ProjectMember
from app.models.push_subscription import PushSubscription
from app.models.task import Task, TaskAssignee
from app.models.team import TaskStatus
from app.models.user import User
from app.services import fcm_service, push_service

logger = logging.getLogger(__name__)
TARGETS = {"web": PushSubscription, "fcm": DevicePushToken}


async def enqueue_due(db: AsyncSession, note: Notification, due: datetime | None) -> None:
    if due is None:
        return
    await db.flush()
    for channel, model in TARGETS.items():
        ids = await db.scalars(select(model.id).where(model.user_id == note.user_id))
        for destination in ids:
            db.add(
                DueDelivery(
                    notification_id=note.id,
                    destination_id=destination,
                    due_date=due,
                    channel=channel,
                    next_at=note.created_at,
                )
            )


async def _deliver(db, job, note, now, settings):
    from app.services.notify_service import task_deep_link

    if (
        note.is_read
        or now - note.created_at > timedelta(days=1)
        or (note.kind == "task_due_soon" and now >= job.due_date)
    ):
        return "expired"
    task = await db.scalar(
        select(Task)
        .join(TaskStatus, Task.status_id == TaskStatus.id)
        .join(Project, Project.id == Task.project_id)
        .join(TaskAssignee, TaskAssignee.task_id == Task.id)
        .join(User, User.id == TaskAssignee.user_id)
        .join(
            ProjectMember,
            (ProjectMember.project_id == Task.project_id) & (ProjectMember.user_id == User.id),
        )
        .where(
            Task.id == note.task_id,
            Task.project_id == note.project_id,
            User.id == note.user_id,
            User.is_active.is_(True),
            Project.is_archived.is_(False),
            Task.archived_at.is_(None),
            Task.deleted_at.is_(None),
            Task.closed_at.is_(None),
            TaskStatus.is_done.is_(False),
            Task.due_date == job.due_date,
        )
    )
    destination = await db.get(TARGETS[job.channel], job.destination_id)
    if not task or not destination or destination.user_id != note.user_id:
        return "expired"
    if destination.session_id is not None and not await db.scalar(
        select(RefreshToken.id)
        .where(
            RefreshToken.session_id == destination.session_id,
            RefreshToken.user_id == note.user_id,
            RefreshToken.revoked_at.is_(None),
            RefreshToken.expires_at > now,
        )
        .limit(1)
    ):
        return "expired"
    url = task_deep_link(task.project_id, task.id)
    overdue = note.kind == "task_overdue"
    args = dict(
        user_ids=[note.user_id],
        destination_id=job.destination_id,
        title="Срок просрочен" if overdue else "Скоро срок",
        body=f"{task.title}\nСрок просрочен" if overdue else task.title,
    )
    job.attempts += 1
    try:
        async with asyncio.timeout(20):
            if job.channel == "web":
                accepted = await push_service.send_push_to_users(
                    db, settings, **args, url=url, tag=f"{note.kind}-{task.id}"
                )
            else:
                accepted = await fcm_service.send_fcm_to_users(
                    db,
                    settings,
                    **args,
                    data={
                        "kind": note.kind,
                        "task_id": str(task.id),
                        "project_id": str(task.project_id),
                        "url": url,
                    },
                )
    except Exception:
        logger.warning("Deadline push attempt failed on %s", job.channel)
        accepted = 0
    return "accepted" if accepted else ("failed" if job.attempts >= 5 else "retry")


async def drain_due(settings: Settings, *, now: datetime | None = None) -> int:
    deadline = time.monotonic() + 40
    processed = 0
    while processed < 100 and time.monotonic() < deadline:
        at = now or datetime.now(UTC)
        async with AsyncSessionLocal() as db, db.begin():
            job = await db.scalar(
                select(DueDelivery)
                .where(DueDelivery.next_at <= at)
                .order_by(DueDelivery.next_at, DueDelivery.id)
                .limit(1)
                .with_for_update(skip_locked=True)
            )
            if job is None:
                break
            note = await db.get(Notification, job.notification_id)
            job.status = await _deliver(db, job, note, at, settings)
            job.next_at = (
                at + timedelta(minutes=5 * 2 ** (job.attempts - 1))
                if job.status == "retry"
                else None
            )
            processed += 1
    return processed
