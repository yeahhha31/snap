# Snap Mobile

Flutter-клиент для iOS и Android. Snap Personal, Snap Admin и Snap Business будут режимами одного приложения.

В первом срезе этапа 2 доступны четыре приветственных экрана, навигация, светлая и тёмная темы, выбор из шести языков и сохранение настроек на устройстве. Финансовые экраны пока отображают пустые состояния. Регистрация, вход и Snap Setup входят в следующие изменения этапа 2.

## Локальная проверка

Используйте Flutter 3.50.2. Из папки `apps/mobile`:

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test
```

## Установка на телефон

- **Android.** Скачайте архив `snap-android-preview` из раздела Artifacts успешного запуска Mobile preview, распакуйте и откройте `app-debug.apk` на телефоне. Для установки с компьютера подключите телефон с включённой отладкой по USB и используйте `adb install -t app-debug.apk`. Эта сборка нужна для ручной проверки интерфейса. Для регулярной установки и обновлений предусмотрен внутренний тест через Google Play Console.
- **Свой iPhone.** Установите полный Xcode на Mac, войдите в Xcode под своим Apple Account, подключите iPhone и выберите свою команду в Signing & Capabilities проекта Runner и подключённое устройство как цель запуска. Для TestFlight понадобятся Apple Developer Program, приложение в App Store Connect и подписанная сборка.
