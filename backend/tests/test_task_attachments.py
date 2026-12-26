import io
import zipfile

import pytest
from httpx import AsyncClient
from PIL import Image


def _png_bytes(color=(49, 95, 114)) -> bytes:
    img = Image.new("RGB", (64, 48), color)
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


@pytest.mark.asyncio
async def test_upload_image_attachment_with_webp_preview(admin_client: AsyncClient):
    project = await admin_client.post(
        "/api/v1/projects",
        json={
            "name": "Attach Proj",
            "description": None,
            "color": "#315F72",
            "icon": "folder",
            "member_ids": [],
        },
    )
    assert project.status_code == 200, project.text
    pid = project.json()["project"]["id"]
    statuses = await admin_client.get(f"/api/v1/settings/statuses?project_id={pid}")
    assert statuses.status_code == 200
    status_id = statuses.json()["items"][0]["id"]
    me = await admin_client.get("/api/v1/auth/me")
    uid = me.json()["user"]["id"]

    created = await admin_client.post(
        "/api/v1/tasks",
        json={
            "title": "With file",
            "status_id": status_id,
            "project_id": pid,
            "assignee_ids": [uid],
            "priority": "medium",
        },
    )
    assert created.status_code == 200, created.text
    task_id = created.json()["task"]["id"]

    invalid_page = await admin_client.get("/api/v1/tasks?page=0")
    assert invalid_page.status_code == 422
    capped_page = await admin_client.get("/api/v1/tasks?page_size=5000")
    assert capped_page.status_code == 200
    assert capped_page.json()["page_size"] == 1000

    data = _png_bytes()
    uploaded = await admin_client.post(
        f"/api/v1/tasks/{task_id}/attachments",
        files={"file": ("фото отчёт.png", data, "image/png")},
    )
    assert uploaded.status_code == 200, uploaded.text
    body = uploaded.json()
    att = body["attachment"]
    assert att["filename"] == "фото отчёт.png"
    assert att["is_image"] is True
    assert att["preview_url"]
    assert any(a["id"] == att["id"] for a in body["task"]["attachments"])

    preview = await admin_client.get(att["preview_url"])
    assert preview.status_code == 200
    assert preview.headers["content-type"].startswith("image/webp")
    assert len(preview.content) > 0

    original = await admin_client.get(att["url"])
    assert original.status_code == 200
    assert original.content == data

    download = await admin_client.get(
        f"/api/v1/tasks/{task_id}/attachments/{att['id']}/download"
    )
    assert download.status_code == 200
    assert download.content == data
    assert download.headers["content-type"] == "application/octet-stream"
    assert "attachment;" in download.headers["content-disposition"]

    duplicate = await admin_client.post(
        f"/api/v1/tasks/{task_id}/attachments",
        files={"file": ("фото отчёт.png", data, "image/png")},
    )
    assert duplicate.status_code == 200, duplicate.text
    archive_response = await admin_client.get(f"/api/v1/tasks/{task_id}/attachments.zip")
    assert archive_response.status_code == 200
    assert archive_response.headers["content-type"] == "application/zip"
    archive = zipfile.ZipFile(io.BytesIO(archive_response.content))
    assert archive.namelist() == ["фото отчёт.png", "фото отчёт (2).png"]
    assert [archive.read(name) for name in archive.namelist()] == [data, data]

    deleted = await admin_client.delete(f"/api/v1/tasks/{task_id}/attachments/{att['id']}")
    assert deleted.status_code == 200, deleted.text
    remaining = deleted.json()["task"]["attachments"]
    assert [item["id"] for item in remaining] == [duplicate.json()["attachment"]["id"]]

    deleted_duplicate = await admin_client.delete(
        f"/api/v1/tasks/{task_id}/attachments/{duplicate.json()['attachment']['id']}"
    )
    assert deleted_duplicate.status_code == 200, deleted_duplicate.text
    assert deleted_duplicate.json()["task"]["attachments"] == []
    empty_archive = await admin_client.get(f"/api/v1/tasks/{task_id}/attachments.zip")
    assert empty_archive.status_code == 404


@pytest.mark.asyncio
async def test_upload_rejects_over_20mb(admin_client: AsyncClient):
    project = await admin_client.post(
        "/api/v1/projects",
        json={
            "name": "Attach Limit",
            "description": None,
            "color": "#315F72",
            "icon": "folder",
            "member_ids": [],
        },
    )
    pid = project.json()["project"]["id"]
    status_id = (await admin_client.get(f"/api/v1/settings/statuses?project_id={pid}")).json()[
        "items"
    ][0]["id"]
    uid = (await admin_client.get("/api/v1/auth/me")).json()["user"]["id"]
    task_id = (
        await admin_client.post(
            "/api/v1/tasks",
            json={
                "title": "Big file",
                "status_id": status_id,
                "project_id": pid,
                "assignee_ids": [uid],
                "priority": "medium",
            },
        )
    ).json()["task"]["id"]

    too_big = b"x" * (20 * 1024 * 1024 + 1)
    uploaded = await admin_client.post(
        f"/api/v1/tasks/{task_id}/attachments",
        files={"file": ("huge.bin", too_big, "application/octet-stream")},
    )
    assert uploaded.status_code == 400, uploaded.text
    detail = uploaded.json()["detail"]["error"]
    assert detail["code"] == "too_large"
    assert "20" in detail["message"]


@pytest.mark.asyncio
async def test_optional_task_result(admin_client: AsyncClient):
    client = admin_client
    project = await client.post("/api/v1/projects", json={"name": "Results", "member_ids": []})
    pid = project.json()["project"]["id"]
    statuses = (await client.get(f"/api/v1/settings/statuses?project_id={pid}")).json()["items"]
    active = next(s["id"] for s in statuses if not s["is_done"])
    done = next(s["id"] for s in statuses if s["is_done"])
    uid = (await client.get("/api/v1/auth/me")).json()["user"]["id"]
    created = await client.post(
        "/api/v1/tasks",
        json={
            "title": "Report",
            "description": "Original",
            "project_id": pid,
            "status_id": active,
            "assignee_ids": [uid],
        },
    )
    url = "/api/v1/tasks/" + created.json()["task"]["id"]
    early = await client.patch(url, json={"result_text": "Premature"})
    assert early.status_code == 409
    assert early.json()["detail"]["error"]["code"] == "task_not_completed"
    denied = await client.post(
        url + "/attachments?is_result=true", files={"file": ("early.txt", b"early")}
    )
    assert denied.status_code == 409
    original = await client.post(url + "/attachments", files={"file": ("brief.txt", b"brief")})
    assert (await client.get(url + "/attachments.zip?is_result=true")).status_code == 404
    closed = (await client.patch(url, json={"status_id": done})).json()["task"]
    assert closed["closed_at"] and closed["result_text"] is None
    assert closed["result_attachments"] == []

    upload = await client.post(
        url + "/attachments?is_result=true", files={"file": ("report.txt", b"report")}
    )
    result = upload.json()["attachment"]
    assert upload.json()["task"]["result_attachments"] == [result]
    assert (await client.get(result["url"])).content == b"report"
    for suffix, names in [
        ("", {"brief.txt", "report.txt"}),
        ("?is_result=true", {"report.txt"}),
        ("?is_result=false", {"brief.txt"}),
    ]:
        archive = await client.get(url + "/attachments.zip" + suffix)
        assert archive.status_code == 200
        with zipfile.ZipFile(io.BytesIO(archive.content)) as bundle:
            assert set(bundle.namelist()) == names
    version = closed["updated_at"]
    saved = await client.patch(
        url, json={"result_text": "  Готово\nПроверено  ", "expected_updated_at": version}
    )
    assert saved.status_code == 200
    conflict = await client.patch(
        url, json={"result_text": "Overwrite", "expected_updated_at": version}
    )
    assert conflict.status_code == 409
    events = (await client.get(url + "/activity")).json()["items"]
    edits = [e for e in events if e["field"] == "result_text"]
    assert len(edits) == 1
    assert edits[0]["new_value"] is None and edits[0]["old_value"] is None
    await client.patch(url, json={"status_id": active})
    task = (await client.get(url)).json()["task"]
    assert task["result_text"] == "Готово\nПроверено"
    assert task["description"] == "Original"
    assert (await client.delete(url + "/attachments/" + result["id"])).status_code == 409
    assert (await client.patch(url, json={"result_text": None})).status_code == 409
    assert task["result_attachments"] == [result]
    assert task["attachments"] == [original.json()["attachment"]]

    await client.patch(url, json={"status_id": done})
    deleted = await client.delete(url + "/attachments/" + result["id"])
    assert deleted.json()["task"]["result_attachments"] == []
    assert deleted.json()["task"]["result_text"] == task["result_text"]
    cleared = (await client.patch(url, json={"result_text": None})).json()["task"]
    assert cleared["result_text"] is None
    assert cleared["attachments"] == task["attachments"]


@pytest.mark.asyncio
async def test_viewer_reads_result_but_cannot_change_it(admin_client: AsyncClient):
    from uuid import UUID

    from sqlalchemy import update

    from app.db.session import AsyncSessionLocal
    from app.models.project import ProjectMember, ProjectMemberRole

    client = admin_client
    project = await client.post("/api/v1/projects", json={"name": "Read only", "member_ids": []})
    pid = project.json()["project"]["id"]
    statuses = (await client.get(f"/api/v1/settings/statuses?project_id={pid}")).json()["items"]
    done = next(s["id"] for s in statuses if s["is_done"])
    uid = (await client.get("/api/v1/auth/me")).json()["user"]["id"]
    created = await client.post(
        "/api/v1/tasks",
        json={"title": "Read", "project_id": pid, "status_id": done, "assignee_ids": [uid]},
    )
    url = "/api/v1/tasks/" + created.json()["task"]["id"]
    assert (await client.patch(url, json={"result_text": "Final"})).status_code == 200
    files_url = url + "/attachments?is_result=true"
    upload = await client.post(files_url, files={"file": ("result.txt", b"sample")})
    attachment_id = upload.json()["attachment"]["id"]
    async with AsyncSessionLocal() as db:
        await db.execute(
            update(ProjectMember)
            .where(ProjectMember.project_id == UUID(pid), ProjectMember.user_id == UUID(uid))
            .values(role=ProjectMemberRole.viewer)
        )
        await db.commit()
    assert (await client.get(url)).json()["task"]["result_text"] == "Final"
    assert (await client.get(url + "/attachments.zip?is_result=true")).status_code == 200
    assert (await client.patch(url, json={"result_text": "Other"})).status_code == 403
    denied = await client.post(files_url, files={"file": ("other.txt", b"other")})
    assert denied.status_code == 403
    assert (await client.delete(url + "/attachments/" + attachment_id)).status_code == 403
    item = (await client.get(url)).json()["task"]
    assert item["result_text"] == "Final"
    assert [a["id"] for a in item["result_attachments"]] == [attachment_id]
