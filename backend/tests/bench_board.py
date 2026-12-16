"""Opt-in local test. Run pytest -s tests/bench_board.py on disposable track_test."""
import asyncio
import statistics
import time
import uuid

import pytest
from sqlalchemy import insert

from app.models.task import Task, TaskAssignee
from tests.conftest import TestSession, current_user_id


@pytest.mark.asyncio
async def test_parallel_board_reads(admin_client):
    client = admin_client
    user = uuid.UUID(await current_user_id(client))
    columns = (await client.get("/api/v1/settings/statuses")).json()["items"]
    col = next(c for c in columns if c.get("project_id"))
    project = uuid.UUID(col["project_id"])
    ids = [uuid.uuid4() for _ in range(1000)]
    async with TestSession() as db:
        await db.execute(insert(Task), [
            dict(id=pk, title=f"QA {i}", author_id=user, status_id=uuid.UUID(col["id"]),
                 project_id=project, position=float(i * 1024)) for i, pk in enumerate(ids)
        ])
        await db.execute(insert(TaskAssignee), [dict(user_id=user, task_id=pk) for pk in ids])
        await db.commit()

    async def read(page):
        start = time.perf_counter()
        res = await client.get("/api/v1/tasks", params={
            "project_id": str(project), "page": page, "page_size": 200,
        })
        assert res.status_code == 200 and len(res.json()["items"]) == 200
        return time.perf_counter() - start, {uuid.UUID(t["id"]) for t in res.json()["items"]}

    times = []
    for _ in range(4):
        batch = await asyncio.gather(*(read(page) for page in range(1, 6)))
        assert set.union(*(rows for _, rows in batch)) == set(ids)
        times.extend(t for t, _ in batch)
    print(f"20 reads, 5 concurrent, median={statistics.median(times):.3f}s "
          f"p95={sorted(times)[18]:.3f}s")
