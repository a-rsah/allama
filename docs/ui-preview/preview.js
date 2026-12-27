const fixtures = window.allamaPreviewFixtures;
const contract = window.allamaUiContract;
const uiRenderer = window.allamaUiRenderer;

let activeScreen = 'home';
let activePath = ['home'];
const scenarioSelect = document.querySelector('#scenario');
const screenNavigation = document.querySelector('#screens');
const screenPath = document.querySelector('#screen-path');
const terminal = document.querySelector('#terminal');

function escapeHtml(value) {
  return uiRenderer.escapeHtml(value);
}

function line(marker, text, tone = 'dim', textTone) {
  return uiRenderer.line(contract, marker, text, tone, textTone);
}

function menu(key, label, hint = '', muted = false) {
  return uiRenderer.menuItem(contract, key, label, hint, muted);
}

function getScreenLabel(screenId, fixture) {
  const screen = contract.screens[screenId];
  if (screenId === 'profile' && fixture.models[0]) return `${screen.navigationLabel}: ${fixture.models[0].name}`;
  if (screenId === 'installedBuild' && fixture.engineBuild) return `${screen.navigationLabel}: ${fixture.engineBuild.name} · ${fixture.engineBuild.version}`;
  return screen.navigationLabel;
}

function getScreenPath(pathIds, fixture) {
  return pathIds.map(screenId => getScreenLabel(screenId, fixture));
}

function renderScreenTree(screenId, parentPath, parentEnabled, fixture) {
  const screen = contract.screens[screenId];
  const path = [...parentPath, screenId];
  const requiresModel = ['profile','profileSettings','serverSettings','serverConsole'].includes(screenId);
  const requiresInstalledBuild = ['installed','installedBuild'].includes(screenId);
  const enabled = parentEnabled && (!requiresModel || fixture.models.length > 0) && (!requiresInstalledBuild || fixture.installedEngines.length > 0);
  const children = Object.entries(contract.screens)
    .filter(([, child]) => child.parentScreen === screenId || (child.parentScreens || []).includes(screenId))
    .map(([childId]) => renderScreenTree(childId, path, enabled, fixture))
    .join('');
  const selected = path.join('/') === activePath.join('/');
  const disabled = enabled ? '' : ' disabled aria-disabled="true"';
  const hint = !enabled && requiresModel ? ' title="Сначала добавь модель и выбери её в разделе «Модели»"' : '';
  const buildHint = !enabled && requiresInstalledBuild ? ' title="Сначала установи сборку через раздел «Движок»"' : '';
  return `<div class="screen-node"><button type="button" data-screen="${screenId}" data-path="${path.join('/')}"${selected ? ' aria-current="page"' : ''}${disabled}${hint}${buildHint}>${escapeHtml(getScreenLabel(screenId, fixture))}</button>${children ? `<div class="screen-children">${children}</div>` : ''}</div>`;
}

function render() {
  uiRenderer.applyTheme(contract);
  const fixture = fixtures[scenarioSelect.value];
  if (!fixture.models.length && ['profile','profileSettings','serverSettings','serverConsole'].includes(activeScreen)) {
    activeScreen = 'models';
    activePath = ['home','models'];
  }
  if (!fixture.installedEngines.length && ['installed','installedBuild'].includes(activeScreen)) {
    activeScreen = 'engine';
    activePath = ['home','engine'];
  }
  screenNavigation.innerHTML = Object.entries(contract.screens)
    .filter(([, screen]) => screen.parentScreen === null)
    .map(([id]) => renderScreenTree(id, [], true, fixture))
    .join('');
  screenPath.textContent = getScreenPath(activePath, fixture).join(' › ');
  terminal.innerHTML = renderScreen(activeScreen, fixture);
}

function renderScreen(screen, fixture) {
  const rows = [];

  if (screen === 'home') {
    rows.push(...uiRenderer.brandHeader(contract));
    if (fixture.updateAvailable) rows.push(uiRenderer.notice(contract, 'updateAvailable', { version: fixture.updateAvailable }));

    const availableModels = fixture.models.filter(model => model.state === 'доступна').length;
    let modelStatus = contract.homeStatusStates.modelsEmpty;
    let modelSummary = 'пока нет зарегистрированных GGUF';
    if (fixture.models.length > 0) {
      if (availableModels < fixture.models.length) {
        modelStatus = contract.homeStatusStates.modelsUnavailable;
        modelSummary = fixture.engine
          ? `${availableModels} из ${fixture.models.length} готовы к запуску; проверь остальные GGUF`
          : `${availableModels} из ${fixture.models.length} с доступными файлами; у остальных GGUF не найден`;
      } else if (fixture.engine) {
        modelStatus = contract.homeStatusStates.modelsReady;
        modelSummary = `${availableModels} из ${fixture.models.length} готовы к запуску`;
      } else {
        modelStatus = contract.homeStatusStates.modelsWaitingForEngine;
        modelSummary = `${availableModels} из ${fixture.models.length} с доступными файлами; выбери движок`;
      }
    }
    rows.push(uiRenderer.status(contract, modelStatus, `Модели: ${modelSummary}`));
    rows.push(uiRenderer.status(contract, fixture.engine ? contract.homeStatusStates.engineReady : contract.homeStatusStates.engineUnavailable, `Движок: ${fixture.engine || 'не выбран'}`));

    const enabledConnectors = fixture.connectors.filter(connector => connector.enabled);
    const needsSync = enabledConnectors.filter(connector => connector.status === 'needs-sync');
    let connectorStatus = contract.homeStatusStates.connectorsUnconfigured;
    let connectorSummary = 'Коннекторы: ещё не настроены';
    if (enabledConnectors.length) {
      if (needsSync.length) {
        connectorStatus = contract.homeStatusStates.connectorsNeedsSync;
        connectorSummary = `Коннекторы: нужна синхронизация (${needsSync.length} из ${enabledConnectors.length})`;
      } else if (enabledConnectors.every(connector => connector.status === 'synced')) {
        connectorStatus = contract.homeStatusStates.connectorsReady;
        connectorSummary = `Коннекторы: синхронизированы (${enabledConnectors.length})`;
      } else {
        connectorStatus = contract.homeStatusStates.connectorsPending;
        connectorSummary = `Коннекторы: ожидают синхронизации (${enabledConnectors.length})`;
      }
    } else if (fixture.connectors.length) {
      connectorStatus = contract.homeStatusStates.connectorsDisabled;
      connectorSummary = 'Коннекторы: все выключены';
    }
    rows.push(uiRenderer.status(contract, connectorStatus, connectorSummary));

    rows.push(
      '',
      menu('1', contract.actions.modelsAndProfiles),
      menu('2', contract.actions.manageEngineBuilds),
      menu('3', contract.actions.manageIntegrations),
      menu('4', contract.actions.manageAppUpdates),
      menu('0', contract.actions.exit, '', true),
      '',
      uiRenderer.prompt(contract, 'Выбери действие')
    );
  } else if (screen === 'models') {
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.models.title));
    if (!fixture.models.length) {
      rows.push(uiRenderer.status(contract, 'info', 'Моделей пока нет.'), '');
    }
    rows.push(menu('1', contract.actions.addModel));
    fixture.models.forEach((model, index) => {
      rows.push(uiRenderer.listItem(contract, index + 2, model.name, model.state === 'доступна' ? 'available' : 'missingFile', true));
    });
    rows.push(menu('0', contract.actions.back, '', true), '', uiRenderer.prompt(contract, 'Выбери модель или действие'));
  } else if (screen === 'profile') {
    const model = fixture.models[0];
    rows.push(...uiRenderer.sectionHeading(contract, `${contract.screens.profile.title}${model ? `: ${model.name}` : ''}`));
    if (!model) {
      rows.push(uiRenderer.status(contract, 'warn', 'В этом сценарии нет выбранной модели. Открой раздел «Модели».'));
    } else {
      rows.push(
        uiRenderer.detail(contract, 'GGUF', `${model.file} · ${model.state}`),
        uiRenderer.detail(contract, 'API alias', `${model.apiAlias} · порт ${model.port}`),
        line('Вывод', '8192 токенов', 'dim'),
        line('Reasoning', 'auto', 'dim'),
        '',
        menu('1', contract.actions.startModel),
        menu('2', contract.actions.editProfile),
        menu('3', contract.actions.serverSettings),
        menu('4', contract.actions.removeProfile, 'GGUF останутся на диске'),
        menu('0', contract.actions.back, '', true),
        '',
        uiRenderer.prompt(contract, 'Выбери действие')
      );
    }
  } else if (screen === 'profileSettings') {
    const model = fixture.models[0];
    rows.push(...uiRenderer.sectionHeading(contract, `${contract.screens.profileSettings.title}${model ? `: ${model.name}` : ''}`));
    if (!model) {
      rows.push(uiRenderer.status(contract, 'warn', 'В этом сценарии нет выбранной модели. Открой раздел «Модели».'));
    } else {
      rows.push(
        menu('1', contract.actions.profileName, model.name),
        menu('2', contract.actions.apiAlias, model.name.toLowerCase().replaceAll(' ', '-')),
        menu('3', contract.actions.port, String(model.port)),
        menu('4', contract.actions.outputLimit, '8192 токенов'),
        menu('5', contract.actions.reasoning, 'auto'),
        menu('6', contract.actions.modelPath, model.file),
        menu('0', contract.actions.back, '', true),
        '',
        uiRenderer.prompt(contract, 'Выбери поле (Enter — назад)')
      );
    }
  } else if (screen === 'serverSettings') {
    const options = fixture.serverOptions;
    rows.push(...uiRenderer.sectionHeading(contract, `${contract.screens.serverSettings.title}${fixture.models[0] ? `: ${fixture.models[0].name}` : ''}`));
    if (!fixture.models[0]) rows.push(uiRenderer.status(contract, 'info', 'Моделей пока нет'));
    else {
      rows.push(
        menu('1', contract.actions.gpuLayers, `текущее: ${options.gpuLayers}; auto зависит от сборки`),
        menu('2', contract.actions.kvOffload, options.kvOffload ? 'включён' : 'выключен'),
        menu('3', contract.actions.cacheTypeK, `текущее: ${options.cacheTypeK}`),
        menu('4', contract.actions.cacheTypeV, `текущее: ${options.cacheTypeV}`),
        menu('5', contract.actions.autoFitMemory, options.fit ? 'включён' : 'выключен'),
        menu('6', contract.actions.autoFitGoal, `текущее: ${options.fitTarget} MiB`),
        menu('7', contract.actions.minimumFitContext, `текущее: ${options.fitContext} токенов`),
        menu('8', contract.actions.parallelSlots, `текущее: ${options.parallel}`),
        menu('9', contract.actions.jinjaTemplates, options.jinja ? 'включены' : 'выключены'),
        menu('10', contract.actions.flashAttention, `текущее: ${options.flashAttention}`),
        menu('11', contract.actions.metrics, options.metrics ? 'включены' : 'выключены')
      );
    }
    rows.push(menu('0', contract.actions.back, '', true), '', uiRenderer.prompt(contract, fixture.models[0] ? 'Выбери параметр' : 'Выбери действие'));
  } else if (screen === 'engine') {
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.engine.title));
    rows.push(uiRenderer.detail(contract, 'Каталог', fixture.catalog), uiRenderer.detail(contract, 'Проверен', fixture.checked), '');
    if (!fixture.installedEngines.length) rows.push(uiRenderer.status(contract, 'info', 'Установленные сборки ещё не добавлены.'));
    else if (fixture.engine) rows.push(uiRenderer.status(contract, 'ok', `Активная сборка: ${fixture.engine}`));
    else rows.push(uiRenderer.status(contract, 'warn', `Установлено сборок: ${fixture.installedEngines.length} · активная сборка не выбрана`));
    rows.push('', menu('1', contract.actions.installOrUpdateEngine));
    if (fixture.installedEngines.length) rows.push(menu('2', contract.actions.manageInstalledEngines));
    rows.push(menu('0', contract.actions.back, '', true), '', uiRenderer.prompt(contract, 'Выбери действие'));
  } else if (screen === 'engineVariants') {
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.engineVariants.title));
    rows.push(uiRenderer.detail(contract, 'Каталог', fixture.catalog), '');
    fixture.variants.forEach((variant, index) => {
      const stateName = variant.state === 'недоступна' ? 'unavailable' : variant.state === 'установлена' ? 'installed' : 'available';
      rows.push(uiRenderer.listItem(contract, index + 1, variant.name, stateName, true));
      if (variant.reason) rows.push(line('', `Причина: ${variant.reason}`, 'dim'));
    });
    rows.push('', uiRenderer.prompt(contract, 'Номер сборки для установки (Enter — назад)'));
  } else if (screen === 'installed') {
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.installed.title));
    if (!fixture.installedEngines.length) rows.push(uiRenderer.status(contract, 'info', 'Установленных сборок пока нет.'));
    else {
      rows.push(menu('1', contract.actions.updateInstalledEngines));
      fixture.installedEngines.forEach((build, index) => {
        const selected = build === fixture.engine;
        rows.push(uiRenderer.listItem(contract, index + 2, build, selected ? 'selected' : 'installed', true));
      });
    }
    rows.push(menu('0', contract.actions.back, '', true), '', uiRenderer.prompt(contract, 'Выбери сборку или действие'));
  } else if (screen === 'installedBuild') {
    const build = fixture.engineBuild;
    const selected = Boolean(build && `${build.name} · ${build.version}` === fixture.engine);
    rows.push(...uiRenderer.sectionHeading(contract, `${contract.screens.installedBuild.title}: ${build ? build.name : 'не выбрана'}`));
    if (build) rows.push(uiRenderer.detail(contract, 'Версия', build.version), uiRenderer.detail(contract, 'Build', build.buildTag));
    rows.push(uiRenderer.status(contract, selected ? 'ok' : 'info', selected ? 'Активная сборка' : 'Установлена'));
    rows.push('', menu('1', contract.actions.updateEngineBuild));
    let deviceChoice = 2;
    if (!selected) {
      rows.push(menu('2', contract.actions.activateEngineBuild));
      deviceChoice = 3;
    }
    rows.push(menu(String(deviceChoice), contract.actions.showEngineDevices));
    rows.push(menu('0', contract.actions.back, '', true), '', uiRenderer.prompt(contract, 'Выбери действие'));
  } else if (screen === 'integrations') {
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.integrations.title));
    if (!fixture.connectors.length) rows.push(uiRenderer.status(contract, 'info', 'Подключённые коннекторы не найдены.'));
    fixture.connectors.forEach(connector => {
      const state = !connector.enabled ? 'off' : connector.status === 'synced' ? 'ok' : connector.status === 'needs-sync' ? 'warn' : 'info';
      const statusText = !connector.enabled ? `${connector.name}: выключен` : connector.status === 'synced' ? `${connector.name}: синхронизирован` : connector.status === 'needs-sync' ? `${connector.name}: нужна синхронизация` : `${connector.name}: ещё не синхронизирован`;
      rows.push(uiRenderer.status(contract, state, statusText));
      if (connector.lastError) rows.push(line('', `Причина: ${connector.lastError}`, 'dim'));
    });
    rows.push('', menu('1', contract.actions.syncConnectors));
    if (fixture.connectors.some(connector => connector.id === 'opencode' && connector.enabled)) rows.push(menu('2', contract.actions.repairOpenCodeProvider));
    rows.push(menu('0', contract.actions.back, '', true), '', uiRenderer.prompt(contract, 'Выбери действие'));
  } else if (screen === 'updates') {
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.updates.title));
    if (fixture.updateAvailable) {
      rows.push(uiRenderer.status(contract, 'warn', `Доступна версия ${fixture.updateAvailable}.`));
    } else if (fixture.updateCheckState === 'error') {
      rows.push(uiRenderer.status(contract, 'warn', 'Не удалось получить актуальный статус обновлений.'));
      if (fixture.updateError) rows.push(line('', `Причина: ${fixture.updateError}`, 'dim'));
    } else {
      rows.push(uiRenderer.status(contract, 'ok', `Установлена версия ${contract.version}.`));
    }
    rows.push(uiRenderer.detail(contract, 'Последняя проверка', fixture.updateChecked || 'ещё не выполнялась'));
    rows.push(
      '',
      uiRenderer.menuItem(contract, '1', contract.actions.checkAppUpdates),
      uiRenderer.menuItem(contract, '2', contract.actions.installAppUpdate, fixture.updateAvailable ? `версия ${fixture.updateAvailable}` : 'нет доступного обновления'),
      uiRenderer.menuItem(contract, '3', contract.actions.toggleAutoUpdateCheck, fixture.updateAutoCheck ? 'включена' : 'выключена'),
      uiRenderer.menuItem(contract, '0', contract.actions.back, '', true),
      '',
      uiRenderer.prompt(contract, 'Выбери действие')
    );
  } else if (screen === 'serverConsole') {
    const model = fixture.models[0];
    const webUiLine = fixture.serverWebUiState === 'available'
      ? 'http://127.0.0.1:9932/'
      : fixture.serverWebUiState === 'missing'
        ? 'не включён в эту сборку движка'
        : 'не удалось проверить';
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.serverConsole.title));
    rows.push(
      uiRenderer.detail(contract, 'Модель', model ? model.name : 'не выбрана'),
      uiRenderer.detail(contract, 'Сборка', 'Windows x64 · Vulkan · v1.2.0 (build b13368)'),
      uiRenderer.detail(contract, 'API', 'http://127.0.0.1:9932/v1'),
      uiRenderer.detail(contract, 'Веб-чат', webUiLine),
      ''
    );
    let requestActivityStarted = false;
    window.allamaServerConsolePreview.forEach(event => {
      if (event.kind === 'request' && !requestActivityStarted) {
        rows.push('');
        requestActivityStarted = true;
      }
      rows.push(uiRenderer.status(contract, event.status, event.text));
    });
  } else if (screen === 'downloadProgress') {
    const progress = fixture.downloadProgress;
    rows.push(...uiRenderer.sectionHeading(contract, contract.screens.downloadProgress.title));
    rows.push(uiRenderer.progressBar(contract, progress.action, progress.name, progress.fraction, progress.detail));
  }

  return rows.join('\n');
}

screenNavigation.addEventListener('click', event => {
  const button = event.target.closest('button[data-screen]');
  if (!button || button.disabled) return;
  activeScreen = button.dataset.screen;
  activePath = button.dataset.path.split('/');
  render();
});

scenarioSelect.addEventListener('change', render);
render();
