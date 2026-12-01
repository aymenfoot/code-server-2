# Code Server #2

بيئة Code Server متكاملة مع وكيلين برمجيين رسميين (Codex و Claude Code) عبر LiteLLm و NVIDIA Nemotron 3 Ultra 550B-A55B.

## لمحة عامة

هذا المستودع يحتوي على الإعداد والنشر لبيئة Code Server دائمة على خادم، تحتوي على:

- **Code Server** - محرر أكواد قائم على المتصفح (الإصدار 4.146.0)
- **OpenAI Codex CLI الرسمي** - `codex-cli 0.172.0`
- **إضافة Codex الرسمية في VS Code** - `openai.chatgpt`
- **Anthropic Claude Code CLI الرسمي** - `claude-code 2.1.333`
- **إضافة Claude Code الرسمية في VS Code** - `anthropic.claude-code`
- **LiteLLm Proxy** - محول واجهات API فقط (الإصدار 1.111.1)
- **NVIDIA Nemotron 3 Ultra 550B-A55B** - عبر NVIDIA API Catalog

## الهيكلية

```
المستخدم → Code Server (HTTPS 8443) → إضافات VS Code / ترمينية
                                             ↓
                                   Claude Code CLI ───────────┐
                                             ↓                 │
                                   LiteLLm Proxy (127.0.0.1:4000) │
                                             ↓                 │
                                   NVIDIA API Catalog → Nemotron  │
                                             ↑                 │
                                   Codex CLI ───────────────────┘
                                             ↓
                                   وسيط WebSocket (127.0.0.1:9000)
```

**تدفق Codex:** Codex CLI → وسيط WebSocket على المنفذ 9000 → LiteLLm Proxy على المنفذ 4000 → NVIDIA Nemotron

**تدفق Claude Code:** Claude Code CLI → LiteLLm Proxy مباشرة على المنفذ 4000 → NVIDIA Nemotron

**ملاحظات أساسية:**
- Codex و Claude Code يعملان بشكل مستقل، لكل منهما إعدادات اتصال منفصلة
- LiteLLm هو محول API فقط، ليس وكيلاً برمجياً
- لا يوجد وكيل برمجي ثالث
- المفاتيح السرية غير موجودة في Git

## مشكلة Codex وإ Lösungها

Codex CLI v0.172.0 يستخدم OpenAI Responses API الذي يتطلب WebSocket على `/v1/responses`. LiteLLm لا يدعم ترقية WebSocket على هذه النقطة، مما يعيد 403 Forbidden.

**الحل:** وسيط WebSocket (`deploy/scripts/codex-websocket-proxy.py`) يُ ascolت على `ws://127.0.0.1:9000/v1/responses` ويحول الرسائل إلى طلبات HTTP POST على `http://127.0.0.1:4000/v1/responses` عند LiteLLm.

إعدادات Codex (`~/.codex/config.toml`):
```toml
model = "gpt-4o"
openai_base_url = "http://127.0.0.1:9000/v1"

[shell_environment_policy]
inherit = "all"
set = { OPENAI_API_KEY = "anything" }
```

## ملفات النشر

| الملف | الغرض |
|------|------|
| `deploy/deploy-integration.sh` | سكريبت النشر الكامل |
| `deploy/nim-agent-proxy/litellm-proxy.service` | وحدة systemd لـ LiteLLm |
| `deploy/codex-websocket-proxy.service` | وحدة systemd لوسيط WebSocket لـ Codex |
| `deploy/code-server/code-server@.service` | وحدة systemd لـ Code Server (لكل مستخدم) |
| `deploy/code-server/config.yaml` | إعدادات Code Server |
| `deploy/scripts/healthcheck.sh` | التحقق من حالة الخدمات |
| `deploy/scripts/maintenance.sh` | عمليات الصيانة الدورية |
| `deploy/scripts/cert-setup.sh` | إعداد شهادة TLS عبر Let's Encrypt |
| `deploy/env/env.example` | قالب متغيرات البيئة |
| `deploy/scripts/codex-websocket-proxy.py` | وسيط WebSocket لـ Codex عبر LiteLLm |
| `docker-compose.yml` | بديل للنشر عبر Docker |
| `.gitignore` | استبعاد الأسرار من Git |

## المتطلبات

قبل النشر على الخادم، توفير:

1. عنوان IP أو نطاق للخادم
2. مستخدم SSH بصلاحيات sudo
3. مفتاح SSH أو كلمة مرور
4. أربعة مفاتيح NVIDIA API (أو مفتاح واحد على الأقل)
5. بريد إلكتروني لشهادة Let's Encrypt (اختياري)

## طريقة النشر

```bash
# 1. نسخ متغيرات البيئة
cp deploy/env/env.example .env
# 2. تعبئة القيم الحقيقية في .env (لا تُرفع إلى Git)
# 3. تشغيل سكريبت النشر
sudo bash deploy/deploy-integration.sh
```

أو عبر Docker Compose:

```bash
cp deploy/env/env.example .env
docker-compose up -d
```

## الأمان

- جميع مفاتيح NVIDIA و LITELLM_MASTER_KEY محفوظة في `.env` (بم Schutz 600، غير متعقب في Git)
- LiteLLm داخلي فقط على `127.0.0.1:4000`، غير معرض للعامة
- وسيط WebSocket داخلي فقط على `127.0.0.1:9000`، غير معرض للعامة
- nginx يمنع الوصول إلى `/litellm` و `/admin` من الخارج
- Code Server يعمل بمصادقة بكلمة مرور
- لا توجد أسرار في Git أو في سجلات الخدمات

## القيود

-需要 مفاتيح NVIDIA حقيقية للاتصال بنموذج Nemotron (المفاتيح الحالية في البيئة هي بقelijke للاختبار فقط)
- إضافة Codex في VS Code تستخدم واجهة Responses API التي تحتاج وسيط WebSocket للعمل عبر LiteLLm.
- Claude Code CLI يعمل عبر LiteLLm مباشرة.
- الشهادة الافتراضية ذاتية التوقيع؛ تتطلب نطاق DNS حقيقي لشهادة Let's Encrypt.

## المستودع الأصلي

هذا المستودع مستقل عن المستودع الأصلي `aymenfoot/codeserver-multiserver-connectivity` ولا يعدله أو يحذفه.
