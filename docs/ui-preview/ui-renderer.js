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

  indent(contract) {
    return ' '.repeat(contract.layout.indent);
  },

  separator(contract) {
    return this.indent(contract) + contract.layout.separatorCharacter.repeat(contract.layout.separatorWidth);
  },

  toneClass(contract, tone) {
    const aliases = { dim: 'text', green: 'success', yellow: 'action', red: 'error', cyan: 'accent' };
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
    return `${this.indent(contract)}<span class="${this.toneClass(contract, tone)}">${this.escapeHtml(marker)}</span> <span class="${this.toneClass(contract, bodyTone)}">${this.escapeHtml(text)}</span>`;
  },

  notice(contract, name, values = {}) {
    const notice = contract.notices[name];
    if (!notice) throw new Error(`Unknown UI notice: ${name}`);
    const text = notice.template.replace(/\{([a-zA-Z][a-zA-Z0-9]*)\}/g, (placeholder, key) => {
      if (!(key in values)) throw new Error(`UI notice ${name} requires value: ${key}`);
      return String(values[key]);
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
    const hintMarkup = hint ? `  <span class="${this.toneClass(contract, 'separator')}">${this.escapeHtml(hint)}</span>` : '';
    return `${indent}<span class="${this.toneClass(contract, 'accent')}">&gt; </span><span class="${this.toneClass(contract, keyTone)}">[${this.escapeHtml(key)}] </span><span class="${this.toneClass(contract, labelTone)}">${this.escapeHtml(label)}</span>${hintMarkup}`;
  }
};
