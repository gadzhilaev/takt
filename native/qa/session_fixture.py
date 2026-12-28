"""Loopback-only ordering controls for the native transport regression tests."""

import asyncio

from fastapi import FastAPI, Request, Response

fixture = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
user = {"id": "test", "email": "test@example.com", "name": "Test"}
started = {key: asyncio.Event() for key in ("projects", "inbox", "archive", "upload")}
rotated = asyncio.Event()
signout_started = asyncio.Event()
signed_out = asyncio.Event()
refreshes = 0


@fixture.get("/api/v1/projects")
async def slow_success():
    started["projects"].set()
    await asyncio.wait_for(rotated.wait(), timeout=6)
    return {"items": [{"id": "p", "color": "blue", "name": "Test"}]}


@fixture.get("/api/v1/notifications")
async def delayed_inbox(request: Request):
    if request.headers.get("authorization") != "Bearer renewed":
        started["inbox"].set()
        await asyncio.wait_for(rotated.wait(), timeout=6)
        return Response(status_code=401)
    return {"items": [], "total": 0, "unread": 0}


@fixture.get("/api/v1/tasks/t/attachments.zip")
async def delayed_archive(request: Request):
    if request.headers.get("authorization") != "Bearer renewed":
        started["archive"].set()
        await asyncio.wait_for(rotated.wait(), timeout=6)
        return Response(status_code=401)
    return Response(b"archive-fixture", media_type="application/octet-stream")


@fixture.post("/api/v1/tasks/t/attachments")
async def delayed_upload(request: Request):
    body = await request.body()
    if b"upload-fixture" not in body:
        return Response(status_code=422)
    if request.headers.get("authorization") != "Bearer renewed":
        started["upload"].set()
        await asyncio.wait_for(rotated.wait(), timeout=6)
        return Response(status_code=401)
    return {
        "task": {
            "id": "t",
            "title": "Test",
            "status_id": "s",
            "priority": "medium",
            "position": 1,
            "updated_at": "v2",
        }
    }


@fixture.get("/api/v1/auth/me")
async def start_rotation(request: Request):
    if request.headers.get("authorization") == "Bearer renewed":
        rotated.set()
        return {"user": user}
    await asyncio.wait_for(
        asyncio.gather(*(event.wait() for event in started.values())), timeout=6
    )
    return Response(status_code=401)


@fixture.post("/api/v1/auth/refresh")
async def refresh():
    global refreshes
    refreshes += 1
    if refreshes != 1:
        return Response(status_code=409)
    return {"access_token": "renewed", "refresh_token": "next", "user": user}


@fixture.get("/late/api/v1/projects")
async def pending_at_logout():
    signout_started.set()
    await asyncio.wait_for(signed_out.wait(), timeout=6)
    return {"items": []}


@fixture.get("/late/api/v1/notifications")
async def wait_for_request():
    await asyncio.wait_for(signout_started.wait(), timeout=6)
    return {"items": [], "total": 0, "unread": 0}


@fixture.post("/late/api/v1/auth/logout")
async def unblock_previous_request():
    signed_out.set()
    return {}


@fixture.get("/expired/api/v1/auth/me")
@fixture.post("/expired/api/v1/auth/refresh")
async def expired():
    return Response(status_code=401)


@fixture.get("/unavailable/api/v1/auth/me")
async def unavailable():
    return Response(status_code=503)


@fixture.post("/disconnect-board/{user_id}")
async def disconnect_board(user_id: str):
    """Interrupt only this disposable server's sockets for the selected test user."""
    from app.services.websocket_hub import ws_manager

    selected = [
        socket
        for socket, owner in list(ws_manager.active.items())
        if str(owner) == user_id
    ]
    if not selected:
        return Response(status_code=404)
    for socket in selected:
        await socket.close(code=1012)
    return Response(status_code=204)


@fixture.post("/web/prepare/{project_id}")
async def web_prepare(project_id: str):
    from pathlib import Path
    from uuid import UUID

    folder = Path("web-writer")
    if not folder.is_dir():
        return Response(status_code=404)
    (folder / "project").write_text(str(UUID(project_id)))
    for _ in range(450):
        if (folder / "ready").is_file():
            return Response(status_code=204)
        if (folder / "failed").is_file():
            break
        await asyncio.sleep(0.1)
    return Response(status_code=503)


@fixture.post("/web/submit")
async def web_submit():
    from pathlib import Path

    folder = Path("web-writer")
    if not (folder / "ready").is_file():
        return Response(status_code=409)
    (folder / "submit").touch(exist_ok=False)
    return Response(status_code=204)
