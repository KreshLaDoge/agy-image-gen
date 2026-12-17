# `agy` Headless CLI Reference for Image Generation

Verified reference for running `agy` in headless (`-p`) mode with the built-in `image-generator` subagent (Nano Banana).

## 1. Subagent Architecture

- `image-generator` is an internal subagent delegated by the main agent inside `agy -p`, **not** a selectable top-level `--agent`.
- Running `agy --agent image-generator -p "..."` fails immediately with exit code `1` and stderr:
  `error: unknown agent "image-generator" (available: firestore-rules-author)`.
- `agy` has no `image` or `generate` subcommand, and no `--yolo` flag (`flags provided but not defined: -yolo`, exit code `2`).
- Natively, `image-generator` generates a **1024x1024 JPEG** (`image/jpeg`) artifact under `~/.gemini/antigravity-cli/brain/<conversation_id>/<name>.jpg`.

## 2. Verified Headless Flags & Ordering

`-p` / `--print` takes the prompt string as its direct argument value. Always place the prompt immediately after `-p`:

```bash
# Correct
agy -p "<prompt>" --model gemini-4-hydrogen-low --disable-slash-commands --output-format json --json-schema '<schema>' --print-timeout 180s

# Wrong (exits 2: -p swallows --disable-slash-commands as the prompt)
agy -p --disable-slash-commands "<prompt>"
```

| Flag | Purpose | Notes |
| --- | --- | --- |
| `-p <prompt>` | Run non-interactive headless prompt | Required; prompt string must follow `-p`. |
| `--model <slug>` | Select model | `gemini-4-hydrogen-low` is verified fastest (~20–25s artifact-only). |
| `--disable-slash-commands` | Disable slash-command expansion | Prevents user prompt text from triggering slash commands. |
| `--output-format json` | Emit structured JSON envelope on stdout | Required for reliable parsing of `status`, `structured_output`, and `denied_actions`. |
| `--json-schema '<json>'` | Enforce JSON schema on `structured_output` | Ensures deterministic `{status, saved_path, artifact_path, error, notes}` payload. |
| `--print-timeout <dur>` | Bound headless execution time | Default `180s` avoids premature `DEADLINE_EXCEEDED` on image generation/edits. |
| `--add-dir <dir>` | Grant workspace access to external directory | Repeatable; pass parent directories of `--input` / `--output` outside CWD. Non-existent dirs are silently ignored. |
| `--mode auto` | Request automatic permission mode | On Linux with `kernel.apparmor_restrict_unprivileged_userns = 1`, prints warning and falls back to default mode without granting Bash. |
| `--dangerously-skip-permissions` | Bypass all tool permission prompts | Use only when `agy` itself must execute shell commands (e.g. direct copy/convert). |
| `--settings '<json>'` | Inline settings override | Useful for least-privileged `permissions.allow` rules or `toolPermission`. |

## 3. Permission Models & Least-Privileged Configurations

### Option A: Zero Elevated Permissions (Recommended Default)

In `--permissions least` (the default in `scripts/agy-image.sh`), instruct `agy` not to invoke shell or file-write tools and only return `artifact_path` in `structured_output`:

> `"Do NOT run any shell commands or write/copy files yourself; simply return the generated artifact_path in your JSON output."`

Verified even under restrictive settings (`{"toolPermission":"request-review","permissions":{"allow":[]}}`):
- 1 turn, ~20–25s, zero `denied_actions`, valid `structured_output.artifact_path`.
- The wrapper script (`scripts/agy-image.sh`) reads `artifact_path`, converts JPEG to PNG/WebP/GIF if requested (via Pillow, `sips`, `magick`, or `convert`, or copies raw bytes if no converter is installed), and verifies magic bytes.

### Option B: Least-Privileged `permissions.allow` (When `agy` Copies Files Directly)

If calling `agy` directly without the wrapper and you want `agy` to run `cp` / `mkdir` without `--dangerously-skip-permissions`:

```bash
--settings '{"permissions":{"allow":["command(cp)","command(mkdir)"]}}'
```

Important syntax rules observed empirically:
- `command(cp)` uses **prefix matching without `*`**.
- `command(cp *)` with a literal `*` fails to match and auto-denies.
- Compound shell commands (`&&`, `;`, pipes) or other binaries (`python3`, `ls`, `file`, `convert`) are denied unless explicitly allow-listed, and the prompt must restrict the agent to simple `cp` / `mkdir` calls.

### Option C: Full Tool Execution (`--permissions skip`)

When `agy` itself must run conversion scripts or write arbitrary files in headless mode:
- Pass `--dangerously-skip-permissions` (or `--settings '{"toolPermission":"always-proceed"}'`).

## 4. JSON Schema & Envelope Reference

### Recommended `--json-schema`

```json
{
  "type": "object",
  "properties": {
    "status": { "type": "string", "enum": ["SUCCESS", "ERROR"] },
    "saved_path": { "type": "string" },
    "artifact_path": { "type": "string" },
    "error": { "type": "string" },
    "notes": { "type": "string" }
  },
  "required": ["status"]
}
```

### `agy` JSON Envelope Fields (`--output-format json`)

- **Success**:
  - `conversation_id` (string)
  - `status`: `"SUCCESS"`
  - `response` (string)
  - `duration_seconds` (number)
  - `num_turns` (number)
  - `structured_output`: `{status, artifact_path, saved_path?, error?, notes?}`
  - `json_schema` (object)
  - `usage`: `{input_tokens, output_tokens, thinking_tokens, cache_read_tokens, total_tokens}`
- **Soft Tool Denial**:
  - Exit code `0`, outer `status: "SUCCESS"`, `structured_output` **omitted**, and `denied_actions` array populated (e.g. `[{"action":"command","display_name":"Bash"}]`), with stderr warning about `headless mode cannot prompt for` permission.
  - Always check **all three**: `status == "SUCCESS"`, `denied_actions` empty/absent, and `structured_output.status == "SUCCESS"`.
- **Execution Errors**:
  - Bad `--model`: exit `1`, JSON `status: "ERROR"`, `finished_reason: "error"`, `error` listing valid models.
  - Timeout (`--print-timeout`): exit `3`, JSON `status: "ERROR"`, `finished_reason: "print_timeout"`, stderr includes `AGY_ERROR: {... "status":"DEADLINE_EXCEEDED","reason":"print_timeout"}`.
  - Missing input path in prompt: exit `0`, outer `status: "SUCCESS"`, `structured_output.status: "ERROR"` with reason in `structured_output.error`.

## 5. Model Latency Benchmarks

Observed headless timings on generation and edit tasks:
- `--model gemini-4-hydrogen-low`: **20.0–24.7s** (artifact-only, 1 turn); 28.3–36.0s (with direct convert). Recommended default.
- `--model gemini-4-hydrogen-medium`: ~42.0s (2 turns with convert).
- Omitting `--model` (user default): ~42.7–56.4s (with convert).

## 6. Wrapper Script Exit Codes (`scripts/agy-image.sh`)

| Exit Code | Meaning |
| --- | --- |
| `0` | Success: valid PNG, JPEG, WebP, or GIF written to `--output` and JSON emitted to `stdout`. |
| `2` | Usage or argument error (missing/invalid flags, unreadable `--input`). |
| `3` | Missing required binary (`agy` or `python3` not found / not executable). |
| `4` | `agy` execution, auth, timeout, soft tool denial (`denied_actions`), or JSON envelope/`structured_output` error. |
| `5` | Missing, empty, or invalid output image (failed magic-byte check or unchanged pre-existing file without new artifact). |

Wrapper `stdout` JSON contract:

```json
{"status":"ok","output":"<abs_path>","bytes":259711,"format":"png","conversation_id":"<id>","duration_seconds":20.19}
```

## 7. Debugging Tips

- **Inspect constructed command without running `agy`**:
  `bash scripts/agy-image.sh --prompt "test" --output /tmp/out.png --dry-run`
- **Verify authentication**: Run `agy login` if headless runs fail with auth errors.
- **Test with a stub binary**: Override `AGY_BIN=/path/to/mock-agy` or pass `--agy-bin`.
- **Verify output image bytes**: Run `file <output>` (PNG starts with `89 50 4E 47`, JPEG with `FF D8 FF`, WebP with `RIFF....WEBP`, GIF with `GIF87a`/`GIF89a`).
