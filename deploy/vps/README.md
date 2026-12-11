# Перенос Mini App на VPS

1. В REG.RU добавить **только** A-запись `app` → IP VPS. Не менять A-запись корня,
   NS, MX или существующие записи. Использовать домен `app.силомеры.рф` (ASCII:
   `app.xn--e1afjejob0g.xn--p1ai`).
2. На VPS клонировать этот репозиторий в отдельную папку. Скопировать сохранённый
   `supabase-ca.crt` в её корень. Запустить `deploy/vps/bootstrap.sh /opt/silomery-preview`: он перенесёт
   сохранённые BOT_TOKEN, ADMIN_IDS, DATABASE_URL и сертификат приватно, без вывода
   значений и без перезаписи существующих настроек.
3. Проверить DNS и входящие TCP 80 (ACME HTTP-01) и 8443 (HTTPS); на этом VPS порт
   443 уже используется Xray. Поэтому начальный URL содержит `:8443`. Если 443 будет
   освобождён без ущерба для других сервисов, передать `PUBLIC_HTTPS_PORT=443` при запуске Compose и изменить WEBAPP_URL
   на `https://app.xn--e1afjejob0g.xn--p1ai` соответственно.
   Не отключать Xray и не изменять его конфигурацию без отдельного решения.
4. Собрать образ. На маленьком VPS перед запуском нового API остановить read-only
   preview (`docker stop silomery-preview-api-1`), если он больше не нужен. Начать с API и прокси:
   ```sh
   docker compose -f compose.vps.yml build api
   docker compose -f compose.vps.yml up -d api proxy
   curl -fsS http://127.0.0.1:18082/health
   curl -fsS -o /dev/null -w 'HTTP %{http_code}\n' https://app.xn--e1afjejob0g.xn--p1ai:8443/app
   ```
   Убедиться, что сертификат валиден, API видит старую БД, а административные данные
   недоступны без подписанных данных Telegram. Если порты заняты, остановиться, а не
   отключать чужие сервисы.
5. Если всё работает, остановить предыдущий `silomery-preview-bot-1` и запустить новый
   бот (один токен — только один poller):
   ```sh
   docker stop silomery-preview-bot-1
   docker compose -f compose.vps.yml up -d bot
   docker compose -f compose.vps.yml logs --tail 50 bot
   ```
   Проверить `/start`, кнопку приложения, авторизацию и чтение/изменение тестовой задачи
   в Telegram на телефоне, в том числе работу HTTPS на нестандартном порту. Не удалять
   старый сервис до успешной проверки. Старый polling-бот можно вернуть, остановив новый.
6. Перенести фоновые задачи только после отключения старых таймеров Yandex Cloud, чтобы
   они не выполнялись в двух местах. Добавить настоящий SMARTVEND_API_KEY в `.env.vps`,
   проверить прямой доступ к SmartVend с VPS (возможны ограничения по стране) и запустить:
   ```sh
   docker compose -f compose.vps.yml --profile jobs up -d worker
   ```
   После переноса проверить резервное копирование Supabase и журналы задач. Только затем
   отключить ненужные ресурсы Yandex Cloud; не удалять данные и резервные копии.

Для VPS с 1 ГБ памяти проверить `free -h` и `docker stats --no-stream`. По завершении
миграции остановить старый preview API, если он больше не нужен. Сначала убедиться, что
все нужные функции работают. Не выполнять `docker compose down -v`, не сбрасывать БД.

### Быстрое обновление только Mini App

Библиотеки Telegram SDK и HTMX включены в `app/webapp/static` (версии, лицензии
и источники — в `VENDOR-SOURCES.txt`). Браузер не обращается к CDN при старте.
Шаблоны и статика API подключаются только для чтения, поэтому обновление
фронтенда не требует повторной установки Python-зависимостей:

```bash
cd /opt/silomery-vps
git pull --ff-only
docker compose -f compose.vps.yml up -d --no-deps --no-build --force-recreate api
```

При изменении Python-кода по-прежнему нужна сборка образа. В обычном браузере
без подписанной сессии приложение покажет инструкцию открыть его в Telegram;
данные доступны только после серверной проверки подписи.
