window.allamaUiRenderer = {
  applyTheme(contract) {
    for (const [name, tone] of Object.entries(contract.tones)) {
      document.documentElement.style.setProperty(`--allama-${name}`, tone.previewColor);
    }
  },

  escapeHtml(value) {
    return String(value).replace(/[&<>"']/g, character => ({
      '&': '&amp;',
      '<': '&lt;',
      '>': '&gt;',
      '"': '&quot;',
      "'": '&#39;'
    })[character]);
  },

  normalizeText(value) {
    return String(value).trim().replace(/\.$/, '');
  },

  indent(contract) {
    return ' '.repeat(contract.layout.indent);
  },

  separator(contract) {
    return this.indent(contract) + contract.layout.separatorCharacter.repeat(contract.layout.separatorWidth);
  },

  toneClass(contract, tone) {
    const aliases = { dim: 'muted', green: 'success', yellow: 'action', red: 'error', cyan: 'accent' };
    const tokenName = aliases[tone] || tone;
    return contract.tones[tokenName] ? `allama-${tokenName}` : 'allama-text';
  },

  sectionHeading(contract, title) {
    return [
      `<span class="${this.toneClass(contract, 'accent')}">${this.indent(contract)}${this.escapeHtml(title)}</span>`,
      `<span class="${this.toneClass(contract, 'separator')}">${this.escapeHtml(this.separator(contract))}</span>`
    ];
  },

  brandHeader(contract) {
    return this.sectionHeading(contract, `${contract.brand}${contract.brandVersionSeparator}${contract.version}`);
  },

  line(contract, marker, text, tone = 'text', textTone) {
    const bodyTone = textTone || (['yellow', 'green', 'red'].includes(tone) ? 'active' : tone);
    return `${this.indent(contract)}<span class="${this.toneClass(contract, tone)}">${this.escapeHtml(marker)}</span> <span class="${this.toneClass(contract, bodyTone)}">${this.escapeHtml(this.normalizeText(text))}</span>`;
  },

  prompt(contract, text) {
    return `${this.indent(contract)}<span class="${this.toneClass(contract, 'accent')}">${this.escapeHtml(contract.layout.promptMarker)}</span> <span class="${this.toneClass(contract, 'text')}">${this.escapeHtml(this.normalizeText(text))}</span>`;
  },

  notice(contract, name, values = {}) {
    const notice = contract.notices[name];
    if (!notice) throw new Error(`Unknown UI notice: ${name}`);
    const text = notice.template.replace(/\{([a-zA-Z][a-zA-Z0-9]*)\}/g, (placeholder, key) => {
      if (!(key in values)) throw new Error(`UI notice ${name} requires value: ${key}`);
      return this.normalizeText(values[key]);
    });
    return this.line(contract, notice.marker, text, notice.tone);
  },

  status(contract, state, text) {
    const status = contract.statuses[state];
    if (!status) throw new Error(`Unknown UI status: ${state}`);
    return this.line(contract, status.marker, text, status.tone, 'dim');
  },

  menuItem(contract, key, label, hint = '', muted = false) {
    const indent = this.indent(contract);
    const keyTone = muted ? 'separator' : 'action';
    const labelTone = muted ? 'muted' : 'active';
    const hintMarkup = hint ? `  <span class="${this.toneClass(contract, 'separator')}">${this.escapeHtml(this.normalizeText(hint))}</span>` : '';
    return `${indent}<span class="${this.toneClass(contract, 'accent')}">${this.escapeHtml(contract.layout.promptMarker)} </span><span class="${this.toneClass(contract, keyTone)}">[${this.escapeHtml(key)}] </span><span class="${this.toneClass(contract, labelTone)}">${this.escapeHtml(this.normalizeText(label))}</span>${hintMarkup}`;
  },

  detail(contract, label, value) {
    const width = Math.max(1, Number(contract.layout.detailLabelWidth));
    const labelText = this.normalizeText(label);
    const labelPadding = ' '.repeat(Math.max(0, width - labelText.length));
    return `${this.indent(contract)}<span class="${this.toneClass(contract, 'muted')}">${this.escapeHtml(labelText + labelPadding)} : </span><span class="${this.toneClass(contract, 'text')}">${this.escapeHtml(this.normalizeText(value))}</span>`;
  },

  listItem(contract, index, label, stateName, selectable = false) {
    const state = contract.listStates[stateName];
    if (!state) throw new Error(`Unknown UI list state: ${stateName}`);
    const prompt = selectable ? `<span class="${this.toneClass(contract, 'accent')}">${this.escapeHtml(contract.layout.promptMarker)} </span>` : '';
    return `${this.indent(contract)}${prompt}<span class="${this.toneClass(contract, 'action')}">[${this.escapeHtml(index)}] </span><span class="${this.toneClass(contract, 'active')}">${this.escapeHtml(this.normalizeText(label))}</span>  <span class="${this.toneClass(contract, state.tone)}">${this.escapeHtml(this.normalizeText(state.label))}</span>`;
  },

  progressBar(contract, action, name, fraction, detail) {
    const progress = contract.progress;
    const width = Math.max(progress.minimumBarWidth, Math.min(progress.maximumBarWidth, progress.preferredBarWidth));
    const filled = Math.max(0, Math.min(width, Math.floor(width * fraction)));
    const empty = width - filled;
    const bar = `<span class="${this.toneClass(contract, progress.tone)}">${this.escapeHtml(progress.filledCharacter.repeat(filled))}</span><span class="${this.toneClass(contract, 'muted')}">${this.escapeHtml(progress.emptyCharacter.repeat(empty))}</span>`;
    const percent = `${String(Math.floor(100 * fraction)).padStart(3, ' ')}%`;
    return `${this.indent(contract)}<span class="${this.toneClass(contract, 'accent')}">&gt;</span> ${this.escapeHtml(this.normalizeText(action))} ${this.escapeHtml(name)} [${bar}] ${percent}  ${this.escapeHtml(detail)}`;
  }
};
