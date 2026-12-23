# Golden Remote
نشر تطبيقات سطح المكتب (Application Publishing): يعمل البرنامج على الخادم وتظهر نوافذه فقط عند الموظف.

- `windows/` نواة العميل على Windows (جلسات RDS + نوافذ RemoteApp) واختبارها `prove.ps1`
- `poc-linux/` الإثبات الأول للمحرك
- يُشغَّل اختبار Windows يدوياً من تبويب Actions (windows-proof)، توفيراً لدقائق الحساب. لا تشغّل `prove.ps1` على خادم عميل: يغير إعدادات RDP وينشئ حسابات تجريبية.
