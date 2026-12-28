import uuid

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app.main import app
from app.models.project import ProjectMember
from tests.conftest import TestSession, register_verified


@pytest.mark.asyncio
async def test_patch_member_role_changes_only_target_and_rejects_stale_role(
    admin_client: AsyncClient,
):
    client = admin_client
    project = (
        await client.post("/api/v1/projects", json={"name": "Role patch"})
    ).json()["project"]
    project_id = project["id"]
    async with AsyncClient(
        transport=ASGITransport(app=app), base_url="http://test"
    ) as registration:
        registered = await register_verified(
            registration, name="Участник", email="role-patch@test.com"
        )
    target_id = registered["user"]["id"]
    actor_id = (await client.get("/api/v1/auth/me")).json()["user"]["id"]
    added = await client.put(
        f"/api/v1/projects/{project_id}/members",
        json=[
            {"user_id": actor_id, "role": "admin"},
            {"user_id": target_id, "role": "member"},
        ],
    )
    assert added.status_code == 200, added.text

    async with TestSession() as db:
        target = await db.scalar(
            select(ProjectMember).where(
                ProjectMember.project_id == uuid.UUID(project_id),
                ProjectMember.user_id == uuid.UUID(target_id),
            )
        )
        target.digest_subscribed = False
        await db.commit()

    url = f"/api/v1/projects/{project_id}/members/{target_id}"
    changed = await client.patch(url, json={"role": "viewer", "expected_role": "member"})
    assert changed.status_code == 200, changed.text
    members = {member["user_id"]: member for member in changed.json()["project"]["members"]}
    assert members[actor_id]["role"] == "admin"
    assert members[target_id]["role"] == "viewer"

    async with TestSession() as db:
        rows = list(
            await db.scalars(
                select(ProjectMember).where(
                    ProjectMember.project_id == uuid.UUID(project_id)
                )
            )
        )
        assert len(rows) == 2
        saved = next(member for member in rows if str(member.user_id) == target_id)
        assert saved.digest_subscribed is False

    stale = await client.patch(url, json={"role": "member", "expected_role": "member"})
    assert stale.status_code == 409
    self_change = await client.patch(
        f"/api/v1/projects/{project_id}/members/{actor_id}",
        json={"role": "member", "expected_role": "admin"},
    )
    assert self_change.status_code == 400
    missing = await client.patch(
        f"/api/v1/projects/{project_id}/members/00000000-0000-0000-0000-000000000001",
        json={"role": "viewer", "expected_role": "member"},
    )
    assert missing.status_code == 404


@pytest.mark.asyncio
async def test_patch_member_role_denies_non_admin_and_non_member(
    admin_client: AsyncClient,
):
    project = (
        await admin_client.post("/api/v1/projects", json={"name": "Role ACL"})
    ).json()["project"]
    project_id = project["id"]
    admin_id = (await admin_client.get("/api/v1/auth/me")).json()["user"]["id"]

    async with (
        AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as member,
        AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as outsider,
    ):
        joined = await register_verified(
            member, name="Участник", email="role-acl-member@test.com"
        )
        await register_verified(
            outsider, name="Посторонний", email="role-acl-outsider@test.com"
        )
        member_login = await member.post(
            "/api/v1/auth/login",
            json={"email": "role-acl-member@test.com", "password": "SecurePass123!"},
        )
        assert member_login.status_code == 200, member_login.text
        outsider_login = await outsider.post(
            "/api/v1/auth/login",
            json={"email": "role-acl-outsider@test.com", "password": "SecurePass123!"},
        )
        assert outsider_login.status_code == 200, outsider_login.text
        member_id = joined["user"]["id"]
        added = await admin_client.put(
            f"/api/v1/projects/{project_id}/members",
            json=[
                {"user_id": admin_id, "role": "admin"},
                {"user_id": member_id, "role": "member"},
            ],
        )
        assert added.status_code == 200, added.text
        url = f"/api/v1/projects/{project_id}/members/{admin_id}"
        payload = {"role": "member", "expected_role": "admin"}
        denied_member = await member.patch(url, json=payload)
        assert denied_member.status_code == 403
        denied_outsider = await outsider.patch(url, json=payload)
        assert denied_outsider.status_code == 403
        unknown_project = await outsider.patch(
            "/api/v1/projects/00000000-0000-0000-0000-000000000001/members/"
            f"{admin_id}",
            json=payload,
        )
        assert unknown_project.status_code == denied_outsider.status_code
