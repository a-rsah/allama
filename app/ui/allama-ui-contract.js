window.allamaUiContract = {
  "version": "1.3.2",
  "brand": "ALLAMA",
  "brandVersionSeparator": " · версия ",
  "layout": {
    "indent": 2,
    "promptMarker": ">",
    "separatorCharacter": "-",
    "separatorWidth": 60,
    "detailLabelWidth": 10
  },
  "progress": {
    "filledCharacter": "#",
    "emptyCharacter": "-",
    "minimumBarWidth": 8,
    "preferredBarWidth": 20,
    "maximumBarWidth": 22,
    "tone": "accent"
  },
  "tones": {
    "accent": { "terminal": "Cyan", "previewColor": "#5ee4e2" },
    "separator": { "terminal": "DarkGray", "previewColor": "#87909d" },
    "text": { "terminal": "Gray", "previewColor": "#dddddd" },
    "muted": { "terminal": "DarkGray", "previewColor": "#87909d" },
    "active": { "terminal": "White", "previewColor": "#ffffff" },
    "action": { "terminal": "Yellow", "previewColor": "#f4d45c" },
    "success": { "terminal": "Green", "previewColor": "#52d66c" },
    "warning": { "terminal": "Yellow", "previewColor": "#f4d45c" },
    "error": { "terminal": "Red", "previewColor": "#ff7777" }
  },
  "statuses": {
    "ok": { "marker": "✓", "tone": "success" },
    "warn": { "marker": "⚠", "tone": "warning" },
    "off": { "marker": "○", "tone": "separator" },
    "info": { "marker": "●", "tone": "accent" },
    "error": { "marker": "×", "tone": "error" }
  },
  "homeStatusStates": {
    "modelsEmpty": "warn",
    "modelsReady": "ok",
    "modelsUnavailable": "warn",
    "modelsWaitingForEngine": "info",
    "engineReady": "ok",
    "engineUnavailable": "warn",
    "connectorsUnconfigured": "info",
    "connectorsDisabled": "off",
    "connectorsPending": "warn",
    "connectorsNeedsSync": "warn",
    "connectorsReady": "ok"
  },
  "listStates": {
    "available": { "label": "доступна", "tone": "muted" },
    "unavailable": { "label": "недоступна", "tone": "warning" },
    "installed": { "label": "установлена", "tone": "muted" },
    "selected": { "label": "выбрана", "tone": "success" },
    "missingFile": { "label": "файл не найден", "tone": "warning" }
  },
  "screens": {
    "home": { "navigationLabel": "Главный экран", "parentScreen": null },
    "models": { "title": "МОДЕЛИ", "navigationLabel": "Модели", "parentScreen": "home" },
    "registration": { "navigationLabel": "Добавление GGUF", "parentScreen": "models" },
    "profile": { "title": "ПРОФИЛЬ МОДЕЛИ", "navigationLabel": "Профиль модели", "parentScreen": "models" },
    "serverConsole": { "title": "ЗАПУСК МОДЕЛИ", "navigationLabel": "Консоль модели", "parentScreen": "profile" },
    "profileSettings": { "title": "ИЗМЕНИТЬ ПРОФИЛЬ", "navigationLabel": "Изменить профиль", "parentScreen": "profile" },
    "serverSettings": { "title": "ПАРАМЕТРЫ LLAMA-SERVER", "navigationLabel": "Настройки llama-server", "parentScreen": "profile" },
    "engine": { "title": "ДВИЖОК", "navigationLabel": "Движок", "parentScreen": "home" },
    "engineVariants": { "title": "ВЫБОР СБОРКИ", "navigationLabel": "Выбор сборки", "parentScreen": "engine" },
    "installed": { "title": "УСТАНОВЛЕННЫЕ СБОРКИ", "navigationLabel": "Установленные сборки", "parentScreen": "engine" },
    "installedBuild": { "title": "СБОРКА", "navigationLabel": "Сборка", "parentScreen": "installed" },
    "integrations": { "title": "ИНТЕГРАЦИИ", "navigationLabel": "Интеграции", "parentScreen": "home" },
    "updates": { "title": "ОБНОВЛЕНИЕ", "navigationLabel": "Обновление", "parentScreen": "home" },
    "removal": { "navigationLabel": "Удаление профиля", "parentScreen": "profile" },
    "repair": { "navigationLabel": "Восстановление OpenCode", "parentScreen": "integrations" },
    "installUpdate": { "navigationLabel": "Подтверждение установки", "parentScreen": "updates" },
    "downloadProgress": { "navigationLabel": "Загрузка и распаковка", "parentScreens": ["engineVariants", "installUpdate"] }
  },
  "profileFields": [
    { "field": "displayName", "label": "Имя модели", "prompt": "Новое имя (Enter — отмена)" },
    { "field": "apiAlias", "label": "API alias", "prompt": "Новый API alias (строчные буквы, цифры, . _ - · Enter — отмена)" },
    { "field": "port", "label": "Порт", "prompt": "Новый порт 1024–65535 (Enter — отмена)" },
    { "field": "outputLimit", "label": "Лимит вывода", "prompt": "Новый лимит вывода в токенах (Enter — отмена)" },
    { "field": "reasoning", "label": "Reasoning", "prompt": "Reasoning: auto, on или off (Enter — отмена)" },
    { "field": "primaryPath", "label": "Путь к GGUF", "prompt": "Полный путь к основному GGUF (Enter — отмена)" }
  ],
  "serverFields": [
    { "field": "gpuLayers", "label": "GPU layers" },
    { "field": "kvOffload", "label": "KV offload" },
    { "field": "cacheTypeK", "label": "Тип K-кэша" },
    { "field": "cacheTypeV", "label": "Тип V-кэша" },
    { "field": "fit", "label": "Автоподбор памяти (fit)" },
    { "field": "fitTarget", "label": "Цель автоподбора" },
    { "field": "fitContext", "label": "Минимум контекста для fit" },
    { "field": "parallel", "label": "Параллельные слоты" },
    { "field": "jinja", "label": "Jinja шаблоны" },
    { "field": "flashAttention", "label": "Flash attention" },
    { "field": "metrics", "label": "Метрики" }
  ],
  "notices": {
    "updateAvailable": {
      "marker": "●",
      "tone": "muted",
      "template": "Доступна новая версия {version}"
    }
  },
  "actions": {
    "addModel": "Добавить модель",
    "startModel": "Запустить модель",
    "modelsAndProfiles": "Модели",
    "manageEngineBuilds": "Движок",
    "manageIntegrations": "Интеграции",
    "manageAppUpdates": "Обновление",
    "checkAppUpdates": "Проверить обновления",
    "installAppUpdate": "Скачать и установить обновление",
    "toggleAutoUpdateCheck": "Автоматическая проверка обновлений",
    "exit": "Выход",
    "back": "Назад",
    "editProfile": "Изменить профиль",
    "serverSettings": "Настройки llama-server",
    "removeProfile": "Удалить профиль",
    "installOrUpdateEngine": "Установить или обновить сборку",
    "manageInstalledEngines": "Управлять установленными сборками",
    "updateInstalledEngines": "Обновить все установленные сборки",
    "updateEngineBuild": "Обновить сборку",
    "activateEngineBuild": "Сделать активной",
    "showEngineDevices": "Показать устройства сборки",
    "syncConnectors": "Синхронизировать коннекторы",
    "repairOpenCodeProvider": "Восстановить интеграцию OpenCode"
  }
};
