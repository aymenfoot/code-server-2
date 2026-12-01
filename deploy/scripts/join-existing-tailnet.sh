#!/usr/bin/env bash
# join-existing-tailnet.sh - انضمام خادم جديد إلى Tailnet مشروع Code Server Multi-Agent
# يُنفّذ على أي خادم جديد (Server 2, Server 3, ...، أي مزود، أي نظام)
# يربط الخادم مباشرة بنفس Tailnet التي ينتمي إليها Server 1، دون إنشاء شبكة جديدة.
set -euo pipefail

# ===== الإعدادات المطلوبة (تُمرّر كمتغيرات بيئة أو تُعدّل هنا) =====
# مفتاح المصادقة لـ Tailscale (يُنشأ من https://login.tailscale.com/admin/authkeys)
# لا تُرفَع هذه القيمة إلى GitHub أو أي سجل عام.
TAILSCALE_AUTH_KEY="${TAILSCALE_AUTH_KEY:-}"
# اسم المضيف لهذا الخادم داخل الشبكة (مثال: code-server-2)
TAILSCALE_HOSTNAME="${TAILSCALE_HOSTNAME:-code-server-new}"
# whether to advertise routes (subnet router) للسماح بالوصول إلى الخدمات الداخلية
ADVERTISE_ROUTES="${ADVERTISE_ROUTES:-100.64.0.0/10}"
# whether to accept routes من بقية الخوادم
ACCEPT_ROUTES="${ACCEPT_ROUTES:---accept-routes}"

echo "=============================================="
echo "انضمام الخادم إلى Tailnet مشروع Code Server"
echo "التاريخ: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "=============================================="

# 1. التحقق من وجود مفتاح المصادقة
if [[ -z "$TAILSCALE_AUTH_KEY" ]]; then
  echo "ERROR: يجب تعيين متغير TAILSCALE_AUTH_KEY قبل التشغيل."
  echo "مثال: TAILSCALE_AUTH_KEY=tskey-auth-... TAILSCALE_HOSTNAME=code-server-2 bash $0"
  echo "أنشئ المفتاح من: https://login.tailscale.com/admin/authkeys"
  exit 1
fi

# 2. اكتشاف نظام التشغيل ومدير الحزم
OS_ID="$(grep -oP '^ID=\K.*' /etc/os-release 2>/dev/null | tr -d '"' || echo 'unknown')"
PKG_MGR=""
if command -v dnf >/dev/null 2>&1; then PKG_MGR="dnf"
elif command -v yum >/dev/null 2>&1; then PKG_MGR="yum"
elif command -v apt-get >/dev/null 2>&1; then PKG_MGR="apt-get"
else
  echo "ERROR: لا يوجد مدير حزم مدعوم (dnf/yum/apt-get)"
  exit 1
fi
echo "النظام المكتشف: $OS_ID | مدير الحزم: $PKG_MGR"

# 3. تثبيت Tailscale إذا لم يكن مثبتاً
if ! command -v tailscale >/dev/null 2>&1; then
  echo "تثبيت Tailscale..."
  case "$PKG_MGR" in
    dnf|yum)
      # AlmaLinux / Rocky Linux - تailscale غير متوفر في مستودعات النظام الافتراضية
      curl -fsSL https://tailscale.com/install.sh | sh
      ;;
    apt-get)
      # Ubuntu / Debian
      curl -fsSL https://tailscale.com/install.sh | sh
      ;;
  esac
else
  echo "Tailscale مثبت بالفعل: $(tailscale version 2>/dev/null | head -1)"
fi

# 4. تشغيل خدمة tailscaled
if ! sudo systemctl is-active --quiet tailscaled 2>/dev/null; then
  echo "تشغيل خدمة tailscaled..."
  sudo systemctl enable --now tailscaled
else
  echo "خدمة tailscaled تعمل بالفعل."
fi

# 5. الانضمام إلى Tailnet الموجودة (ليس إنشاء شبكة جديدة)
echo "انضمام الخادم '$TAILSCALE_HOSTNAME' إلى Tailnet المشروع..."
sudo tailscale up \
  --authkey="${TAILSCALE_AUTH_KEY}" \
  --hostname="${TAILSCALE_HOSTNAME}" \
  ${ACCEPT_ROUTES} \
  --advertise-routes="${ADVERTISE_ROUTES}" \
  2>&1 || {
    echo "ERROR: فشل الانضمام إلى Tailnet. تأكد من صحة TAILSCALE_AUTH_KEY."
    exit 1
  }

# 6. التحقق من الاتصال
echo ""
echo "=== التحقق من الانضمام ==="
sudo tailscale status
echo ""
echo "عنوان Tailscale الداخلي لهذا الخادم:"
sudo tailscale ip -4 2>/dev/null || true

# 7. التحقق من التواصل مع Server 1 (إذا كان معروفاً)
echo ""
echo "=== ملخص الانضمام ==="
echo "حالة الخادم: $(sudo tailscale status --json 2>/dev/null | grep -o '"online":[^,]*' 2>/dev/null || echo 'غير متاح')"
echo "اسم المضيف: $TAILSCALE_HOSTNAME"
echo "يمكن الآن لهذا الخادم التواصل مع Server 1 وبقية الخوادم عبر عناوين Tailscale الداخلية."
echo ""
echo "للوصول إلى LiteLLM على Server 1 عبر Tailscale:"
echo "  http://<تـailescale-IP-ของ-Server-1>:4000"
echo ""
echo "انتهى الانضمام بنجاح."
