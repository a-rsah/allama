window.allamaPreviewFixtures = {
  fresh: {
    serverWebUiState: 'unknown',
    downloadProgress: { action: 'Загрузка', name: 'allama-1.3.2-windows-x64.zip', fraction: 0.54, detail: '44.0 MiB из 82.0 MiB' },
    updateAvailable: '1.0.2',
    updateCheckState: 'available',
    updateAutoCheck: true,
    updateChecked: 'сегодня, 10:30',
    serverOptions: { gpuLayers: 'auto', kvOffload: true, cacheTypeK: 'q8_0', cacheTypeV: 'q8_0', fit: true, fitTarget: 1024, fitContext: 4096, parallel: 1, jinja: true, flashAttention: 'auto', metrics: false },
    engine: null,
    engineBuild: null,
    installedEngines: [],
    catalog: 'v1.2.0 · build b13368',
    buildTag: 'b13368',
    variants: [
      { name: 'Windows x64 · CPU', state: 'доступна' },
      { name: 'Windows x64 · CUDA 12.4', state: 'доступна' },
      { name: 'Windows x64 · Vulkan', state: 'недоступна', reason: 'нет SHA-256 digest' }
    ],
    checked: 'сегодня, 10:30',
    models: [],
    connectors: [{ id: 'opencode', name: 'OpenCode', enabled: true, status: 'not-synced', lastError: null }]
  },
  ready: {
    serverWebUiState: 'available',
    downloadProgress: { action: 'Распаковка', name: 'llama-b13368-vulkan.zip', fraction: 0.78, detail: '118.4 MiB из 151.7 MiB' },
    updateAvailable: '1.0.2',
    updateCheckState: 'available',
    updateAutoCheck: true,
    updateChecked: 'сегодня, 10:30',
    serverOptions: { gpuLayers: 'auto', kvOffload: true, cacheTypeK: 'q8_0', cacheTypeV: 'q8_0', fit: true, fitTarget: 1024, fitContext: 4096, parallel: 1, jinja: true, flashAttention: 'auto', metrics: false },
    engine: 'Windows x64 · CUDA 12.4 · v1.2.0',
    engineBuild: { name: 'Windows x64 · CUDA 12.4', version: 'v1.2.0', buildTag: 'b13368' },
    installedEngines: [
      'Windows x64 · CUDA 12.4 · v1.2.0',
      'Windows x64 · Vulkan · v1.2.0'
    ],
    catalog: 'v1.2.0 · build b13368',
    buildTag: 'b13368',
    variants: [
      { name: 'Windows x64 · CPU', state: 'установлена' },
      { name: 'Windows x64 · CUDA 12.4', state: 'доступна' },
      { name: 'Windows x64 · Vulkan', state: 'недоступна', reason: 'нет SHA-256 digest' }
    ],
    checked: 'сегодня, 10:30',
    models: [
      { name: 'Qwen 2.5 14B Q4_K_M', file: 'Qwen2.5-14B-Instruct-Q4_K_M.gguf', apiAlias: 'qwen-2.5-14b-q4_k_m', port: 9932, state: 'доступна' },
      { name: 'Llama 3.1 8B Q5_K_M', file: 'Llama-3.1-8B-Instruct-Q5_K_M.gguf', apiAlias: 'llama-3.1-8b-q5_k_m', port: 9933, state: 'доступна' }
    ],
    connectors: [{ id: 'opencode', name: 'OpenCode', enabled: true, status: 'synced', lastError: null }]
  },
  issues: {
    serverWebUiState: 'missing',
    downloadProgress: { action: 'Загрузка', name: 'allama-1.3.2-windows-x64.zip', fraction: 0.14, detail: '11.5 MiB из 82.0 MiB' },
    updateAvailable: null,
    updateCheckState: 'error',
    updateAutoCheck: false,
    updateChecked: 'сегодня, 09:15',
    updateError: 'Не удалось подключиться к GitHub.',
    serverOptions: { gpuLayers: 'auto', kvOffload: false, cacheTypeK: 'q4_0', cacheTypeV: 'q4_0', fit: false, fitTarget: 1024, fitContext: 4096, parallel: 1, jinja: false, flashAttention: 'off', metrics: true },
    engine: 'Windows x64 · Vulkan · v1.2.0',
    engineBuild: { name: 'Windows x64 · Vulkan', version: 'v1.2.0', buildTag: 'b13368' },
    installedEngines: ['Windows x64 · Vulkan · v1.2.0'],
    catalog: 'v1.2.0 · build b13368',
    buildTag: 'b13368',
    variants: [
      { name: 'Windows x64 · CPU', state: 'установлена' },
      { name: 'Windows x64 · CUDA 12.4', state: 'доступна' },
      { name: 'Windows x64 · Vulkan', state: 'недоступна', reason: 'нет SHA-256 digest' }
    ],
    checked: 'сегодня, 10:30',
    models: [
      { name: 'Mistral Nemo 12B Q5_K_M', file: 'Mistral-Nemo-12B-Q5_K_M.gguf', apiAlias: 'mistral-nemo-12b-q5_k_m', port: 9932, state: 'файл не найден' }
    ],
    connectors: [{ id: 'opencode', name: 'OpenCode', enabled: true, status: 'needs-sync', lastError: 'Не удалось прочитать конфигурацию интеграции.' }]
  }
};

window.allamaServerConsolePreview = [
  { status: 'info', text: 'Запускаю сервер, загружаю модель и подбираю контекст...' },
  { status: 'warn', text: 'API-ключ не задан · CORS открыт для всех источников' },
  { status: 'ok', text: 'Модель готова · контекст 131072 токенов' },
  { status: 'ok', text: 'OpenCode: контекст 131072, вывод 8192 для nvidia-nemotron-3.5-bolt-e-4b-q4_k_xl.' },
  { kind: 'request', status: 'info', text: 'Запрос #42 · 128 ток. · сред. 15.8 ток/с' }
];
