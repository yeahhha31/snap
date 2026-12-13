# Разработка и проверки

Команды выполняются из корня репозитория на macOS или Linux. Для общей сборки используется Docker с Compose. Для локальных тестов без Docker нужен Python 3.14.

```sh
python3.14 -m venv .venv
. .venv/bin/activate
cd backend
python -m pip install -r requirements-dev.txt
ruff check .
ruff format --check .
python -m unittest discover -s tests -v
```

Тесты HTTP-контракта подменяют подключение к PostgreSQL. Проверка с реальной локальной БД описана в [README.md](README.md). Тот же набор проверок можно запустить в тестовом контейнере:

```sh
docker build --target test --tag snap-backend-ci backend
docker run --rm snap-backend-ci
```

К этапу 2 для мобильной разработки понадобятся Flutter и Android SDK. Для нативной сборки iOS и Apple Watch на macOS понадобится полный Xcode. На Linux доступны серверные проверки и Android при наличии SDK.

### Проверка регистрации и настройки

Подними локальный Compose и открой Mailpit на `http://127.0.0.1:8025`. Письма остаются в тестовом ящике. Скрипт проверяет регистрацию, одноразовый код, Snap Setup, обновление сессии, сброс пароля и выход:

```sh
python3 backend/tests/auth_smoke.py http://127.0.0.1:8000 http://127.0.0.1:8025
```

## Хранилище чеков Snap Business

При локальной разработке добавьте файл Compose с приватным сервисом SeaweedFS. Сервис автоматически создаёт тестовый бакет без публикации портов на хосте.

```sh
docker compose -f compose.yaml -f compose.attachments.yaml up --build -d
```

В развёртывании используйте отдельный приватный бакет. Задайте `SNAP_ATTACHMENTS_S3_BUCKET`, `AWS_DEFAULT_REGION` и настройте учётные данные AWS SDK. Для стороннего S3-совместимого сервиса укажите `SNAP_ATTACHMENTS_S3_ENDPOINT` с адресом HTTPS. Роли приложения нужны только `GetObject`, `PutObject` и `DeleteObject` для префикса `business-expenses/`. При сбое между записью объекта и фиксацией транзакции возможен объект без записи в журнале. Для сверки используйте ключ объекта и метаданные из PostgreSQL. При восстановлении сохраняйте соответствие резервных копий БД и бакета.
