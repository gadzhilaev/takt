import pytest
from httpx import AsyncClient

from tests.conftest import current_user_id


@pytest.mark.asyncio
async def test_retry_completion_and_restore_after_column_removal(admin_client: AsyncClient):
    client = admin_client
    project = (await client.post("/api/v1/projects", json={"name": "Status QA"})).json()["project"]
    pid = project["id"]
    columns = (await client.get(f"/api/v1/settings/statuses?project_id={pid}")).json()["items"]
    column = next(c["id"] for c in columns if not c["is_done"])
    path = f"/api/v1/settings/statuses/{column}"
    payload = {
        "title": "QA",
        "project_id": pid,
        "status_id": column,
        "assignee_ids": [await current_user_id(client)],
        "request_id": "test-identical-create-request",
    }
    task = (await client.post("/api/v1/tasks", json=payload)).json()["task"]
    replay = (await client.post("/api/v1/tasks", json=payload)).json()["task"]
    assert replay["id"] == task["id"]
    url = f"/api/v1/tasks/{task['id']}"
    assert (await client.patch(path, json={"is_done": True})).status_code == 200
    closed = (await client.get(url)).json()["task"]["closed_at"]
    assert closed
    edited = await client.patch(url, json={"status_id": column, "description": "changed"})
    assert edited.json()["task"]["closed_at"] == closed
    assert (await client.patch(path, json={"is_done": False})).status_code == 200
    assert (await client.get(url)).json()["task"]["closed_at"] is None
    assert (await client.delete(url)).status_code == 200
    assert (await client.delete(path)).status_code == 200
    restored = await client.post(f"{url}/restore")
    assert restored.json()["task"]["status_id"] != column


@pytest.mark.asyncio
async def test_changed_retry_and_stale_edits(admin_client):
    import asyncio

    client = admin_client
    pid = (await client.post("/api/v1/projects", json={"name": "Retry QA"})).json()["project"]["id"]
    columns = (await client.get(f"/api/v1/settings/statuses?project_id={pid}")).json()["items"]
    payload = dict(
        title="Original",
        project_id=pid,
        status_id=columns[0]["id"],
        assignee_ids=[await current_user_id(client)],
        request_id="repeat-draft-0001",
    )
    url = "/api/v1/tasks"
    task = (await client.post(url, json=payload)).json()["task"]
    conflict = await client.post(url, json={**payload, "title": "Changed"})
    assert conflict.status_code == 409
    assert conflict.json()["detail"]["error"]["task_id"] == task["id"]
    assert (await client.get(url, params={"project_id": pid})).json()["total"] == 1
    item = f"{url}/{task['id']}"
    expected = dict(expected_updated_at=task["updated_at"])
    writes = await asyncio.gather(
        client.patch(item, json={**expected, "title": "A"}),
        client.post(
            item + "/move", json={**expected, "status_id": columns[1]["id"], "position": 10}
        ),
    )
    assert sorted(result.status_code for result in writes) == [200, 409]
    assert (await client.delete(item)).status_code == 200
    assert (await client.post(url, json=payload)).status_code == 409
