/* global Terminal, FitAddon */
(() => {
  'use strict';
  const container = document.getElementById('terminal');
  const terminal = new Terminal({
    fontFamily: 'monospace', fontSize: 14, scrollback: 1500,
    theme: { background: '#101722', foreground: '#e8edf5', cursor: '#e8edf5' },
    linkHandler: { activate: () => {} }
  });
  const fit = new FitAddon.FitAddon();
  terminal.loadAddon(fit);
  terminal.open(container);
  // Native controls own IME and keystrokes. disableStdin would also suppress DSR.
  terminal.attachCustomKeyEventHandler(() => false);
  terminal.textarea.readOnly = true;
  terminal.textarea.tabIndex = -1;
  terminal.textarea.setAttribute('inputmode', 'none');
  for (const id of [8, 52]) terminal.parser.registerOscHandler(id, () => true);
  // Native input is VT only. Never negotiate Kitty CSI-u, even after an xterm upgrade.
  // Plain CSI u (restore cursor) must still reach xterm.
  for (const prefix of ['?', '>', '=', '<']) {
    terminal.parser.registerCsiHandler({ prefix, final: 'u' }, () => true);
  }

  let measuring = false;
  let epoch = 0;
  let live = false;
  let render = Promise.resolve();
  let application;
  const write = text => new Promise(resolve => terminal.write(text, resolve));
  function schedule(action) {
    render = render.then(action).catch(() => {
      live = false;
      window.terminalNative?.failed();
    });
    return render;
  }
  function reportMode() {
    const next = terminal.modes.applicationCursorKeysMode;
    if (application !== next) {
      application = next;
      window.terminalNative?.cursorMode(epoch, next);
    }
  }
  function measure() {
    if (measuring) return;
    measuring = true;
    requestAnimationFrame(() => {
      measuring = false;
      // ArkWeb may resize its visual viewport before the native RESIZE layout settles.
      // Cap the content box once, without subtracting keyboard height a second time.
      const visual = window.visualViewport;
      if (visual && visual.scale === 1 && visual.height > 0) {
        container.style.maxHeight = `calc(${visual.height}px - 2 * var(--inset-y))`;
      } else {
        container.style.maxHeight = '';
      }
      if (!container.clientWidth || !container.clientHeight) return;
      const view = fit.proposeDimensions();
      if (view && view.cols > 0 && view.rows > 0) {
        window.terminalNative?.viewport(view.cols, view.rows);
      }
    });
  }
  terminal.onData(data => {
    if (live && data.length <= 128 && /^\x1b\[[?>\d;]+[nRc]$/.test(data)) {
      window.terminalNative?.reply(epoch, data);
    }
  });
  new ResizeObserver(measure).observe(container);
  window.addEventListener('resize', measure);
  window.visualViewport?.addEventListener('resize', measure);
  window.orcaTerminal = Object.freeze({
    reset(nextEpoch, size, text) {
      return schedule(async () => {
        if (nextEpoch < epoch) return;
        epoch = nextEpoch;
        live = false;
        application = undefined;
        terminal.reset();
        if (size) terminal.resize(size.cols, size.rows);
        await write(text);
        reportMode();
        live = true;
      });
    },
    write(scope, text, credit) {
      return schedule(async () => {
        if (!live || scope !== epoch) return;
        await write(text);
        reportMode();
        if (credit) window.terminalNative?.applied(scope, text.length);
      });
    },
    resize(scope, size) {
      return schedule(() => {
        if (scope === epoch) terminal.resize(size.cols, size.rows);
      });
    },
    setFont(size) {
      terminal.options.fontSize = size;
      measure();
    },
    clear() { return schedule(() => terminal.clear()); },
    bottom() { return schedule(() => terminal.scrollToBottom()); },
    measure
  });
  measure();
})();
