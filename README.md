# Resona

[تنزيل إصدار التطوير v0.1.0-dev.1](https://github.com/ttheflowpodcast-afk/Resona/releases/tag/v0.1.0-dev.1) لتطبيق iPhone بنظام iOS 18 أو أحدث. يحتاج ملف الهاتف إلى توقيع صالح قبل تثبيته. أُجريت اختبارات المحاكي، وبقي اختبار iPhone 16e الفعلي معلقًا.

| الملف | التنزيل |
|---|---|
| التطبيق | [Resona-unsigned.ipa](https://github.com/ttheflowpodcast-afk/Resona/releases/download/v0.1.0-dev.1/Resona-unsigned.ipa) |
| المصدر المطابق للبناء | [Resona-Xcode.zip](https://github.com/ttheflowpodcast-afk/Resona/releases/download/v0.1.0-dev.1/Resona-Xcode.zip) |
| الحزم الست دفعة واحدة، 449 ميغابايت | [Resona-models.zip](https://github.com/ttheflowpodcast-afk/Resona/releases/download/v0.1.0-dev.1/Resona-models.zip) |
| كتالوج التطبيق | [models_manifest.json](https://github.com/ttheflowpodcast-afk/Resona/releases/download/v0.1.0-dev.1/models_manifest.json) |
| بصمات التنزيلات | [SHA256SUMS](https://github.com/ttheflowpodcast-afk/Resona/releases/download/v0.1.0-dev.1/SHA256SUMS) |

تستطيع تنزيل الحزم منفردة من صفحة الإصدار. فك ضغط الأرشيف مرة واحدة، ثم اختر ملفات `.resonapack` المطلوبة من «الملفات». تتيح حزمة mt وحدها تجربة ترجمة SRT من الإنجليزية إلى العربية. يتطلب تفريغ الصوت vad وasr.

يتضمن كتالوج هذا البناء سبعة أدوار. تتوفر ست حزم عامة. استُبعدت حزمة فصل الحوار HDemucs من التنزيل العام [وفق توضيح صاحب النموذج](https://github.com/facebookresearch/demucs/issues/327#issuecomment-1134828611). يتوقف مسار الدبلجة حاليًا عند غياب هذه الحزمة. راجع [التفاصيل](distribution/Development.md) و[نتائج الاختبارات](docs/GOAL_STATUS.md).

## بدء العمل

تستعمل واجهتا Normal وComfyUI AI مستندًا واحدًا. اجتازت [مراجعة التطوير 23e08ac](https://github.com/ttheflowpodcast-afk/Resona/actions/runs/53211613360) ستة اختبارات على المحاكي. ملف IPA غير موقّع ويحتاج إلى توقيع مناسب. راجع docs/Apple.md للبناء وdocs/evidence/apple-build.json للبصمات.

1. في الإعدادات استورد حزمة mt.resonapack من تطبيق الملفات لترجمة نص إنجليزي موجود. يحتاج تفريغ الصوت إلى vad.resonapack وasr.resonapack. تضيف الدبلجة حزم separation وspeaker وtts، وتحتاج محاكاة صوت مأذون به إلى voice. لا تُحمّل الأوزان من خدمة خارجية أثناء المعالجة.
2. حدّد اللغة الأصلية ثم اختر مشروعًا جديدًا. استورد ملف SRT بترميز UTF-8 أو وسيطًا محليًا. الترجمة المتاحة في المصدر هي الإنجليزية إلى العربية. يمكن ترك الترجمة معطّلة لتحرير النص أو التفريغ باللغة الأصلية. يعرض طلب التشغيل الحزم الناقصة فقط. يدعم الاختيار المتعدّد في «الملفات» بيانًا مطابقًا للنسخة المضمّنة أو الحزم وحدها.
3. شغّل المهمة وراجع الأسطر في Normal. اختيار التوقيت ينقل المشغّل إلى السطر. يتيح ComfyUI AI تحريك العقد وتكبير الرسم وتشغيل فرع مدعوم. لا يؤدي التبديل نفسه إلى تشغيل النموذج. تتيح قائمة الملفات في المخطط تصدير JSON المرئي 1.0 و0.4 وصيغة API. الاستيراد مخصّص لتخطيط يطابق عقد المشروع ووصلاته.
4. راجع النص والتوقيت ثم استخدم تصدير SRT. الصوت الاصطناعي في تجربة المضيف توضيحي. لم يُستنسخ صوت بشري.

## الدبلجة التجريبية

اختر الدبلجة ثم فيديو عربيًا أو إنجليزيًا محليًا. يبدأ «تحليل» بفصل الخلفية واستخراج الكلام والتعرف عليه ومقارنة المتحدثين. راجع العبارات وحدد المتحدثين يدويًا عند وجود شك. اختر صوتًا عربيًا اصطناعيًا أو استبعد المتحدث أو صرّح بعيّنة مرجعية نظيفة تخصه ولهذه المهمة. اختبر الكلام بالتشكيل الصحيح. القيود الحالية تشمل قصر العبارة على 64 رمز نطق و384 إطارًا صوتيًا ونوافذ تتبع المتحدثين التجريبية. صدّر ملف SRT من نفس المشروع وشارك الفيلم بعد فحصه. لم يجتز هذا المسار اختبار iPhone بعد.

## بنية الملفات

- ios_app/project.yml وSources وTests لتطبيق SwiftUI ومحرك Core ML واختبارات iOS.
- native/resona_dsp وnative/include لمعالجة الصوت والربط بلغة C.
- conversion لنسخ النماذج المثبتة وبيئة التحويل والقياسات.
- scripts للبناء والتحقق من المصدر والحزم، وtests للعينات والفحوص المحمولة.
- docs/GOAL_STATUS.md لحالة القبول. تُستبعد ملفات البناء والأوزان والتسجيلات من Git.
- .private/converted و.private/packs في مساحة العمل المحلية فقط.

## إعادة الاختبار

استُخدم Python 3.12 على Linux وSwift 6.1.2 وRust 1.87.0. ملف القفل خاص بمضيف Linux وإصدار PyTorch للمعالج المركزي. تتطلب أوامر الاختبار FFmpeg ومترجم C.

```bash
python -m pip install --extra-index-url https://download.pytorch.org/whl/cpu -r conversion/requirements.lock
python conversion/fetch.py
python conversion/fixture.py
python conversion/resume.py
python conversion/sidecars.py
python scripts/package_models.py
bash scripts/test.sh .private/marian.json
gcc -shared -o .build/libfrontend.so -Wl,--whole-archive native/resona_dsp/target/release/libresona_dsp.a -Wl,--no-whole-archive -lm
python tests/frontend.py
python conversion/evaluate.py
python conversion/compare.py
python tests/media.py
bash scripts/test_dsp.sh
python conversion/probes.py
python scripts/verify_probes.py
python tests/pack_integrity.py
python scripts/verify_release.py --local
```

يوضع الاختبار في مجلد مستقل لأن إعادة التحويل قد تغيّر المعرّفات الداخلية وبصمات حزم Core ML. لا يُستبدل بيان حزم إصدار منشور. لا يعتمد تشغيل التطبيق على Python. راجع docs/Apple.md للبناء والتوقيع.
