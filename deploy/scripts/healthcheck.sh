#!/usr/bin/env bash
# healthcheck.sh
set -uo pipefail
PORT="${LITELLM_PORT:-4000}"
CS_PORT="${CODESERVER_PORT:-8080}"
MASTER_KEY="${LITELLM_MASTER_KEY:-}"
fail=0
echo "=== فحص LiteLLm proxy على المنفذ $PORT ==="
if curl -fsS --max-time 5 "http://127.0.0.1:${PORT}/health/liveliness" >/dev/null 2>&1; then
  echo "OK: LiteLLm يعمل"
else
  echo "FAIL: LiteLLm غير متجاوب على $PORT"; fail=1
fi
echo "=== فحص conexion إلى NVIDIA Nemotron عبر LiteLLm ==="
if [[ -n "$MASTER_KEY" ]]; then
  resp=$(curl -s --max-time 30 -X POST "http://127.0.0.1:${PORT}/v1/chat/completions" \
    -H "Authorization: Bearer ${MASTER_KEY}" \
    -H "Content-Type: application/json" \
    -d '{"model":"nvidia-model","messages":[{"role":"user","content":"ping"}],"max_tokens":5}' 2>/dev/null || echo "")
  if echo "$resp" | grep -q '"id"'; then
    echo "OK: الاستجابة وصلت من Nemotron عبر NVIDIA API Catalog"
  else
    echo "FAIL: لم تصل استجابة من Nemotron"; fail=1
  fi
else
  echo "WARN: LITELLM_MASTER_KEY غير مضبوط"
fi
echo "=== فحص CLIs الرسميَّين ==="
if command -v codex >/dev/null 2>&1; then echo "OK: Codex CLI مثبت ($(codex --version 2>/dev/null | head -1))"; else echo "FAIL: Codex CLI غير مثبت"; fail=1; fi
if command -v claude >/dev/null 2>&1; then echo "OK: Claude Code CLI مثبت ($(claude --version 2>/dev/null | head -1))"; else echo "FAIL: Claude Code CLI غير مثبت"; fail=1; fi
echo "=== فحص إضافات VS Code ==="
EXTENSIONS=$(code-server --list-extensions 2>/dev/null || echo "")
if echo "$EXTENSIONS" | grep -q "anthropic.claude-code"; then echo "OK: إضافة Claude Code الرسمية مثبتة"; else echo "FAIL: إضافة Claude Code الرسمية غير مثبتة"; fail=1; fi
if echo "$EXTENSIONS" | grep -q "openai.chatgpt"; then echo "OK: إضافة Codex الرسمية مثبتة"; else echo "FAIL: إضافة Codex الرسمية غير مثبتة"; fail=1; fi
echo "=== فحص الأسرار غير موجودة في Git ==="
REPO_ROOT="/workspaces/codeserver-multiserver-connectivity"
if git -C "$REPO_ROOT" ls-files --error-unmatch nim-agent-proxy/.env >/dev/null 2>&1; then echo "FAIL: ملف .env موجود في Git"; fail=1; else echo "OK: ملف .env غير متعقب في Git"; fi
echo ""
if [[ "$fail" -eq 0 ]]; then echo "النتيجة: جميع الفحوصات نجحت."; exit 0; else echo "النتيجة: هناك فشل في بعض الفحوصات."; exit 1; fi
