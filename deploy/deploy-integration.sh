#!/usr/bin/env bash
# deploy-integration.sh - سكريبت النشر المتكامل لبيئة Code Server Multi-Server Connectivity
# يدعم: AlmaLinux 8/9، Rocky Linux 8/9 (أرا كلoud)، Ubuntu/Debian (ثانوي)
# يُنفّذ على الخادم المستهدف بعد نسخ المستودع وتعبئة .env
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${REPO_ROOT}/.env"

echo "=== بدء نشر بيئة Code Server Multi-Server Connectivity ==="
echo "المستخدم: $(whoami)"
echo "النظام: $(cat /etc/os-release | grep PRETTY_NAME | cut -d= -f2 | tr -d '"')"
echo "المزود: AraCloud / ServerMania (منطقة: Buffalo NY)"
echo "التاريخ: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

# 1. التحقق من وجود ملف .env
if [[ ! -f "$ENV_FILE" ]]; then
  echo "ERROR: ملف .env غير موجود. انسخ deploy/env/env.example إلى .env واملأ القيم الحقيقية."
  exit 1
fi

# تحميل متغيرات البيئة
set -a
. "$ENV_FILE"
set +a

# التحقق من المتغيرات الأساسية
REQUIRED_VARS=(NVIDIA_API_KEY LITELLM_MASTER_KEY CODESERVER_PASSWORD)
MISSING=0
for var in "${REQUIRED_VARS[@]}"; do
  if [[ -z "${!var:-}" ]]; then
    echo "ERROR: متغير البيئة $var غير مضبوط في ملف .env"
    MISSING=1
  fi
done
if [[ "$MISSING" -eq 1 ]]; then
  echo "يرجى تعبئة جميع المتغيرات المطلوبة في ملف .env ثم إعادة التشغيل."
  exit 1
fi

# تحديد مدير الحزم والنظام
DETECTED_PKG=""
if command -v dnf >/dev/null 2>&1; then
  DETECTED_PKG="dnf"
elif command -v yum >/dev/null 2>&1; then
  DETECTED_PKG="yum"
elif command -v apt-get >/dev/null 2>&1; then
  DETECTED_PKG="apt-get"
else
  echo "ERROR: لا يوجد مدير حزم مدعوم (dnf/yum/apt-get)"
  exit 1
fi

echo "مدير الحزم المكتشف: $DETECTED_PKG"

# دالة التثبيت باستخدام مدير الحزم
install_packages() {
  local pkgs="$*"
  echo "تثبيت الحزم: $pkgs"
  case "$DETECTED_PKG" in
    dnf)
      sudo dnf install -y $pkgs || true
      ;;
    yum)
      sudo yum install -y $pkgs || true
      ;;
    apt-get)
      sudo apt-get update -y && sudo apt-get install -y $pkgs || true
      ;;
  esac
}

# 2. تثبيت المتطلبات الأساسية
echo ""
echo "الخطوة 1/15: تثبيت المتطلبات الأساسية..."
case "$DETECTED_PKG" in
  dnf|yum)
    sudo dnf makecache --refresh 2>/dev/null || true
    install_packages curl wget git python3 python3-pip nginx firewalld
    # تفعيل مستودع CRB/PowerTools لـ Rocky Linux و AlmaLinux
    if command -v dnf >/dev/null 2>&1; then
      # Rocky Linux 9 / AlmaLinux 9: CRB
      sudo dnf config-manager --set-enabled crb 2>/dev/null || \
      # Rocky Linux 8 / AlmaLinux 8: PowerTools
      sudo dnf config-manager --set-enabled powertools 2>/dev/null || \
      # قديمة: CodeReady Builder
      sudo dnf config-manager --set-enabled CodeReady\ Builder 2>/dev/null || true
    fi
    ;;
  apt-get)
    sudo apt-get update -y && sudo apt-get install -y \
      curl wget git python3 python3-pip nginx certbot docker.io docker-compose \
      || true
    ;;
esac

# 2.5. إعداد ملف Swap للتعامل مع limited RAM
echo ""
echo "الخطوة 2.5/15: إعداد ملف Swap للتعامل مع limited RAM..."
SWAP_SIZE="${SWAP_SIZE:-2G}"
if [[ ! -f /swapfile ]]; then
  sudo fallocate -l "${SWAP_SIZE}" /swapfile 2>/dev/null || \
  sudo dd if=/dev/zero of=/swapfile bs=1M count=$(echo "${SWAP_SIZE}" | sed 's/G//')000 2>/dev/null || true
  if [[ -f /swapfile ]]; then
    sudo chmod 600 /swapfile
    sudo mkswap /swapfile 2>/dev/null || true
    sudo swapon /swapfile 2>/dev/null || true
    echo "/swapfile none swap sw 0 0" | sudo tee -a /etc/fstab 2>/dev/null || true
    echo "تم إعداد ملف Swap بحجم ${SWAP_SIZE}."
  else
    echo "تحذير: فشل إنشاء ملف Swap. قد يؤثر ذلك على الأداء مع limited RAM."
  fi
else
  echo "ملف Swap موجود بالفعل."
fi

# 3. إعداد جدار الحماية لـ AraCloud
echo ""
echo "الخطوة 3/15: إعداد جدار الحماية (firewalld)..."
case "$DETECTED_PKG" in
  dnf|yum)
    sudo systemctl enable --now firewalld 2>/dev/null || true
    # السماح بـ SSH فقط (يدخل عبر AraCloud)
    sudo firewall-cmd --permanent --add-service=ssh 2>/dev/null || true
    # منع جميع المنافذ الأخرى من الإنترنت العام (تُعالج عبر Tailscale داخلياً)
    sudo firewall-cmd --permanent --remove-service=cockpit 2>/dev/null || true
    sudo firewall-cmd --permanent --remove-service=dhcpv6-client 2>/dev/null || true
    sudo firewall-cmd --reload 2>/dev/null || true
    echo "تم إعداد جدار الحماية: SSH مفتوح، المنافذ الداخلية محظورة من الإنترنت العام."
    ;;
  apt-get)
    sudo ufw allow ssh 2>/dev/null || true
    sudo ufw enable 2>/dev/null || true
    ;;
esac

# 4. تثبيت Docker وDocker Compose على AlmaLinux 8 / Rocky Linux 8
echo ""
echo "الخطوة 4/15: تثبيت Docker وDocker Compose..."
if ! command -v docker >/dev/null 2>&1; then
  case "$DETECTED_PKG" in
    dnf|yum)
      # إضافة مستودع Docker الرسمي لـ AlmaLinux 8
      sudo dnf install -y dnf-plugins-core 2>/dev/null || true
      sudo dnf config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo 2>/dev/null || true
      sudo dnf install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin 2>/dev/null || {
        echo "محاولة التثبيت من مستودع النظام..."
        install_packages docker docker-compose || true
      }
      sudo systemctl enable --now docker 2>/dev/null || true
      sudo usermod -aG docker "$(whoami)" 2>/dev/null || true
      ;;
    apt-get)
      install_packages docker.io docker-compose || true
      sudo usermod -aG docker "$(whoami)" 2>/dev/null || true
      ;;
  esac
else
  echo "Docker مثبت بالفعل: $(docker --version 2>/dev/null || echo 'غير معروف')"
fi

# التحقق من Docker Compose
if ! docker compose version >/dev/null 2>&1; then
  echo "تحذير: Docker Compose غير متوفر كإضافة. محاولة التثبيت المنفصل..."
  case "$DETECTED_PKG" in
    dnf|yum)
      install_packages docker-compose || true
      ;;
    apt-get)
      install_packages docker-compose || true
      ;;
  esac
fi

# 4. تثبيت Node.js (لمفاتيح Codex و Claude Code CLI)
echo ""
echo "الخطوة 3/15: تثبيت Node.js و npm..."
if ! command -v node >/dev/null 2>&1; then
  case "$DETECTED_PKG" in
    dnf|yum)
      sudo dnf module enable nodejs:18 2>/dev/null || sudo dnf module enable nodejs:20 2>/dev/null || sudo dnf module enable nodejs:16 2>/dev/null || true
      install_packages nodejs npm || true
      ;;
    apt-get)
      curl -fsSL https://deb.nodesource.com/setup_18.x | sudo -E bash - 2>/dev/null || true
      sudo apt-get install -y nodejs 2>/dev/null || true
      ;;
  esac
else
  echo "Node.js مثبت بالفعل: $(node --version 2>/dev/null || echo 'غير معروف')"
fi

# 5. تثبيت LiteLLM
echo ""
echo "الخطوة 4/15: تثبيت LiteLLM Proxy..."
pip3 install 'litellm[proxy]' 2>/dev/null || pip3 install litellm 2>/dev/null || true

# 6. تثبيت Code Server
echo ""
echo "الخطوة 5/15: تثبيت Code Server..."
if ! command -v code-server >/dev/null 2>&1; then
  case "$DETECTED_PKG" in
    dnf|yum)
      # على AlmaLinux 8، استخدامバイнарى مباشر من GitHub releases
      CODESERVER_VERSION="4.146.0"
      CODESERVER_ARCH="amd64"
      curl -fsSL "https://github.com/coder/code-server/releases/download/v${CODESERVER_VERSION}/code-server-${CODESERVER_VERSION}-linux-${CODESERVER_ARCH}.tar.gz" \
        -o /tmp/code-server.tar.gz 2>/dev/null || true
      if [[ -f /tmp/code-server.tar.gz ]]; then
        sudo tar -xzf /tmp/code-server.tar.gz -C /usr/local/bin --strip-components=1 2>/dev/null || true
        sudo ln -sf /usr/local/bin/code-server-${CODESERVER_VERSION}-linux-${CODESERVER_ARCH}/code-server /usr/local/bin/code-server 2>/dev/null || true
        rm -f /tmp/code-server.tar.gz
      fi
      ;;
    apt-get)
      curl -fsSL https://code-server.dev/install.sh | sh 2>/dev/null || true
      ;;
  esac
else
  echo "Code Server مثبت بالفعل: $(code-server --version 2>/dev/null || echo 'غير معروف')"
fi

# 7. تثبيت إضافية VS Code الرسمية
echo ""
echo "الخطوة 6/15: تثبيت إضافات VS Code الرسمية..."
if command -v code-server >/dev/null 2>&1; then
  code-server --install-extension anthropic.claude-code 2>/dev/null || true
  code-server --install-extension openai.chatgpt 2>/dev/null || true
else
  echo "تحذير: code-server غير مثبت، تخطي تثبيت الإضافات (سيتم بعد اكتمال التثبيت)"
fi

# 8. تثبيت Codex CLI
echo ""
echo "الخطوة 7/15: تثبيت Codex CLI (OpenAI)..."
if ! command -v codex >/dev/null 2>&1; then
  npm install -g @openai/codex 2>/dev/null || true
else
  echo "Codex CLI مثبت بالفعل: $(codex --version 2>/dev/null || echo 'غير معروف')"
fi

# 9. تثبيت Claude Code CLI
echo ""
echo "الخطوة 8/15: تثبيت Claude Code CLI (Anthropic)..."
if ! command -v claude >/dev/null 2>&1; then
  npm install -g @anthropic/claude-code 2>/dev/null || true
else
  echo "Claude Code CLI مثبت بالفعل: $(claude --version 2>/dev/null || echo 'غير معروف')"
fi

# 10. تثبيت Tailscale للشبكة الخاصة بين الخوادم
echo ""
echo "الخطوة 9/15: تثبيت Tailscale للشبكة الخاصة..."
if ! command -v tailscale >/dev/null 2>&1; then
  case "$DETECTED_PKG" in
    dnf|yum)
      sudo dnf install -y tailscale 2>/dev/null || {
        curl -fsSL https://tailscale.com/install.sh | sh 2>/dev/null || true
      }
      ;;
    apt-get)
      curl -fsSL https://tailscale.com/install.sh | sh 2>/dev/null || true
      ;;
  esac
else
  echo "Tailscale مثبت بالفعل: $(tailscale version 2>/dev/null || echo 'غير معروف')"
fi

# 11. إنشاء المجلدات ونقل ملفات النشر
echo ""
echo "الخطوة 10/15: إعداد المجلدات وملفات النشر..."
sudo mkdir -p /opt/nim-agent-proxy/config/nvidiaAPI
sudo mkdir -p /etc/systemd/system
sudo mkdir -p /etc/code-server/tls
sudo cp "$REPO_ROOT/nim-agent-proxy/config/nvidiaAPI/litellm_config.yaml" /opt/nim-agent-proxy/config/nvidiaAPI/ || true
sudo cp "$REPO_ROOT/deploy/scripts/codex-websocket-proxy.py" /opt/nim-agent-proxy/codex-websocket-proxy.py || true
sudo chmod +x /opt/nim-agent-proxy/codex-websocket-proxy.py

# نسخ ملف .env بشكل آمن (بم Schutz 600، غير متعقب في Git)
if [[ -f "$ENV_FILE" ]]; then
  sudo cp "$ENV_FILE" /opt/nim-agent-proxy/.env
  sudo chmod 600 /opt/nim-agent-proxy/.env
fi

# 12. إعداد وحدات systemd
echo ""
echo "الخطوة 11/15: إعداد وحدات systemd..."
sudo cp "$REPO_ROOT/deploy/nim-agent-proxy/litellm-proxy.service" /etc/systemd/system/ || true
sudo cp "$REPO_ROOT/deploy/codex-websocket-proxy.service" /etc/systemd/system/ || true
sudo cp "$REPO_ROOT/deploy/code-server/code-server@.service" /etc/systemd/system/ || true

# تعديل وحدة systemd لمطابقة المستخدم الحالي
CURRENT_USER=$(whoami)
sudo sed -i "s/%i/${CURRENT_USER}/g" /etc/systemd/system/code-server@.service || true

# 13. إضافة وسيط WebSocket لـ Codex كخدمة systemd
echo ""
echo "الخطوة 12/15: إضافة وسيط WebSocket لـ Codex كخدمة systemd..."
cat > /etc/systemd/system/codex-websocket-proxy.service << UNITEOF
[Unit]
Description=Codex WebSocket Proxy for LiteLLM (bridges Responses WebSocket to HTTP)
After=litellm-proxy.service network-online.target
Wants=litellm-proxy.service network-online.target

[Service]
Type=exec
User=${CURRENT_USER}
Group=${CURRENT_USER}
WorkingDirectory=/opt/nim-agent-proxy
EnvironmentFile=/opt/nim-agent-proxy/.env
ExecStart=/usr/bin/python3 /opt/nim-agent-proxy/codex-websocket-proxy.py
Restart=always
RestartSec=5
Environment=PYTHONUNBUFFERED=1
NoNewPrivileges=true
ProtectSystem=full
ReadWritePaths=/opt/nim-agent-proxy

[Install]
WantedBy=multi-user.target
UNITEOF

# 14. إعداد Tailscale والانضمام إلى الشبكة الخاصة بين الخوادم
echo ""
echo "الخطوة 13/15: إعداد Tailscale للشبكة الخاصة بين الخوادم..."
if command -v tailscale >/dev/null 2>&1; then
  sudo systemctl enable --now tailscaled 2>/dev/null || true
  if [[ -n "${TAILSCALE_AUTH_KEY:-}" ]]; then
    echo "انضمام إلى Tailnet المشروع باستخدام Auth Key..."
    sudo tailscale up \
      --authkey="${TAILSCALE_AUTH_KEY}" \
      --hostname="${TAILSCALE_HOSTNAME:-code-server}" \
      --accept-routes \
      2>/dev/null || true
    echo "تم الانضمام إلى Tailnet المشروع. تحقق باستخدام: sudo tailscale status"
  else
    echo "تحذير: TAILSCALE_AUTH_KEY غير مضبوط في ملف .env."
    echo "للانضمام لاحقًا، نفذ على هذا الخادم:"
    echo "  sudo tailscale up --authkey=tskey-auth-... --hostname=code-server --accept-routes"
  fi
else
  echo "تحذير: Tailscale غير مثبت. يمكن تثبيته لاحقاً يدوياً."
fi

# 15. إعادة تحميل systemd وتشغيل الخدمات
echo ""
echo "الخطوة 14/15: إعادة تحميل systemd وتشغيل الخدمات..."
sudo systemctl daemon-reload
sudo systemctl enable litellm-proxy.service 2>/dev/null || true
sudo systemctl start litellm-proxy.service 2>/dev/null || true
sudo systemctl enable codex-websocket-proxy.service 2>/dev/null || true
sudo systemctl start codex-websocket-proxy.service 2>/dev/null || true
sudo systemctl enable "code-server@${CURRENT_USER}.service" 2>/dev/null || true
sudo systemctl start "code-server@${CURRENT_USER}.service" 2>/dev/null || true

# تحسين إعدادات Code Server لبيئة limited RAM (2GB)
echo ""
echo "الخطوة 15.5/15: تحسين إعدادات Code Server لـ limited RAM..."
sudo mkdir -p "/etc/systemd/system/code-server@${CURRENT_USER}.service.d"
sudo tee "/etc/systemd/system/code-server@${CURRENT_USER}.service.d/override.conf" > /dev/null << SYSTEOF
[Service]
Environment=NODE_OPTIONS="--max-old-space-size=512 --max-semi-space-size=16"
Environment=CODE_SERVER_DISABLE_TELEMETRY=1
SYSTEOF
sudo systemctl daemon-reload
sudo systemctl restart "code-server@${CURRENT_USER}.service" 2>/dev/null || true
echo "تم تطبيق تحسينات الذاكرة على Code Server."

# 16. إعداد HTTPS (اختياري، يحتاج نطاق DNS حقيقي)
echo ""
echo "الخطوة 15/15: إعداد HTTPS (اختياري، يحتاج نطاق DNS حقيقي)..."
if [[ -n "${DOMAIN_NAME:-}" && -n "${LETS_ENCRYPT_EMAIL:-}" ]]; then
  if command -v certbot >/dev/null 2>&1 || [[ "$DETECTED_PKG" == "dnf" || "$DETECTED_PKG" == "yum" ]]; then
    case "$DETECTED_PKG" in
      dnf|yum)
        sudo dnf install -y certbot 2>/dev/null || true
        ;;
    esac
    sudo certbot certonly --standalone -d "${DOMAIN_NAME}" --email "${LETS_ENCRYPT_EMAIL}" --agree-tos --non-interactive 2>/dev/null || true
    if [[ -f /etc/letsencrypt/live/${DOMAIN_NAME}/fullchain.pem ]]; then
      sudo cp /etc/letsencrypt/live/${DOMAIN_NAME}/fullchain.pem /etc/code-server/tls/cert.pem
      sudo cp /etc/letsencrypt/live/${DOMAIN_NAME}/privkey.pem /etc/code-server/tls/key.pem
      sudo chmod 600 /etc/code-server/tls/key.pem
    fi
  fi
else
  echo "تخطي Certbot: لا يوجد نطاق DNS أو بريد إلكتروني في ملف .env."
fi

# 17. فحص صحة التشغيل
echo ""
echo "الخطوة النهائية: فحص صحة الخدمات..."
sleep 5
bash "$REPO_ROOT/deploy/scripts/healthcheck.sh" || true

echo ""
echo "=== اكتمال النشر على الخادم ==="
echo "Code Server: http://${CODESERVER_HOST:-127.0.0.1}:${CODESERVER_PORT:-8080}"
echo "LiteLLM Proxy: http://${LITELLM_HOST:-127.0.0.1}:${LITELLM_PORT:-4000}"
echo "Codex WebSocket Proxy: http://${CODESERVER_HOST:-127.0.0.1}:9000"
echo "Tailscale: تحقق باستخدام 'tailscale status'"
echo ""
echo "ملاحظة هامة: للحصول على HTTPS حقيقي، شغّل deploy/scripts/cert-setup.sh بعد تكوين النطاق DNS."
echo "ملاحظة: للحصول على network خاصة بين الخوادم، شغّل 'sudo tailscale up' على كل خادم وأضفه إلى نفس tailnet."
