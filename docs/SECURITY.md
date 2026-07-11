# Безопасность

## Host network

Контейнеры `xray` и `shadowsocks` работают с `network_mode: host`: слушают порты хоста напрямую, без Docker bridge NAT. Это упрощает Reality/SS и снижает лишние hop’ы, но означает:

- порты сервисов — это порты хоста;
- контейнеры видят сетевой стек хоста;
- нужны capabilities `NET_ADMIN` (и у Xray — `NET_BIND_SERVICE` для привилегированных портов).

Не публикуйте этот хост шире, чем нужно для TSS-клиентов.

## Root и sysctl

`make install` / `make repair` при наличии root или passwordless sudo применяют host network (`lib/host-network.sh`):

| Артефакт | Назначение |
|----------|------------|
| `/etc/sysctl.d/99-tss-forwarding.conf` | `ip_forward` |
| `/etc/sysctl.d/99-tss-bbr.conf` | TCP BBR |
| `/etc/sysctl.d/99-xray-unprivileged-ports.conf` | bind на порты ниже 1024 из непривилегированного контейнера |
| iptables NAT MASQUERADE | исходящий трафик клиентов (comment `TSS_SERVER`, если поддерживается) |
| UFW allow | порты Reality / XHTTP / Shadowsocks (если UFW активен) |

Без root install предупредит и предложит `sudo make repair`.

## Секреты

- Reality private/public keys — в `config/xray/`
- UUID пользователей — в `config/xray/config.json`
- Пароль Shadowsocks — один на сервер, в `config/shadowsocks/`

Не коммитьте `config/` и `data/` (см. `.gitignore`). `.env` тоже локальный.

## Что снимает uninstall

```bash
make uninstall                 # контейнеры + host network; config/data сохраняются
CONFIRM=yes make uninstall     # то же + wipe config/* и data/*
```

Удаляется / откатывается:

- Docker Compose stack (`compose down`);
- sysctl drop-in’ы TSS (`99-tss-forwarding`, `99-tss-bbr`, `99-xray-unprivileged-ports`);
- NAT MASQUERADE с comment `TSS_SERVER` (нужен root).

Не трогает: Docker/систему, UFW-правила (могут остаться allow), чужие iptables-правила без TSS-comment.

Полный wipe конфигов только при `CONFIRM=yes`.
