#!/usr/bin/env bash
set -euo pipefail

# agy-image.sh - Portable wrapper for headless image generation and editing via `agy` CLI.

VERSION="1.0.0"

DEFAULT_MODEL="gemini-4-hydrogen-low"
DEFAULT_TIMEOUT="180s"
DEFAULT_PERMISSIONS="least"

EXIT_SUCCESS=0
EXIT_USAGE=2
EXIT_MISSING_BIN=3
EXIT_EXEC_ERROR=4
EXIT_INVALID_OUTPUT=5

usage() {
  cat <<'EOF'
Usage: bash skills/agy-image-gen/scripts/agy-image.sh --prompt <text> --output <path> [OPTIONS]

Generate or edit images via the `agy` CLI's built-in `image-generator` subagent.

Required flags:
  --prompt <text>            Image generation or edit prompt
  --output <path>            Destination file path for the generated image

Optional flags:
  --input <path>             Input/reference image path for editing (repeatable)
  --aspect <ratio>           Aspect ratio hint (e.g. 1:1, 16:9, 9:16, 4:3)
  --style <text>             Visual style hint (e.g. "flat vector icon", "photorealistic")
  --model <slug>             Model slug (default: gemini-4-hydrogen-low)
  --timeout <duration>       Print-mode timeout passed to --print-timeout (default: 180s)
  --permissions <mode>       Permission mode: least | auto | skip (default: least)
                               least: 0 elevated permissions; agy returns artifact_path and
                                      this script copies/converts it to --output
                               auto:  passes --mode auto (artifact-only prompt)
                               skip:  passes --dangerously-skip-permissions
  --agy-bin <path>           Path or name of agy executable (default: $AGY_BIN or agy)
  --dry-run                  Print the constructed agy command and prompt without executing
  -h, --help                 Show this help message and exit

Stdout JSON contract (on success, exit 0):
  {"status":"ok","output":"<abs_path>","bytes":<n>,"format":"<fmt>","conversation_id":"<id>","duration_seconds":<n>}

Diagnostics and errors are written only to stderr.

Exit codes:
  0  Success (valid PNG, JPEG, WebP, or GIF image written to --output)
  2  Usage or argument error (missing/invalid flags, missing/unreadable --input)
  3  Missing required binary (agy or python3 not found / not executable)
  4  agy execution, auth, timeout, permission denial, or JSON envelope error
  5  Missing, empty, or invalid output image (failed magic-byte check)
EOF
}

err() {
  printf '%s\n' "$*" >&2
}

die() {
  local code="$1"
  shift
  err "Error: $*"
  exit "$code"
}

require_arg_value() {
  local flag="$1"
  local remaining="$2"
  if [ "$remaining" -lt 2 ]; then
    die "$EXIT_USAGE" "Option $flag requires an argument. Run with --help for usage."
  fi
}

PROMPT=""
OUTPUT=""
ASPECT=""
STYLE=""
MODEL="$DEFAULT_MODEL"
TIMEOUT="$DEFAULT_TIMEOUT"
PERMISSIONS="$DEFAULT_PERMISSIONS"
AGY_BIN_PATH="${AGY_BIN:-agy}"
DRY_RUN=0
INPUTS=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --prompt)
      require_arg_value "$1" "$#"
      PROMPT="$2"
      shift 2
      ;;
    --prompt=*)
      PROMPT="${1#*=}"
      shift
      ;;
    --output)
      require_arg_value "$1" "$#"
      OUTPUT="$2"
      shift 2
      ;;
    --output=*)
      OUTPUT="${1#*=}"
      shift
      ;;
    --input)
      require_arg_value "$1" "$#"
      INPUTS+=("$2")
      shift 2
      ;;
    --input=*)
      INPUTS+=("${1#*=}")
      shift
      ;;
    --aspect)
      require_arg_value "$1" "$#"
      ASPECT="$2"
      shift 2
      ;;
    --aspect=*)
      ASPECT="${1#*=}"
      shift
      ;;
    --style)
      require_arg_value "$1" "$#"
      STYLE="$2"
      shift 2
      ;;
    --style=*)
      STYLE="${1#*=}"
      shift
      ;;
    --model)
      require_arg_value "$1" "$#"
      MODEL="$2"
      shift 2
      ;;
    --model=*)
      MODEL="${1#*=}"
      shift
      ;;
    --timeout)
      require_arg_value "$1" "$#"
      TIMEOUT="$2"
      shift 2
      ;;
    --timeout=*)
      TIMEOUT="${1#*=}"
      shift
      ;;
    --permissions)
      require_arg_value "$1" "$#"
      PERMISSIONS="$2"
      shift 2
      ;;
    --permissions=*)
      PERMISSIONS="${1#*=}"
      shift
      ;;
    --agy-bin)
      require_arg_value "$1" "$#"
      AGY_BIN_PATH="$2"
      shift 2
      ;;
    --agy-bin=*)
      AGY_BIN_PATH="${1#*=}"
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit "$EXIT_SUCCESS"
      ;;
    --)
      shift
      if [ "$#" -gt 0 ]; then
        die "$EXIT_USAGE" "Unexpected positional argument: $1"
      fi
      ;;
    -*)
      die "$EXIT_USAGE" "Unknown option: $1. Run with --help for usage."
      ;;
    *)
      die "$EXIT_USAGE" "Unexpected positional argument: $1. Run with --help for usage."
      ;;
  esac
done

# Validate required arguments
if [ -z "$PROMPT" ]; then
  die "$EXIT_USAGE" "--prompt is required. Run with --help for usage."
fi

if [ -z "$OUTPUT" ]; then
  die "$EXIT_USAGE" "--output is required. Run with --help for usage."
fi

case "$PERMISSIONS" in
  least|auto|skip)
    ;;
  *)
    die "$EXIT_USAGE" "Invalid --permissions value '$PERMISSIONS' (expected: least, auto, or skip)."
    ;;
esac

if [ -z "$AGY_BIN_PATH" ]; then
  die "$EXIT_MISSING_BIN" "agy binary path is empty."
fi

# Verify python3 availability for portable path resolution, JSON handling, and image inspection
if ! command -v python3 >/dev/null 2>&1; then
  die "$EXIT_MISSING_BIN" "python3 is required but was not found in PATH."
fi

# Validate input files exist and are readable
ABS_INPUTS=()
if [ "${#INPUTS[@]}" -gt 0 ]; then
  for inp in "${INPUTS[@]}"; do
    if [ -z "$inp" ] || [ ! -f "$inp" ]; then
      die "$EXIT_USAGE" "Input file does not exist: $inp"
    fi
    if [ ! -r "$inp" ]; then
      die "$EXIT_USAGE" "Input file is not readable: $inp"
    fi
    abs_inp="$(python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$inp")"
    ABS_INPUTS+=("$abs_inp")
  done
fi

# Resolve output path cleanly (even if parent directories do not yet exist)
OUTPUT_ABS="$(python3 -c 'import os, sys
p = os.path.abspath(sys.argv[1])
parent = os.path.dirname(p)
if os.path.exists(parent):
    parent = os.path.realpath(parent)
print(os.path.join(parent, os.path.basename(p)))
' "$OUTPUT")"
OUTPUT_DIR="$(dirname "$OUTPUT_ABS")"

# Verify agy binary exists (skip strict failure only on --dry-run)
if [ "$DRY_RUN" -eq 0 ]; then
  case "$AGY_BIN_PATH" in
    */*)
      if [ ! -x "$AGY_BIN_PATH" ]; then
        die "$EXIT_MISSING_BIN" "agy binary not found or not executable at: $AGY_BIN_PATH"
      fi
      ;;
    *)
      if ! command -v "$AGY_BIN_PATH" >/dev/null 2>&1; then
        die "$EXIT_MISSING_BIN" "agy binary '$AGY_BIN_PATH' not found in PATH. Install agy or pass --agy-bin."
      fi
      ;;
  esac
fi

# Build deduplicated --add-dir list (input parent dirs, plus output parent dir)
ADD_DIRS=()
ADD_DIRS_RAW="$(python3 -c 'import os, sys
cwd = os.path.realpath(os.getcwd())
seen = set()
dirs = []
for p in sys.argv[1:]:
    d = os.path.dirname(p)
    if d and d != cwd and d not in seen:
        seen.add(d)
        dirs.append(d)
for d in dirs:
    print(d)
' ${ABS_INPUTS[@]+"${ABS_INPUTS[@]}"} "$OUTPUT_ABS")"

if [ -n "$ADD_DIRS_RAW" ]; then
  while IFS= read -r dir_line; do
    [ -n "$dir_line" ] && ADD_DIRS+=("$dir_line")
  done <<EOF
$ADD_DIRS_RAW
EOF
fi

# Construct prompt for agy
FULL_PROMPT=""
if [ "${#ABS_INPUTS[@]}" -gt 0 ]; then
  INPUT_LIST=""
  for inp in "${ABS_INPUTS[@]}"; do
    if [ -z "$INPUT_LIST" ]; then
      INPUT_LIST="$inp"
    else
      INPUT_LIST="$INPUT_LIST, $inp"
    fi
  done
  FULL_PROMPT="Delegate to your built-in image-generator subagent to edit or create an image using the input image(s): ${INPUT_LIST}."$'\n'
else
  FULL_PROMPT="Delegate to your built-in image-generator subagent to generate an image."$'\n'
fi

FULL_PROMPT="${FULL_PROMPT}Prompt: ${PROMPT}"

if [ -n "$ASPECT" ]; then
  FULL_PROMPT="${FULL_PROMPT}"$'\n'"Aspect ratio: ${ASPECT}"
fi

if [ -n "$STYLE" ]; then
  FULL_PROMPT="${FULL_PROMPT}"$'\n'"Style: ${STYLE}"
fi

if [ "$PERMISSIONS" = "skip" ]; then
  FULL_PROMPT="${FULL_PROMPT}"$'\n'"Save or copy the generated image to \"${OUTPUT_ABS}\" if possible, and return both saved_path and artifact_path in your JSON output. Set status to \"SUCCESS\" on success or \"ERROR\" with details in error on failure."
else
  FULL_PROMPT="${FULL_PROMPT}"$'\n'"Do NOT run any shell commands or write/copy files yourself; simply return the generated artifact_path in your JSON output. Set status to \"SUCCESS\" on success or \"ERROR\" with details in error on failure."
fi

JSON_SCHEMA='{"type":"object","properties":{"status":{"type":"string","enum":["SUCCESS","ERROR"]},"saved_path":{"type":"string"},"artifact_path":{"type":"string"},"error":{"type":"string"},"notes":{"type":"string"}},"required":["status"]}'

CMD=("$AGY_BIN_PATH" "-p" "$FULL_PROMPT")
if [ -n "$MODEL" ]; then
  CMD+=("--model" "$MODEL")
fi
CMD+=("--disable-slash-commands" "--output-format" "json" "--json-schema" "$JSON_SCHEMA" "--print-timeout" "$TIMEOUT")

case "$PERMISSIONS" in
  least)
    ;;
  auto)
    CMD+=("--mode" "auto")
    ;;
  skip)
    CMD+=("--dangerously-skip-permissions")
    ;;
esac

if [ "${#ADD_DIRS[@]}" -gt 0 ]; then
  for d in "${ADD_DIRS[@]}"; do
    CMD+=("--add-dir" "$d")
  done
fi

if [ "$DRY_RUN" -eq 1 ]; then
  python3 -c 'import shlex, sys
print("Command:", " ".join(shlex.quote(a) for a in sys.argv[1:]))
' "${CMD[@]}"
  printf 'Prompt:\n%s\n' "$FULL_PROMPT"
  exit "$EXIT_SUCCESS"
fi

# Ensure output parent directory exists
mkdir -p "$OUTPUT_DIR" || die "$EXIT_INVALID_OUTPUT" "Failed to create output directory: $OUTPUT_DIR"

# Temporary workspace for agy stdout/stderr and pre-run output state check
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agy-image.XXXXXX")"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

STDOUT_FILE="$TMP_DIR/stdout.json"
STDERR_FILE="$TMP_DIR/stderr.log"

PRE_HASH=""
if [ -f "$OUTPUT_ABS" ]; then
  PRE_HASH="$(python3 -c 'import hashlib, sys
h = hashlib.sha256()
with open(sys.argv[1], "rb") as f:
    for chunk in iter(lambda: f.read(65536), b""):
        h.update(chunk)
print(h.hexdigest())
' "$OUTPUT_ABS" 2>/dev/null || true)"
fi

AGY_RC=0
"${CMD[@]}" >"$STDOUT_FILE" 2>"$STDERR_FILE" || AGY_RC=$?

if [ -s "$STDERR_FILE" ]; then
  cat "$STDERR_FILE" >&2
fi

if [ "$AGY_RC" -ne 0 ]; then
  python3 -c 'import json, sys
path, rc = sys.argv[1], sys.argv[2]
try:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    msg = data.get("error") or data.get("finished_reason") or data.get("status") or "unknown error"
    sys.stderr.write(f"Error: agy exited with code {rc}: {msg}\n")
except Exception:
    sys.stderr.write(f"Error: agy exited with code {rc}.\n")
' "$STDOUT_FILE" "$AGY_RC"
  exit "$EXIT_EXEC_ERROR"
fi

# Parse agy JSON envelope, validate SUCCESS & structured_output, resolve/copy/convert image, verify magic bytes
POST_RC=0
python3 - "$STDOUT_FILE" "$OUTPUT_ABS" "$PRE_HASH" <<'PYEOF' || POST_RC=$?
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile

EXIT_EXEC_ERROR = 4
EXIT_INVALID_OUTPUT = 5

stdout_path, output_abs, pre_hash = sys.argv[1:4]


def detect_format(path):
    if not os.path.isfile(path):
        return None, 0
    size = os.path.getsize(path)
    if size <= 0:
        return None, 0
    with open(path, "rb") as f:
        head = f.read(16)
    if head[:4] == b"\x89PNG":
        return "png", size
    if head[:3] == b"\xff\xd8\xff":
        return "jpeg", size
    if len(head) >= 12 and head[:4] == b"RIFF" and head[8:12] == b"WEBP":
        return "webp", size
    if head[:6] in (b"GIF87a", b"GIF89a"):
        return "gif", size
    return None, size


def file_sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def ext_to_format(path):
    ext = os.path.splitext(path)[1].lower()
    mapping = {
        ".png": "png",
        ".jpg": "jpeg",
        ".jpeg": "jpeg",
        ".webp": "webp",
        ".gif": "gif",
    }
    return mapping.get(ext)


def try_convert(src_path, dst_path, target_fmt):
    parent = os.path.dirname(dst_path)
    ext = ".jpg" if target_fmt == "jpeg" else f".{target_fmt}"
    fd, tmp_out = tempfile.mkstemp(prefix=".agy-conv-", suffix=ext, dir=parent)
    os.close(fd)
    try:
        # 1. Try Pillow
        try:
            from PIL import Image
            pil_fmt = {"png": "PNG", "jpeg": "JPEG", "webp": "WEBP", "gif": "GIF"}[target_fmt]
            with Image.open(src_path) as im:
                if target_fmt == "jpeg" and im.mode in ("RGBA", "LA", "P"):
                    im = im.convert("RGB")
                im.save(tmp_out, format=pil_fmt)
            fmt, size = detect_format(tmp_out)
            if fmt == target_fmt and size > 0:
                os.replace(tmp_out, dst_path)
                return True
        except Exception:
            pass

        # 2. Try macOS sips
        if shutil.which("sips"):
            try:
                res = subprocess.run(
                    ["sips", "-s", "format", target_fmt, src_path, "--out", tmp_out],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    check=False,
                )
                if res.returncode == 0:
                    fmt, size = detect_format(tmp_out)
                    if fmt == target_fmt and size > 0:
                        os.replace(tmp_out, dst_path)
                        return True
            except Exception:
                pass

        # 3. Try ImageMagick (magick or convert)
        for tool in ("magick", "convert"):
            if shutil.which(tool):
                try:
                    res = subprocess.run(
                        [tool, src_path, tmp_out],
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                        check=False,
                    )
                    if res.returncode == 0:
                        fmt, size = detect_format(tmp_out)
                        if fmt == target_fmt and size > 0:
                            os.replace(tmp_out, dst_path)
                            return True
                except Exception:
                    pass
    finally:
        if os.path.exists(tmp_out):
            try:
                os.remove(tmp_out)
            except OSError:
                pass
    return False


try:
    with open(stdout_path, "r", encoding="utf-8") as f:
        raw_stdout = f.read().strip()
except OSError as e:
    sys.stderr.write(f"Error: failed to read agy stdout: {e}\n")
    sys.exit(EXIT_EXEC_ERROR)

if not raw_stdout:
    sys.stderr.write("Error: agy produced empty stdout.\n")
    sys.exit(EXIT_EXEC_ERROR)

try:
    envelope = json.loads(raw_stdout)
except json.JSONDecodeError as e:
    sys.stderr.write(f"Error: failed to parse agy JSON output: {e}\n")
    sys.exit(EXIT_EXEC_ERROR)

if not isinstance(envelope, dict):
    sys.stderr.write("Error: agy JSON output is not an object.\n")
    sys.exit(EXIT_EXEC_ERROR)

outer_status = envelope.get("status")
if outer_status != "SUCCESS":
    err_detail = envelope.get("error") or envelope.get("finished_reason") or outer_status
    sys.stderr.write(f"Error: agy returned non-SUCCESS status ({err_detail}).\n")
    sys.exit(EXIT_EXEC_ERROR)

denied = envelope.get("denied_actions")
if isinstance(denied, list) and len(denied) > 0:
    sys.stderr.write(
        f"Error: agy tool action was auto-denied in headless mode: {json.dumps(denied)}\n"
    )
    sys.exit(EXIT_EXEC_ERROR)

structured = envelope.get("structured_output")
if not isinstance(structured, dict):
    sys.stderr.write(
        "Error: agy response is missing structured_output (possible soft tool denial or schema failure).\n"
    )
    sys.exit(EXIT_EXEC_ERROR)

inner_status = structured.get("status")
if inner_status != "SUCCESS":
    err_detail = structured.get("error") or structured.get("notes") or inner_status
    sys.stderr.write(f"Error: image generation failed ({err_detail}).\n")
    sys.exit(EXIT_EXEC_ERROR)

saved_path = os.path.expanduser(structured.get("saved_path") or "")
artifact_path = os.path.expanduser(structured.get("artifact_path") or "")

output_changed = False
if os.path.isfile(output_abs) and os.path.getsize(output_abs) > 0:
    if not pre_hash or file_sha256(output_abs) != pre_hash:
        output_changed = True

# Pick source image if output wasn't freshly written directly
source_path = None
if output_changed:
    source_path = output_abs
else:
    for candidate in (saved_path, artifact_path):
        if candidate and os.path.isfile(candidate) and os.access(candidate, os.R_OK) and os.path.getsize(candidate) > 0:
            source_path = candidate
            break
    if source_path is None and os.path.isfile(output_abs) and os.path.getsize(output_abs) > 0:
        # Fallback if output existed before and no other artifact path was provided
        source_path = output_abs

if not source_path:
    sys.stderr.write(
        f"Error: output image not found or empty (checked output='{output_abs}', saved_path='{saved_path}', artifact_path='{artifact_path}').\n"
    )
    sys.exit(EXIT_INVALID_OUTPUT)

src_fmt, src_size = detect_format(source_path)
if src_fmt is None or src_size <= 0:
    sys.stderr.write(
        f"Error: source image '{source_path}' is empty or has invalid image magic bytes.\n"
    )
    sys.exit(EXIT_INVALID_OUTPUT)

if os.path.abspath(source_path) != os.path.abspath(output_abs):
    target_fmt = ext_to_format(output_abs)
    if target_fmt and target_fmt != src_fmt:
        if not try_convert(source_path, output_abs, target_fmt):
            sys.stderr.write(
                f"Warning: could not convert {src_fmt} to {target_fmt}; copying raw {src_fmt} bytes to {output_abs}.\n"
            )
            shutil.copyfile(source_path, output_abs)
    else:
        shutil.copyfile(source_path, output_abs)

final_fmt, final_size = detect_format(output_abs)
if final_fmt is None or final_size <= 0:
    sys.stderr.write(
        f"Error: final output '{output_abs}' is missing, empty, or not a valid PNG/JPEG/WebP/GIF image.\n"
    )
    sys.exit(EXIT_INVALID_OUTPUT)

result = {
    "status": "ok",
    "output": output_abs,
    "bytes": final_size,
    "format": final_fmt,
    "conversation_id": envelope.get("conversation_id") or "",
    "duration_seconds": envelope.get("duration_seconds") if envelope.get("duration_seconds") is not None else 0,
}
print(json.dumps(result, separators=(",", ":")))
PYEOF

exit "$POST_RC"
