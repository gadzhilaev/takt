from __future__ import annotations

import uuid
from datetime import UTC, datetime

from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.models.notification import Notification
from app.models.project import Project
from app.models.task import Task
from app.models.user import User
from app.services.delivery_queue import enqueue_task
from app.services.ru_names import format_assignment_line, format_completed_line


async def create_in_app(
    db: AsyncSession,
    *,
    user_id: uuid.UUID,
    actor_id: uuid.UUID | None,
    kind: str,
    title: str,
    body: str | None = None,
    task_id: uuid.UUID | None = None,
    project_id: uuid.UUID | None = None,
) -> Notification:
    n = Notification(
        user_id=user_id,
        actor_id=actor_id,
        kind=kind,
        title=title,
        body=body,
        task_id=task_id,
        project_id=project_id,
        is_read=False,
        created_at=datetime.now(UTC),
    )
    db.add(n)
    return n


def task_deep_link(project_id: uuid.UUID | None, task_id: uuid.UUID) -> str:
    if project_id:
        return f"/app/projects/{project_id}?task={task_id}"
    return f"/app/tasks/{task_id}"


async def notify_assignees(
    db: AsyncSession,
    *,
    actor: User,
    task: Task,
    new_assignee_ids: list[uuid.UUID],
    all_assignees: list[tuple[uuid.UUID, str]],
    settings: Settings | None = None,
) -> None:
    """Notify only newly assigned users (exclude actor). Short card copy."""
    _ = all_assignees
    recipients = [uid for uid in new_assignee_ids if uid != actor.id]
    if not recipients:
        return

    project_name: str | None = None
    if task.project_id:
        project = await db.get(Project, task.project_id)
        project_name = project.name if project else None

    subject = format_assignment_line(actor_name=actor.name)
    body = subject if not project_name else f"{subject}\nПроект {project_name}"
    card_title = (task.title or "Задача").strip()[:255]

    for uid in recipients:
        note = await create_in_app(
            db,
            user_id=uid,
            actor_id=actor.id,
            kind="task_assigned",
            title=card_title,
            body=body,
            task_id=task.id,
            project_id=task.project_id,
        )
        await enqueue_task(db, note)


async def notify_task_completed(
    db: AsyncSession,
    *,
    actor: User,
    task: Task,
    settings: Settings | None = None,
) -> None:
    """Notify task author when task first enters an is_done column."""
    if task.author_id == actor.id:
        return
    subject = format_completed_line(actor_name=actor.name)
    project_name: str | None = None
    if task.project_id:
        project = await db.get(Project, task.project_id)
        project_name = project.name if project else None
    body = subject if not project_name else f"{subject}\nПроект {project_name}"
    card_title = (task.title or "Задача").strip()[:255]
    note = await create_in_app(
        db,
        user_id=task.author_id,
        actor_id=actor.id,
        kind="task_completed",
        title=card_title,
        body=body,
        task_id=task.id,
        project_id=task.project_id,
    )
    await enqueue_task(db, note)


async def notify_task_due(
    db: AsyncSession,
    *,
    task: Task,
    kind: str,
    subject: str,
    push_title: str,
    settings: Settings | None = None,
) -> None:
    """Notify all assignees about due-soon or overdue (no actor)."""
    from app.services.delivery_queue import enqueue_due
    recipients = [a.user_id for a in (task.assignees or [])]
    if not recipients:
        return

    project_name: str | None = None
    if task.project_id:
        project = await db.get(Project, task.project_id)
        project_name = project.name if project else None

    body = subject if not project_name else f"{subject}\nПроект {project_name}"
    card_title = (task.title or "Задача").strip()[:255]

    for uid in recipients:
        note = await create_in_app(
            db,
            user_id=uid,
            actor_id=None,
            kind=kind,
            title=card_title,
            body=body,
            task_id=task.id,
            project_id=task.project_id,
        )
        await enqueue_due(db, note, task.due_date)
