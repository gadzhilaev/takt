import uuid

import pytest

from app.services import websocket_hub


class FakeSocket:
    def __init__(self, fail: bool = False) -> None:
        self.messages: list[str] = []
        self.fail = fail

    async def accept(self) -> None:
        pass

    async def send_text(self, message: str) -> None:
        if self.fail:
            raise RuntimeError("closed")
        self.messages.append(message)


class FakeScalars:
    def __init__(self, user_ids: set[uuid.UUID]) -> None:
        self.user_ids = user_ids

    def all(self) -> list[uuid.UUID]:
        return list(self.user_ids)


class FakeSession:
    def __init__(self, user_ids: set[uuid.UUID]) -> None:
        self.user_ids = user_ids

    async def __aenter__(self) -> "FakeSession":
        return self

    async def __aexit__(self, *_: object) -> None:
        pass

    async def scalars(self, _query: object) -> FakeScalars:
        return FakeScalars(self.user_ids)


@pytest.mark.asyncio
async def test_events_reach_only_current_members_for_each_project(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    project_a, project_b = uuid.uuid4(), uuid.uuid4()
    user_a, user_b = uuid.uuid4(), uuid.uuid4()
    memberships = {project_a: {user_a}, project_b: {user_b}}
    monkeypatch.setattr(
        websocket_hub,
        "AsyncSessionLocal",
        lambda: FakeSession(memberships[project_a]),
    )

    manager = websocket_hub.ConnectionManager()
    a_socket, b_socket = FakeSocket(), FakeSocket()
    await manager.connect(a_socket, user_a)
    await manager.connect(b_socket, user_b)

    await manager.broadcast("task.updated", {"task": {"project_id": str(project_a)}})
    assert len(a_socket.messages) == 1
    assert b_socket.messages == []

    monkeypatch.setattr(
        websocket_hub,
        "AsyncSessionLocal",
        lambda: FakeSession(memberships[project_b]),
    )
    await manager.broadcast("task.updated", {"task": {"project_id": str(project_b)}})
    assert len(b_socket.messages) == 1

    # Membership is looked up for each event, so leaving takes effect immediately.
    monkeypatch.setattr(
        websocket_hub,
        "AsyncSessionLocal",
        lambda: FakeSession(memberships[project_a]),
    )
    memberships[project_a].clear()
    await manager.broadcast("comment.added", {"project_id": str(project_a)})
    assert len(a_socket.messages) == 1


@pytest.mark.asyncio
async def test_invalid_scope_fails_closed_and_failed_socket_does_not_block_others(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    project = uuid.uuid4()
    user_a, user_b = uuid.uuid4(), uuid.uuid4()
    monkeypatch.setattr(
        websocket_hub, "AsyncSessionLocal", lambda: FakeSession({user_a, user_b})
    )
    manager = websocket_hub.ConnectionManager()
    dead, live = FakeSocket(fail=True), FakeSocket()
    await manager.connect(dead, user_a)
    await manager.connect(live, user_b)

    await manager.broadcast("task.deleted", {"task_id": "x"})
    assert live.messages == []
    await manager.broadcast("task.deleted", {"project_id": str(project)})
    assert len(live.messages) == 1
    assert dead not in manager.active


@pytest.mark.asyncio
async def test_membership_lookup_failure_sends_nothing(monkeypatch: pytest.MonkeyPatch) -> None:
    class BrokenSession:
        async def __aenter__(self) -> "BrokenSession":
            raise RuntimeError("database unavailable")

        async def __aexit__(self, *_: object) -> None:
            pass

    monkeypatch.setattr(websocket_hub, "AsyncSessionLocal", BrokenSession)
    manager = websocket_hub.ConnectionManager()
    socket = FakeSocket()
    await manager.connect(socket, uuid.uuid4())
    await manager.broadcast("task.updated", {"task": {"project_id": str(uuid.uuid4())}})
    assert socket.messages == []
