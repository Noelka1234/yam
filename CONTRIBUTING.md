# Contributing to Yam

A useful first contribution can be a reproducible bug, a clearer setup step, a keyboard fix, or a regression test. You can try the actual player without connecting a music library.

## Choose a starting point

- **Report a problem.** Search [existing issues](https://github.com/Noelka1234/yam/issues) first. Use the [bug or feedback form](https://github.com/Noelka1234/yam/issues/new/choose). Include the release or commit, platform, expected behavior, actual result and a short reproduction.
- **Verify a fix.** Repeat the reported steps on the affected version and the proposed change. Tell the author what you observed, including any device you could not test.
- **Change the project.** Read the [roadmap](docs/roadmap.md) and [starter issues](https://github.com/Noelka1234/yam/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22). For larger changes, discuss scope first so others can flag overlapping work or compatibility concerns.

Public reports and pull requests should omit real media, credentials, setup keys, personal paths, server addresses, account names and listening history. Redact logs, artwork and screenshots. Keep potential vulnerabilities out of public issues. Use GitHub’s private vulnerability reporting option if enabled.

## First check with only Bash and Node

Fork Yam and clone your fork. Run the following in the repository root on Linux, macOS or WSL with a recent Node.js release (22.12+ recommended).

```sh
git switch -c fix/short-description
bash scripts/check.sh
```

The default check validates installer syntax and runs the player and demo tests. It installs nothing. For a docs-only change, follow the edited steps or open the links and describe what you checked.

## Run the real player with disposable data

Use Python 3.12 with venv support, FFmpeg with libmp3lame and FFprobe on your PATH. The Python dependencies and optional browser download need network access during setup. On Linux, install your distribution’s FFmpeg package. On Windows, run the commands inside WSL.

```sh
python3.12 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
python -m scripts.preview
```

Open the printed loopback address in a private browser window. Create a test profile using a throwaway password of at least eight characters. For this preview, enter the temporary setup key printed in your terminal, even if the screen mentions an `.env` file. **Lower your volume before playing the diagnostic tones.** After scanning you should see 18 tracks in six albums. Try a search, open an album, play a song and seek. Press Ctrl+C in the terminal to stop and remove the temporary library. Close the private window to discard browser state.

This preview uses the same generated WAV fixtures as the browser tests. It chooses an available port on 127.0.0.1 and ignores existing server data and music settings. Restart it after Python changes. Web files are served directly from `apps/web` with no bundler.

## Match the checks to your change

Run `bash scripts/check.sh --help` for the groups. Activate the virtual environment before Python commands. The browser group also needs Chromium. Install it once with `python -m playwright install chromium --only-shell`. If Linux reports missing browser libraries, review the system packages Playwright requests before using its `--with-deps` option.

| Area | Focused check |
| --- | --- |
| Setup and upgrade helper | `python -m pytest -q tests/test_yam_helper.py` uses simulated Docker commands |
| Scanner and metadata | `python -m pytest -q tests/test_scanner_formats.py tests/test_normalizer.py` |
| DJ and mixes | `python -m pytest -q tests/test_dj.py tests/test_recommendations.py` |
| Scheduled audio | `python -m tests.transitions` |
| Web layout and playback | `python -m tests.browser` includes the Transparent appearance and album checks |
| Static demo | `node website/demo/demo.test.cjs` |
| Flutter client | [Mobile setup and tests](apps/mobile/README.md#build-and-test), then `python -m tests.mobile` |

`bash scripts/check.sh server` runs the full Python suite. `bash scripts/check.sh browser` runs the Chromium scenarios on temporary servers. `bash scripts/check.sh all` runs quick, server and browser in sequence. The first failure stops the run. Rerun its printed command while investigating. For screenshots, set `SCREENSHOTS` to an existing empty directory outside the checkout.

The [verification workflow](.github/workflows/verify.yml) also runs a Docker installation and upgrade on a separate source archive. Keep live volumes, accounts and media out of local tests. The [mobile workflow](.github/workflows/mobile.yml) covers native builds separately. State which hardware you actually used when testing playback.

## Send a focused pull request

1. Keep one problem per change. Use [the architecture notes](docs/architecture.md) to trace API and storage behavior. Add a regression test when fixing a bug. For UI work, check keyboard access, narrow layouts, reduced motion and legibility in Transparent.
2. Keep playback local and protect existing libraries and profile data. Explain any schema, dependency or network changes. Check the [MIT license](LICENSE) and [third-party obligations](THIRD_PARTY_NOTICES.md) before introducing assets or dependencies.
3. Stage only intended files. Review `git diff --cached` and `git diff --cached --check`. Exclude configurations, backups, generated builds, test exports and private media.
4. Push your branch to your fork and open a pull request against `Noelka1234/yam` on `main`. Link the issue if available. Explain how to reproduce the result, tests run and remaining risks. Drafts are welcome if you need feedback.
