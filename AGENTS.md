# Repository Guidelines

## Project Structure & Module Organization

AI Universal runs Ollama, Open WebUI, Codex, Playwright MCP, and SearXNG as separate containers through Docker or Podman. The root scripts are the main entry points. `build.sh` builds images from `Dockerfile.*`, and `run.sh` manages container startup, model switching, and shutdown. Both scripts read `models/catalog.tsv`, a pipe-delimited catalog of model IDs, Ollama tags, image names, and sizes. Service configuration lives in `codex/config.toml` and `searxng/settings.yml`. See `README.md` for local usage and `GOOGLE_CLOUD_DEPLOY_RU.md` for deployment.

## Build, Test, and Development Commands

- `./build.sh --services` builds the four service images. `./build.sh --model qwen35-9b` builds one model image.
- `./build.sh` builds all 11 images, including roughly 79 GB of model weights. Add `--engine podman` to build with Podman.
- `./run.sh` walks through local setup and starts the selected containers. `./run.sh --status` checks container state, `./run.sh --logs browser` shows browser logs, and `./run.sh --stop` stops the stack while preserving data.

## Coding Style & Naming Conventions

Use Bash with two-space indentation, `snake_case` function names, and uppercase names for script-wide configuration. Preserve `set -Eeuo pipefail` and quote path and argument expansions. Match the existing lowercase, hyphenated model IDs, such as `gpt-oss-20b`, and keep user-facing script messages in Russian.

## Testing Guidelines

The repository has no configured test framework, coverage target, or linter. Run `bash -n build.sh && bash -n run.sh` for syntax checks. Use `./build.sh --help` and `./run.sh --list` to smoke-test command handling and catalog parsing without starting containers. For runtime changes, exercise the affected command with the relevant container engine and check status or logs.

## Commit & Pull Request Guidelines

The Git history contains only `Initial commit`. Use a short, descriptive commit subject. In pull requests, summarize the affected scripts or services, list what you verified, and link related issues when available. Keep local settings, credentials, and mounted workspace contents out of commits.
