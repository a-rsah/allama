# Архитектура

Контракт продукта описан в [спецификации](specification.md). Этот документ фиксирует, где он реализован в текущем дереве.

## Runtime-компоненты

- `start.cmd` передаёт управление `app/start-local-ai.ps1` относительно каталога приложения.
- `app/start-local-ai.ps1` содержит минимальное консольное меню и вызывает actions.
- `app/actions/` реализует операции регистрации/редактирования/удаления модели, каталог/установку/выбор/обновление движка, запуск и синхронизацию.
- `app/lib/local-ai-state.psm1` определяет пути, начальный реестр, проверку схемы и атомарную запись.
- `app/lib/local-ai-engine-catalog.psm1` читает stable release, связанный build tag, варианты assets и проверяет загружаемые архивы.
- `connectors/<id>/connector.json` описывает адаптер; `sync-connectors.ps1` вызывает его операции.

## Хранение

`data/registry.json` — единственная постоянная база состояния. Реестр хранит кэш каталога, установленные варианты и выбор, модельные профили, connector ownership/status и defaults. Формат версии 1 создаётся при первом запуске; другие схемы завершаются ошибкой.

`data/staging/` содержит промежуточные engine assets и распаковку. `engines/<variant-id>/` содержит активные установленные файлы. Предыдущий build сохраняется под `data/backups/engines/`. Эти каталоги создаются рядом с приложением. В `data/` нет моделей и отдельного файла настроек.

Профили содержат абсолютные пути к GGUF. Файлы могут быть вне portable root и никогда не копируются при регистрации. Конфиг OpenCode остаётся внешним целевым файлом; его резервные копии Launcher хранятся внутри `data/backups/opencode/`.

## Engine release flow

Каталог начинается с GitHub `releases/latest`, принимает последний stable version-tag и читает его asset `nightly-tag.txt`. По полученному build tag запрашиваются binary assets. Список вариантов формируется из Windows x64 имён и не закреплён в коде. Runtime-companion assets связываются с вариантом.

Установка скачивает assets в app-local staging, сверяет опубликованные SHA-256 digest, распаковывает, проверяет `llama-server.exe --version`, затем обновляет variant directory и реестр. Для одного variant ID поддерживаются активный build и максимум один предыдущий backup. Сборку нельзя заменить, пока её сервер работает.

## Модельный lifecycle

`register-model.ps1` проверяет GGUF header и набор сегментов, строит профиль и сохраняет абсолютные пути. `update-model.ps1` меняет профиль/путь. `remove-model.ps1` снимает регистрацию, но не удаляет исходные файлы. Все три сначала сохраняют реестр, затем запускают sync coordinator.

`start-model.ps1` проверяет файлы, выбранный вариант и порт, запускает `llama-server.exe`, ждёт `/props` и передаёт актуальный context коннекторам. Сервер работает foreground-процессом дочернего PowerShell, остановка действия завершает сервер. OpenCode получает provider `local` с именем `Local`; селектор показывает модели как `Local / <displayName>`.

## Portable и релиз

Runtime state, engine downloads, staging, backups и атомарные temp-файлы находятся под portable root. Production actions не используют OS temp как fallback. `new-portable-release.ps1` собирает явный manifest в ZIP без обёртки; README и `docs/` исключены.

`docs/index.md` — вход в проектные документы. Архитектурные изменения фиксируются в `docs/decisions/`.
