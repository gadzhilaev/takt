import asyncio
import json
import uuid
from typing import Any

from fastapi import WebSocket
from sqlalchemy import select

from app.db.session import AsyncSessionLocal
from app.models.project import ProjectMember


def _event_project_id(data: dict[str, Any]) -> uuid.UUID | None:
    # Task updates nest the project on task; deletes and comments carry it at top level.
    raw = data.get("project_id")
    if raw is None and isinstance(data.get("task"), dict):
        raw = data["task"].get("project_id")
    try:
        return uuid.UUID(str(raw)) if raw is not None else None
    except (TypeError, ValueError, AttributeError):
        return None


class ConnectionManager:
    def __init__(self) -> None:
        self.active: dict[WebSocket, uuid.UUID] = {}
        self._lock = asyncio.Lock()

    async def connect(self, websocket: WebSocket, user_id: uuid.UUID) -> None:
        await websocket.accept()
        async with self._lock:
            self.active[websocket] = user_id

    async def disconnect(self, websocket: WebSocket) -> None:
        async with self._lock:
            self.active.pop(websocket, None)

    async def _member_ids(self, project_id: uuid.UUID) -> set[uuid.UUID]:
        try:
            async with AsyncSessionLocal() as db:
                result = await db.scalars(
                    select(ProjectMember.user_id).where(ProjectMember.project_id == project_id)
                )
                return set(result.all())
        except Exception:
            # A membership lookup failure must never widen the audience.
            return set()

    async def broadcast(self, event: str, data: dict[str, Any]) -> None:
        project_id = _event_project_id(data)
        if project_id is None or not self.active:
            return
        member_ids = await self._member_ids(project_id)
        if not member_ids:
            return
        async with self._lock:
            recipients = [
                (ws, user_id)
                for ws, user_id in self.active.items()
                if user_id in member_ids
            ]
        message = json.dumps({"event": event, "data": data}, default=str)

        async def send(ws: WebSocket) -> WebSocket | None:
            try:
                await asyncio.wait_for(ws.send_text(message), timeout=5)
                return None
            except Exception:
                return ws

        results = await asyncio.gather(*(send(ws) for ws, _ in recipients))
        dead = {ws for ws in results if ws is not None}
        if dead:
            async with self._lock:
                for ws in dead:
                    self.active.pop(ws, None)


ws_manager = ConnectionManager()
