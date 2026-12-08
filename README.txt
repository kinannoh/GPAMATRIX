مصفوفة المتبقي - Flutter Desktop

1) ثبّت Flutter (flutter.dev) وفعّل دعم سطح المكتب:
     flutter config --enable-windows-desktop
   (على ويندوز تحتاج Visual Studio مع Desktop development with C++)

2) داخل هذا المجلد نفّذ مرة واحدة لتوليد مجلدات المنصات:
     flutter create --platforms=windows,macos,linux .
     flutter pub get

3) للتشغيل:        flutter run -d windows
   لبناء البرنامج:  flutter build windows
   الناتج في: build\windows\x64\runner\Release\  (انسخ المجلد كاملًا)
