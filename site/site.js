// The install tabs, the copy buttons, and which computer the page is dressed
// for. The inline script in <head> picks the visitor's OS before first paint;
// this keeps the tabs' ARIA state in step and handles the clicks.
(() => {
  const root = document.documentElement;
  const detected = root.getAttribute('data-os-detected') || 'other';
  const list = document.querySelector('[data-tabs]');
  const tabs = Array.from(document.querySelectorAll('[data-os-tab]'));
  const panels = Array.from(document.querySelectorAll('[data-os-panel]'));

  function select(os, focus) {
    // The live preview's desktop follows the same attribute, so it switches
    // between a Mac menu bar and a Windows taskbar along with the tab.
    root.setAttribute('data-os', os);
    tabs.forEach((tab) => {
      const on = tab.dataset.osTab === os;
      tab.setAttribute('aria-selected', String(on));
      tab.tabIndex = on ? 0 : -1;
      if (on && focus) tab.focus();
    });
    panels.forEach((panel) => { panel.hidden = panel.dataset.osPanel !== os; });
  }

  if (list && tabs.length) {
    list.setAttribute('role', 'tablist');
    tabs.forEach((tab, index) => {
      tab.setAttribute('role', 'tab');
      tab.addEventListener('click', () => select(tab.dataset.osTab));
      tab.addEventListener('keydown', (event) => {
        const keys = { ArrowRight: index + 1, ArrowLeft: index - 1, Home: 0, End: tabs.length - 1 };
        if (!(event.key in keys)) return;
        event.preventDefault();
        const next = tabs[(keys[event.key] + tabs.length) % tabs.length];
        select(next.dataset.osTab, true);
      });
    });
    panels.forEach((panel) => {
      panel.setAttribute('role', 'tabpanel');
      panel.setAttribute('aria-labelledby', 'tab-' + panel.dataset.osPanel);
    });
    select(root.getAttribute('data-os') === 'windows' ? 'windows' : 'mac');
  }

  function selectText(node) {
    const range = document.createRange();
    range.selectNodeContents(node);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  }

  document.querySelectorAll('[data-copy]').forEach((button) => {
    const label = button.textContent;
    let restore = 0;
    button.addEventListener('click', async () => {
      const code = document.getElementById(button.dataset.copy);
      const feedback = document.getElementById(button.dataset.status);
      if (!code) return;
      const text = code.textContent.trim();
      let copied = false;
      try {
        await navigator.clipboard.writeText(text);
        copied = true;
      } catch (error) {
        selectText(code);
        try { copied = document.execCommand('copy'); } catch (ignored) { copied = false; }
      }
      clearTimeout(restore);
      if (copied) {
        button.textContent = 'Copied';
        if (feedback) feedback.textContent = 'Copied. Paste it into ' + (button.dataset.paste || 'your terminal') + '.';
        restore = setTimeout(() => { button.textContent = label; }, 2400);
      } else {
        selectText(code);
        if (feedback) feedback.textContent = 'Selected. Press ' + (detected === 'mac' ? '⌘C' : 'Ctrl+C') + ' to copy.';
      }
    });
  });

  // The little clock in the preview's Windows taskbar shows the visitor's time.
  const clocks = document.querySelectorAll('[data-clock]');
  function tick() {
    let time = '';
    try { time = new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }); } catch (error) { return; }
    clocks.forEach((clock) => { clock.textContent = time; });
  }
  if (clocks.length) { tick(); setInterval(tick, 30000); }
})();
