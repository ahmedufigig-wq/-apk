# ديون البقالة
تطبيق Flutter عربي لإدارة ديون البقالة مع قاعدة SQLite محلية والتسجيل الصوتي.

## تشغيل محلي
```bash
flutter create --platforms=android --org com.deyon.baqala --project-name deyon_baqala .
flutter pub get
flutter run
```

## متابعة البناء
https://github.com/ahmedufigig-wq/-apk/actions

يبدأ البناء عند push إلى main/master أو يدوياً من Actions ثم Run workflow. بعد نجاح العملية افتحها ثم Artifacts وحمّل deyon-baqala-debug-apk.

## الإصدار التأسيسي
يتضمن العملاء، الدين والسداد، قاعدة بيانات محلية، ملخص الأرصدة، تأكيد التسجيل الصوتي، وتصدير CSV. ميزات النسخ الاحتياطي والاستعادة JSON، تعديل وحذف العميل والحركة، التقارير الزمنية التفصيلية وPDF تحتاج استكمالاً.
