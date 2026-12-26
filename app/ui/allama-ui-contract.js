window.allamaUiContract = {
  "version": "1.0.1",
  "brand": "ALLAMA",
  "brandVersionSeparator": " · версия ",
  "layout": {
    "indent": 2,
    "separatorCharacter": "-",
    "separatorWidth": 60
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
  "screens": {
    "home": { "navigationLabel": "Главный экран" },
    "models": { "title": "МОДЕЛИ", "navigationLabel": "Модели и профили" },
    "profile": { "title": "ПРОФИЛЬ МОДЕЛИ", "navigationLabel": "Профиль модели" },
    "engine": { "title": "СБОРКИ ДВИЖКА", "navigationLabel": "Управлять сборками llama.cpp" },
    "installed": { "title": "УСТАНОВЛЕННЫЕ СБОРКИ", "navigationLabel": "Установленные сборки" },
    "integrations": { "title": "ИНТЕГРАЦИИ", "navigationLabel": "Интеграции" },
    "updates": { "title": "ОБНОВЛЕНИЯ ALLAMA", "navigationLabel": "Обновления Allama" }
  },
  "homeSections": {
    "models": "МОДЕЛИ",
    "system": "СИСТЕМА"
  },
  "auxiliarySections": {
    "actions": "ДЕЙСТВИЯ",
    "serverSettings": "ПАРАМЕТРЫ LLAMA-SERVER"
  },
  "notices": {
    "updateAvailable": {
      "marker": "[i]",
      "tone": "muted",
      "template": "Доступна новая версия {version}"
    }
  },
  "actions": {
    "addModel": "Добавить GGUF с диска",
    "startModel": "Запустить модель",
    "modelsAndProfiles": "Модели и профили",
    "manageEngineBuilds": "Управлять сборками llama.cpp",
    "syncApplications": "Синхронизировать приложения",
    "manageAppUpdates": "Обновления Allama",
    "checkAppUpdates": "Проверить обновления",
    "toggleAutoUpdateCheck": "Автоматическая проверка обновлений",
    "exit": "Выход",
    "back": "Назад",
    "editProfile": "Изменить профиль",
    "serverSettings": "Настройки llama-server",
    "removeProfile": "Удалить профиль",
    "installOrUpdateEngine": "Установить или обновить сборку",
    "manageInstalledEngines": "Управлять установленными сборками",
    "updateInstalledEngines": "Обновить установленные сборки",
    "selectActiveEngine": "Выбрать активную сборку",
    "showEngineDevices": "Показать устройства выбранной сборки",
    "syncOpenCode": "Синхронизировать OpenCode",
    "repairOpenCodeProvider": "Пересобрать provider Allama в OpenCode"
  }
};
