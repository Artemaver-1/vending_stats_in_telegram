# Основной сайт силомеры.рф на том же VPS

Сайт и Mini App работают через Caddy. HAProxy принимает TCP/443 и смотрит
SNI в TLS ClientHello: основной домен, www и app отправляются Caddy на
127.0.0.1:8443, всё остальное — Xray на 127.0.0.1:18443. TLS не
расшифровывается HAProxy. Клиентские настройки Xray и его ключи не меняются.
У существующих VPN-сессий при переключении будет короткий разрыв.
Лог Caddy/Xray будет видеть адрес TCP-прокси, а не исходный IP клиента.

## 1. Загрузка и проверка сайта

С Mac (в локальном терминале, не внутри SSH):

```sh
scp ~/Downloads/silomery-rf-project.zip root@31.56.82.158:/root/
```

На VPS:

```sh
cd /opt/silomery-vps
git pull --ff-only
./deploy/vps/site/prepare.sh /root/silomery-rf-project.zip
```

Запускается отдельный PHP/Apache-контейнер. Проверяются страницы,
изображения, PHP/cURL и отсутствие публичного доступа к ключу SmartVend.
Ключ остаётся в /opt/silomery-site/private, вне document root.
На этом этапе DNS, Caddy и VPN не переключаются.

## 2. Совместный HTTPS/VPN-порт

Запускать после успешного READY из первого этапа. VPN на момент переключения
переподключится. Systemd запускает операцию независимо от SSH:

```sh
systemd-run --unit=silomery-share443 --collect /opt/silomery-vps/deploy/vps/site/share-443.sh --apply
journalctl -u silomery-share443 -f
```

Если проверка TLS-фолбэка Xray или Mini App не проходит, скрипт
останавливает HAProxy, восстанавливает исходный Compose-файл Xray
и возвращает Xray на TCP/443. При успешном завершении появляется READY.

После успеха следует пересоздать только Caddy, сохраняя сертификаты:

```sh
cd /opt/silomery-vps
docker compose -f compose.vps.yml up -d --no-deps --force-recreate proxy
```

## 3. DNS и сертификаты

Только при успешном запуске сайта и прокси переключаются два A-записи:
- силомеры.рф: 31.56.82.158
- www.силомеры.рф: 31.56.82.158

Удаляются только старые AAAA основного домена и www, если у VPS нет
подтверждённого публичного IPv6. MX, TXT, NS и адреса почтовых
поддоменов остаются без изменений. Не закрываем хостинг до отдельного
переноса почты/DNS.

Caddy получит сертификаты после обновления DNS. Проверить:
```sh
curl -fsS -o /dev/null -w '%{http_code}\n' https://xn--e1afjejob0g.xn--p1ai/
curl -fsS -o /dev/null -w '%{http_code}\n' https://www.xn--e1afjejob0g.xn--p1ai/
curl -fsS -o /dev/null -w '%{http_code}\n' https://app.xn--e1afjejob0g.xn--p1ai/app
```

Не менять WEBAPP_URL до отдельно проверенного открытия Mini App через
443. Старая ссылка с :8443 продолжает работать.

## Ручной откат

Для отката порта: сначала остановить front, затем восстановить **точный**
backup Compose-файла, напечатанный скриптом, и пересоздать только xray.
Если DNS уже переключён, сначала вернуть прежние A и AAAA главного
домена/www в панели DNS, чтобы сайт снова шёл на прежний хостинг.
