"""Verify first-run key guidance, rejection, success and unchanged sign-in."""

import asyncio
import os
import tempfile
from pathlib import Path

from aiohttp.test_utils import TestServer
from playwright.sync_api import sync_playwright

from apps.server.main import DB, create_app
from apps.server.bootstrap import issue_token


def exercise(url, key, token):
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv('YAM_CHROMIUM') or None)
        context = browser.new_context(viewport={'width': 390, 'height': 844}, service_workers='block')
        page = context.new_page()
        errors = []
        page.on('pageerror', lambda error: errors.append(str(error)))
        page.goto(url)
        page.wait_for_selector('#auth')
        if key:
            assert 'private .env' in page.locator('#setup-help').inner_text()
            assert page.locator('#auth input[name=key]').get_attribute('aria-describedby') == 'setup-help'
        else:
            assert 'Set up Yam privately' in page.locator('#auth h1').inner_text()
            assert page.locator('#auth input[name=name]').count() == 0
            assert 'apps.server.bootstrap' in page.locator('#auth .setup-help').inner_text()
            page.goto(url + '#yam-setup=' + token)
            # Opening the fragment in the existing tab must activate the wizard.
            page.wait_for_selector('#auth input[name=name]')
            assert 'Private setup link ready' in page.locator('#auth .setup-help').inner_text()
            assert page.locator('#auth input[name=key]').count() == 0
            assert page.evaluate('location.hash') == ''
        assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')
        page.fill('#auth input[name=name]', 'First administrator')
        page.fill('#auth input[name=password]', 'temporary-password')
        if key:
            page.fill('#auth input[name=key]', 'incorrect')
            with page.expect_response('**/api/setup') as response:
                page.click('#auth .primary')
            assert response.value.status == 403
            page.wait_for_selector('.error:has-text("Incorrect setup key")')
            page.fill('#auth input[name=key]', key)
        with page.expect_response('**/api/setup') as response:
            page.click('#auth .primary')
        assert response.value.ok
        page.wait_for_selector('.banner')
        assert page.request.get(url + 'api/me').json()['admin']
        # Logout via the real API, reload and ensure the ordinary sign-in page
        # does not display onboarding-only material.
        assert page.request.post(url + 'api/logout', data={}).ok
        page.reload()
        page.wait_for_selector('#auth h1:has-text("Welcome back")')
        assert page.locator('.setup-help').count() == 0
        assert page.locator('input[name=key]').count() == 0
        assert not errors, errors
        browser.close()


async def main():
    for key in ('private-test-key', ''):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            music = root / 'music'
            music.mkdir()
            os.environ.update(DATA_DIR=str(root / 'data'), MUSIC_DIRS=str(music),
                              SETUP_KEY=key, SECURE_COOKIE='0')
            app = create_app()
            async with TestServer(app) as server:
                token = None if key else issue_token(app[DB])
                await asyncio.to_thread(exercise, str(server.make_url('/')), key, token)
    print('First-run browser check passed')


if __name__ == '__main__':
    asyncio.run(main())
