#!/usr/bin/env bash
# nginx-setup.sh - إعداد Nginx كبروكسي عكسي لـ Code Server مع HTTPS
# يُنفّذ على الخادم الأول بعد تثبيت الشهادة
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${REPO_ROOT}/.env"

if [[ -f "$ENV_FILE" ]]; then
  set -a
  . "$ENV_FILE"
  set +a
fi

DOMAIN="${DOMAIN_NAME:-}"
HTTPS_PORT="${HTTPS_PORT:-8443}"
CODESERVER_PORT="${CODESERVER_PORT:-8080}"
LITELLM_PORT="${LITELLM_PORT:-4000}"
CODEX_PROXY_PORT="${CODEX_PROXY_PORT:-9000}"

NGINX_CONF="/etc/nginx/conf.d/code-server.conf"

echo "=== إعداد Nginx كبروكسي عكسي لـ Code Server ==="

# إنشاء إعدادات Nginx
sudo tee "$NGINX_CONF" > /dev/null << NGINXEOF
# خادم Code Server - internes فقط عبر Tailscale أو HTTPS
server {
    listen 127.0.0.1:${CODESERVER_PORT};
    server_name _;
    
    location / {
        proxy_pass http://127.0.0.1:${CODESERVER_PORT};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
    }
}

# بروكسي عكسي لـ LiteLLM (داخلي فقط، غير معرض للعامة)
server {
    listen 127.0.0.1:${LITELLM_PORT};
    server_name _;
    
    location / {
        proxy_pass http://127.0.0.1:${LITELLM_PORT};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
    }
}

# وسيط WebSocket لـ Codex (داخلي فقط)
server {
    listen 127.0.0.1:${CODEX_PROXY_PORT};
    server_name _;
    
    location /v1/responses {
        proxy_pass http://127.0.0.1:${CODEX_PROXY_PORT};
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_http_version 1.1;
    }
}
NGINXEOF

# اختبار إعدادات Nginx
sudo nginx -t 2>/dev/null && echo "إعدادات Nginx صالحة" || echo "تحذير: إعدادات Nginx تحتاج مراجعة"

# إعادة تشغيل Nginx
sudo systemctl enable --now nginx 2>/dev/null || true

echo ""
echo "=== اكتمال إعداد Nginx ==="
echo "ملف الإعدادات: $NGINX_CONF"
echo "جميع الخدمات داخلية فقط على 127.0.0.1"
echo "للوصول عبر HTTPS، شغّل deploy/scripts/cert-setup.sh وحدّث هذا الملف"
