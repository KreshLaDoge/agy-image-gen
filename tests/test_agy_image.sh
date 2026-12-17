#!/usr/bin/env bash
set -euo pipefail

# Self-contained unit/mock test suite for skills/agy-image-gen/scripts/agy-image.sh
# Pass --live to also run real end-to-end generation and editing via `agy`.

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$TEST_DIR/.." && pwd)"
SCRIPT_PATH="$REPO_ROOT/skills/agy-image-gen/scripts/agy-image.sh"

RUN_LIVE=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --live)
      RUN_LIVE=1
      shift
      ;;
    -h|--help)
      cat <<'EOF'
Usage: bash tests/test_agy_image.sh [--live]

Runs mock/unit tests for skills/agy-image-gen/scripts/agy-image.sh.
With --live, also runs real end-to-end image generation and editing via `agy`.
EOF
      exit 0
      ;;
    *)
      printf 'Unknown argument: %s\n' "$1" >&2
      exit 2
      ;;
  esac
done

if [ ! -f "$SCRIPT_PATH" ]; then
  printf 'Script not found: %s\n' "$SCRIPT_PATH" >&2
  exit 1
fi

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/test-agy-image.XXXXXX")"
cleanup() {
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

PASS_COUNT=0
FAIL_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf 'FAIL: %s\n' "$1" >&2
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local label="$3"
  if [ "$expected" = "$actual" ]; then
    return 0
  else
    printf '  expected: %s\n  actual:   %s\n' "$expected" "$actual" >&2
    fail "$label"
    return 1
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"
  if printf '%s' "$haystack" | grep -Fq -- "$needle"; then
    return 0
  else
    printf '  missing substring: %s\n  in: %s\n' "$needle" "$haystack" >&2
    fail "$label"
    return 1
  fi
}

# Create a fake AGY_BIN stub controlled via STUB_MODE and STUB_OUT_DIR env vars
STUB_BIN="$TMP_ROOT/fake-agy"
cat >"$STUB_BIN" <<'PYSTUB'
#!/usr/bin/env python3
import json
import os
import sys

args = sys.argv[1:]
mode = os.environ.get("STUB_MODE", "direct_png")
log_file = os.environ.get("STUB_LOG", "")
artifact_dir = os.environ.get("STUB_ARTIFACT_DIR", "/tmp")

if log_file:
    with open(log_file, "w", encoding="utf-8") as f:
        json.dump(args, f)

# Minimal valid 1x1 PNG (67 bytes)
MIN_PNG = (
    b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01"
    b"\x08\x02\x00\x00\x00\x90wS\xde\x00\x00\x00\x0cIDATx\x9cc\xf8\xcf\xc0"
    b"\x00\x00\x03\x01\x01\x00\xc9\xfe\x92\xef\x00\x00\x00\x00IEND\xaeB`\x82"
)
# Minimal synthetic JPEG header + EOI
MIN_JPEG = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
# Minimal synthetic WebP header
MIN_WEBP = b"RIFF\x14\x00\x00\x00WEBPvp8 \x08\x00\x00\x00\x00\x00\x00\x00"
# Minimal synthetic GIF89a header
MIN_GIF = b"GIF89a\x01\x00\x01\x00\x80\x00\x00\x00\x00\x00\xff\xff\xff!\xf9\x04\x01\x00\x00\x00\x00,\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02D\x01\x00;"

if mode == "direct_png":
    out_target = os.environ["STUB_DIRECT_OUT"]
    with open(out_target, "wb") as f:
        f.write(MIN_PNG)
    print(json.dumps({
        "conversation_id": "conv-direct-1",
        "status": "SUCCESS",
        "duration_seconds": 1.25,
        "num_turns": 1,
        "structured_output": {
            "status": "SUCCESS",
            "saved_path": out_target,
            "artifact_path": "",
            "notes": "written directly"
        }
    }))
    sys.exit(0)

elif mode == "artifact_png":
    art = os.path.join(artifact_dir, "artifact.png")
    with open(art, "wb") as f:
        f.write(MIN_PNG)
    print(json.dumps({
        "conversation_id": "conv-art-png",
        "status": "SUCCESS",
        "duration_seconds": 2.5,
        "num_turns": 1,
        "structured_output": {
            "status": "SUCCESS",
            "saved_path": "",
            "artifact_path": art,
            "notes": "artifact only"
        }
    }))
    sys.exit(0)

elif mode == "artifact_real_jpeg":
    # Create a real 2x2 JPEG using PIL if available, else MIN_JPEG
    art = os.path.join(artifact_dir, "artifact.jpg")
    try:
        from PIL import Image
        im = Image.new("RGB", (2, 2), (0, 128, 255))
        im.save(art, format="JPEG")
    except Exception:
        with open(art, "wb") as f:
            f.write(MIN_JPEG)
    print(json.dumps({
        "conversation_id": "conv-art-jpg",
        "status": "SUCCESS",
        "duration_seconds": 3.1,
        "num_turns": 1,
        "structured_output": {
            "status": "SUCCESS",
            "artifact_path": art
        }
    }))
    sys.exit(0)

elif mode == "artifact_webp":
    art = os.path.join(artifact_dir, "artifact.webp")
    with open(art, "wb") as f:
        f.write(MIN_WEBP)
    print(json.dumps({
        "conversation_id": "conv-art-webp",
        "status": "SUCCESS",
        "duration_seconds": 1.0,
        "structured_output": {"status": "SUCCESS", "artifact_path": art}
    }))
    sys.exit(0)

elif mode == "artifact_gif":
    art = os.path.join(artifact_dir, "artifact.gif")
    with open(art, "wb") as f:
        f.write(MIN_GIF)
    print(json.dumps({
        "conversation_id": "conv-art-gif",
        "status": "SUCCESS",
        "duration_seconds": 1.0,
        "structured_output": {"status": "SUCCESS", "artifact_path": art}
    }))
    sys.exit(0)

elif mode == "envelope_error_nonzero":
    sys.stderr.write("AGY_ERROR: invalid model\n")
    print(json.dumps({
        "conversation_id": "",
        "status": "ERROR",
        "finished_reason": "error",
        "error": "unknown model slug",
        "duration_seconds": 0
    }))
    sys.exit(1)

elif mode == "structured_error":
    print(json.dumps({
        "conversation_id": "conv-err-1",
        "status": "SUCCESS",
        "duration_seconds": 1.1,
        "structured_output": {
            "status": "ERROR",
            "error": "input image unreadable"
        }
    }))
    sys.exit(0)

elif mode == "soft_denied":
    sys.stderr.write("jetski: no output produced — tool permission auto-denied\n")
    print(json.dumps({
        "conversation_id": "conv-denied-1",
        "status": "SUCCESS",
        "duration_seconds": 2.0,
        "denied_actions": [{"action": "command", "display_name": "Bash"}]
    }))
    sys.exit(0)

elif mode == "empty_output":
    out_target = os.environ["STUB_DIRECT_OUT"]
    with open(out_target, "wb") as f:
        pass
    print(json.dumps({
        "conversation_id": "conv-empty-1",
        "status": "SUCCESS",
        "duration_seconds": 1.0,
        "structured_output": {
            "status": "SUCCESS",
            "saved_path": out_target
        }
    }))
    sys.exit(0)

elif mode == "corrupt_output":
    art = os.path.join(artifact_dir, "corrupt.png")
    with open(art, "wb") as f:
        f.write(b"NOT_AN_IMAGE_JUST_TEXT")
    print(json.dumps({
        "conversation_id": "conv-corrupt-1",
        "status": "SUCCESS",
        "duration_seconds": 1.0,
        "structured_output": {
            "status": "SUCCESS",
            "artifact_path": art
        }
    }))
    sys.exit(0)

else:
    sys.stderr.write(f"Unknown STUB_MODE: {mode}\n")
    sys.exit(99)
PYSTUB
chmod +x "$STUB_BIN"

# Helper to run script and capture stdout, stderr, exit code
LAST_RC=0
LAST_STDOUT=""
LAST_STDERR=""
run_script() {
  local out_f="$TMP_ROOT/run.stdout"
  local err_f="$TMP_ROOT/run.stderr"
  LAST_RC=0
  bash "$SCRIPT_PATH" "$@" >"$out_f" 2>"$err_f" || LAST_RC=$?
  LAST_STDOUT="$(cat "$out_f")"
  LAST_STDERR="$(cat "$err_f")"
}

# 1. --help
run_script --help
if [ "$LAST_RC" -eq 0 ] && assert_contains "$LAST_STDOUT" "--prompt" "help contains --prompt" && assert_contains "$LAST_STDOUT" "--output" "help contains --output"; then
  pass "--help exits 0 and displays usage"
fi

# 2. Missing required args & invalid flags
run_script --output "$TMP_ROOT/x.png"
assert_eq "2" "$LAST_RC" "missing --prompt exits 2" && pass "missing --prompt exits 2"

run_script --prompt "a blue triangle"
assert_eq "2" "$LAST_RC" "missing --output exits 2" && pass "missing --output exits 2"

run_script --prompt "x" --output "$TMP_ROOT/x.png" --unknown-flag
assert_eq "2" "$LAST_RC" "unknown flag exits 2" && pass "unknown flag exits 2"

run_script --prompt "x" --output "$TMP_ROOT/x.png" --permissions invalid
assert_eq "2" "$LAST_RC" "invalid --permissions exits 2" && pass "invalid --permissions exits 2"

# 3. Missing --input file
run_script --prompt "edit" --output "$TMP_ROOT/x.png" --input "$TMP_ROOT/does-not-exist.png"
assert_eq "2" "$LAST_RC" "missing --input exits 2" && pass "missing --input exits 2"

# 4. Missing agy binary
AGY_BIN="$TMP_ROOT/no-such-agy" run_script --prompt "x" --output "$TMP_ROOT/x.png"
assert_eq "3" "$LAST_RC" "missing agy binary via AGY_BIN exits 3" && pass "missing agy binary via AGY_BIN exits 3"

run_script --prompt "x" --output "$TMP_ROOT/x.png" --agy-bin "$TMP_ROOT/no-such-agy"
assert_eq "3" "$LAST_RC" "missing agy binary via --agy-bin exits 3" && pass "missing agy binary via --agy-bin exits 3"

# 5. --dry-run (does not execute STUB_BIN)
DRY_LOG="$TMP_ROOT/dry.log"
rm -f "$DRY_LOG"
STUB_LOG="$DRY_LOG" AGY_BIN="$STUB_BIN" run_script \
  --prompt "a crisp geometric triangle" \
  --output "$TMP_ROOT/dry/out.png" \
  --aspect "16:9" \
  --style "minimalist vector" \
  --permissions auto \
  --dry-run
if [ "$LAST_RC" -eq 0 ] \
  && [ ! -e "$DRY_LOG" ] \
  && [ ! -d "$TMP_ROOT/dry" ] \
  && assert_contains "$LAST_STDOUT" "--output-format json" "dry-run has output-format" \
  && assert_contains "$LAST_STDOUT" "--disable-slash-commands" "dry-run has disable-slash-commands" \
  && assert_contains "$LAST_STDOUT" "--json-schema" "dry-run has json-schema" \
  && assert_contains "$LAST_STDOUT" "--print-timeout 180s" "dry-run has print-timeout" \
  && assert_contains "$LAST_STDOUT" "--mode auto" "dry-run has mode auto" \
  && assert_contains "$LAST_STDOUT" "a crisp geometric triangle" "dry-run has prompt"; then
  pass "--dry-run prints command & prompt without executing or creating dirs"
fi

# 6. Happy path: agy writes directly to --output
DIRECT_OUT="$TMP_ROOT/nested/direct.png"
DIRECT_LOG="$TMP_ROOT/direct.log"
STUB_MODE="direct_png" STUB_DIRECT_OUT="$DIRECT_OUT" STUB_LOG="$DIRECT_LOG" AGY_BIN="$STUB_BIN" \
  run_script --prompt "blue triangle" --output "$DIRECT_OUT" --permissions skip
if [ "$LAST_RC" -eq 0 ] && [ -f "$DIRECT_OUT" ]; then
  if python3 - "$LAST_STDOUT" "$DIRECT_OUT" "$DIRECT_LOG" <<'PYCHK'
import json, os, sys
data = json.loads(sys.argv[1])
expected_out = os.path.realpath(sys.argv[2])
assert data["status"] == "ok", data
assert os.path.realpath(data["output"]) == expected_out, data
assert data["bytes"] == os.path.getsize(expected_out) and data["bytes"] > 0, data
assert data["format"] == "png", data
assert data["conversation_id"] == "conv-direct-1", data
assert data["duration_seconds"] == 1.25, data
with open(sys.argv[3], "r", encoding="utf-8") as f:
    args = json.load(f)
assert "--dangerously-skip-permissions" in args, args
PYCHK
  then
    pass "happy path direct write to --output"
  else
    fail "happy path direct write JSON contract mismatch"
  fi
else
  fail "happy path direct write failed (rc=$LAST_RC stderr=$LAST_STDERR)"
fi

# 7a. Happy path fallback: agy writes to artifact_path (PNG -> PNG), even when --output had stale bytes
ART_DIR="$TMP_ROOT/artifacts"
mkdir -p "$ART_DIR"
FALLBACK_OUT="$TMP_ROOT/fallback.png"
printf 'STALE_OLD_CONTENT' >"$FALLBACK_OUT"
STUB_MODE="artifact_png" STUB_ARTIFACT_DIR="$ART_DIR" AGY_BIN="$STUB_BIN" \
  run_script --prompt "blue triangle" --output "$FALLBACK_OUT"
if [ "$LAST_RC" -eq 0 ]; then
  if python3 - "$LAST_STDOUT" "$FALLBACK_OUT" <<'PYCHK'
import json, os, sys
data = json.loads(sys.argv[1])
assert data["status"] == "ok", data
assert data["format"] == "png", data
assert data["bytes"] == os.path.getsize(sys.argv[2]) and data["bytes"] > 0, data
with open(sys.argv[2], "rb") as f:
    assert f.read(4) == b"\x89PNG"
PYCHK
  then
    pass "happy path fallback copies artifact_path and replaces stale output"
  else
    fail "happy path fallback PNG copy failed validation"
  fi
else
  fail "happy path fallback PNG failed (rc=$LAST_RC stderr=$LAST_STDERR)"
fi

# 7b. Happy path fallback: JPEG artifact_path -> .png output (converts via PIL if available, or copies JPEG)
CONV_OUT="$TMP_ROOT/converted.png"
STUB_MODE="artifact_real_jpeg" STUB_ARTIFACT_DIR="$ART_DIR" AGY_BIN="$STUB_BIN" \
  run_script --prompt "blue square" --output "$CONV_OUT"
if [ "$LAST_RC" -eq 0 ]; then
  if python3 - "$LAST_STDOUT" "$CONV_OUT" <<'PYCHK'
import json, os, sys
data = json.loads(sys.argv[1])
assert data["status"] == "ok", data
assert data["bytes"] > 0, data
assert data["format"] in ("png", "jpeg"), data
PYCHK
  then
    pass "happy path fallback handles JPEG artifact_path -> .png output"
  else
    fail "happy path JPEG artifact_path validation failed"
  fi
else
  fail "happy path JPEG artifact_path failed (rc=$LAST_RC stderr=$LAST_STDERR)"
fi

# 7c. WebP & GIF magic bytes detection
WEBP_OUT="$TMP_ROOT/out.webp"
STUB_MODE="artifact_webp" STUB_ARTIFACT_DIR="$ART_DIR" AGY_BIN="$STUB_BIN" \
  run_script --prompt "webp test" --output "$WEBP_OUT"
if [ "$LAST_RC" -eq 0 ] && assert_contains "$LAST_STDOUT" '"format":"webp"' "webp format detected"; then
  pass "WebP magic byte detection"
fi

GIF_OUT="$TMP_ROOT/out.gif"
STUB_MODE="artifact_gif" STUB_ARTIFACT_DIR="$ART_DIR" AGY_BIN="$STUB_BIN" \
  run_script --prompt "gif test" --output "$GIF_OUT"
if [ "$LAST_RC" -eq 0 ] && assert_contains "$LAST_STDOUT" '"format":"gif"' "gif format detected"; then
  pass "GIF magic byte detection"
fi

# 8. agy ERROR envelope (non-zero exit and structured ERROR)
STUB_MODE="envelope_error_nonzero" AGY_BIN="$STUB_BIN" \
  run_script --prompt "fail" --output "$TMP_ROOT/err1.png"
if [ "$LAST_RC" -eq 4 ] && [ -z "$LAST_STDOUT" ] && assert_contains "$LAST_STDERR" "unknown model slug" "envelope error stderr"; then
  pass "agy non-zero ERROR envelope exits 4 with clean stdout"
else
  fail "agy non-zero ERROR envelope unexpected rc=$LAST_RC stdout=$LAST_STDOUT"
fi

STUB_MODE="structured_error" AGY_BIN="$STUB_BIN" \
  run_script --prompt "fail" --output "$TMP_ROOT/err2.png"
if [ "$LAST_RC" -eq 4 ] && [ -z "$LAST_STDOUT" ] && assert_contains "$LAST_STDERR" "input image unreadable" "structured error stderr"; then
  pass "agy structured_output ERROR exits 4 with clean stdout"
else
  fail "agy structured_output ERROR unexpected rc=$LAST_RC stdout=$LAST_STDOUT"
fi

# 9. Soft-denied & empty output failures
STUB_MODE="soft_denied" AGY_BIN="$STUB_BIN" \
  run_script --prompt "denied" --output "$TMP_ROOT/denied.png"
if [ "$LAST_RC" -eq 4 ] && [ -z "$LAST_STDOUT" ] && assert_contains "$LAST_STDERR" "auto-denied" "soft denial diagnostic"; then
  pass "soft-denied action exits 4 with clean stdout"
else
  fail "soft-denied action unexpected rc=$LAST_RC stdout=$LAST_STDOUT"
fi

EMPTY_OUT="$TMP_ROOT/empty.png"
STUB_MODE="empty_output" STUB_DIRECT_OUT="$EMPTY_OUT" AGY_BIN="$STUB_BIN" \
  run_script --prompt "empty" --output "$EMPTY_OUT"
if [ "$LAST_RC" -eq 5 ] && [ -z "$LAST_STDOUT" ]; then
  pass "empty 0-byte output exits 5"
else
  fail "empty 0-byte output unexpected rc=$LAST_RC stdout=$LAST_STDOUT"
fi

# 10. Corrupt non-image bytes failure
CORRUPT_OUT="$TMP_ROOT/corrupt_target.png"
STUB_MODE="corrupt_output" STUB_ARTIFACT_DIR="$ART_DIR" AGY_BIN="$STUB_BIN" \
  run_script --prompt "corrupt" --output "$CORRUPT_OUT"
if [ "$LAST_RC" -eq 5 ] && [ -z "$LAST_STDOUT" ] && [ ! -e "$CORRUPT_OUT" ]; then
  pass "corrupt non-image bytes exits 5 without writing garbage to --output"
else
  fail "corrupt non-image bytes unexpected rc=$LAST_RC exists=$([ -e "$CORRUPT_OUT" ] && echo yes || echo no)"
fi

# 11. Repeatable --input flags & deduplicated --add-dir
IN_DIR_A="$TMP_ROOT/inputs_a"
IN_DIR_B="$TMP_ROOT/inputs_b"
mkdir -p "$IN_DIR_A" "$IN_DIR_B"
printf '\x89PNG\r\n\x1a\n' >"$IN_DIR_A/ref1.png"
printf '\x89PNG\r\n\x1a\n' >"$IN_DIR_A/ref2.png"
printf '\x89PNG\r\n\x1a\n' >"$IN_DIR_B/ref3.png"
MULTI_OUT="$TMP_ROOT/multi_out/edited.png"
MULTI_LOG="$TMP_ROOT/multi.log"
STUB_MODE="artifact_png" STUB_ARTIFACT_DIR="$ART_DIR" STUB_LOG="$MULTI_LOG" AGY_BIN="$STUB_BIN" \
  run_script \
    --prompt "combine these references" \
    --input "$IN_DIR_A/ref1.png" \
    --input "$IN_DIR_A/ref2.png" \
    --input "$IN_DIR_B/ref3.png" \
    --output "$MULTI_OUT"
if [ "$LAST_RC" -eq 0 ]; then
  if python3 - "$MULTI_LOG" "$IN_DIR_A/ref1.png" "$IN_DIR_A/ref2.png" "$IN_DIR_B/ref3.png" "$TMP_ROOT/multi_out" <<'PYCHK'
import json, os, sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    args = json.load(f)
p_idx = args.index("-p")
prompt = args[p_idx + 1]
for inp in sys.argv[2:5]:
    assert os.path.realpath(inp) in prompt, f"missing {inp} in prompt"
add_dirs = [args[i + 1] for i, a in enumerate(args) if a == "--add-dir"]
assert len(add_dirs) == len(set(add_dirs)), f"duplicate --add-dir: {add_dirs}"
for d in (os.path.realpath(os.path.dirname(sys.argv[2])), os.path.realpath(os.path.dirname(sys.argv[4])), os.path.realpath(sys.argv[5])):
    assert d in add_dirs, f"missing {d} in {add_dirs}"
PYCHK
  then
    pass "repeatable --input flags and deduplicated --add-dir"
  else
    fail "repeatable --input args/add-dir check failed"
  fi
else
  fail "repeatable --input run failed (rc=$LAST_RC stderr=$LAST_STDERR)"
fi

# Optional --live end-to-end tests using real `agy`
if [ "$RUN_LIVE" -eq 1 ]; then
  printf '\nRunning --live end-to-end tests with real agy...\n'
  LIVE_DIR="$TMP_ROOT/live"
  mkdir -p "$LIVE_DIR"
  LIVE_GEN="$LIVE_DIR/triangle.png"
  run_script --prompt "A minimalist solid blue equilateral triangle centered on a clean white background" --output "$LIVE_GEN"
  if [ "$LAST_RC" -eq 0 ] && [ -s "$LIVE_GEN" ]; then
    if python3 - "$LAST_STDOUT" "$LIVE_GEN" <<'PYCHK'
import json, os, sys
d = json.loads(sys.argv[1])
assert d["status"] == "ok"
assert d["bytes"] > 0
assert d["format"] in ("png", "jpeg", "webp", "gif")
assert os.path.isfile(sys.argv[2])
PYCHK
    then
      pass "live generation succeeded ($LAST_STDOUT)"
    else
      fail "live generation output validation failed: $LAST_STDOUT"
    fi

    LIVE_EDIT="$LIVE_DIR/triangle_red.png"
    run_script --prompt "Change the triangle color from blue to red, keeping the clean white background" --input "$LIVE_GEN" --output "$LIVE_EDIT"
    if [ "$LAST_RC" -eq 0 ] && [ -s "$LIVE_EDIT" ]; then
      if python3 - "$LAST_STDOUT" "$LIVE_EDIT" <<'PYCHK'
import json, os, sys
d = json.loads(sys.argv[1])
assert d["status"] == "ok"
assert d["bytes"] > 0
assert d["format"] in ("png", "jpeg", "webp", "gif")
assert os.path.isfile(sys.argv[2])
PYCHK
      then
        pass "live edit succeeded ($LAST_STDOUT)"
      else
        fail "live edit output validation failed: $LAST_STDOUT"
      fi
    else
      fail "live edit failed (rc=$LAST_RC stderr=$LAST_STDERR)"
    fi
  else
    fail "live generation failed (rc=$LAST_RC stderr=$LAST_STDERR)"
  fi
fi

printf '\nSummary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if [ "$FAIL_COUNT" -ne 0 ]; then
  exit 1
fi
exit 0
