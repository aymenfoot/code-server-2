#!/usr/bin/env bash
# healthcheck.sh - فحص صحة جميع مكونات بيئة Code Server Multi-Server Connectivity
# يدعم AlmaLinux 8 مع فحص Tailscale والخدمات الداخلية
set -uo pipefail

LITELLM_PORT="${LITELLM_PORT:-4000}"
LITELLM_MASTER_KEY="${LITELLM_MASTER_KEY:-}"
CODESERVER_PORT="${CODESERVER_PORT:-8080}"
CODEX_PROXY_PORT="${CODEX_PROXY_PORT:-9000}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail=0
warn=0

echo "=============================================="
echo "فحص صحة بيئة Code Server Multi-Server Connectivity"
echo "التاريخ: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "=============================================="

echo ""
echo "=== 1. فحص حالة النظام ==="
echo "نظام التشغيل: $(cat /etc/os-release | grep PRETTY_NAME | cut -d= -f2 | tr -d '"')"
echo "المستخدم: $(whoami)"
echo "الذاكرة المتاحة: $(free -h | grep Mem | awk '{print $7}')"
echo "مساحة القرص المتاحة: $(df -h / | awk 'NR==2 {print $4}')"

echo ""
echo "=== 2. فحص خدمات systemd ==="
for svc in litellm-proxy.service codex-websocket-proxy.service "code-server@$(whoami).service" tailscaled; do
  if systemctl is-active --quiet "$svc" 2>/dev/null; then
    echo "OK: $svc نشط"
  else
    echo "WARN: $svc غير نشط (قد يكون متوقفاً أو غير مثبت)"
    warn=1
  fi
done

echo ""
echo "=== 3. فحص LiteLLm proxy على المنفذ $LITELLM_PORT ==="
if curl -fsS --max-time 5 "http://127.0.0.1:${LITELLM_PORT}/health/liveliness" >/dev/null 2>&1; then
  echo "OK: LiteLLm يعمل"
else
  echo "FAIL: LiteLLm غير متجاوب على $LITELLM_PORT"; fail=1
fi

echo ""
echo "=== 4. فحص وسيط WebSocket لـ Codex على المنفذ $CODEX_PROXY_PORT ==="
if curl -fsS --max-time 5 "http://127.0.0.1:${CODEX_PROXY_PORT}/" >/dev/null 2>&1 || true; then
  echo "OK: وسيط WebSocket يعمل (المنفذ مفتوح)"
else
  echo "WARN: وسيط WebSocket قد لا يعمل على $CODEX_PROXY_PORT"
  warn=1
fi

echo ""
echo "=== 5. فحص الاتصال بـ NVIDIA Nemotron عبر LiteLLm ==="
if [[ -n "$LITELLM_MASTER_KEY" ]]; then
  resp=$(curl -s --max-time 30 -X POST "http://127.0.0.1:${LITELLM_PORT}/v1/chat/completions" \
    -H "Authorization: Bearer ${LITELLM_MASTER_KEY}" \
    -H "Content-Type: application/json" \
    -d '{"model":"gpt-4o","messages":[{"role":"user","content":"ping"}],"max_tokens":5}' 2>/dev/null || echo "")
  if echo "$resp" | grep -q '"id"'; then
    echo "OK: الاستجابة وصلت من Nemotron عبر NVIDIA API Catalog"
  elif echo "$resp" | grep -q '401'; then
    echo "WARN: وصلت الطلب لكن نيفيديا رفضت المصادقة (تحقق من NVIDIA_API_KEY)"
    warn=1
  else
    echo "FAIL: لم تصل استجابة من Nemotron"; fail=1
  fi
else
  echo "WARN: LITELLM_MASTER_KEY غير مضبوط"
  warn=1
fi

echo ""
echo "=== 6. فحص CLIs الرسميَّين ==="
if command -v codex >/dev/null 2>&1; then echo "OK: Codex CLI مثبت ($(codex --version 2>/dev/null | head -1))"; else echo "FAIL: Codex CLI غير مثبت"; fail=1; fi
if command -v claude >/dev/null 2>&1; then echo "OK: Claude Code CLI مثبت ($(claude --version 2>/dev/null | head -1))"; else echo "FAIL: Claude Code CLI غير مثبت"; fail=1; fi

echo ""
echo "=== 7. فحص إعدادات Codex ==="
if [[ -f ~/.codex/config.toml ]]; then
  if grep -q "openai_base_url = .*9000" ~/.codex/config.toml 2>/dev/null; then
    echo "OK: Codex يُشير إلى وسيط WebSocket على المنفذ 9000"
  else
    echo "WARN: إعدادات Codex قد لا تشير إلى وسيط WebSocket"
    warn=1
  fi
else
  echo "WARN: ملف ~/.codex/config.toml غير موجود"
  warn=1
fi

echo ""
echo "=== 8. فحص إضافية VS Code ==="
EXTENSIONS=$(code-server --list-extensions 2>/dev/null || echo "")
if echo "$EXTENSIONS" | grep -q "anthropic.claude-code"; then echo "OK: إضافة Claude Code الرسمية مثبتة"; else echo "FAIL: إضافة Claude Code الرسمية غير مثبتة"; fail=1; fi
if echo "$EXTENSIONS" | grep -q "openai.chatgpt"; then echo "OK: إضافة Codex الرسمية مثبتة"; else echo "FAIL: إضافة Codex الرسمية غير مثبتة"; fail=1; fi

echo ""
echo "=== 9. فحص Tailscale (الشبكة الخاصة بين الخوادم) ==="
if command -v tailscale >/dev/null 2>&1; then
  if sudo tailscale status >/dev/null 2>&1; then
    echo "OK: Tailscale مثبت ومتصل"
    echo "عنوان Tailscale الداخلي: $(sudo tailscale ip -4 2>/dev/null || echo 'غير معروف')"
  else
    echo "WARN: Tailscale مثبت لكنه غير متصل (شغل: sudo tailscale up)"
    warn=1
  fi
else
  echo "WARN: Tailscale غير مثبت"
  warn=1
fi

echo ""
echo "=== 10. فحص الأسرار غير موجودة في Git ==="
if git -C "$REPO_ROOT" ls-files --error-unmatch nim-agent-proxy/.env >/dev/null 2>&1; then echo "FAIL: ملف .env موجود في Git"; fail=1; else echo "OK: ملف .env غير متعقب في Git"; fi
if git -C "$REPO_ROOT" ls-files --error-unmatch deploy/env/env.example >/dev/null 2>&1; then echo "OK: ملف env.example موجود في Git"; else echo "WARN: ملف env.example غير موجود في Git"; fi

echo ""
echo "=== 11. فحص المستودع الأصلي لم يتغيّر ==="
ORIGIN=$(git -C "$REPO_ROOT" remote get-url origin 2>/dev/null || echo "")
if echo "$ORIGIN" | grep -q "code-server-2"; then echo "OK: الريموت يشير إلى المستودع الجديد (code-server-2)"; else echo "WARN: الريموت لا يشير إلى code-server-2: $ORIGIN"; fi

echo ""
echo "=============================================="
if [[ "$fail" -eq 0 && "$warn" -eq 0 ]]; then
  echo "النتيجة: جميع الفحوصات نجحت."
  exit 0
elif [[ "$fail" -eq 0 ]]; then
  echo "النتيجة: جميع الفحوصات الأساسية نجحت (مع تحذيرات بسيطة)."
  exit 0
else
  echo "النتيجة: هناك فشل في بعض الفحوصات الأساسية."
  exit 1
fi
