# Конфигурация

Настройки задаются через `.env` (скопируйте `.env.example`) или переменные окружения. Источник правды для дефолтов: `lib/defaults.sh`.

## PROFILE

| Значение | Назначение |
|----------|------------|
| `russia` (по умолчанию) | Обход DPI: fingerprint `firefox`, dest/SNI `github.com` |
| `generic` | Международный профиль: fingerprint `chrome`, dest/SNI `www.microsoft.com` |

Профиль выставляет значения только если переменная ещё не задана (`:=`). Явный override в `.env` всегда побеждает.

## Переменные окружения

### Профиль и Reality TCP

| Переменная | Default (`russia`) | Default (`generic`) | Зачем |
|------------|--------------------|---------------------|-------|
| `PROFILE` | `russia` | — | Выбор набора дефолтов |
| `REALITY_FINGERPRINT` | `firefox` | `chrome` | uTLS fingerprint клиента |
| `REALITY_DEST` | `github.com:443` | `www.microsoft.com:443` | Куда Reality «маскируется» |
| `REALITY_SERVER_NAMES` | `github.com` | `www.microsoft.com` | SNI / serverNames |
| `REALITY_PORT` | `443` | `443` | TCP Reality inbound |
| `REALITY_CLIENT_FLOW` | `xtls-rprx-vision` | то же | Flow для TCP-клиентов |

### XHTTP

| Переменная | Default | Зачем |
|------------|---------|-------|
| `ENABLE_XHTTP` | `1` | Включить XHTTP+Reality inbound |
| `REALITY_XHTTP_PORT` | `44321` | Порт XHTTP |
| `REALITY_XHTTP_PATH` | `/vx` | Path |
| `REALITY_XHTTP_SERVER_MODE` | `auto` | Режим сервера |
| `REALITY_XHTTP_CLIENT_MODE` | `packet-up` | Режим в клиентских ссылках |
| `REALITY_SPIDER_X` | `/` | spiderX для Reality |
| `REALITY_FALLBACK_TCP_PORT` | `44301` | Fallback TCP port |

### Shadowsocks

| Переменная | Default | Зачем |
|------------|---------|-------|
| `SHADOWSOCKS_PORT` | `8443` | Порт SS |
| `SHADOWSOCKS_METHOD` | `chacha20-ietf-poly1305` | Шифр |

Один пароль на весь сервер (не multi-user). Пароль хранится в `config/shadowsocks/` и ротируется при добавлении с `SS=1` / `PROTOCOL=shadowsocks`.

### Docker

| Переменная | Default | Зачем |
|------------|---------|-------|
| `XRAY_IMAGE` | `ghcr.io/xtls/xray-core:latest` | Образ Xray |

## Применение изменений

После правки `.env`:

```bash
make repair
```

Пересоздайте клиентские ссылки (`make links NAME=…`) если менялись dest/SNI/порты/ключи.
