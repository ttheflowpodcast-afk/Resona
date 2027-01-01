# بناء Apple والاختبارات المتبقية

يتطلب فتح المشروع Xcode 26 مع حزمة iOS SDK وXcodeGen وRust. اسمح بتشغيل الاختبارات على موارد مجانية مؤكدة فقط.

```bash
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
bash scripts/build_ipa.sh
xcodebuild -project ios_app/Resona.xcodeproj -scheme Resona -showdestinations
```

بعد اختيار معرّف محاكي متاح، استخدم الأمر التالي مع المتغير SIMULATOR_ID.

```bash
xcodebuild -project ios_app/Resona.xcodeproj -scheme Resona -destination "platform=iOS Simulator,id=$SIMULATOR_ID" test
```

اختر فريقك في إعدادات التوقيع في Xcode واستبدل RESONA_BUNDLE_ID المؤقت بمعرّف جديد غير مستخدم. تحقّق من أن ملف التزويد يسمح بصلاحية زيادة الذاكرة. افتح الجهاز الموثوق، فعّل وضع المطور وشغّل المخطط Resona. افحص الصلاحيات مجددًا بعد كل إعادة توقيع.

```bash
codesign -d --entitlements :- "$APP"
security cms -D -i "$APP/embedded.mobileprovision" > .build/profile.plist
/usr/libexec/PlistBuddy -c 'Print :Entitlements' .build/profile.plist
```

اختبر الحزم من الملفات في وضع الطيران أولًا. تحقّق من ترميز الجملة المرجعية ومن أول رمز صادر مقابل conversion_report.json. افحص خطة التنفيذ على الجهاز وسجّل استهلاك الذاكرة ونتائج الوضعين قبل اعتماد أي تقدير. حدود الاستعادة المؤقتة ثلاث قراءات مستقرة كل 100 مللي ثانية ضمن 128 MiB من خط الأساس، بمهلة خمس ثوان. تقدير الحمل المستمر الحالي ثلاثة أمثال حجم الحزمة واحتياطي عابر 1.6 مليار بايت. هذه حدود تجريبية غير مقاسة، وتحتاج إلى استبدالها بقياسات لكل مرحلة.

شغّل فيديو مدته ساعة وآخر مدته ساعتان على iPhone 16e، ثم قارن التوقيت في البداية والوسط والنهاية، وأعد التشغيل بعد قطع إحدى المهام. تحقّق من أن الدبلجة تستعمل المراجع المصرّح بها فقط وأن المخرجات متطابقة عند التبديل بين الواجهتين. لا يجتاز بناء غير موقّع اختبار التثبيت.
