'use strict';

// A passive HTML walkthrough of the native app. No visitor window access.
const film = document.querySelector('.film');
if (film) {
  const screen = film.querySelector('#film-screen');
  const toggle = film.querySelector('#film-toggle');
  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
  const windows = [
    ['code', 'Website project', 'VS Code'],
    ['browser', 'AppKit documentation', 'Safari'],
    ['terminal', 'Website: zsh', 'Terminal'],
  ];
  const row = ([icon, title, app], selected = false) => `<div class="film-row${selected ? ' selected' : ''}"><img src="assets/apps/${icon}.png" width="36" height="36" alt=""><div><strong>${title}</strong><span>${app}</span></div></div>`;
  const note = ['notes', 'Release checklist', 'Notes'];
  const footer = content => `<div class="film-footer">${content}</div>`;
  const scenes = [
    {chapter:0, title:'Switch between windows.', description:'Hold cmd and press Tab to find the window you need.', selection:0},
    {chapter:0, title:'Every window gets its own place.', description:'Keep holding cmd. Tab moves to the next window.', selection:1},
    {chapter:0, title:'Go straight to Terminal.', description:'Release cmd to bring the selected window forward.', selection:2},
    {chapter:1, title:'Find it by typing.', description:'Type an app name or window title while switching.', query:'ter'},
    {chapter:1, title:'One match. One window.', description:'Press Return to open Website: zsh in Terminal.', query:'terminal'},
    {chapter:2, title:'Give your windows a home.', description:'Option-Space opens your Windows overview.', moved:false},
    {chapter:2, title:'Move it with one key.', description:'Press 1 to move Release checklist into Work.', moved:false, moving:true},
    {chapter:2, title:'Your workspace, together.', description:'Release checklist is now in Work. cmd-Z undoes the move.', moved:true},
  ];
  let index = 0;
  let paused = reducedMotion.matches;
  let visible = false;
  let timer;
  function render() {
    const scene = scenes[index];
    film.querySelector('#film-title').textContent = scene.title;
    film.querySelector('#film-description').textContent = scene.description;
    film.querySelectorAll('.film-chapters span').forEach((el, i) => el.classList.toggle('current', i === scene.chapter));
    if (scene.chapter === 2) {
      screen.innerHTML = `<div class="film-heading"><strong>Windows</strong><span>Workspaces</span></div><div class="film-overview"><section class="film-pane"><h3>Uncategorized</h3>${scene.moved ? '<p class="film-empty">Everything has a home.</p>' : row(note, true)}</section><section class="film-pane"><h3>Workspaces</h3><h4>1 Work</h4>${row(windows[0])}${scene.moved ? row(note, true) : ''}<h4>2 Personal</h4>${row(['browser','Weekend plans','Safari'])}</section></div>${footer(`<span><kbd>${scene.moving ? '1' : '1–9'}</kbd> Move</span><span><kbd>cmd</kbd> <kbd>Z</kbd> Undo</span>`)}`;
    } else {
      screen.innerHTML = `<div class="film-heading"><strong>Work</strong><span>${scene.query ? '1 window' : '3 windows'}</span></div>${scene.query ? `<div class="film-query">${scene.query}</div>` : ''}<div>${scene.query ? row(windows[2], true) : windows.map((window, i) => row(window, i === scene.selection)).join('')}</div>${footer(scene.query ? '<span><kbd>↑</kbd> <kbd>↓</kbd> Select</span><span><kbd>Return</kbd> Open</span><span><kbd>esc</kbd> Close</span>' : '<span>Type to search</span><span><kbd>cmd</kbd> <kbd>,</kbd> Settings</span><span><kbd>esc</kbd> Close</span>')}`;
    }
  }
  function schedule() {
    clearTimeout(timer);
    if (paused || !visible || document.hidden) return;
    timer = setTimeout(() => { index = (index + 1) % scenes.length; render(); schedule(); }, 2800);
  }
  function updateControl() {
    toggle.textContent = paused ? 'Play' : 'Pause';
    toggle.setAttribute('aria-label', paused ? 'Play demo' : 'Pause demo');
  }
  toggle.addEventListener('click', () => { paused = !paused; updateControl(); schedule(); });
  reducedMotion.addEventListener('change', () => { paused = reducedMotion.matches; updateControl(); schedule(); });
  document.addEventListener('visibilitychange', schedule);
  new IntersectionObserver(entries => { visible = entries[0].isIntersecting; schedule(); }, {threshold:0.15}).observe(film);
  render();
  updateControl();
}
