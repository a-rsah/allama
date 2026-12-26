# Подготовка portable-релиза

Сборщик находится в `tools/`, вне portable payload. Из корня checkout запусти:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\new-portable-release.ps1
```

Для версионного артефакта укажи отдельный путь с номером версии из `app/ui/allama-ui-contract.js`, например `-OutputPath .\release\Allama-v1.0.0.zip`. Скрипт рядом создаст `.sha256`; не перезаписывай уже опубликованный архив.

Скрипт собирает `release/Allama.zip` и SHA-256 sidecar. Явный manifest включает только приложение, `app/`, `connectors/` и файлы запуска. После распаковки `start.cmd`, `app/` и `connectors/` лежат сразу в выбранном каталоге; ZIP не содержит дополнительной папки-обёртки.

Не включаются `README.md`, `docs/`, `tests/`, `.git/`, `data/`, `engines/` и локальные GGUF. `data/` и `engines/` создаются или наполняются уже в каталоге пользователя. Скрипт не перезаписывает существующий output ZIP.

После создания проверь содержимое ZIP и распаковку согласно [плану проверок](testing.md). Физическую работу GPU-сборки проверяй на целевой Windows-машине с соответствующим драйвером.
