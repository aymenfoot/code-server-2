# دليل الشبكة متعددة الخوادم (Multi-Server) — Tailscale Tailnet

هذا المستند يوضح كيفية انضمام خوادم مستقبلية (Server 2, Server 3, ...) إلى نفس شبكة Tailscale التي ينتمي إليها Server 1، دون إعادة بناء البنية من الصفر.

## نظرة عامة على البنية

| العنصر | القيمة |
|--------|--------|
| Tailnet | شبكة Tailscale مخصصة لمشروع Code Server Multi-Agent |
| Server 1 | AlmaLinux 8.10، IP عام: 209.127.114.123، مregion: Buffalo NY |
| naming convention | code-server-1, code-server-2, code-server-3, ... |
| التواصل الداخلي | عبر عناوين Tailscale الخاصة (100.x.y.z)، وليس IP عام |
| آلية الانضمام | Auth Key من لوحة Tailscale الإدارية |

## رابط لوحة إدارة Tailscale

لوحة التحكم中央ية للشبكة (حيث يمكنك عرض جميع الأجهزة، إنشاء مفاتيح المصادقة، وتحديد سياسات الوصول):

**https://login.tailscale.com/admin**

من هذه اللوحة يمكنك:
- عرض جميع الأجهزة المنضمة إلى الشبكة (بما في ذلك Server 1)
- إنشاء مفاتيح مصادقة جديدة للخوادم المستقبلية
- إعداد علامات (Tags) وسياسات الوصول (ACLs)
- مراقبة حالة الاتصال لكل جهاز

## إنشاء مفتاح انضمام (Auth Key) للخوادم المستقبلية

لإنشاء مفتاح يسمح لخوادم جديدة بالانضمام إلى نفس Tailnet:

1. اذهب إلى: https://login.tailscale.com/admin/authkeys
2. اضغط على "Generate auth key"
3. املأ الحقول التالية:
   - **Name (الاسم):** `code-server-join-key` أو `multi-server-join-key`
   - **Type (النوع):** Reusable (يمكن استخدامه لانضمام أجهزة متعددة)
   - **Devices (الأجهزة):** غير محدد (أو أي جهاز)
   - **Ephemeral (مؤقت):** غير محدّد (نريد أجهزة دائمة، ليست مؤقتة)
   - **Expiration (انتهاء الصلاحية):** اختر مدة مناسبة (مثلاً 90 يوماً) أو "No expiration" للاستخدام طويل الأمد
   - **Pre-authorize (تفويض مسبق):** مُفعّل (لضمان الانضمام التلقائي دون تدخل يدوي)
   - **Tags (العلامات):** `tag:code-server` (اختياري، لتجميع أجهزة المشروع معًا)

4. انسخ المفتاح الناتج (يبدأ بـ `tskey-auth-`) واحتفظ به بأمان. **لا ترفعه إلى GitHub.**

## أمر الانضمام الدقيق لـ Server 2

عند إنشاء Server 2 من أي حساب أو مزود آخر، نفذ الأمر التالي على الخادم الجديد:

```bash
# افتح سكريبت الانضمام وحدد المتغيرات
TAILSCALE_AUTH_KEY="tskey-auth-مفتاح-المصادقة-الذي-أنشأته"
TAILSCALE_HOSTNAME="code-server-2"
ADVERTISE_ROUTES="100.64.0.0/10"

# نفذ السكريبت
bash deploy/scripts/join-existing-tailnet.sh
```

أو بشكل مكثف:

```bash
TAILSCALE_AUTH_KEY=tskey-auth-... TAILSCALE_HOSTNAME=code-server-2 bash deploy/scripts/join-existing-tailnet.sh
```

## إضافة Server 3, 4, 5, 6, 7 وما بعدها

نفس الإجراء لـ كل خادم جديد، مع تغيير `TAILSCALE_HOSTNAME` فقط:

| الخادم |TAILSCALE_HOSTNAME|
|--------|------------------|
| Server 2 | code-server-2 |
| Server 3 | code-server-3 |
| Server 4 | code-server-4 |
| Server 5 | code-server-5 |
| Server 6 | code-server-6 |
| Server 7 | code-server-7 |

## ما يفعله سكريبت الانضمام

`deploy/scripts/join-existing-tailnet.sh` يقوم بما يلي:

1. يتحقق من وجود `TAILSCALE_AUTH_KEY` (مطلوب)
2. يكتشف نظام التشغيل (AlmaLinux, Rocky Linux, Ubuntu, Debian) ومدير الحزم
3. يثبّت Tailscale تلقائياً إذا لم يكن مثبتاً (via официальный install script)
4. يبدأ خدمة `tailscaled` ويُفعّلها للتشغيل التلقائي عند الإقلاع
5. ينضم الخادم إلى **نفس Tailnet** باستخدام `--authkey` و `--hostname`
6. يُحدّد `--advertise-routes=100.64.0.0/10` للسماح بالوصول إلى الخدمات الداخلية عبر Tailscale
7. يُفعّل `--accept-routes` لقبول rutas من بقية الخوادم
8. يتحقق من الاتصال ويعرض عنوان Tailscale الداخلي (`tailscale ip -4`)
9. لا ينشئ Tailnet جديدة — ينضم إلى الموجودة فقط

## التواصل بين الخوادم

بمجرد انضمام الخوادم إلى نفس Tailnet:

- يتواصل كل خادم مع بقية الخوادم مباشرة عبر عناوين Tailscale الداخلية (100.x.y.z)
- لا يعتمد على IP عام ثابت للتواصل الداخلي
- Server 1 ليس وسيطاً إجبارياً — الحركة تسير مباشرة بين الأجهزة عندما تسمح الشبكة بذلك ( directa peer-to-peer via Tailscale)
- يمكن الوصول إلى LiteLLM على Server 1 من أي خادم آخر عبر: `http://<تـailescale-IP-ของ-Server-1>:4000`

## سياسات الوصول المقترحة (Tags & ACLs)

في لوحة Tailscale الإدارية، يمكنك إعداد:

- **tag:code-server:** يُطبّق على جميع أجهزة المشروع (code-server-1, code-server-2, ...)
- سياسة تسمح للأجهزة الموسومة بـ `tag:code-server` بالوصول إلى بعضها البعض على جميع المنافذ
- سياسة تسمح بالوصول إلى SSH (منفذ 22) فقط من الأجهزة المصرح بها
- سياسة تمنع الوصول إلى المنافذ الداخلية (4000, 9000, 8080) من الإنترنت العام — فقط عبر Tailscale

## ملاحظات هامة

- لا تستخدم عناوين IP العامة للتواصل الداخلي بين الخوادم
- لا تنشئ Tailnet جديدة لكل خادم — semua الخوادم تنضم إلى Tailnet واحدة
- المفتاح السري (Auth Key) لا يُرفع إلى GitHub أو أي سجل عام
- السكريبت يدعم AlmaLinux 8، Rocky Linux 8، Ubuntu، Debian
- إذا كان الخادم الجديد في حساب AraCloud آخر أو مزود آخر، نفس الإجراء ينطبق بدون تعديل
