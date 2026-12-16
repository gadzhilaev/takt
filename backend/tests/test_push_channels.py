from types import SimpleNamespace
from unittest.mock import AsyncMock, Mock
from uuid import uuid4

import pywebpush

from app.services.push_service import send_push_to_users


async def test_vapid_audience_is_isolated_per_provider(monkeypatch):
    targets = ["https://first.example", "https://second.example"]
    rows = [SimpleNamespace(endpoint=t, p256dh="key", auth="auth") for t in targets]
    db = AsyncMock()
    db.scalars.return_value = Mock(all=lambda: rows)
    audiences = []

    def send(*, subscription_info, vapid_claims, **kwargs):
        audiences.append(vapid_claims.setdefault("aud", subscription_info["endpoint"]))

    monkeypatch.setattr(pywebpush, "webpush", send)
    settings = SimpleNamespace(
        VAPID_PRIVATE_KEY="test", VAPID_PUBLIC_KEY="test", VAPID_SUBJECT="mailto:test@example.org"
    )
    assert await send_push_to_users(
        db, settings, user_ids=[uuid4()], title="test", body="test"
    ) == 2
    assert audiences == targets
