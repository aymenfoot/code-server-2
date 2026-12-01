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
                                    Codex CLI / Claude Code CLI
                                            ↓
                                    LiteLLm Proxy (127.0.0.1:4000، داخلي فقط)
                                            ↓
                                    NVIDIA API Catalog → Nemotron 3 Ultra
```

**ملاحظات أساسية:**
- Codex و Claude Code يعملان بشكل مستقل، لكل منهما إعدادات اتصال منفصلة
- LiteLLm هو محول API فقط، ليس وكيلاً برمجياً
- لا يوجد وكيل برمجي ثالث
- المفاتيح السرية غير موجودة في Git

## ملفات النشر

| الملف | الغرض |
|------|------|
| `deploy/deploy-integration.sh` | سكريبت النشر الكامل (13 خطوة) |
| `deploy/nim-agent-proxy/litellm-proxy.service` | وحدة systemd لـ LiteLLm |
| `deploy/code-server/code-server@.service` | وحدة systemd لـ Code Server (لكل مستخدم) |
| `deploy/code-server/config.yaml` | إعدادات Code Server |
| `deploy/scripts/healthcheck.sh` | التحقق من حالة الخدمات |
| `deploy/scripts/maintenance.sh` | عمليات الصيانة الدورية |
| `deploy/scripts/cert-setup.sh` | إعداد شهادة TLS عبر Let's Encrypt |
| `deploy/env/env.example` | قالب متغيرات البيئة |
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

## الأمان

- جميع مفاتيح NVIDIA و LITELLM_MASTER_KEY محفوظة في `.env` (بم Schutz 600، غير متعقب في Git)
- LiteLLm داخلي فقط على `127.0.0.1:4000`، غير معرض للعامة
- nginx يمنع الوصول إلى `/litellm` و `/admin` من الخارج
- Code Server يعمل بمصادقة بكلمة مرور
- لا توجد أسرار في Git أو في سجلات الخدمات

## القيود

- إضافة Codex في VS Code تستخدم واجهة Responses API التي تواجه مشكلة WebSocket (403) عند الاتصال عبر LiteLLm. HTTP fallback قد لا يعمل مع Codex بسبب "No connected db." من LiteLLm.
- Claude Code CLI يعمل بشكل كامل عبر LiteLLm.
- الشهادة الافتراضية ذاتية التوقيع؛ تتطلب نطاق DNS حقيقي لشهادة Let's Encrypt.

## المستودع الأصلي

هذا المستودع مستقل عن المستودع الأصلي `aymenfoot/codeserver-multiserver-connectivity` ولا يعدله أو يحذفه.
