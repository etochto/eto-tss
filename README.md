# ETO CHTO / TSS

![ETO CHTO / TSS](assets/tss-cover.webp)

Личный `<ЕТО ЧТО>` на Ubuntu 22.04+: **VLESS Reality** (основной) и **Shadowsocks** (запасной).

## Быстрый старт

```bash
git clone https://github.com/etochto/eto-tss.git
cd eto-tss
sudo make install
make user-add NAME=etochto
make links NAME=etochto
make doctor
```

`make install` при необходимости сам поставит Docker, Compose plugin, `jq`, `openssl`, `curl`, `unzip` (apt / get.docker.com). Нужен root или passwordless sudo.

Опционально перед установкой: `cp .env.example .env` и правки профиля/портов.

## Defaults (`PROFILE=russia`)

| Параметр | Значение |
|----------|----------|
| Reality fingerprint (uTLS) | `firefox` |
| Reality dest / SNI | `github.com` |
| Reality TCP port | `443` |
| XHTTP port | `44321` |
| Shadowsocks port | `8443` |
| Shadowsocks method | `chacha20-ietf-poly1305` |

Источник правды: `lib/defaults.sh`. Профиль `generic` и все переменные — в [docs/CONFIGURATION.md](docs/CONFIGURATION.md).

**Shadowsocks** — один общий пароль на сервер. При `SS=1` / `PROTOCOL=shadowsocks` пароль ротируется.

## Команды

| Команда | Назначение |
|---------|------------|
| `make user-add NAME=etochto` | Добавить пользователя (VLESS Reality) |
| `make users` | Список пользователей |
| `make links NAME=etochto` | Ссылки подключения |
| `make doctor` | Проверка здоровья |
| `make repair` | Починить конфиг и host network |
| `make uninstall` | Остановить и снять деплой |

Дополнительно: `make ports`, `make start` / `stop` / `restart`, `make logs`.

## Документация

- [Конфигурация](docs/CONFIGURATION.md)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
- [Безопасность](docs/SECURITY.md)
