"""Non-bootstrap API tests use an explicit test-only legacy setup key."""
import pytest


@pytest.fixture(autouse=True)
def fixture_setup_key(monkeypatch):
    monkeypatch.setenv("SETUP_KEY", "private-fixture-key")
