"""User-visible read paths, real PostgreSQL and a per-request SQL budget."""

import uuid
from contextlib import contextmanager
from datetime import UTC, datetime

import pytest
from sqlalchemy import Engine, event

from app.models.platform import ProjectRestriction
from app.models.project import Project, ProjectMember, ProjectMemberRole
from app.models.task import ChecklistItem, Comment, Task, TaskAssignee
from app.models.team import TaskStatus
from app.models.user import PlatformRole, User
from tests.conftest import TestSession, current_user_id


@contextmanager
def _statement_count():
    calls = []

    def record(*_):
        calls.append(1)

    event.listen(Engine, "before_cursor_execute", record)
    try:
        yield calls
    finally:
        event.remove(Engine, "before_cursor_execute", record)


async def _project(db, user, name, *, archived=False, role=ProjectMemberRole.member):
    p = Project(name=name, is_archived=archived)
    db.add(p)
    await db.flush()
    columns = [
        TaskStatus(project_id=p.id, name=title, is_done=bool(i), position=i)
        for i, title in enumerate(("Next", "Done"))
    ]
    db.add_all([ProjectMember(user_id=user, project_id=p.id, role=role), *columns])
    await db.flush()
    return p.id, columns[0].id, columns[1].id


def _task(pid, col, user, idx=0, **extra):
    return Task(
        project_id=pid,
        title=f"Card {idx}",
        author_id=user,
        status_id=col,
        position=idx * 1024,
        **extra,
    )


@pytest.mark.asyncio
async def test_many_projects_keep_one_read_budget_and_real_progress(admin_client):
    me = uuid.UUID(await current_user_id(admin_client))
    now = datetime.now(UTC)
    async with TestSession() as db:
        pid, todo, done = await _project(db, me, "Busy")
        other = User(name="QA partner", email="partner@example.com")
        db.add(other)
        await db.flush()
        db.add(ProjectMember(user_id=other.id, project_id=pid))
        root = _task(pid, todo, me)
        db.add(root)
        await db.flush()
        db.add_all(
            [
                _task(pid, done, other.id, 1, closed_at=now),
                _task(pid, todo, me, 2),
                _task(pid, done, me, 3, archived_at=now),
                _task(pid, done, me, 4, deleted_at=now),
                _task(pid, done, me, 5, parent_id=root.id),
            ]
        )
        await db.commit()
    with _statement_count() as one:
        first = await admin_client.get("/api/v1/projects")
    assert first.status_code == 200
    async with TestSession() as db:
        for index in range(24):
            empty, _, _ = await _project(db, me, f"Empty {index}")
        archived, _, _ = await _project(db, me, "Past", archived=True)
        await db.commit()
    with _statement_count() as many:
        response = await admin_client.get("/api/v1/projects")
    assert 0 < len(many) <= len(one) <= 7
    rows = {p["id"]: p for p in response.json()["items"]}
    assert str(archived) not in rows
    assert rows[str(empty)]["progress"] == {"total": 0, "done": 0, "percent": 0}
    assert rows[str(pid)]["progress"] == {"total": 3, "done": 1, "percent": 33}
    assert {m["user_id"] for m in rows[str(pid)]["members"]} == {str(me), str(other.id)}
    assert [m["user_id"] for m in rows[str(empty)]["members"]] == [str(me)]
    detail = await admin_client.get(f"/api/v1/projects/{pid}")
    assert detail.json()["project"]["progress"] == rows[str(pid)]["progress"]
    all_rows = (await admin_client.get("/api/v1/projects?include_archived=true")).json()["items"]
    assert str(archived) in {p["id"] for p in all_rows}


@pytest.mark.asyncio
async def test_viewer_reads_only_available_projects_and_columns(admin_client):
    me = uuid.UUID(await current_user_id(admin_client))
    async with TestSession() as db:
        user = await db.get(User, me)
        user.platform_role = PlatformRole.none
        peer = User(name="QA", email="qa-elsewhere@example.com")
        db.add(peer)
        await db.flush()
        visible, col, _ = await _project(db, me, "Read", role=ProjectMemberRole.viewer)
        hidden, private, _ = await _project(db, peer.id, "Private")
        limited, paused, _ = await _project(db, me, "Suspended")
        db.add_all(
            [
                ProjectRestriction(project_id=limited, created_by_id=peer.id, reason="QA"),
                _task(visible, col, me),
                _task(hidden, private, peer.id),
                _task(limited, paused, me),
            ]
        )
        await db.commit()
    for path in ["projects", "settings/statuses", "tasks", "tasks?mine=true"]:
        result = await admin_client.get(f"/api/v1/{path}")
        assert result.status_code == 200
        key = "id" if path == "projects" else "project_id"
        seen = {row[key] for row in result.json()["items"]}
        assert str(visible) in seen
        assert seen.isdisjoint({str(hidden), str(limited)})
    for project, expected in ((visible, 200), (hidden, 403), (limited, 403)):
        board = await admin_client.get(f"/api/v1/projects/{project}/board")
        assert board.status_code == expected
        for path in ("settings/statuses", "tasks"):
            r = await admin_client.get(f"/api/v1/{path}", params={"project_id": str(project)})
            assert r.status_code == expected
    async with TestSession() as db:
        user = await db.get(User, me)
        user.platform_role = PlatformRole.admin
        await db.commit()
    rows = (await admin_client.get("/api/v1/projects")).json()["items"]
    assert str(limited) in {p["id"] for p in rows}
    assert str(hidden) not in {p["id"] for p in rows}


@pytest.mark.asyncio
async def test_board_full_short_empty_pages_keep_counts_and_people(admin_client):
    me = uuid.UUID(await current_user_id(admin_client))
    async with TestSession() as db:
        partner = User(name="QA reviewer", email="reviewer@example.com")
        db.add(partner)
        pid, todo, done = await _project(db, me, "Board")
        db.add(ProjectMember(user_id=partner.id, project_id=pid))
        roots = [_task(pid, todo, partner.id, i) for i in range(5)]
        roots[0].blocked_at = datetime.now(UTC)
        roots[0].blocked_by_id = partner.id
        db.add_all(roots)
        await db.flush()
        db.add_all([TaskAssignee(user_id=me, task_id=root.id) for root in roots])
        db.add_all(
            [
                Comment(task_id=roots[0].id, author_id=me, body="QA"),
                ChecklistItem(task_id=roots[0].id, title="QA", is_done=True),
                _task(pid, done, me, 9, parent_id=roots[0].id, closed_at=datetime.now(UTC)),
            ]
        )
        await db.commit()
    ids = []
    for page, size in enumerate((2, 2, 1, 0), 1):
        params = dict(project_id=str(pid), page=page, page_size=2, assignee_id=str(me), mine=True)
        with _statement_count() as calls:
            r = await admin_client.get("/api/v1/tasks", params=params)
        assert r.status_code == 200
        data = r.json()
        assert 0 < len(calls) <= 11
        assert data["total"] == 5 and data["page"] == page and len(data["items"]) == size
        ids.extend(row["id"] for row in data["items"])
        if page == 1:
            card = data["items"][0]
            assert card["comment_count"] == card["checklist_done"] == card["subtask_done"] == 1
            assert card["blocked_by"]["id"] == card["author"]["id"] == str(partner.id)
            assert card["assignees"][0]["id"] == str(me)
            assert card["status"]["id"] == str(todo)
    assert ids == [str(root.id) for root in roots]


@pytest.mark.asyncio
async def test_first_board_pages_equal_full_routes_even_with_ties_and_empty_columns(admin_client):
    me = uuid.UUID(await current_user_id(admin_client))
    now = datetime.now(UTC)
    async with TestSession() as db:
        pid, todo, done = await _project(db, me, "QA first page")
        extra = TaskStatus(project_id=pid, name="Empty", position=2)
        db.add(extra)
        tasks = [_task(pid, todo, me, 0) for _ in range(5)]
        db.add_all(tasks)
        await db.flush()
        db.add_all(
            [
                _task(pid, done, me, closed_at=now),
                _task(pid, done, me, archived_at=now),
                _task(pid, done, me, deleted_at=now),
                _task(pid, done, me, parent_id=tasks[0].id),
            ]
        )
        for card in tasks:
            db.add(TaskAssignee(task_id=card.id, user_id=me))
            db.add(Comment(task_id=card.id, author_id=me, body="QA"))
        await db.commit()
    with _statement_count() as queries:
        result = await admin_client.get(f"/api/v1/projects/{pid}/board?page_size=2")
    assert result.status_code == 200 and 0 < len(queries) <= 15
    board = result.json()
    assert board["project"] == (await admin_client.get(f"/api/v1/projects/{pid}")).json()["project"]
    assert board["project"]["progress"] == {"total": 6, "done": 1, "percent": 17}
    assert [s["id"] for s in board["statuses"]] == [str(todo), str(done), str(extra.id)]
    for column in (todo, done, extra.id):
        page = board["pages"][str(column)]
        params = dict(project_id=str(pid), status_id=str(column), page=1, page_size=2)
        standalone = (await admin_client.get("/api/v1/tasks", params=params)).json()
        assert page == standalone
    assert board["pages"][str(extra.id)]["items"] == []
    ids = [row["id"] for row in board["pages"][str(todo)]["items"]]
    for number in (2, 3):
        params = dict(project_id=str(pid), status_id=str(todo), page=number, page_size=2)
        response = await admin_client.get("/api/v1/tasks", params=params)
        ids.extend(row["id"] for row in response.json()["items"])
    assert ids == sorted(str(t.id) for t in tasks)
    invalid = await admin_client.get(f"/api/v1/projects/{pid}/board?page_size=1000")
    assert invalid.status_code == 422


@pytest.mark.asyncio
async def test_wide_board_preserves_empty_columns_and_advertises_actual_page_size(admin_client):
    me = uuid.UUID(await current_user_id(admin_client))
    async with TestSession() as db:
        pid, start, _ = await _project(db, me, "QA wide board")
        db.add_all(
            [TaskStatus(project_id=pid, name=f"Column {i}", position=i) for i in range(2, 25)]
        )
        cards = [_task(pid, start, me, idx=i) for i in range(37)]
        db.add_all(cards)
        await db.commit()

    board = await admin_client.get(f"/api/v1/projects/{pid}/board?page_size=50")
    assert board.status_code == 200
    pages = board.json()["pages"]
    assert len(pages) == 25
    assert {row["page_size"] for row in pages.values()} == {20}
    assert sum(page["total"] for page in pages.values()) == 37
    first = pages[str(start)]
    assert len(first["items"]) == 20
    rest = await admin_client.get(
        "/api/v1/tasks",
        params=dict(
            project_id=str(pid), status_id=str(start), page=2, page_size=first["page_size"]
        ),
    )
    assert rest.status_code == 200
    assert [row["id"] for row in first["items"] + rest.json()["items"]] == [
        str(card.id) for card in cards
    ]
