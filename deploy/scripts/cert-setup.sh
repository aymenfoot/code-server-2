#!/usr/bin/env bash
# cert-setup.sh - إعداد شهادات TLS عبر Let's Encrypt للنشر على الخادم الحقيقي
# يحتاج نطاق DNS حقيقي يشير إلى عنوان IP الخادم
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${REPO_ROOT}/.env"

if [[ -f "$ENV_FILE" ]]; then
  set -a
  . "$ENV_FILE"
  set +a
fi

DOMAIN="${DOMAIN_NAME:-}"
EMAIL="${LETS_ENCRYPT_EMAIL:-}"
HTTPS_PORT="${HTTPS_PORT:-8443}"

if [[ -z "$DOMAIN" || -z "$EMAIL" ]]; then
  echo "خطأ: يجب تعيين DOMAIN_NAME و LETS_ENCRYPT_EMAIL في ملف .env"
  echo "انسخ deploy/env/env.example إلى .env واملأ القيم."
  exit 1
fi

echo "=== إعداد شهادة TLS للنطاق: $DOMAIN ==="

# 1. تثبيت certbot إذا لم يكن مثبتاً
if ! command -v certbot >/dev/null 2>&1; then
  echo "تثبيت certbot..."
  if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update -y && sudo apt-get install -y certbot
  elif command -v yum >/dev/null 2>&1; then
    sudo yum install -y certbot
  else
    echo "لا يمكن تثبيت certbot تلقائياً. شغّل hand-install."
    exit 1
  fi
fi

# 2. إصدار الشهادة عبر وضع standalone (يحتاج المنفذ 80 مفتوحاً)
echo "إصدار شهادة من Let's Encrypt..."
sudo certbot certonly --standalone \
  -d "$DOMAIN" \
  --email "$EMAIL" \
  --agree-tos \
  --non-interactive \
  --cert-name codeserver

# 3. نسخ الشهادات إلى مجلد النشر
sudo mkdir -p /etc/code-server/tls
sudo cp /etc/letsencrypt/live/codeserver/fullchain.pem /etc/code-server/tls/cert.pem
sudo cp /etc/letsencrypt/live/codeserver/privkey.pem /etc/code-server/tls/key.pem
sudo chmod 600 /etc/code-server/tls/key.pem

# 4. إعداد التجدّد التلقائي
echo "إعداد التجدّد التلقائي للشهادة..."
echo "0 0,12 * * * root certbot renew --quiet --post-hook 'systemctl reload code-server' | tee -a /var/log/certbot-renew.log" | sudo tee /etc/cron.d/certbot-renew >/dev/null

# 5. إشعار
echo ""
echo "=== اكتمال إعداد الشهادة ==="
echo "المسار: /etc/code-server/tls/cert.pem و /etc/code-server/tls/key.pem"
echo "نظام النشر: راجع ملف Nginx لتكوين HTTPS على المنفذ ${HTTPS_PORT}"
echo ""
echo "ملاحظة: إذا كان المنفذ 443 مستخدماً لـ SSH، حدّث إعدادات Nginx للاستماع على ${HTTPS_PORT}."
