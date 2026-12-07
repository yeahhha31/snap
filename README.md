# $nap

$nap — приложение для учёта личных финансов. Репозиторий объединяет мобильный клиент, приложения-компаньоны для часов, Snap Cloud и инфраструктуру.

Этап 1 добавляет локальный Snap Cloud на FastAPI и PostgreSQL. Ход работ по продукту описан в [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md).

## Локальный запуск

Понадобятся Git и Docker с Compose. На macOS можно использовать Docker Desktop.

```sh
docker compose up --build --wait --wait-timeout 90
curl -fsS http://127.0.0.1:8000/health/live
curl -fsS http://127.0.0.1:8000/health/ready
```

OpenAPI доступен на `http://127.0.0.1:8000/docs`. Для смены порта или локальных настроек скопируйте `.env.example` в `.env`. PostgreSQL доступен внутри сети Compose, а его данные сохраняются в именованном томе. Остановка с сохранением данных:

```sh
docker compose down
```

- [Архитектура и риски](ARCHITECTURE.md)
- [Этапы разработки](docs/PLAN.md)
- [Тесты и запуск без Docker](DEVELOPMENT.md)
- [Привязка GitHub и окружения](DEPLOYMENT.md)
- [Контракт HTTP](API.md)
- [База данных](DATABASE.md)
- [Проверки](TESTING.md)
- [Безопасность](SECURITY.md)
