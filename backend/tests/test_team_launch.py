from httpx import ASGITransport, AsyncClient

from app.main import app
from tests.conftest import register_verified


async def test_team_from_registration_to_digest(client):
    await register_verified(client, name="Owner", email="owner-team@example.com")
    created = await client.post("/api/v1/projects", json={"name": "Studio", "template": "agency"})
    assert created.status_code == 200
    pid = created.json()["project"]["id"]
    root = f"/api/v1/projects/{pid}"
    cols = (await client.get("/api/v1/settings/statuses", params={"project_id": pid})).json()[
        "items"
    ]
    assert [c["name"] for c in cols] == ["Бриф", "В работе", "На согласовании", "Сдано"]
    assert cols[-1]["is_done"]
    email = "colleague-team@example.com"
    assert (await client.post(root + "/invites", json={"email": email})).status_code == 200
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as member:
        uid = (await register_verified(member, name="Member", email=email))["user"]["id"]
        invite = (await member.get("/api/v1/invites/mine")).json()["items"][0]
        assert (await member.post(f"/api/v1/invites/{invite['id']}/accept")).status_code == 200
        result = await client.post(
            "/api/v1/tasks",
            json={
                "project_id": pid,
                "title": "Design",
                "status_id": cols[0]["id"],
                "assignee_ids": [uid],
            },
        )
        task_id = result.json()["task"]["id"]
        start = await member.post("/api/v1/rhythm/checkins/start", params={"project_id": pid})
        check = start.json()["checkin"]
        assert check["items"][0]["task_id"] == task_id
        response = await member.post(
            f"/api/v1/rhythm/checkins/{check['id']}/answer",
            json={"answers": [{"task_id": task_id, "answer": "done"}]},
        )
        assert response.status_code == 200
        task = (await client.get(f"/api/v1/tasks/{task_id}")).json()["task"]
        assert task["status_id"] == cols[-1]["id"] and task["closed_at"]
        digest = (await client.get(root + "/digest", params={"period": "week"})).json()["digest"]
        assert digest["viewer"]["is_admin"]
