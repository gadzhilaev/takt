"""Each controlled failure is scoped to one request on one test server."""

import unittest
from unittest.mock import AsyncMock, patch

import connectivity
import httpx
from fastapi import FastAPI


def server():
    app = FastAPI()
    controls = FastAPI()
    connectivity.install(app, controls)
    app.mount("/qa-session", controls)

    @app.get("/api/v1/projects")
    @app.get("/api/v1/projects/{project}/board")
    @app.post("/api/v1/auth/refresh")
    async def success():
        return {"ok": True}

    return httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://127.0.0.1"
    )


class ConnectivityTests(unittest.IsolatedAsyncioTestCase):
    async def test_only_the_requested_response_fails(self):
        async with server() as client:
            prefix = "/qa-session/connectivity/"
            list_path = "/api/v1/projects"
            board = list_path + "/a/board"
            self.assertEqual(
                (await client.post(prefix + "unknown/retry")).status_code, 422
            )
            await client.post(prefix + "projects/retry")
            self.assertEqual((await client.get(board)).status_code, 200)
            self.assertEqual((await client.get(list_path)).status_code, 503)
            self.assertEqual((await client.get(list_path)).status_code, 200)
            await client.post(prefix + "board/slow")
            with patch.object(
                connectivity.asyncio, "sleep", new_callable=AsyncMock
            ) as wait:
                await client.get(board)
                await client.get(board)
                wait.assert_awaited_once_with(1.5)

    async def test_expiry_and_revocation_are_distinct_and_local(self):
        async with server() as first, server() as second:
            board = "/api/v1/projects/test/board"
            refresh = "/api/v1/auth/refresh"
            control = "/qa-session/connectivity"
            for mode, status in (("expired", 200), ("revoked", 401)):
                await first.post(control + "/board/" + mode)
                self.assertEqual((await second.get(board)).status_code, 200)
                self.assertEqual((await first.get(board)).status_code, 401)
                self.assertEqual((await first.post(refresh)).status_code, status)
                self.assertEqual((await first.get(board)).status_code, 200)
            self.assertEqual((await first.post(refresh)).status_code, 200)
            self.assertEqual((await first.get(control)).json()["expired"], 2)
            self.assertEqual((await second.get(control)).json()["expired"], 0)
