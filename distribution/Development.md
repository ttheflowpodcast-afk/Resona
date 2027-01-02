نسخة تطوير عامة غير موقّعة لهواتف iPhone بمعمارية ARM64 ونظام iOS 18 أو أحدث. مرجع بناء التطبيق هو [23e08ac](https://github.com/ttheflowpodcast-afk/Resona/commit/23e08ac288c17421b0d0506a0711a4fec9c33f82f07162aec379bdd56954f0de). نجح [بناء Xcode واختبار المحاكي](https://github.com/ttheflowpodcast-afk/Resona/actions/runs/53211613360). يتطلب التثبيت توقيعًا صالحًا. لم يُختبر على هاتف فعلي.

## تنزيل الحزم

حمّل الحزم الست دفعة واحدة عبر [Resona-models.zip](https://github.com/ttheflowpodcast-afk/Resona/releases/download/v0.1.0-dev.1/Resona-models.zip) وفك ضغط الأرشيف، أو حمّل ملفات `.resonapack` المطلوبة ثم استوردها من تطبيق «الملفات» في إعدادات Resona. لا تفك ضغط ملفات الحزم. لا تحتاج إلى مفتاح GitHub. يتضمن التطبيق نسخة مطابقة من `models_manifest.json`.

| الملف | الاستخدام |
|---|---|
| mt.resonapack | ترجمة SRT من الإنجليزية إلى العربية |
| vad.resonapack وasr.resonapack | كشف الكلام وتفريغه |
| speaker.resonapack | تمييز المتحدثين |
| tts.resonapack | النطق العربي الاصطناعي ضمن الدبلجة |
| voice.resonapack | تحويل الصوت بعد الحصول على موافقة صاحبه |

يتضمن بيان التطبيق تعريف حزمة سابعة هي `separation.resonapack`. استُبعدت من التنزيل العام وفق [قيود أوزان Demucs](https://github.com/facebookresearch/demucs/issues/327#issuecomment-1134828611). يتطلب مسار الدبلجة الكامل حزمة فصل الحوار، ولا تكفي هذه الملفات لتشغيله. لا تتضمن الحزم أي تسجيل صوتي شخصي.

هذه معاينة للتطوير واختبار الملفات. لا تحمل اعتمادًا نهائيًا للجودة أو أداء iPhone. راجع `NOTICES.txt` وملفات الرخص قبل الاستخدام. تحقّق من البصمات باستخدام `SHA256SUMS`.
