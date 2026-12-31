import base64
import datetime as dt
import json
import time
from unittest.mock import patch
from uuid import UUID

import httpx
import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient
from starlette.testclient import WebSocketDenialResponse

from app import multi_user
from app.core.config import get_settings
from app.services.account_controls import require_recent
from app.services.accounts import AccessDenied, GoogleIdentity
from app.services.supabase_auth import authenticate_google

URL = "https://abcdefghijklmnopqrst.supabase.co"
KEY = "sb_publishable_test"
SUBJECT = "aa77d4ec-df89-4fd3-ad80-f52fcf63fe7c"
SESSION = "276aeebf-1af2-4902-ac38-12ff36514f1f"
EMAIL = "test@example.com"
OAUTH_TIME = int(time.time()) - 60


def token(*, omit=None, **changes):
    claims = {
        "iss": f"{URL}/auth/v1",
        "aud": "authenticated",
        "role": "authenticated",
        "exp": int(time.time()) + 300,
        "session_id": SESSION,
        "sub": SUBJECT,
        "is_anonymous": False,
        "amr": [{"method": "oauth", "timestamp": OAUTH_TIME}],
        **changes,
    }
    claims.pop(omit, None)
    payload = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")
    return f"eyJhbGciOiJFUzI1NiJ9.{payload}.c3ludGhldGlj"


@pytest.fixture
def user():
    return {
        "id": SUBJECT,
        "is_anonymous": False,
        "email": EMAIL,
        "email_confirmed_at": "2026-01-01T00:00:00Z",
        "identities": [
            {
                "provider": "google",
                "user_id": SUBJECT,
                "id": "12345",
                "identity_data": {"sub": "12345", "email": EMAIL, "email_verified": True},
            }
        ],
    }


@pytest.fixture(autouse=True)
def get_user(user):
    with patch("httpx.get", return_value=httpx.Response(200, json=user)) as request:
        yield request


@pytest.mark.parametrize("audience", ["authenticated", ["authenticated"]])
def test_verifies_exact_token_and_rechecks_session_on_every_call(get_user, audience):
    bearer = token(aud=audience, email="other@example.com")
    assert authenticate_google(bearer, url=URL + "/", publishable_key=KEY) == GoogleIdentity(
        UUID(SUBJECT), "12345", EMAIL, dt.datetime.fromtimestamp(OAUTH_TIME, dt.UTC)
    )
    get_user.assert_called_once_with(
        f"{URL}/auth/v1/user",
        headers={"apikey": KEY, "Authorization": f"Bearer {bearer}"},
        follow_redirects=False,
        trust_env=False,
        timeout=5,
    )
    get_user.return_value = httpx.Response(403, json={"code": "session_not_found"})
    with pytest.raises(AccessDenied):
        authenticate_google(bearer, url=URL, publishable_key=KEY)


@pytest.mark.parametrize(
    "changes",
    [
        {"iss": "https://other.supabase.co/auth/v1"},
        {"aud": "anon"},
        {"aud": ["authenticated", "assistant"]},
        {"role": "service_role"},
        {"exp": 1},
        {"exp": "9999999999"},
        {"exp": float("nan")},
        {"sub": []},
        {"sub": "invalid"},
        {"omit": "session_id"},
        {"session_id": None},
        {"session_id": ""},
        {"session_id": "invalid"},
        {"session_id": str(UUID(int=0))},
        {"client_id": "assistant"},
        {"client_id": None},
        {"is_anonymous": True},
        {"is_anonymous": 0},
    ],
)
def test_rejects_invalid_claims_before_request(get_user, changes):
    with pytest.raises(AccessDenied):
        authenticate_google(token(**changes), url=URL, publishable_key=KEY)
    get_user.assert_not_called()


@pytest.mark.parametrize("bearer", ["", "opaque", "a.b.c", "a.W10.c", "a.ew.c", token() + "\n"])
def test_rejects_malformed_token(get_user, bearer):
    with pytest.raises(AccessDenied):
        authenticate_google(bearer, url=URL, publishable_key=KEY)
    get_user.assert_not_called()


@pytest.mark.parametrize(
    ("url", "key"),
    [
        (URL.replace("https", "http"), KEY),
        (URL + "@example.com", KEY),
        (URL + ".example.com", KEY),
        (URL + "/path", KEY),
        (URL, "sb_secret_fake"),
        (URL, ""),
    ],
)
def test_only_sends_credentials_to_configured_hosted_project(get_user, url, key):
    with pytest.raises(AccessDenied):
        authenticate_google(token(), url=url, publishable_key=key)
    get_user.assert_not_called()


@pytest.fixture
def api(monkeypatch):
    monkeypatch.setattr(get_settings(), "supabase_url", URL)
    monkeypatch.setattr(get_settings(), "supabase_publishable_key", KEY)
    monkeypatch.setattr(multi_user, "isolated_database", lambda: True)
    with TestClient(multi_user.create_app(review=True), headers={"Authorization": f"Bearer {token()}"}) as client:
        yield client


@pytest.mark.parametrize("status", [None, 408, 429, 500, 503])
def test_provider_outage_blocks_access_without_invalidating_session(api, get_user, user, status):
    if status is None:
        get_user.side_effect = httpx.ReadTimeout("offline")
    else:
        get_user.return_value = httpx.Response(status, json=user, headers={"Retry-After": "15"})

    for response in (
        api.post("/auth/session", json={"timezone": "Asia/Singapore"}),
        api.get("/planner/health"),
        api.post("/assistant/conversations", json={}),
    ):
        assert response.status_code == 503
        assert response.json() == {"detail": "Sign-in verification unavailable"}
        if status:
            assert response.headers["Retry-After"] == "15"
    with pytest.raises(WebSocketDenialResponse) as error:
        with api.websocket_connect("/assistant/device-turn"):
            pytest.fail("Unverified connection accepted")
    assert error.value.status_code == 503


@pytest.mark.parametrize("value", ["-1", "tomorrow", "86401"])
def test_unusable_retry_delay_is_not_forwarded(api, get_user, value):
    get_user.return_value = httpx.Response(429, headers={"Retry-After": value})
    response = api.post("/auth/session", json={"timezone": "UTC"})
    assert response.status_code == 503
    assert "Retry-After" not in response.headers


@pytest.mark.parametrize("status", [302, 401, 403])
def test_invalid_credentials_still_require_sign_in(api, get_user, user, status):
    get_user.return_value = httpx.Response(status, json=user)
    response = api.post("/auth/session", json={"timezone": "UTC"})
    assert response.status_code == 401
    assert response.headers["WWW-Authenticate"] == "Bearer"


@pytest.mark.parametrize(
    "changes", [{"omit": "amr"}, {"amr": []}, {"amr": [{"method": "refresh_token", "timestamp": OAUTH_TIME}]}]
)
def test_requires_oauth_proof(changes):
    with pytest.raises(AccessDenied):
        authenticate_google(token(**changes), url=URL, publishable_key=KEY)


def test_refresh_does_not_reset_oauth_age():
    now = int(time.time())
    original = now - 3600
    methods = [{"method": "oauth", "timestamp": original}, {"method": "refresh_token", "timestamp": now}]
    identity = authenticate_google(token(iat=now, amr=methods), url=URL, publishable_key=KEY)
    assert identity.authenticated_at == dt.datetime.fromtimestamp(original, dt.UTC)
    with pytest.raises(HTTPException) as error:
        require_recent(identity)
    assert error.value.status_code == 428


@pytest.mark.parametrize("stamp", [None, True, "12345", 0, 2**60])
def test_malformed_or_future_oauth_time_denied(stamp):
    with pytest.raises(AccessDenied):
        authenticate_google(
            token(amr=[{"method": "oauth", "timestamp": stamp}]), url=URL, publishable_key=KEY
        )


@pytest.mark.parametrize("body", [b"not json", b"[]", b"{}"])
def test_invalid_response_denies_access(get_user, body):
    get_user.return_value = httpx.Response(200, content=body)
    with pytest.raises(AccessDenied):
        authenticate_google(token(), url=URL, publishable_key=KEY)


@pytest.mark.parametrize("changes", [{"id": SESSION}, {"is_anonymous": True}, {"identities": []}])
def test_requires_matching_nonanonymous_google_user(get_user, user, changes):
    get_user.return_value = httpx.Response(200, json=user | changes)
    with pytest.raises(AccessDenied):
        authenticate_google(token(), url=URL, publishable_key=KEY)


def test_other_provider_cannot_supply_google_identity(get_user, user):
    user["identities"][0]["provider"] = "github"
    get_user.return_value = httpx.Response(200, json=user)
    with pytest.raises(AccessDenied):
        authenticate_google(token(), url=URL, publishable_key=KEY)
