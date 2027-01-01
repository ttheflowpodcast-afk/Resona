# مراجعة الواجهة

بحسب ساعة بيئة Linux بتاريخ 2027-01-01، راجعت إرشادات Apple التالية قبل كتابة الواجهات. المهارات التي استُخدمت لفحص البيئة هي cloud-environment-runtime وcloud-desktop وiphone-ipad-apps-and-games. لا توجد مهارة SwiftUI داخل المشروع.
- https://developer.apple.com/design/human-interface-guidelines/right-to-left لاستخدام الاتجاه المناسب للعربية وإبقاء الطوابع الزمنية من اليسار إلى اليمين.
- https://developer.apple.com/design/human-interface-guidelines/accessibility لدعم عناصر النظام وإتاحة قائمة للعقد بدل السحب وحده.
- https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass لأشرطة التنقل وعناصر النظام مع إبقاء النص على سطح مقروء.
- https://developer.apple.com/documentation/swiftui لمشاركة حالة التحرير مع واجهة العقد.
- https://support.apple.com/en-us/122208 للتحقق من معالج A18 والمحرك العصبي ذي 16 نواة.

تستعمل الواجهة خطوط النظام ولونًا أخضر وعلامة موجة أصلية في Assets.xcassets. راجعت رسم الأيقونة مصغّرًا، وأضيف اختبار إطلاق بالعربية وحفظ خيار GPU داخل ios_app/UITests. لم تُنفّذ اختبارات واجهة Apple بعد. لا توجد لقطات تشغيل موثّقة أو قياسات أداء للواجهة. يلزم التحقق من اتجاه العربية وتكبير النص وتقليل الحركة والتباين وVoiceOver وحالات نفاد المساحة وعدم توفر النماذج على Apple.
