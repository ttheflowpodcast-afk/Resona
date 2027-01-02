# مرشحو النماذج

تاريخ فحص المصادر بحسب ساعة المضيف 2027-01-01. هذه حزم تطوير. يتضمن [إصدار التطوير العام](https://github.com/ttheflowpodcast-afk/Resona/releases/tag/v0.1.0-dev.1) ست حزم، ويستثني فصل الحوار. لم يكتمل التأهيل النهائي. القياسات تخص بايتات الحزمة بما فيها الملفات الجانبية. جميع تقديرات ذاكرة الجهاز والأداء الفعلي ومواقع التنفيذ غير مثبتة.

| الدور | المصدر المثبّت | الرخصة المعلنة | حجم الحزمة | المكوّنات |
|---|---|---|---:|---|
| mt | [Helsinki-NLP/opus-mt-en-ar](https://huggingface.co/Helsinki-NLP/opus-mt-en-ar) df35450f32f58f114af9a0e0e5dc0fb8fbb33a1c | Apache-2.0 | 223206928 | MarianDecoder, MarianEncoder |
| vad | [snakers4/silero-vad](https://github.com/snakers4/silero-vad) 446da2ad95fc90d67a3b12e12ea3f5410b9b3ec4 | MIT | 639488 | Silero16 |
| asr | [openai/whisper-tiny](https://huggingface.co/openai/whisper-tiny) 169d4a4341b33bc18d8881c4b69c2e104e1cc0af | Apache-2.0 | 78906839 | WhisperDecoder, WhisperEncoder |
| speaker | [speechbrain/spkrec-ecapa-voxceleb](https://huggingface.co/speechbrain/spkrec-ecapa-voxceleb) 0f99f2d0ebe89ac095bcc5903c4dd8f72b367286 | Apache-2.0 | 41756241 | ECAPA |
| separation | [torchaudio.pipelines.HDEMUCS_HIGH_MUSDB](https://download.pytorch.org/torchaudio/models/hdemucs_high_musdbhq_only.pt) 2.7.1 | unverified weights; code MIT | 167754537 | HDemucs |
| voice | [myshell-ai/OpenVoiceV2](https://huggingface.co/myshell-ai/OpenVoiceV2) f36e7edfe1684461a8343844af60babc2efbb727 | MIT | 94889674 | ToneFlow, ToneReference, ToneVocoder |
| tts | [oddadmix/tiny-voca-arabic](https://huggingface.co/oddadmix/tiny-voca-arabic) a0123ed20dacf837d3fbfe686523bf563f4c5d84 | Apache-2.0 | 9339559 | ArabicAcoustic, ArabicTiming |

استعملت تحويلات ML Program دقة FP16 وهدف iOS 18 باستثناء ToneVocoder الذي يستخدم FP32 بعد فشل مقارنة FP16. كل الأبعاد والأسماء وبصمات الملفات في conversion_report.json. دقة المقارنة المصدرية تخص PyTorch قبل التصدير، ولا تشمل تشغيل Core ML.

- فصل HDemucs يعيد فرعي الزمن والطيف للصوت البشري. إعادة البناء الطيفية خارج النموذج. لم يُقَس تسرب الكلام إلى الخلفية. استُبعدت الأوزان من الإصدار العام. بيّن [مؤلف Demucs](https://github.com/facebookresearch/demucs/issues/327#issuecomment-1134828611) أن MIT لا يشملها وأنها للأغراض العلمية.
- كشف Silero عند 16 كيلوهرتز مع حالة متكررة. يعتمد ECAPA نوافذ كاملة من ثلاث ثوان. يقتصر على تضمين المتحدث ولا يكفي وحده لتتبعه.
- اختير Whisper Tiny لاختبار التحويل بحجم أصغر. المقارنة مع Whisper Base وSmall غير منفذة. استخدمت عينة Narsil/asr_dummy/1.flac للتطوير، مستبعدة من المصدر والإصدار.
- استعمل Marian رمز >>ara<<. ترجمة عربية من الإنجليزية فقط. يحتاج طول السياق وسلوك الجمل غير المألوفة إلى تقييم. لا توجد مطالبة بدعم الفرنسية إلى العربية.
- نطق TinyVoca بالعربية الفصحى بصوت اصطناعي ثابت. استُعمل تشكيل يدوي. خرج النموذج الصوتي معاملات التوافقيات والضجيج والنبرة. نُقلت خوارزمية التوليف الحتمية إلى Rust واختبرت على Linux. لا يوجد حكم استماع على iPhone.
- OpenVoice V2 يغيّر طبقة الهوية الصوتية ويحتاج إلى إذن خاص بكل متحدث. اختبار المطابقة اقتصر على صوت اصطناعي من eSpeak NG. لا توجد نتيجة لاختبار استنساخ شخص حقيقي. تجنّبت Chatterbox متعدد اللغات في هذه البيئة بسبب احتياج أوزان مكوّنيه الأساسيين وحدها إلى نحو 3.2 غيغابايت، أكثر من المساحة المتاحة حين تقييمه.

## المقارنة على Mac

أُعيد تحويل المصادر الأصلية على macOS 26.7.3 Intel في [اختبار الأساس](https://github.com/ttheflowpodcast-afk/Resona/actions/runs/53205641039) و[اختبار الترجمة والصوت](https://github.com/ttheflowpodcast-afk/Resona/actions/runs/53207104721). لم تُرفع أوزان المضيف أو مقاطع الاختبار إلى المستودع. استخدم Swift مصنع التطبيق بسياسة CPU + Neural Engine. لا تمتلك آلة Intel هذه محرك iPhone العصبي. كانت المقارنة بين خرج Core ML ومرجع PyTorch على نفس مدخل المكوّن. الأرقام لا تمثّل دقة النسخ أو تقييمًا سمعيًا أو تشغيلًا متصلًا لجميع المراحل.

| المكوّن | أكبر خطأ L2 نسبي ضمن المخارج، % | الملاحظة |
|---|---:|---|
| ArabicAcoustic | 0.078442 | FP16 |
| ArabicTiming | 0.091022 | FP16 |
| ECAPA | 0.186551 | FP16 |
| HDemucs | 0.172405 | FP16 |
| MarianDecoder | 0.068729 | FP16، أول رمز خام 101 |
| MarianEncoder | 0.155839 | FP16 |
| Silero16 | 1.259720 | FP16 |
| ToneFlow | 0.069670 | FP16 |
| ToneReference | 0.226241 | FP16 |
| ToneVocoder | 0.007824 | FP32 |
| WhisperDecoder | 0.175428 | FP16، أول رمز خام 50363 |
| WhisperEncoder | 0.419727 | FP16 |

تجاوزت نسخة FP16 من ToneVocoder حد الخطأ النسبي المحدد مسبقًا، 5%، مع خطأ 6.24448%. انخفض الخطأ إلى 0.007824% عند استعمال FP32. لذلك أُعيد تصدير هذا المكوّن وحده بدقة أعلى في حزمة التطوير، وزادت حزمة voice من 65,982,050 إلى 94,889,674 بايت. لا تتوافق حزمة الصوت الجديدة مع بيان التطبيق الأقدم 426d2df.

تعذر فتح الحاوية الأصلية لـMarian بإصدار Torch المتاح على Intel. استُعمل ملف SafeTensors من فرع تحويل في مستودع النموذج نفسه بعد التحقق على Linux من تطابق 258 مصفوفة مع الأصل بما فيها ربط مصفوفتين بالأوزان المشتركة. راجع docs/evidence/marian-safe.json. لم تُعطّل حماية التحميل.

مصدر القياس هو docs/evidence/macos-intel-baseline.json وdocs/evidence/macos-intel-retest.json. اجتاز كل مكوّن اختبارًا عدديًا معزولًا بإعداد واحد على الأقل. تختلف نسخ أدوات التحويل ومواصفات البرامج ومعرّفات الملفات بين نظامي التشغيل. لا تثبت هذه المقارنة صلاحية الحزم المبنية على Linux بايتًا ببايت على الهاتف. يظل اختبارها مباشرة عبر scripts/native_probe.sh مطلوبًا قبل التأهيل.
