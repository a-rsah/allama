const fixtures = window.launcherPreviewFixtures;
const screenNames = {
  home: 'Главный экран',
  models: 'Модели',
  profile: 'Профиль модели',
  engine: 'Сборки движка',
  installed: 'Установленные сборки',
  integrations: 'Интеграции'
};

let activeScreen = 'home';
const scenarioSelect = document.querySelector('#scenario');
const screenNavigation = document.querySelector('#screens');
const terminal = document.querySelector('#terminal');

function escapeHtml(value) {
  return String(value).replace(/[&<>"']/g, character => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;'
  })[character]);
}

function line(marker, text, tone = 'dim') {
  return `  <span class="${tone}">${escapeHtml(marker)}</span> ${escapeHtml(text)}`;
}

function render() {
  const fixture = fixtures[scenarioSelect.value];
  screenNavigation.innerHTML = Object.entries(screenNames)
    .map(([id, name]) => `<button type="button" data-screen="${id}" ${id === activeScreen ? 'aria-current="page"' : ''}>${escapeHtml(name)}</button>`)
    .join('');

  terminal.innerHTML = renderScreen(activeScreen, fixture);
}

function renderScreen(screen, fixture) {
  const rows = [];

  if (screen === 'home') {
    rows.push(
      '<span class="cyan">  +----------------------------------------------------------+</span>',
      '<span class="cyan">  | LOCAL AI LAUNCHER                                        |</span>',
      '<span class="dim">  | GGUF  /  llama.cpp  /  OpenCode                          |</span>',
      '<span class="cyan">  +----------------------------------------------------------+</span>',
      ''
    );

    rows.push(line(fixture.engine ? '[ok]' : '[!]', `Движок: ${fixture.engine || 'не выбран'}`, fixture.engine ? 'green' : 'yellow'));
    const availableModels = fixture.models.filter(model => model.state === 'доступна').length;
    let modelMarker = '[i]';
    let modelTone = 'dim';
    let modelSummary = 'пока нет зарегистрированных GGUF';
    if (fixture.models.length > 0) {
      if (availableModels < fixture.models.length) {
        modelMarker = '[!]';
        modelTone = 'yellow';
        modelSummary = fixture.engine
          ? `${availableModels} из ${fixture.models.length} готовы к запуску; проверь остальные GGUF`
          : `${availableModels} из ${fixture.models.length} с доступными файлами; у остальных GGUF не найден`;
      } else if (fixture.engine) {
        modelMarker = '[ok]';
        modelTone = 'green';
        modelSummary = `${availableModels} из ${fixture.models.length} готовы к запуску`;
      } else {
        modelSummary = `${availableModels} из ${fixture.models.length} с доступными файлами; выбери движок`;
      }
    }
    rows.push(line(modelMarker, `Модели: ${modelSummary}`, modelTone));

    const connectorMarker = fixture.error ? '[!]' : fixture.connector === 'синхронизирован' ? '[ok]' : '[i]';
    const connectorTone = fixture.error ? 'yellow' : fixture.connector === 'синхронизирован' ? 'green' : 'dim';
    rows.push(line(connectorMarker, `OpenCode: ${fixture.connector}`, connectorTone));
    if (fixture.error) rows.push(line('', `Причина: ${fixture.error}`, 'dim'));

    rows.push(
      '',
      '<span class="cyan">  &gt; МОДЕЛИ</span>',
      line('[1]', 'Добавить GGUF с диска', 'yellow'),
      line('[2]', 'Запустить модель', 'yellow'),
      line('[3]', 'Модели и профили', 'yellow'),
      '',
      '<span class="cyan">  &gt; СИСТЕМА</span>',
      line('[4]', 'Сборки llama.cpp', 'yellow'),
      line('[5]', 'Интеграции', 'yellow'),
      line('[0]', 'Выход', 'dim'),
      '',
      line('>', 'Выбери действие', 'cyan')
    );
  } else if (screen === 'models') {
    rows.push('<span class="cyan">  &gt; МОДЕЛИ</span>', '<span class="dim">  ------------------------------------------------------------</span>');
    if (!fixture.models.length) rows.push(line('[i]', 'Моделей пока нет.', 'dim'));
    fixture.models.forEach((model, index) => {
      const tone = model.state === 'доступна' ? 'green' : 'red';
      rows.push(line(`[${index + 1}]`, `${model.name}  [${model.state}]`, tone));
      rows.push(line('', `${model.file} · порт ${model.port}`, 'dim'));
    });
    rows.push(
      '',
      line(`[${fixture.models.length + 1}]`, 'Добавить GGUF с диска', 'yellow'),
      line('[0]', 'Назад', 'dim'),
      '',
      line('>', 'Выбери модель или действие', 'cyan')
    );
  } else if (screen === 'profile') {
    const model = fixture.models[0];
    rows.push(`<span class="cyan">  &gt; ПРОФИЛЬ МОДЕЛИ${model ? `: ${escapeHtml(model.name)}` : ''}</span>`, '<span class="dim">  ------------------------------------------------------------</span>');
    if (!model) {
      rows.push(line('[i]', 'Нет зарегистрированных моделей.', 'dim'), '', line('[1]', 'Добавить GGUF с диска', 'yellow'), line('[0]', 'Назад', 'dim'));
    } else {
      const fileTone = model.state === 'доступна' ? 'green' : 'red';
      rows.push(
        line('GGUF', `${model.file} [${model.state}]`, fileTone),
        line('API', `alias: ${model.name.toLowerCase().replaceAll(' ', '-')} · порт: ${model.port}`, 'dim'),
        line('Вывод', '8192 токенов', 'dim'),
        line('Reasoning', 'auto', 'dim'),
        '',
        line('[1]', 'Запустить модель', 'yellow'),
        line('[2]', 'Изменить профиль', 'yellow'),
        line('[3]', 'Настройки llama-server', 'yellow'),
        line('[4]', 'Удалить профиль', 'yellow'),
        line('[0]', 'Назад', 'dim'),
        '',
        line('>', 'Выбери действие', 'cyan')
      );
    }
  } else if (screen === 'engine') {
    rows.push('<span class="cyan">  &gt; СБОРКИ ДВИЖКА</span>', '<span class="dim">  ------------------------------------------------------------</span>');
    rows.push(line('Каталог', fixture.catalog, 'dim'), line('Проверен', fixture.checked, 'dim'), '');
    if (!fixture.installedEngines.length) rows.push(line('Сборки', 'не установлены', 'dim'));
    else fixture.installedEngines.forEach(build => {
      const selected = build === fixture.engine;
      rows.push(line(selected ? '[выбрана]' : '[установлена]', build, selected ? 'green' : 'dim'));
    });
    rows.push('', line('[1]', 'Установить или обновить сборку', 'yellow'));
    if (fixture.installedEngines.length) rows.push(line('[2]', 'Управлять установленными сборками', 'yellow'));
    rows.push(line('[0]', 'Назад', 'dim'), '', line('>', 'Выбери действие', 'cyan'));
  } else if (screen === 'installed') {
    rows.push('<span class="cyan">  &gt; УСТАНОВЛЕННЫЕ СБОРКИ</span>', '<span class="dim">  ------------------------------------------------------------</span>');
    if (!fixture.installedEngines.length) rows.push(line('[i]', 'Установленных сборок пока нет.', 'dim'));
    else fixture.installedEngines.forEach(build => {
      const selected = build === fixture.engine;
      rows.push(line(selected ? '[выбрана]' : '[установлена]', build, selected ? 'green' : 'dim'));
    });
    rows.push('', line('[1]', 'Обновить установленные сборки', 'yellow'));
    if (fixture.installedEngines.length > 1) rows.push(line('[2]', 'Выбрать активную сборку', 'yellow'));
    if (fixture.engine) rows.push(line(fixture.installedEngines.length > 1 ? '[3]' : '[2]', 'Показать устройства выбранной сборки', 'yellow'));
    rows.push(line('[0]', 'Назад', 'dim'), '', line('>', 'Выбери действие', 'cyan'));
  } else {
    rows.push('<span class="cyan">  &gt; ИНТЕГРАЦИИ</span>', '<span class="dim">  ------------------------------------------------------------</span>');
    const connectorMarker = fixture.error ? '[!]' : fixture.connector === 'синхронизирован' ? '[ok]' : '[i]';
    const connectorTone = fixture.error ? 'yellow' : fixture.connector === 'синхронизирован' ? 'green' : 'dim';
    rows.push(line(connectorMarker, `OpenCode: ${fixture.connector}`, connectorTone));
    if (fixture.error) rows.push(line('', `Причина: ${fixture.error}`, 'dim'));
    rows.push('', line('[1]', 'Синхронизировать OpenCode', 'yellow'), line('[0]', 'Назад', 'dim'), '', line('>', 'Выбери действие', 'cyan'));
  }

  return rows.join('\n');
}

screenNavigation.addEventListener('click', event => {
  const button = event.target.closest('button[data-screen]');
  if (!button) return;
  activeScreen = button.dataset.screen;
  render();
});

scenarioSelect.addEventListener('change', render);
render();
