# Snap Mobile

Flutter-клиент для iOS и Android. Snap Personal, Snap Admin и Snap Business будут режимами одного приложения.

В первом срезе этапа 2 доступны четыре приветственных экрана, навигация, светлая и тёмная темы, выбор из шести языков и сохранение настроек на устройстве. Финансовые экраны пока отображают пустые состояния. Регистрация, вход и Snap Setup доступны при подключении Snap Cloud.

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

## Тестирование аккаунта и Snap Setup

Запусти локальный Compose из корня репозитория. Для Android-эмулятора:

```sh
flutter run --dart-define=SNAP_API_URL=http://10.0.2.2:8000
```

Для физического Android через USB сначала выполни `adb reverse tcp:8000 tcp:8000`, затем запусти Flutter с `SNAP_API_URL=http://127.0.0.1:8000`. Используй тестовый почтовый адрес и получай коды через Mailpit на Mac. Для устройства за пределами локальной среды передай HTTPS-адрес тестового Snap Cloud. Сборка без `SNAP_API_URL` открывает интерфейс для предварительного просмотра.
