/* global Terminal, FitAddon */
(() => {
  const container = document.getElementById('terminal');
  const terminal = new Terminal({
    fontFamily: 'monospace',
    fontSize: 14,
    scrollback: 1500,
    theme: { background: '#101722', foreground: '#e8edf5', cursor: '#e8edf5' },
    // Keep OSC links inert. Terminal output is data from the paired PTY.
    linkHandler: { activate: () => {} }
  });
  const fit = new FitAddon.FitAddon();
  terminal.loadAddon(fit);
  terminal.open(container);

  let measuring = false;
  let epoch = 0;
  let ready = false;
  let replaying = false;
  let render = Promise.resolve();
  const write = text => new Promise(resolve => terminal.write(text, resolve));
  const schedule = action => {
    render = render.then(action);
  };
  function measure() {
    if (measuring) return;
    measuring = true;
    requestAnimationFrame(() => {
      measuring = false;
      const view = fit.proposeDimensions();
      if (view && view.cols > 0 && view.rows > 0) {
        window.terminalNative?.viewport(view.cols, view.rows);
      }
    });
  }

  terminal.onData(data => {
    if (ready && !replaying) {
      // Device status, cursor reports, attributes and OSC query replies do not claim driving rights.
      const reply = /^(?:\x1b\[\??[\d;]+[nRc]|\x1b\][\s\S]+(?:\x07|\x1b\\))$/.test(data);
      window.terminalNative?.input(data, reply);
    }
  });
  new ResizeObserver(measure).observe(container);

  window.orcaTerminal = {
    reset(nextEpoch, size, text) {
      schedule(async () => {
        epoch = nextEpoch;
        ready = false;
        replaying = true;
        terminal.reset();
        if (size) terminal.resize(size.cols, size.rows);
        await write(text);
        replaying = false;
        ready = true;
      });
    },
    write(scope, text, credit) {
      schedule(async () => {
        if (scope !== epoch) return;
        await write(text);
        if (credit) window.terminalNative?.applied(scope, text.length);
      });
    },
    resize(scope, size) {
      schedule(() => {
        if (scope === epoch) terminal.resize(size.cols, size.rows);
      });
    },
    setFont(size) {
      terminal.options.fontSize = size;
      measure();
    },
    clear() { schedule(() => terminal.clear()); },
    bottom() { schedule(() => terminal.scrollToBottom()); },
    measure
  };
  measure();
})();
