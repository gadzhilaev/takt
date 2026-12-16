import io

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
    import zipfile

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
