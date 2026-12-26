# Подготовка portable-релиза

Из корня checkout запусти:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\new-portable-release.ps1
```

Для версионного артефакта укажи отдельный путь, например `-OutputPath .\release\LocalAI-Launcher-v0.2.4.zip`. Скрипт рядом создаст `.sha256`; не перезаписывай уже опубликованный архив.

Скрипт собирает `release/LocalAI-Launcher.zip` и SHA-256 sidecar. Явный manifest включает только launcher, `app/`, `connectors/` и файлы запуска. После распаковки `start.cmd`, `app/` и `connectors/` лежат сразу в выбранном каталоге; ZIP не содержит дополнительной папки-обёртки.

Не включаются `README.md`, `docs/`, `tests/`, `.git/`, `data/`, `engines/` и локальные GGUF. `data/` и `engines/` создаются или наполняются уже в каталоге пользователя. Скрипт не перезаписывает существующий output ZIP.

После создания проверь содержимое ZIP и распаковку согласно [плану проверок](testing.md). Физическую работу GPU-сборки проверяй на целевой Windows-машине с соответствующим драйвером.
