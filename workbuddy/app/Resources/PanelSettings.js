// Installed by the app in its private WKContentWorld for the main panel document.
(() => {
  if (location.origin !== 'http://127.0.0.1:7863' || location.pathname !== '/panel/') return;
  const view = document.getElementById('view-config');
  if (!view || document.getElementById('wbKeepAlive')) return;

  const bridge = window.webkit.messageHandlers.keepAlive;
  const section = document.createElement('section');
  section.id = 'wbKeepAlive';
  section.className = 'box';
  section.innerHTML = '<header><h3>后台保活</h3></header><div class="pad"></div>';
  const body = section.lastElementChild;
  const rows = {};
  for (const [id, title] of Object.entries({
    audio: '静音音频', pip: '动态画中画', refresh: '后台刷新兜底',
    continued: '持续处理任务（iOS 26+）'
  })) {
    const label = document.createElement('label');
    label.className = 'switch';
    const text = document.createElement('span');
    text.className = 'lb';
    text.textContent = title;
    const status = document.createElement('span');
    status.className = 'hint';
    status.style.display = 'block';
    const toggle = document.createElement('input');
    toggle.type = 'checkbox';
    toggle.role = 'switch';
    toggle.disabled = true;
    toggle.addEventListener('change', event => {
      if (event.isTrusted) bridge.postMessage({action: 'set', leg: id, enabled: toggle.checked});
    });
    text.appendChild(status);
    label.append(text, toggle);
    body.appendChild(label);
    rows[id] = {toggle, status};
  }
  const start = document.createElement('button');
  start.type = 'button';
  start.textContent = '开始一轮服务监测';
  start.hidden = true;
  start.addEventListener('click', event => {
    if (event.isTrusted) bridge.postMessage({action: 'startContinued'});
  });
  body.appendChild(start);
  view.prepend(section);

  const style = document.createElement('style');
  style.textContent = '@media(max-width:600px){.main{padding-left:10px!important;padding-right:10px!important}.stats{grid-template-columns:repeat(2,1fr)!important}table{display:block;overflow-x:auto;max-width:100%}.box{overflow-x:auto}}';
  document.head.appendChild(style);
  window.updateKeepAlive = (state, warning) => {
    for (const [id, row] of Object.entries(rows)) {
      row.toggle.checked = state[id].enabled;
      row.toggle.disabled = false;
      row.status.textContent = state[id].status;
    }
    start.hidden = !state.continued.enabled;
    const banner = document.getElementById('wbKeyWarning');
    if (warning && !banner) {
      const note = document.createElement('p');
      note.id = 'wbKeyWarning';
      note.className = 'warn';
      note.textContent = warning;
      (document.querySelector('.main') || document.body).prepend(note);
    } else if (!warning && banner) {
      banner.remove();
    }
  };
  bridge.postMessage({action: 'ready'});
})();
