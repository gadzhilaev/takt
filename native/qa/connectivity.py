"""One-shot failures for the disposable native test API only."""

import asyncio
import re

from fastapi import HTTPException, Response

BOARD = re.compile(r"/api/v1/projects/[^/]+/board")


def install(app, fixture):
    pending = {}
    counts = {"refresh": 0, "expired": 0, "delayed": 0, "unavailable": 0}

    @fixture.post("/connectivity/{target}/{mode}")
    async def configure(target: str, mode: str):
        if target not in ("board", "projects") or mode not in (
            "slow",
            "retry",
            "expired",
            "revoked",
        ):
            raise HTTPException(422)
        pending[target] = mode
        return Response(status_code=204)

    @fixture.get("/connectivity")
    async def metrics():
        return counts.copy()

    class Conditions:
        def __init__(self, app):
            self.app = app

        async def __call__(self, scope, receive, send):
            if scope["type"] != "http":
                return await self.app(scope, receive, send)
            path = scope["path"]
            if path == "/api/v1/auth/refresh" and scope["method"] == "POST":
                counts["refresh"] += 1
                if pending.pop("refresh", None) == "revoked":
                    return await Response(status_code=401)(scope, receive, send)
            if scope["method"] == "GET":
                target = None
                if path == "/api/v1/projects":
                    target = "projects"
                elif BOARD.fullmatch(path):
                    target = "board"
                mode = pending.pop(target, None)
                if mode == "slow":
                    counts["delayed"] += 1
                    await asyncio.sleep(1.5)
                elif mode == "retry":
                    counts["unavailable"] += 1
                    return await Response(status_code=503)(scope, receive, send)
                elif mode in ("expired", "revoked"):
                    counts["expired"] += 1
                    if mode == "revoked":
                        pending["refresh"] = mode
                    return await Response(status_code=401)(scope, receive, send)
            return await self.app(scope, receive, send)

    app.add_middleware(Conditions)
