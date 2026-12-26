window.allamaPreviewFixtures = {
  fresh: {
    updateAvailable: '1.0.2',
    updateReleaseUrl: 'https://github.com/a-rsah/allama/releases/tag/v1.0.2',
    updateCheckState: 'available',
    updateAutoCheck: true,
    updateChecked: 'сегодня, 10:30',
    engine: null,
    installedEngines: [],
    catalog: 'v1.2.0 · build b13368',
    checked: 'сегодня, 10:30',
    models: [],
    connector: 'ещё не синхронизирован',
    error: null
  },
  ready: {
    updateAvailable: '1.0.2',
    updateReleaseUrl: 'https://github.com/a-rsah/allama/releases/tag/v1.0.2',
    updateCheckState: 'available',
    updateAutoCheck: true,
    updateChecked: 'сегодня, 10:30',
    engine: 'Windows x64 · CUDA 12.4 · v1.2.0',
    installedEngines: [
      'Windows x64 · CUDA 12.4 · v1.2.0',
      'Windows x64 · Vulkan · v1.2.0'
    ],
    catalog: 'v1.2.0 · build b13368',
    checked: 'сегодня, 10:30',
    models: [
      { name: 'Qwen 2.5 14B Q4_K_M', file: 'Qwen2.5-14B-Instruct-Q4_K_M.gguf', port: 9932, state: 'доступна' },
      { name: 'Llama 3.1 8B Q5_K_M', file: 'Llama-3.1-8B-Instruct-Q5_K_M.gguf', port: 9933, state: 'доступна' }
    ],
    connector: 'синхронизирован',
    error: null
  },
  issues: {
    updateAvailable: null,
    updateCheckState: 'error',
    updateAutoCheck: false,
    updateChecked: 'сегодня, 09:15',
    updateError: 'Не удалось подключиться к GitHub.',
    engine: 'Windows x64 · Vulkan · v1.2.0',
    installedEngines: ['Windows x64 · Vulkan · v1.2.0'],
    catalog: 'v1.2.0 · build b13368',
    checked: 'сегодня, 10:30',
    models: [
      { name: 'Mistral Nemo 12B Q5_K_M', file: 'Mistral-Nemo-12B-Q5_K_M.gguf', port: 9932, state: 'файл не найден' }
    ],
    connector: 'нужна синхронизация',
    error: 'OpenCode недоступен: проверь путь к конфигурации.'
  }
};
