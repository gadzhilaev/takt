"""Opt-in local measurements. Run only on a disposable track_test database."""

import math
import statistics
import time
import uuid

import pytest
from sqlalchemy import Engine, event, insert

from app.models.project import Project, ProjectMember
from app.models.task import Task, TaskAssignee
from app.models.team import TaskStatus
from tests.conftest import TestSession, current_user_id


@pytest.mark.asyncio
async def test_workspace_reads(admin_client):
    user = uuid.UUID(await current_user_id(admin_client))
    projects = [uuid.uuid4() for _ in range(30)]
    columns = [uuid.uuid4() for _ in projects]
    tasks = [uuid.uuid4() for _ in range(1000)]
    async with TestSession() as db:
        await db.execute(
            insert(Project),
            [dict(id=pid, name=f"[E2E] Team {i}") for i, pid in enumerate(projects)],
        )
        await db.execute(
            insert(ProjectMember), [dict(project_id=pid, user_id=user) for pid in projects]
        )
        await db.execute(
            insert(TaskStatus),
            [
                dict(id=column, project_id=pid, name="Next")
                for column, pid in zip(columns, projects, strict=True)
            ],
        )
        await db.execute(
            insert(Task),
            [
                dict(
                    id=pk,
                    title=f"QA {i}",
                    author_id=user,
                    status_id=columns[0],
                    project_id=projects[0],
                    position=float(i * 1024),
                )
                for i, pk in enumerate(tasks)
            ],
        )
        await db.execute(insert(TaskAssignee), [dict(user_id=user, task_id=pk) for pk in tasks])
        await db.commit()

    calls = 0

    def count(*_):
        nonlocal calls
        calls += 1

    event.listen(Engine, "before_cursor_execute", count)
    try:
        for label, url in [
            ("projects", "/api/v1/projects"),
            ("board", f"/api/v1/tasks?project_id={projects[0]}&page_size=200"),
        ]:
            times, queries = [], []
            for trial in range(22):
                calls = 0
                start = time.perf_counter()
                response = await admin_client.get(url)
                elapsed = (time.perf_counter() - start) * 1000
                assert response.status_code == 200
                payload = response.json()
                if label == "projects":
                    rows = {item["id"]: item for item in payload["items"]}
                    assert rows[str(projects[0])]["progress"]["total"] == len(tasks)
                    assert all(str(pid) in rows for pid in projects)
                else:
                    assert [uuid.UUID(t["id"]) for t in payload["items"]] == tasks[:200]
                    assert payload["total"] == len(tasks)
                assert calls > 0
                if trial >= 2:
                    times.append(elapsed)
                    queries.append(calls)
            print(
                f"{label} reads={len(times)} sql={statistics.median(queries):g} "
                f"median={statistics.median(times):.1f}ms "
                f"p95={sorted(times)[math.ceil(len(times) * 0.95) - 1]:.1f}ms"
            )
    finally:
        event.remove(Engine, "before_cursor_execute", count)


@pytest.mark.asyncio
async def test_open_four_columns(admin_client):
    """Compare the two read paths on the same board, alternating run order."""
    me = uuid.UUID(await current_user_id(admin_client))
    project = uuid.uuid4()
    columns = [uuid.uuid4() for _ in range(4)]
    tasks = [uuid.uuid4() for _ in range(1000)]
    async with TestSession() as db:
        db.add(Project(id=project, name="[E2E] QA board"))
        await db.flush()
        db.add(ProjectMember(user_id=me, project_id=project))
        await db.execute(
            insert(TaskStatus),
            [
                dict(id=pk, project_id=project, name=f"Column {i}", position=i, is_done=i == 3)
                for i, pk in enumerate(columns)
            ],
        )
        await db.execute(
            insert(Task),
            [
                dict(
                    id=pk,
                    title=f"QA {i}",
                    author_id=me,
                    status_id=columns[i % 4],
                    project_id=project,
                    position=float(i * 1024),
                )
                for i, pk in enumerate(tasks)
            ],
        )
        await db.execute(insert(TaskAssignee), [dict(user_id=me, task_id=pk) for pk in tasks])
        await db.commit()

    base = f"/api/v1/projects/{project}"

    async def get(url):
        response = await admin_client.get(url)
        assert response.status_code == 200
        return response.json()

    async def separate():
        details = await get(base)
        statuses = await get(f"/api/v1/settings/statuses?project_id={project}")
        return {
            "project": details["project"],
            "statuses": statuses["items"],
            "pages": {
                str(sid): await get(
                    f"/api/v1/tasks?project_id={project}&status_id={sid}&page_size=30"
                )
                for sid in columns
            },
        }

    async def combined():
        return await get(f"{base}/board")

    calls = 0

    def count(*_):
        nonlocal calls
        calls += 1

    expected = await separate()
    assert await combined() == expected
    event.listen(Engine, "before_cursor_execute", count)
    try:
        samples = {separate: [], combined: []}
        budgets = {separate: [], combined: []}
        for i in range(12):
            for read in (separate, combined) if i % 2 == 0 else (combined, separate):
                calls = 0
                start = time.perf_counter()
                response = await read()
                samples[read].append((time.perf_counter() - start) * 1000)
                assert response == expected
                budgets[read].append(calls)
        for read in samples:
            print(
                f"board-{read.__name__} reads={len(samples[read])} "
                f"sql={statistics.median(budgets[read]):g} "
                f"median={statistics.median(samples[read]):.1f}ms"
            )
    finally:
        event.remove(Engine, "before_cursor_execute", count)
