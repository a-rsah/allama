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
    "muted": { "terminal": "Gray", "previewColor": "#87909d" },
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
    "unavailable": { "label": "недоступна", "tone": "muted" },
    "installed": { "label": "установлена", "tone": "muted" },
    "selected": { "label": "выбрана", "tone": "success" },
    "missingFile": { "label": "файл не найден", "tone": "warning" }
  },
  "screens": {
    "home": { "navigationLabel": "Главный экран", "parentScreen": null },
    "models": { "title": "МОДЕЛИ", "navigationLabel": "Модели", "parentScreen": "home" },
    "profile": { "title": "ПРОФИЛЬ МОДЕЛИ", "navigationLabel": "Профиль модели", "parentScreen": "models" },
    "profileSettings": { "title": "ПРОФИЛЬ МОДЕЛИ", "navigationLabel": "Изменить профиль", "parentScreen": "profile" },
    "serverSettings": { "title": "ПАРАМЕТРЫ LLAMA-SERVER", "navigationLabel": "Настройки llama-server", "parentScreen": "profile" },
    "engine": { "title": "ДВИЖОК", "navigationLabel": "Движок", "parentScreen": "home" },
    "engineVariants": { "title": "ДВИЖОК", "navigationLabel": "Выбор сборки", "parentScreen": "engine" },
    "installed": { "title": "УСТАНОВЛЕННЫЕ СБОРКИ", "navigationLabel": "Установленные сборки", "parentScreen": "engine" },
    "installedBuild": { "title": "СБОРКА", "navigationLabel": "Сборка", "parentScreen": "installed" },
    "integrations": { "title": "ИНТЕГРАЦИИ", "navigationLabel": "Интеграции", "parentScreen": "home" },
    "updates": { "title": "ОБНОВЛЕНИЕ", "navigationLabel": "Обновление", "parentScreen": "home" },
    "serverConsole": { "title": "ЗАПУСК МОДЕЛИ", "navigationLabel": "Консоль модели", "parentScreen": "profile" },
    "downloadProgress": { "title": "ЗАГРУЗКА", "navigationLabel": "Прогресс скачивания", "parentScreens": ["engine", "updates"] }
  },
  "auxiliarySections": {
    "actions": "ДЕЙСТВИЯ"
  },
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
    "profileName": "Имя модели",
    "apiAlias": "API alias",
    "port": "Порт",
    "outputLimit": "Лимит вывода",
    "reasoning": "Reasoning",
    "modelPath": "Путь к GGUF",
    "gpuLayers": "GPU layers",
    "kvOffload": "KV offload",
    "cacheTypeK": "Тип K-кэша",
    "cacheTypeV": "Тип V-кэша",
    "autoFitMemory": "Автоподбор памяти (fit)",
    "autoFitGoal": "Цель автоподбора",
    "minimumFitContext": "Минимум контекста для fit",
    "parallelSlots": "Параллельные слоты",
    "jinjaTemplates": "Jinja шаблоны",
    "flashAttention": "Flash attention",
    "metrics": "Метрики",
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
