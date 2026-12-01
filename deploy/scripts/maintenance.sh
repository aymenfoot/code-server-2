#!/usr/bin/env bash
# maintenance.sh - عمليات الصيانة الدورية لبيئة Code Server
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${REPO_ROOT}/.env"

if [[ -f "$ENV_FILE" ]]; then
  set -a
  . "$ENV_FILE"
  set +a
fi

LITELLM_PORT="${LITELLM_PORT:-4000}"
LITELLM_MASTER_KEY="${LITELLM_MASTER_KEY:-}"
CODESERVER_PORT="${CODESERVER_PORT:-8080}"

ACTION="${1:-status}"

case "$ACTION" in
  status)
    echo "=== حالة الخدمات ==="
    systemctl is-active litellm-proxy.service 2>/dev/null || echo "litellm-proxy: غير نشط"
    systemctl is-active codex-websocket-proxy.service 2>/dev/null || echo "codex-websocket-proxy: غير نشط"
    systemctl is-active "code-server@${USER}.service" 2>/dev/null || echo "code-server: غير نشط"
    echo ""
    echo "=== فحص نقاط النهاية ==="
    curl -fsS --max-time 5 "http://127.0.0.1:${LITELLM_PORT}/health/liveliness" >/dev/null 2>&1 \
      && echo "LiteLLM: يعمل" || echo "LiteLLM: غير متجاوب"
    curl -fsS --max-time 5 "http://127.0.0.1:${CODESERVER_PORT}/" >/dev/null 2>&1 \
      && echo "Code Server: يعمل" || echo "Code Server: غير متجاوب"
    ;;

  restart)
    echo "إعادة تشغيل الخدمات..."
    sudo systemctl restart litellm-proxy.service || true
    sudo systemctl restart codex-websocket-proxy.service || true
    sudo systemctl restart "code-server@${USER}.service" || true
    echo "تمت إعادة التشغيل."
    ;;

  logs)
    SERVICE="${2:-litellm-proxy}"
    journalctl -u "${SERVICE}.service" --no-pager -n 50 || true
    ;;

  rotate-logs)
    echo "تدوير السجلات..."
    sudo logrotate -f /etc/logrotate.d/litellm-proxy 2>/dev/null || true
    sudo logrotate -f /etc/logrotate.d/code-server 2>/dev/null || true
    echo "تم تدوير السجلات."
    ;;

  check-secrets)
    echo="فحص التسريبات في Git..."
    if git -C "$REPO_ROOT" log --all --oneline | grep -iE 'sk-|nvidia|github_pat|ghp_|AKIA|password' >/dev/null 2>&1; then
      echo "تحذير: عُثر على أنماط قد تحتوي على أسرار في سجل Git."
      git -C "$REPO_ROOT" log --all -p | grep -iE 'sk-|nvidia|github_pat|ghp_|AKIA|password' | head -20 || true
    else
      echo "لا توجد أسرار واضحة في سجل Git."
    fi
    ;;

  *)
    echo "الاستخدام: $0 {status|restart|logs [service]|rotate-logs|check-secrets}"
    exit 1
    ;;
esac
