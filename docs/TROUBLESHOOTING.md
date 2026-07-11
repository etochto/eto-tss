# Troubleshooting

Основной инструмент диагностики — `make doctor`. Он проверяет Docker/jq, контейнеры, `config.json`, Reality-ключи, listening-порты, routing (forward/NAT) и печатает IP-block heuristics.

```bash
make doctor
```

При FAIL по routing / host network:

```bash
sudo make repair
make doctor
```

Не используйте устаревшие `fix-*` / `diagnose-*` цели — они убраны из публичного Makefile.

## Типичные симптомы

| Симптом | Что смотреть |
|---------|--------------|
| Контейнер не запущен | `make doctor` → `make repair` / `make start` |
| Нет Reality inbounds / битые ключи | `make repair` (пересоберёт конфиг и ключи при необходимости) |
| Порт не слушает | doctor: Reality ports; firewall: `make ports ACTION=firewall` |
| Подключился, интернета нет | routing layer в doctor → `sudo make repair` |
| Клиент не достучится из РФ | чеклист IP-block ниже |

Логи: `make logs` или `make logs SERVICE=xray`.

## IP-block checklist

Запускайте с сети, где подозреваете блокировку (часто — РФ). Doctor печатает те же проверки с IP сервера.

```bash
# Подставьте IP и порты из make doctor / make ports
nc -vz <server-ip> 443          # Reality TCP
nc -vz <server-ip> 44321        # XHTTP
curl -vk --connect-timeout 5 https://<server-ip>/
```

| Наблюдение | Что делать |
|------------|------------|
| Другой VPS с той же конфигурацией работает, этот IP «мёртв» из РФ | Сменить VPS / IP |
| IP доступен, Reality обрывается ~15–20 KB | DPI → сменить `PROFILE` / dest / fingerprint / попробовать XHTTP |
| Только blacklist-репутация | Может всё ещё работать; не путать с hard-block |
| `accepted` в access.log, но у клиента нет интернета | Проблема на пути/DPI, не локальный NAT |

Без измерения со стороны клиента нельзя честно утверждать «IP заблокирован».

## После смены портов / профиля

```bash
# .env → PROFILE / REALITY_* / SHADOWSOCKS_*
make repair
make links NAME=etochto
make doctor
```
