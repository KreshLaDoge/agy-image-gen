---
name: agy-image-gen
description: Use when generating new images, editing or transforming existing images, or creating illustrations, icons, diagrams, UI mockups, or visual assets via the agy Antigravity CLI or Nano Banana.
---

# agy Image Generation & Editing

## Overview

`agy` delegates image generation and editing in headless mode to its built-in `image-generator` subagent (Nano Banana).

## When to Use / When Not to Use

- **Use** when generating new images or editing existing ones (icons, illustrations, diagrams, UI mockups, visual assets) with the `agy` CLI.
- **Do not use** if your current harness already has a native direct image-generation tool, unless the user explicitly asks for `agy`.

## Quick Start (Recommended)

Always invoke the bundled script via `bash` (never a bare script path):

```bash
# Generate an image
bash scripts/agy-image.sh \
  --prompt "Minimalist flat vector rocket icon on white background" \
  --output assets/rocket.png

# Edit an existing image
bash scripts/agy-image.sh \
  --input assets/rocket.png \
  --prompt "Change rocket body to cobalt blue; keep everything else unchanged" \
  --output assets/rocket-blue.png
```

On exit `0`, `stdout` emits one JSON line:

```json
{"status":"ok","output":"<abs_path>","bytes":259711,"format":"png","conversation_id":"<id>","duration_seconds":20.19}
```

Run `bash scripts/agy-image.sh --help` for all options (`--input` repeatable, `--aspect`, `--style`, `--model`, `--timeout`, `--permissions`, `--dry-run`).

## Direct `agy -p` Usage (Without Script)

Verified least-privileged command (0 elevated permissions; returns `structured_output.artifact_path` as a 1024x1024 JPEG):

```bash
agy -p 'Delegate to your built-in image-generator subagent to generate a minimalist geometric blue triangle on a white background. Do NOT run any shell commands or write/copy files yourself; simply return the generated artifact_path in your JSON output.' \
  --model gemini-4-hydrogen-low \
  --disable-slash-commands \
  --output-format json \
  --json-schema '{"type":"object","properties":{"status":{"type":"string","enum":["SUCCESS","ERROR"]},"saved_path":{"type":"string"},"artifact_path":{"type":"string"},"error":{"type":"string"},"notes":{"type":"string"}},"required":["status"]}' \
  --print-timeout 180s
```

Copy `structured_output.artifact_path` to your target path, or pass `--dangerously-skip-permissions` and `--add-dir <dir>` if `agy` must write/convert directly.

## Writing Effective Image Prompts

- **Subject**: Concrete object, character, or UI element.
- **Composition & Aspect**: Framing, angle, ratio (`1:1`, `16:9`, `9:16`, `4:3`).
- **Style & Lighting**: Medium, palette, background, lighting.
- **Text Constraints**: Exact quoted text or `"no text"`.
- **Edit Deltas (`--input`)**: Exact changes and what to preserve.

## Common Mistakes & Troubleshooting

- **Do not invent subcommands or flags**: `agy image`, `agy generate`, `--agent image-generator`, and `--yolo` fail (`image-generator` is a subagent, not `--agent`).
- **Mind `-p` flag order**: `-p` consumes the next argument (`agy -p "<prompt>" --disable-slash-commands`, never `agy -p --disable-slash-commands "<prompt>"`).
- **Include headless flags**: Pass `--output-format json`, `--json-schema`, `--disable-slash-commands`, `--print-timeout 180s`, and `--add-dir` for external dirs.
- **Do not assume direct writes or `--mode auto`**: `image-generator` writes a JPEG artifact; `--mode auto` falls back under Linux AppArmor without granting Bash. Check `denied_actions` and `structured_output.status`, then copy/convert `artifact_path`.
- **Auth & exit codes**: Authenticate via `agy login`. Script exits `2` (usage), `3` (missing `agy`/`python3`), `4` (exec/auth/timeout/denial), `5` (invalid image); raw `agy` exits `1` (bad `--model`) or `3` (`DEADLINE_EXCEEDED`).

See [references/agy-cli-details.md](./references/agy-cli-details.md) for verified flags, JSON schemas, permission settings, and error codes.
