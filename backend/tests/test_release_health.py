from unittest.mock import AsyncMock, MagicMock

import pytest

from app import main
from app.services import job_health


@pytest.mark.asyncio
async def test_readiness_checks_resources_and_worker(client, monkeypatch):
    db = MagicMock()
    db.return_value.__aenter__.return_value.execute = AsyncMock()
    monkeypatch.setattr(main, "AsyncSessionLocal", db)
    monkeypatch.setattr(job_health, "_ticks", {})
    assert (await client.get("/health/ready")).status_code == 200
    db.return_value.__aenter__.return_value.execute.side_effect = OSError()
    assert (await client.get("/health/ready")).status_code == 503
    db.return_value.__aenter__.return_value.execute.side_effect = None
    for _ in range(3):
        job_health.tick("digest", 60, failed=True)
    assert (await client.get("/health/ready")).status_code == 503
    job_health.tick("digest", 60)
    monkeypatch.setattr(main, "_probe_uploads", MagicMock(side_effect=OSError()))
    assert (await client.get("/health/ready")).status_code == 503
    assert (await client.get("/health")).status_code == 200
