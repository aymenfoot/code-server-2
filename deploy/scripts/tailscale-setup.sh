#!/usr/bin/env bash
# tailscale-setup.sh - إعداد Tailscale للشبكة الخاصة بين خوادم Code Server
# يُنفّذ على كل خادم ينضم إلى شبكة Tailscale نفسها
set -euo pipefail

echo "=== إعداد Tailscale للشبكة الخاصة بين الخوادم ==="

# التحقق من تثبيت Tailscale
if ! command -v tailscale >/dev/null 2>&1; then
  echo "تثبيت Tailscale..."
  curl -fsSL https://tailscale.com/install.sh | sh
fi

# التحقق من تشغيل tailscaled
if ! sudo systemctl is-active --quiet tailscaled 2>/dev/null; then
  echo "تشغيل خدمة tailscaled..."
  sudo systemctl enable --now tailscaled
fi

# فحص حالة الاتصال الحالية
echo ""
echo "=== حالة Tailscale الحالية ==="
sudo tailscale status 2>/dev/null || echo "Tailscale غير متصل بعد"

# إذا كان هناك مفتاح مصادقة (Auth Key) مقدم كمتغير بيئي، استخدمه للانضمام تلقائياً
if [[ -n "${TAILSCALE_AUTH_KEY:-}" ]]; then
  echo ""
  echo "انضمام إلى شبكة Tailscale باستخدام Auth Key..."
  sudo tailscale up --authkey="${TAILSCALE_AUTH_KEY}" --accept-routes 2>/dev/null || true
else
  echo ""
  echo "للانضمام إلى شبكة Tailscale، نفذ الأمر التالي على هذا الخادم:"
  echo "  sudo tailscale up"
  echo ""
  echo "ثم قم بمصادقة الخادم عبر واجهة ويب Tailscale أو باستخدام Auth Key."
fi

# تمكين subnet router للسماح للخوادم الأخرى بالوصول إلى الخدمات عبر Tailscale
echo ""
echo "تكوين Tailscale ك subnet router (للوصول إلى الخدمات الداخلية)..."
sudo tailscale up --accept-routes --advertise-routes=100.64.0.0/10 2>/dev/null || true

# عرض الحالة النهائية
echo ""
echo "=== حالة Tailscale النهائية ==="
sudo tailscale status 2>/dev/null || true
echo ""
echo "عنوان Tailscale الداخلي لهذا الخادم:"
sudo tailscale ip -4 2>/dev/null || true

echo ""
echo "=== نصائح لشبكة خاصة بين الخوادم ==="
echo "1. أضف جميع الخوادم إلى نفس Tailnet (شبكة Tailscale واحدة)"
echo "2. استخدم عناوين Tailscale الداخلية (100.x.y.z) للتواصل بين الخوادم"
echo "3. يمكن للخوادم الأخرى الوصول إلى LiteLLM على Server 1 عبر عنوان Tailscale الخاص به"
echo "4. لأمان إضافي، قم بتقييد الوصول إلى المنافذ الداخلية عبر Tailscale ACL"
