"""Contract for the separate Swift / Kotlin sign-in flow, without external providers."""

import asyncio
from unittest.mock import AsyncMock
from urllib.parse import parse_qs, urlparse

import pytest

from app.core.config import get_settings
from app.models.platform import OAuthProvider
from app.services import oauth_service

ROOT = "/api/v1/auth/oauth"
CALLBACK = "https://taktapp.ru/api/v1/auth/oauth/callback"


@pytest.fixture
def local_provider(monkeypatch):
    cfg = get_settings()
    for prefix in ("OAUTH_VK", "OAUTH_YANDEX"):
        monkeypatch.setattr(cfg, prefix + "_ENABLED", True)
        monkeypatch.setattr(cfg, prefix + "_CLIENT_ID", "test-app")
        monkeypatch.setattr(cfg, prefix + "_CLIENT_SECRET", "test-fixture")
    monkeypatch.setattr(cfg, "OAUTH_MOBILE_REDIRECT_URI", CALLBACK)
    monkeypatch.setattr(cfg, "OAUTH_ALLOWED_REDIRECT_URIS", CALLBACK)
    exchange = AsyncMock(
        return_value=oauth_service.ProviderProfile(
            provider=OAuthProvider.vk,
            provider_user_id="native-qa",
            email="native-qa@example.com",
            email_verified=True,
            display_name="Test member",
            raw_claims={},
        )
    )
    monkeypatch.setattr(oauth_service, "_fetch_profile", exchange)
    return exchange


async def begin(client, provider="vk", kind="native"):
    response = await client.get(
        f"{ROOT}/{provider}/start", params={"client": kind, "redirect_uri": CALLBACK}
    )
    assert response.status_code == 200
    assert response.headers["cache-control"] == "no-store"
    return response.json()


def complete(start, provider="vk"):
    return {
        "provider": provider,
        "state": start["state"],
        "code": "test-provider-code",
        "app_verifier": start["app_verifier"],
        "redirect_uri": start["redirect_uri"],
    }


@pytest.mark.asyncio
@pytest.mark.parametrize("provider", ["vk", "yandex"])
async def test_native_callback_and_legacy_routes_are_distinct(client, local_provider, provider):
    started = await begin(client, provider)
    fields = parse_qs(urlparse(started["authorize_url"]).query)
    assert fields["redirect_uri"] == [CALLBACK]
    assert fields["state"] == [started["state"]]
    assert started["app_verifier"] not in started["authorize_url"]
    for extra in ({"code": "sample", "device_id": "test"}, {"error": "access_denied"}, {}):
        response = await client.get(f"{ROOT}/callback", params={"state": started["state"], **extra})
        assert "taktnative://oauth/callback?" in response.text
        assert started["state"] in response.text
        assert started["app_verifier"] not in response.text
        assert "no-store" in response.headers["cache-control"]
    legacy = await begin(client, provider, "mobile")
    assert "app_verifier" not in legacy
    old = await client.get(f"{ROOT}/callback", params={"state": legacy["state"], "code": "sample"})
    assert "takt://oauth/callback?" in old.text
    assert "taktnative://" not in old.text
    local_provider.assert_not_awaited()


@pytest.mark.asyncio
async def test_native_only_redeemable_by_starting_app_once(client, local_provider):
    payload = complete(await begin(client))
    other = await begin(client)
    for wrong in (None, other["app_verifier"]):
        response = await client.post(f"{ROOT}/mobile", json={**payload, "app_verifier": wrong})
        assert response.status_code == 400
        assert response.json()["detail"]["error"]["code"] == "invalid_verifier"
    local_provider.assert_not_awaited()
    results = await asyncio.gather(
        client.post(f"{ROOT}/mobile", json=payload),
        client.post(f"{ROOT}/mobile", json=payload),
    )
    assert sorted(r.status_code for r in results) == [200, 400]
    failure = next(r for r in results if r.status_code == 400)
    assert failure.json()["detail"]["error"]["code"] == "state_reuse"
    local_provider.assert_awaited_once()
    assert local_provider.await_args.args[3] != payload["app_verifier"]


@pytest.mark.asyncio
async def test_web_and_native_cannot_swap_flows(client, local_provider):
    native = await begin(client)
    web = await begin(client, kind="web")
    posted = await client.post(
        f"{ROOT}/callback", data={"code": "sample", "state": native["state"]}
    )
    assert posted.status_code == 302 and "invalid_flow" in posted.headers["location"]
    assert not posted.cookies
    wrong = await client.post(
        f"{ROOT}/mobile",
        json={"provider": "vk", "state": web["state"], "code": "sample", "redirect_uri": CALLBACK},
    )
    assert wrong.status_code == 400
    assert wrong.json()["detail"]["error"]["code"] == "invalid_flow"
    local_provider.assert_not_awaited()


@pytest.mark.asyncio
async def test_ios_bundle_is_separate_from_flutter(client, local_provider, monkeypatch):
    cfg = get_settings()
    for field in ("CLIENT_ID", "TEAM_ID", "KEY_ID", "PRIVATE_KEY"):
        monkeypatch.setattr(cfg, "OAUTH_APPLE_" + field, "test-fixture")
    monkeypatch.setattr(cfg, "OAUTH_APPLE_ENABLED", True)
    monkeypatch.setattr(cfg, "OAUTH_OPERATOR_REGION", "global")
    monkeypatch.setattr(cfg, "OAUTH_APPLE_AUDIENCES", "ru.example.allowed")
    for bundle, enabled in (
        (None, True),
        ("ru.example.allowed", True),
        ("ru.example.other", False),
    ):
        params = {"client": "ios"}
        if bundle:
            params["bundle_id"] = bundle
        response = (await client.get(f"{ROOT}/providers", params=params)).json()
        assert response["native_oauth"]
        for provider in ("apple", "vk", "yandex"):
            assert response["providers"][provider]["enabled"] is enabled


@pytest.mark.asyncio
async def test_existing_flutter_account_is_reused_on_native_login(client, local_provider):
    legacy = await begin(client, kind="mobile")
    first = await client.post(
        f"{ROOT}/mobile",
        json={
            "provider": "vk",
            "state": legacy["state"],
            "code": "old-client",
            "redirect_uri": CALLBACK,
        },
    )
    assert first.status_code == 200 and first.json()["created"] is True
    client.cookies.clear()
    second = await client.post(f"{ROOT}/mobile", json=complete(await begin(client)))
    assert second.status_code == 200 and second.json()["created"] is False
    assert second.json()["user"]["id"] == first.json()["user"]["id"]
    assert local_provider.await_count == 2
