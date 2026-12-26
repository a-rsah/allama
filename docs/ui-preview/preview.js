const fixtures = window.allamaPreviewFixtures;
const contract = window.allamaUiContract;
const uiRenderer = window.allamaUiRenderer;
const screenNames = Object.fromEntries(Object.entries(contract.screens).map(([id, screen]) => [id, screen.navigationLabel]));

let activeScreen = 'home';
const scenarioSelect = document.querySelector('#scenario');
const screenNavigation = document.querySelector('#screens');
const terminal = document.querySelector('#terminal');

function escapeHtml(value) {
  return uiRenderer.escapeHtml(value);
}

function line(marker, text, tone = 'dim', textTone) {
  return uiRenderer.line(contract, marker, text, tone, textTone);
}

function render() {
  uiRenderer.applyTheme(contract);
  const fixture = fixtures[scenarioSelect.value];
  screenNavigation.innerHTML = Object.entries(screenNames)
    .map(([id, name]) => `<button type="button" data-screen="${id}" ${id === activeScreen ? 'aria-current="page"' : ''}>${escapeHtml(name)}</button>`)
    .join('');

  terminal.innerHTML = renderScreen(activeScreen, fixture);
}

function renderScreen(screen, fixture) {
  const rows = [];

  if (screen === 'home') {
    rows.push(...uiRenderer.brandHeader(contract));
    if (fixture.updateAvailable) rows.push(uiRenderer.notice(contract, 'updateAvailable', { version: fixture.updateAvailable }));

    rows.push(line(fixture.engine ? '[ok]' : '[!]', `Движок: ${fixture.engine || 'не выбран'}`, fixture.engine ? 'green' : 'yellow', 'dim'));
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
    rows.push(line(modelMarker, `Модели: ${modelSummary}`, modelTone, 'dim'));

    const connectorMarker = fixture.error ? '[!]' : fixture.connector === 'синхронизирован' ? '[ok]' : '[i]';
    const connectorTone = fixture.error ? 'yellow' : fixture.connector === 'синхронизирован' ? 'green' : 'dim';
    rows.push(line(connectorMarker, `OpenCode: ${fixture.connector}`, connectorTone, 'dim'));
    if (fixture.error) rows.push(line('', `Причина: ${fixture.error}`, 'dim'));

    rows.push(
      '',
      ...uiRenderer.sectionHeading(contract, contract.homeSections.models),
      line('[1]', contract.actions.addModel, 'yellow'),
      line('[2]', contract.actions.startModel, 'yellow'),
      line('[3]', contract.actions.modelsAndProfiles, 'yellow'),
      '',
      ...uiRenderer.sectionHeading(contract, contract.homeSections.system),
      line('[4]', contract.actions.manageEngineBuilds, 'yellow'),
      line('[5]', contract.actions.syncApplications, 'yellow'),
      line('[6]', contract.actions.manageAppUpdates, 'yellow'),
      line('[0]', contract.actions.exit, 'dim'),
      '',
      line('>', 'Выбери действие', 'cyan')
    );
  } else if (screen === 'models') {
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.models.title));
    if (!fixture.models.length) rows.push(line('[i]', 'Моделей пока нет.', 'dim'));
    fixture.models.forEach((model, index) => {
      const tone = model.state === 'доступна' ? 'green' : 'red';
      rows.push(line(`[${index + 1}]`, `${model.name}  [${model.state}]`, tone));
      rows.push(line('', `${model.file} · порт ${model.port}`, 'dim'));
    });
    rows.push(
      '',
      line(`[${fixture.models.length + 1}]`, contract.actions.addModel, 'yellow'),
      line('[0]', contract.actions.back, 'dim'),
      '',
      line('>', 'Выбери модель или действие', 'cyan')
    );
  } else if (screen === 'profile') {
    const model = fixture.models[0];
    rows.push(...uiRenderer.sectionHeading(contract, `${contract.screens.profile.title}${model ? `: ${model.name}` : ''}`));
    if (!model) {
      rows.push(line('[i]', 'Нет зарегистрированных моделей.', 'dim'), '', line('[1]', contract.actions.addModel, 'yellow'), line('[0]', contract.actions.back, 'dim'));
    } else {
      const fileTone = model.state === 'доступна' ? 'green' : 'red';
      rows.push(
        line('GGUF', `${model.file} [${model.state}]`, fileTone),
        line('API', `alias: ${model.name.toLowerCase().replaceAll(' ', '-')} · порт: ${model.port}`, 'dim'),
        line('Вывод', '8192 токенов', 'dim'),
        line('Reasoning', 'auto', 'dim'),
        '',
        line('[1]', contract.actions.startModel, 'yellow'),
        line('[2]', contract.actions.editProfile, 'yellow'),
        line('[3]', contract.actions.serverSettings, 'yellow'),
        line('[4]', contract.actions.removeProfile, 'yellow'),
        line('[0]', contract.actions.back, 'dim'),
        '',
        line('>', 'Выбери действие', 'cyan')
      );
    }
  } else if (screen === 'engine') {
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.engine.title));
    rows.push(line('Каталог', fixture.catalog, 'dim'), line('Проверен', fixture.checked, 'dim'), '');
    if (!fixture.installedEngines.length) rows.push(line('Сборки', 'не установлены', 'dim'));
    else fixture.installedEngines.forEach(build => {
      const selected = build === fixture.engine;
      rows.push(line(selected ? '[выбрана]' : '[установлена]', build, selected ? 'green' : 'dim'));
    });
    rows.push('', line('[1]', contract.actions.installOrUpdateEngine, 'yellow'));
    if (fixture.installedEngines.length) rows.push(line('[2]', contract.actions.manageInstalledEngines, 'yellow'));
    rows.push(line('[0]', contract.actions.back, 'dim'), '', line('>', 'Выбери действие', 'cyan'));
  } else if (screen === 'installed') {
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.installed.title));
    if (!fixture.installedEngines.length) rows.push(line('[i]', 'Установленных сборок пока нет.', 'dim'));
    else fixture.installedEngines.forEach(build => {
      const selected = build === fixture.engine;
      rows.push(line(selected ? '[выбрана]' : '[установлена]', build, selected ? 'green' : 'dim'));
    });
    rows.push('', line('[1]', contract.actions.updateInstalledEngines, 'yellow'));
    if (fixture.installedEngines.length > 1) rows.push(line('[2]', contract.actions.selectActiveEngine, 'yellow'));
    if (fixture.engine) rows.push(line(fixture.installedEngines.length > 1 ? '[3]' : '[2]', contract.actions.showEngineDevices, 'yellow'));
    rows.push(line('[0]', contract.actions.back, 'dim'), '', line('>', 'Выбери действие', 'cyan'));
  } else if (screen === 'integrations') {
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.integrations.title));
    const connectorMarker = fixture.error ? '[!]' : fixture.connector === 'синхронизирован' ? '[ok]' : '[i]';
    const connectorTone = fixture.error ? 'yellow' : fixture.connector === 'синхронизирован' ? 'green' : 'dim';
    rows.push(line(connectorMarker, `OpenCode: ${fixture.connector}`, connectorTone, 'dim'));
    if (fixture.error) rows.push(line('', `Причина: ${fixture.error}`, 'dim'));
    rows.push('', line('[1]', contract.actions.syncOpenCode, 'yellow'), line('[0]', contract.actions.back, 'dim'), '', line('>', 'Выбери действие', 'cyan'));
  } else if (screen === 'updates') {
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.updates.title));
    if (fixture.updateAvailable) {
      rows.push(line('[!]', `Доступна версия ${fixture.updateAvailable}.`, 'yellow', 'dim'));
      rows.push(line('', `Релиз: ${fixture.updateReleaseUrl}`, 'dim'));
    } else if (fixture.updateCheckState === 'error') {
      rows.push(line('[!]', 'Не удалось получить актуальный статус обновлений.', 'yellow', 'dim'));
      if (fixture.updateError) rows.push(line('', `Причина: ${fixture.updateError}`, 'dim'));
    } else {
      rows.push(line('[i]', `Установлена последняя проверенная версия ${contract.version}.`, 'dim'));
    }
    rows.push(line('', `Последняя проверка: ${fixture.updateChecked || 'ещё не выполнялась'}`, 'dim'));
    rows.push('', line('[1]', contract.actions.checkAppUpdates, 'yellow'));
    rows.push(line('[2]', `${contract.actions.toggleAutoUpdateCheck}  ${fixture.updateAutoCheck ? 'включена' : 'выключена'}`, 'yellow'));
    rows.push(line('[0]', contract.actions.back, 'dim'), '', line('>', 'Выбери действие', 'cyan'));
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
