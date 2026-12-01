#!/usr/bin/env bash
# server-join-tailscale.sh - انضمام خادم جديد إلى شبكة Tailscale نفسها
# يُنفّذ على أي خادم جديد (Server 2, Server 3, ...) ينضم إلى الشبكة الخاصة
set -euo pipefail

TAILSCALE_AUTH_KEY="${TAILSCALE_AUTH_KEY:-}"

if [[ -z "$TAILSCALE_AUTH_KEY" ]]; then
  echo "ERROR: يجب تعيين متغير TAILSCALE_AUTH_KEY قبل التشغيل"
  echo "مثال: TAILSCALE_AUTH_KEY=tskey-auth-... bash $0"
  exit 1
fi

echo "=== انضمام الخادم إلى شبكة Tailscale الخاصة ==="

# التحقق من تثبيت Tailscale
if ! command -v tailscale >/dev/null 2>&1; then
  echo "تثبيت Tailscale..."
  curl -fsSL https://tailscale.com/install.sh | sh
fi

# تشغيل tailscaled
if ! sudo systemctl is-active --quiet tailscaled 2>/dev/null; then
  sudo systemctl enable --now tailscaled
fi

# الانضمام إلى الشبكة باستخدام Auth Key
echo "انضمام إلى شبكة Tailscale..."
sudo tailscale up --authkey="${TAILSCALE_AUTH_KEY}" --accept-routes

# عرض معلومات الخادم المنضم
echo ""
echo "=== معلومات الخادم المنضم ==="
sudo tailscale status
echo ""
echo "عنوان Tailscale الداخلي:"
sudo tailscale ip -4

echo ""
echo "تم انضمام الخادم إلى شبكة Tailscale بنجاح."
echo "يمكنه الآن الوصول إلى الخدمات الداخلية على Server 1 عبر عنوان Tailscale الداخلي."
