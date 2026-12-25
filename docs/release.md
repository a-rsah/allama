# Подготовка portable-релиза

## Сборка архива

Из корня checkout запусти:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File New-PortableRelease.ps1
```

Скрипт создаёт `release/LocalAI-Launcher.zip` и sidecar `release/LocalAI-Launcher.zip.sha256` по явному manifest файлов. После распаковки `start.cmd`, `app/`, `connectors/` и `models/` находятся сразу в выбранной папке: дополнительной папки-обёртки нет. README и `docs/` в portable-архив не входят. Также исключены `.git`, локальный `data/`, GGUF, движки, тесты и локальные артефакты. Для другого пути передай `-OutputPath`; существующий файл скрипт не перезаписывает.

## Проверки

Перед передачей архива выполни [contract suite](testing.md) в Windows PowerShell 5.1 и PowerShell 7. Suite собирает ZIP, проверяет его состав, распаковывает в каталог с пробелами и проходит добавление/настройку/удаление модели на распакованной копии. Затем выполни ручные GPU-сценарии из `docs/testing.md` на целевой Windows-машине.
