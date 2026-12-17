# agy-image-gen

An [Agent Skills](https://agentskills.io) skill and portable wrapper script for headless image generation and image editing using the `agy` (Antigravity) CLI's built-in `image-generator` subagent (Nano Banana).

## Overview

In headless mode (`agy -p`), `agy` delegates image creation and editing to its internal `image-generator` subagent, which natively writes a 1024x1024 JPEG artifact. `skills/agy-image-gen/scripts/agy-image.sh` wraps `agy -p` with:

- Least-privileged execution by default (`0` elevated shell permissions required by `agy`)
- Automatic `--add-dir` scoping for external `--input` and `--output` directories
- Deterministic JSON schema validation and soft-denial (`denied_actions`) detection
- Artifact retrieval, optional format conversion (Pillow / `sips` / `magick` / `convert`), and magic-byte verification (`png`, `jpeg`, `webp`, `gif`)
- Clean single-line JSON on `stdout` and diagnostics on `stderr`

## Prerequisites

- `agy` CLI installed and on `PATH` (or supplied via `AGY_BIN` / `--agy-bin`)
- Authenticated session via `agy login`
- `python3` available on `PATH`
- Optional (for automatic JPEG → PNG/WebP/GIF conversion when `--output` targets a non-JPEG extension): Python `Pillow`, macOS `sips`, or ImageMagick (`magick` / `convert`). Without a converter, the script copies raw artifact bytes and reports the true detected `format` in its JSON output.

## Installation

### Using `npx skills`

```bash
# From a cloned repository directory
npx skills add . --skill agy-image-gen

# Or directly from GitHub
npx skills add KreshLaDoge/agy-image-gen --skill agy-image-gen
```

### Manual Installation by Platform

Copy `skills/agy-image-gen` into your agent's skills directory:

- **Antigravity (project-local)**: `.agents/skills/agy-image-gen`
- **Antigravity (user-global)**: `~/.gemini/config/skills/agy-image-gen` (or `~/.agents/skills/agy-image-gen`)
- **Claude Code**: `~/.claude/skills/agy-image-gen` (or project `.claude/skills/agy-image-gen`)
- **Codex / Gemini CLI**: `~/.agents/skills/agy-image-gen` (or project `.agents/skills/agy-image-gen`)

For example:

```bash
mkdir -p ~/.agents/skills
cp -R skills/agy-image-gen ~/.agents/skills/agy-image-gen
```

## Quick Usage

### Generate an Image

```bash
bash skills/agy-image-gen/scripts/agy-image.sh \
  --prompt "Isometric illustration of a sunlit developer desk with a mechanical keyboard" \
  --aspect 16:9 \
  --style "clean editorial vector" \
  --output ./desk-hero.png
```

### Edit an Existing Image

```bash
bash skills/agy-image-gen/scripts/agy-image.sh \
  --input ./desk-hero.png \
  --prompt "Switch the scene to dusk with warm lamp lighting on the keyboard" \
  --output ./desk-dusk.png
```

### Dry Run

```bash
bash skills/agy-image-gen/scripts/agy-image.sh \
  --prompt "Minimalist app icon" \
  --output ./icon.png \
  --dry-run
```

### Output Contract & Exit Codes

On exit `0`, `stdout` contains a single JSON object:

```json
{"status":"ok","output":"/abs/path/to/desk-hero.png","bytes":259711,"format":"png","conversation_id":"...","duration_seconds":20.19}
```

Exit codes:
- `0`: Valid image written to `--output`
- `2`: Usage or argument error (missing/invalid flags, unreadable `--input`)
- `3`: Missing required binary (`agy` or `python3`)
- `4`: `agy` execution, auth, timeout, permission denial, or JSON envelope error
- `5`: Missing, empty, or invalid output image (failed magic-byte check)

Run `bash skills/agy-image-gen/scripts/agy-image.sh --help` for full CLI options.

## Repository Layout

```text
.
├── README.md
├── skills/
│   └── agy-image-gen/
│       ├── SKILL.md
│       ├── references/
│       │   └── agy-cli-details.md
│       └── scripts/
│           └── agy-image.sh
└── tests/
    └── test_agy_image.sh
```

## Running Tests

Run the offline unit test suite (uses a temporary mock `AGY_BIN` stub):

```bash
bash tests/test_agy_image.sh
```

Run the live end-to-end test suite (invokes real `agy` to generate and edit images in a temporary directory and cleans up afterward):

```bash
bash tests/test_agy_image.sh --live
```
