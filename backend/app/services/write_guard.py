import uuid
from datetime import UTC, datetime, timedelta

from fastapi import HTTPException
from pydantic import AwareDatetime
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.task import Task
from app.schemas.task import TaskMove, TaskUpdate
from app.services import task_service


class VersionedEdit(TaskUpdate):
    expected_updated_at: AwareDatetime | None = None


class VersionedMove(TaskMove):
    expected_updated_at: AwareDatetime | None = None


async def locked_task(db: AsyncSession, task_id: uuid.UUID) -> Task | None:
    query = task_service.task_query_base().where(Task.id == task_id).with_for_update(of=Task)
    return await db.scalar(query.execution_options(populate_existing=True))


def check_version(task: Task, expected: datetime | None) -> None:
    if expected is not None and task.updated_at != expected:
        raise HTTPException(
            409,
            detail={
                "error": {
                    "code": "task_conflict",
                    "message": "Задача изменилась. Сверьте правки с актуальной версией.",
                }
            },
        )
    # Relationship-only edits must also invalidate open forms.
    task.updated_at = max(datetime.now(UTC), task.updated_at + timedelta(microseconds=1))


async def find_retry(
    db: AsyncSession, key: uuid.UUID, original_id: uuid.UUID, project_id: uuid.UUID
) -> Task | None:
    # Include soft deletes and exact retries from releases before migration 027.
    item = await db.scalar(
        select(Task).where((Task.creation_key == key) | (Task.id == original_id)).with_for_update()
    )
    if item is None:
        return None
    if item.deleted_at or item.project_id != project_id:
        raise HTTPException(409, detail="Задача уже удалена или перенесена")
    if item.id != original_id:
        raise HTTPException(
            409,
            detail={
                "error": {
                    "code": "creation_conflict",
                    "message": "Задача уже создана с другими данными. Откройте её на доске.",
                    "task_id": str(item.id),
                }
            },
        )
    if item.creation_key is None:
        item.creation_key = key
    return await task_service.get_task(db, item.id)
