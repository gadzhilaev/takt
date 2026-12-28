"""Large synthetic workspace for the isolated process started by run.py."""

import os
import uuid
from datetime import UTC, datetime, timedelta
from pathlib import Path
from urllib.parse import parse_qs, urlparse


def local_socket():
    url = urlparse(os.environ.get("DATABASE_URL", ""))
    host = parse_qs(url.query).get("host", [])
    return (
        url.scheme == "postgresql+asyncpg"
        and not url.hostname
        and len(host) == 1
        and Path(host[0]).resolve() == Path.cwd()
        and (Path.cwd() / "pg" / "PG_VERSION").is_file()
    )


async def populate(db, owner):
    if (
        os.environ.get("ENV") != "test"
        or not Path.cwd().name.startswith("takt-qa-")
        or not local_socket()
    ):
        raise RuntimeError("Large board is restricted to the disposable test cluster")
    from app.models.task import Task, TaskAssignee
    from app.models.team import TaskStatus
    from app.models.user import User
    from app.services.project_service import create_project
    from sqlalchemy import insert, select

    colleagues = [
        User(name=f"Участник {index}", email=f"fixture-{index}@example.com")
        for index in range(1, 10)
    ]
    db.add_all(colleagues)
    await db.flush()
    members = [member.id for member in colleagues]
    project = await create_project(
        db,
        name="00 · Весенний семестр",
        description="",
        color="#315F72",
        icon="folder",
        creator=owner,
        member_ids=members,
    )
    for index in range(1, 30):
        await create_project(
            db,
            name=f"Проект {index:02}",
            description="",
            color="#315F72",
            icon="folder",
            creator=owner,
        )
    columns = list(
        await db.scalars(
            select(TaskStatus)
            .where(TaskStatus.project_id == project.id)
            .order_by(TaskStatus.position)
        )
    )
    now = datetime.now(UTC)
    rows, assignments = [], []
    for index in range(1000):
        identity = uuid.uuid4()
        column = columns[index % len(columns)]
        label = f"Задача {index + 1}"
        if index == 0:
            label = ("Проверить программу 📌 " * 10)[:200]
        # Task 1000 was completed two hours ago. Its display must not keep ticking.
        if index == 999 and not column.is_done:
            raise RuntimeError("The fourth default column must be a completion status")
        rows.append(
            {
                "id": identity,
                "project_id": project.id,
                "author_id": owner.id,
                "status_id": column.id,
                "title": label,
                "description": "Смета 7351" if index == 998 else "",
                "position": 1024 * index,
                "due_date": now + timedelta(hours=(-3 if index == 0 else 1)),
                "created_at": now - timedelta(hours=7, minutes=47)
                if index == 999
                else now,
                "closed_at": (now - timedelta(hours=2) if index == 999 else now)
                if column.is_done
                else None,
            }
        )
        for user in [owner.id, *members] if index == 0 else [owner.id]:
            assignments.append({"task_id": identity, "user_id": user})
    await db.execute(insert(Task), rows)
    await db.execute(insert(TaskAssignee), assignments)
