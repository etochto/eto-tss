# Contributing

## Checks

Перед PR:

```bash
# shellcheck на новые/изменённые скрипты
shellcheck lib/*.sh scripts/*.sh tests/*.sh

# unit/smoke tests
bash tests/run.sh
```

## PR

- Одна логическая тема на PR.
- Не коммитьте `config/`, `data/`, `.env`, ключи и пароли.
- Публичный Makefile — короткий UX; legacy-скрипты остаются в `scripts/_legacy/`.
- Документация: правки дефолтов синхронизируйте с `lib/defaults.sh` и README.
