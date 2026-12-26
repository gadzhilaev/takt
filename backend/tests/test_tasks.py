import pytest
from httpx import AsyncClient

from tests.conftest import current_user_id


async def _login_admin(client: AsyncClient):
    await client.post(
        "/api/v1/auth/login",
        json={"email": "admin@test.com", "password": "Admin123!Test"},
    )
    csrf = client.cookies.get("csrf_token")
    return {"X-CSRF-Token": csrf or ""}


@pytest.mark.asyncio
async def test_status_closed_at(client: AsyncClient):
    headers = await _login_admin(client)
    uid = await current_user_id(client)
    statuses = (await client.get("/api/v1/settings/statuses")).json()["items"]
    backlog = next(s for s in statuses if not s["is_done"])
    done = next(s for s in statuses if s["is_done"])
    created = await client.post(
        "/api/v1/tasks",
        headers=headers,
        json={"title": "T", "status_id": backlog["id"], "assignee_ids": [uid]},
    )
    task = created.json()["task"]
    assert task["closed_at"] is None
    moved = await client.post(
        f"/api/v1/tasks/{task['id']}/move",
        headers=headers,
        json={"status_id": done["id"], "position": 1000},
    )
    assert moved.json()["task"]["closed_at"] is not None
    back = await client.patch(
        f"/api/v1/tasks/{task['id']}",
        headers=headers,
        json={"status_id": backlog["id"]},
    )
    assert back.json()["task"]["closed_at"] is None


@pytest.mark.asyncio
async def test_duplicate_closed_task_gets_fresh_closed_at(client: AsyncClient):
    headers = await _login_admin(client)
    uid = await current_user_id(client)
    statuses = (await client.get("/api/v1/settings/statuses")).json()["items"]
    backlog = next(s for s in statuses if not s["is_done"])
    done = next(s for s in statuses if s["is_done"])
    created = await client.post(
        "/api/v1/tasks",
        headers=headers,
        json={"title": "Closed source", "status_id": backlog["id"], "assignee_ids": [uid]},
    )
    assert created.status_code == 200, created.text
    task_id = created.json()["task"]["id"]
    closed = await client.post(
        f"/api/v1/tasks/{task_id}/move",
        headers=headers,
        json={"status_id": done["id"], "position": 1000},
    )
    assert closed.status_code == 200, closed.text

    duplicate = await client.post(f"/api/v1/tasks/{task_id}/duplicate", headers=headers)
    assert duplicate.status_code == 200, duplicate.text
    copied_closed_at = duplicate.json()["task"]["closed_at"]
    assert copied_closed_at is not None
    assert copied_closed_at != closed.json()["task"]["closed_at"]


@pytest.mark.asyncio
async def test_create_requires_assignee(client: AsyncClient):
    headers = await _login_admin(client)
    statuses = (await client.get("/api/v1/settings/statuses")).json()["items"]
    backlog = next(s for s in statuses if not s["is_done"])

    missing = await client.post(
        "/api/v1/tasks",
        headers=headers,
        json={"title": "No assignee", "status_id": backlog["id"]},
    )
    assert missing.status_code == 422

    empty = await client.post(
        "/api/v1/tasks",
        headers=headers,
        json={"title": "Empty assignees", "status_id": backlog["id"], "assignee_ids": []},
    )
    assert empty.status_code in (400, 422)

    uid = await current_user_id(client)
    ok = await client.post(
        "/api/v1/tasks",
        headers=headers,
        json={
            "title": "With assignee",
            "status_id": backlog["id"],
            "assignee_ids": [uid],
        },
    )
    assert ok.status_code == 200, ok.text
    assert len(ok.json()["task"]["assignees"]) == 1


@pytest.mark.asyncio
async def test_update_rejects_empty_assignees(client: AsyncClient):
    headers = await _login_admin(client)
    statuses = (await client.get("/api/v1/settings/statuses")).json()["items"]
    backlog = next(s for s in statuses if not s["is_done"])
    uid = await current_user_id(client)
    created = await client.post(
        "/api/v1/tasks",
        headers=headers,
        json={
            "title": "Keep assignee",
            "status_id": backlog["id"],
            "assignee_ids": [uid],
        },
    )
    assert created.status_code == 200, created.text
    task_id = created.json()["task"]["id"]

    empty = await client.patch(
        f"/api/v1/tasks/{task_id}",
        headers=headers,
        json={"assignee_ids": []},
    )
    assert empty.status_code in (400, 422)

    kept = await client.get(f"/api/v1/tasks/{task_id}")
    assert kept.status_code == 200
    assert len(kept.json()["task"]["assignees"]) == 1


@pytest.mark.asyncio
async def test_excel_export(client: AsyncClient):
    await _login_admin(client)
    r = await client.get("/api/v1/reports/export")
    assert r.status_code == 200
    assert r.headers["content-type"].startswith(
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    )
    assert len(r.content) > 1000


@pytest.mark.asyncio
async def test_parallel_edits_and_stale_move(client: AsyncClient):
    import asyncio

    headers = await _login_admin(client)
    uid = await current_user_id(client)
    columns = (await client.get("/api/v1/settings/statuses")).json()["items"]
    created = await client.post("/api/v1/tasks", headers=headers, json={
        "title": "Original", "status_id": columns[0]["id"], "assignee_ids": [uid],
    })
    task = created.json()["task"]
    url = f"/api/v1/tasks/{task['id']}"
    expected = {"expected_updated_at": task["updated_at"]}
    results = await asyncio.gather(*(
        client.patch(url, headers=headers, json={**expected, "title": title})
        for title in ("First", "Second")
    ))
    assert sorted(r.status_code for r in results) == [200, 409]
    saved = next(r.json()["task"] for r in results if r.status_code == 200)
    stale = await client.post(url + "/move", headers=headers, json={
        **expected, "status_id": columns[1]["id"], "position": 100,
    })
    assert stale.status_code == 409
    assert stale.json()["detail"]["error"]["code"] == "task_conflict"
    current = (await client.get(url)).json()["task"]
    assert current["title"] == saved["title"]
    assert current["status_id"] == task["status_id"]
    assert current["updated_at"] != task["updated_at"]


@pytest.mark.asyncio
async def test_task_input_and_explicit_null(client: AsyncClient):
    headers = await _login_admin(client)
    uid = await current_user_id(client)
    statuses = (await client.get("/api/v1/settings/statuses")).json()["items"]
    data = {
        "title": "   Пример   ",
        "description": "Уточнить",
        "status_id": statuses[0]["id"],
        "assignee_ids": [uid, uid],
    }
    for invalid in [{"title": "  "}, {"due_date": "2027-01-02T03:04:05"}]:
        response = await client.post("/api/v1/tasks", headers=headers, json=data | invalid)
        assert response.status_code == 422
    created = await client.post("/api/v1/tasks", headers=headers, json=data)
    assert created.status_code == 200
    task = created.json()["task"]
    assert task["title"] == "Пример"
    assert len(task["assignees"]) == 1
    path = "/api/v1/tasks/" + task["id"]
    for invalid in [{"position": "NaN"}, {"title": " "}, {"due_date": "2027-01-02T03:04:05"}]:
        assert (await client.patch(path, headers=headers, json=invalid)).status_code == 422
    moved = await client.post(
        path + "/move", headers=headers, json={"status_id": statuses[0]["id"], "position": "inf"}
    )
    assert moved.status_code == 422
    edited = await client.patch(path, headers=headers, json={"assignee_ids": [uid, uid]})
    assert edited.json()["task"]["description"] == "Уточнить"
    assert len(edited.json()["task"]["assignees"]) == 1
    cleared = await client.patch(path, headers=headers, json={"description": None})
    assert cleared.json()["task"]["description"] is None
