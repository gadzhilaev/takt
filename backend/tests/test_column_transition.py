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
