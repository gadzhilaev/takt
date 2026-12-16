"""At-least-once task push delivery. Each destination commits separately."""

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
from app.models.notification import DueDelivery, Notification, TaskDelivery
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
    await _enqueue(db, note, DueDelivery, due_date=due)


async def enqueue_task(db: AsyncSession, note: Notification) -> None:
    await _enqueue(db, note, TaskDelivery)


async def _enqueue(db, note, model_class, **fields):
    await db.flush()
    for channel, model in TARGETS.items():
        ids = await db.scalars(select(model.id).where(model.user_id == note.user_id))
        for destination in ids:
            db.add(
                model_class(
                    notification_id=note.id,
                    destination_id=destination,
                    **fields,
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
    completed = note.kind == "task_completed"
    filters = [
        Task.author_id == note.user_id
        if completed
        else select(TaskAssignee.task_id)
        .where(TaskAssignee.task_id == Task.id, TaskAssignee.user_id == note.user_id)
        .exists(),
        TaskStatus.is_done.is_(completed),
        Task.closed_at.is_not(None) if completed else Task.closed_at.is_(None),
    ]
    if isinstance(job, DueDelivery):
        filters.append(Task.due_date == job.due_date)
    if completed:
        filters.append(Task.closed_at <= note.created_at)
    task = await db.scalar(
        select(Task)
        .join(TaskStatus, Task.status_id == TaskStatus.id)
        .join(Project, Project.id == Task.project_id)
        .join(User, User.id == note.user_id)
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
            *filters,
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
    titles = {
        "task_assigned": "Новая задача",
        "task_completed": "Задача выполнена",
        "task_overdue": "Срок просрочен",
        "task_due_soon": "Скоро срок",
    }
    subject = (note.body or "").partition("\n")[0]
    if note.kind == "task_due_soon":
        hours = max(1, int((job.due_date - now).total_seconds() // 3600))
        subject = f"Срок через {hours} ч."
    args = dict(
        user_ids=[note.user_id],
        destination_id=job.destination_id,
        title=titles[note.kind],
        body=f"{task.title}\n{subject}".strip(),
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
        logger.warning("Task push attempt failed on %s", job.channel)
        accepted = 0
    return "accepted" if accepted else ("failed" if job.attempts >= 5 else "retry")


async def drain_due(settings: Settings, *, now: datetime | None = None) -> int:
    return await _drain(settings, DueDelivery, now)


async def drain_tasks(settings: Settings, *, now: datetime | None = None) -> int:
    return await _drain(settings, TaskDelivery, now)


async def _drain(settings, model, now):
    deadline = time.monotonic() + 40
    processed = 0
    while processed < 100 and time.monotonic() < deadline:
        at = now or datetime.now(UTC)
        async with AsyncSessionLocal() as db, db.begin():
            job = await db.scalar(
                select(model)
                .where(model.next_at <= at)
                .order_by(model.next_at, model.id)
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


async def delivery_loop(stop: asyncio.Event, settings: Settings) -> None:
    from app.services.job_health import tick

    interval = 5
    tick("task_push", interval)
    while not stop.is_set():
        try:
            await drain_tasks(settings)
            tick("task_push", interval)
        except Exception:
            logger.exception("Task delivery pass failed")
            tick("task_push", interval, failed=True)
        try:
            await asyncio.wait_for(stop.wait(), timeout=interval)
        except TimeoutError:
            continue
