#!/usr/bin/env bash
# deploy-integration.sh - سكريبت النشر المتكامل لبيئة Code Server
# يُنفّذ على الخادم المستهدف بعد نسخ المستودع وتعبئة .env
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${REPO_ROOT}/.env"

echo "=== بدء نشر بيئة Code Server Multi-Server Connectivity ==="

# 1. التحقق من وجود ملف .env
if [[ ! -f "$ENV_FILE" ]]; then
  echo "ERROR: ملف .env غير موجود. انسخ deploy/env/env.example إلى .env واملأ القيم."
  exit 1
fi

# تحميل متغيرات البيئة
set -a
. "$ENV_FILE"
set +a

# 2. تثبيت المتطلبات الأساسية
echo "الخطوة 1/13: تثبيت المتطلبات الأساسية..."
if command -v apt-get >/dev/null 2>&1; then
  sudo apt-get update -y && sudo apt-get install -y \
    curl wget git python3 python3-pip nginx certbot docker.io docker-compose \
    || true
elif command -v yum >/dev/null 2>&1; then
  sudo yum install -y curl wget git python3 python3-pip nginx certbot docker docker-compose || true
fi

# 3. تثبيت LiteLLM
echo "الخطوة 2/13: تثبيت LiteLLM..."
pip3 install 'litellm[proxy]' || true

# 4. تثبيت Code Server
echo "الخطوة 3/13: تثبيت Code Server..."
curl -fsSL https://code-server.dev/install.sh | sh || true

# 5. تثبيت إضافات VS Code الرسمية
echo "الخطوة 4/13: تثبيت إضافات VS Code الرسمية..."
code-server --install-extension anthropic.claude-code || true
code-server --install-extension openai.chatgpt || true

# 6. تثبيت Codex CLI
echo "الخطوة 5/13: تثبيت Codex CLI..."
npm install -g @openai/codex || true

# 7. تثبيت Claude Code CLI
echo "الخطوة 6/13: تثبيت Claude Code CLI..."
npm install -g @anthropic/claude-code || true

# 8. إنشاء المجلدات والنقل
echo "الخطوة 7/13: إعداد المجلدات وملفات النشر..."
sudo mkdir -p /opt/nim-agent-proxy/config/nvidiaAPI
sudo mkdir -p /etc/systemd/system
sudo cp "$REPO_ROOT/nim-agent-proxy/config/nvidiaAPI/litellm_config.yaml" /opt/nim-agent-proxy/config/nvidiaAPI/ || true
sudo cp "$REPO_ROOT/nim-agent-proxy/.env" /opt/nim-agent-proxy/.env || true
sudo cp "$REPO_ROOT/deploy/scripts/codex-websocket-proxy.py" /opt/nim-agent-proxy/codex-websocket-proxy.py || true

# 9. إعداد وحدات systemd
echo "الخطوة 8/13: إعداد وحدات systemd..."
sudo cp "$REPO_ROOT/deploy/nim-agent-proxy/litellm-proxy.service" /etc/systemd/system/ || true
sudo cp "$REPO_ROOT/deploy/code-server/code-server@.service" /etc/systemd/system/ || true

# تعديل وحدة systemd لمطابقة المستخدم الحالي
CURRENT_USER=$(whoami)
sudo sed -i "s/%i/${CURRENT_USER}/g" /etc/systemd/system/code-server@.service || true

# 10. إضافة وسيط WebSocket لـ Codex كخدمة systemd
echo "الخطوة 9/13: إضافة وسيط WebSocket لـ Codex..."
cat > /etc/systemd/system/codex-websocket-proxy.service << UNITEOF
[Unit]
Description=Codex WebSocket Proxy for LiteLLM
After=litellm-proxy.service
Wants=litellm-proxy.service

[Service]
Type=exec
User=${CURRENT_USER}
WorkingDirectory=/opt/nim-agent-proxy
EnvironmentFile=/opt/nim-agent-proxy/.env
ExecStart=/usr/bin/python3 /opt/nim-agent-proxy/codex-websocket-proxy.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNITEOF

# 11. إعادة تحميل systemd وتشغيل الخدمات
echo "الخطوة 10/13: تشغيل الخدمات عبر systemd..."
sudo systemctl daemon-reload
sudo systemctl enable litellm-proxy.service || true
sudo systemctl start litellm-proxy.service || true
sudo systemctl enable codex-websocket-proxy.service || true
sudo systemctl start codex-websocket-proxy.service || true
sudo systemctl enable "code-server@${CURRENT_USER}.service" || true
sudo systemctl start "code-server@${CURRENT_USER}.service" || true

# 12. إعداد HTTPS (اختياري، يحتاج نطاق DNS حقيقي)
echo "الخطوة 11/13: إعداد HTTPS (تخطي إذا لم يتوفر نطاق)..."
if [[ -n "${DOMAIN_NAME:-}" && -n "${LETS_ENCRYPT_EMAIL:-}" ]]; then
  sudo certbot certonly --standalone -d "${DOMAIN_NAME}" --email "${LETS_ENCRYPT_EMAIL}" --agree-tos --non-interactive || true
else
  echo "تخطي Certbot: لا يوجد نطاق DNS أو بريد إلكتروني."
fi

# 13. فحص صحة التشغيل
echo "الخطوة 12/13: فحص صحة الخدمات..."
sleep 5
bash "$REPO_ROOT/deploy/scripts/healthcheck.sh" || true

echo ""
echo "=== اكتمال النشر ==="
echo "Code Server: http://${CODESERVER_HOST}:${CODESERVER_PORT}"
echo "LiteLLM Proxy: http://${LITELLM_HOST}:${LITELLM_PORT}"
echo "Codex WebSocket Proxy: http://${CODESERVER_HOST}:9000"
echo ""
echo "ملاحظة: للحصول على HTTPS حقيقي، شغّل deploy/scripts/cert-setup.sh بعد تكوين النطاق."
