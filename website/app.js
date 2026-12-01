'use strict';

// Sample data only. This demo never reads or changes visitors' real windows.
const demoFixtures = [
  { id: 'project', title: 'Website project', app: 'Code', kind: 'code', icon: '</>', owner: 'unassigned' },
  { id: 'research', title: 'AppKit documentation', app: 'Browser', kind: 'browser', icon: '↗', owner: 'unassigned' },
  { id: 'terminal', title: 'Website — zsh', app: 'Terminal', kind: 'terminal', icon: '>_', owner: 'unassigned' },
  { id: 'design', title: 'Release checklist', app: 'Notes', kind: 'notes', icon: '≡', owner: 'work' },
  { id: 'personal', title: 'Weekend plans', app: 'Browser', kind: 'browser', icon: '↗', owner: 'personal' },
];
const demoOwners = ['unassigned', 'work', 'personal'];
const demoOwnerNames = { unassigned: 'Uncategorized', work: 'Work', personal: 'Personal' };
function initialDemoState() {
  return { windows: demoFixtures.map(window => ({ ...window })), selectedId: 'project', query: '', history: [], message: 'Select a window. Press 1 or 2 to move it.', movedId: null };
}
function demoMatches(window, query) {
  return `${window.title} ${window.app}`.toLowerCase().includes(query.trim().toLowerCase());
}
function demoTransition(state, action) {
  if (action.type === 'reset') return initialDemoState();
  if (action.type === 'select') {
    return state.windows.some(window => window.id === action.id)
      ? { ...state, selectedId: action.id, movedId: null, message: 'Press a workspace number, use a move button, or drag.' } : state;
  }
  if (action.type === 'search') {
    const matches = state.windows.filter(window => demoMatches(window, action.query));
    const selectedId = matches.some(window => window.id === state.selectedId) ? state.selectedId : (matches[0]?.id ?? null);
    return { ...state, query: action.query, selectedId, movedId: null,
      message: action.query.trim() ? `${matches.length} matching ${matches.length === 1 ? 'window' : 'windows'}.` : 'Select a window. Press 1 or 2 to move it.' };
  }
  if (action.type === 'move') {
    if (!demoOwners.includes(action.owner)) return state;
    const index = state.windows.findIndex(window => window.id === action.id);
    const window = state.windows[index];
    if (!window || window.owner === action.owner) return state;
    const windows = state.windows.map(item => item.id === window.id ? { ...item, owner: action.owner } : item);
    const sourceNeighbors = state.windows.filter(item => item.owner === window.owner && item.id !== window.id && demoMatches(item, state.query));
    const next = sourceNeighbors.find(item => state.windows.indexOf(item) > index) || sourceNeighbors.at(-1);
    return { ...state, windows, selectedId: next?.id ?? window.id, movedId: window.id,
      history: [...state.history, { windows: state.windows, selectedId: window.id }].slice(-20),
      message: `Moved “${window.title}” to ${demoOwnerNames[action.owner]}.` };
  }
  if (action.type === 'undo') {
    const previous = state.history.at(-1);
    if (!previous) return state;
    const restored = previous.windows.find(window => window.id === previous.selectedId);
    return { ...state, windows: previous.windows, selectedId: previous.selectedId,
      query: '', history: state.history.slice(0, -1), movedId: previous.selectedId,
      message: `Move undone. “${restored.title}” is back in ${demoOwnerNames[restored.owner]}.` };
  }
  return state;
}

const demo = document.querySelector('.demo');
if (demo) {
  let state = initialDemoState();
  const search = demo.querySelector('#demo-search');
  const status = demo.querySelector('#demo-status');
  const undo = demo.querySelector('#undo-demo');
  const destinationButtons = [...demo.querySelectorAll('[data-move]')];
  function dispatch(action, focusSelected = false) {
    state = demoTransition(state, action);
    render();
    if (focusSelected) demo.querySelector(`[data-window="${state.selectedId}"]`)?.focus({ preventScroll: true });
  }
  function render() {
    const selected = state.windows.find(window => window.id === state.selectedId);
    for (const owner of demoOwners) {
      const list = demo.querySelector(`#${owner}`);
      const windows = state.windows.filter(window => window.owner === owner && demoMatches(window, state.query));
      list.replaceChildren();
      demo.querySelector(`#${owner}-count`).textContent = state.query.trim()
        ? `${windows.length}/${state.windows.filter(window => window.owner === owner).length}`
        : String(windows.length);
      for (const window of windows) {
        const row = document.createElement('button');
        row.type = 'button';
        row.className = 'demo-window';
        row.classList.toggle('selected', window.id === state.selectedId);
        row.classList.toggle('just-moved', window.id === state.movedId);
        row.dataset.window = window.id;
        row.draggable = true;
        row.setAttribute('aria-pressed', String(window.id === state.selectedId));
        row.setAttribute('aria-label', `${window.title}, ${window.app}. In ${demoOwnerNames[owner]}.`);
        row.title = `${window.title} · ${window.app}`;
        const icon = document.createElement('span');
        icon.className = `demo-app-icon ${window.kind}`;
        icon.setAttribute('aria-hidden', 'true');
        icon.textContent = window.icon;
        const copy = document.createElement('span');
        copy.className = 'demo-window-copy';
        const title = document.createElement('b');
        title.textContent = window.title;
        const app = document.createElement('small');
        app.textContent = window.app;
        copy.append(title, app);
        row.append(icon, copy);
        list.append(row);
      }
      if (!windows.length) {
        const empty = document.createElement('p');
        empty.className = 'demo-empty';
        empty.textContent = state.query.trim() ? 'No matching windows.' : owner === 'unassigned' ? 'Everything has a home.' : 'Drop a window here.';
        list.append(empty);
      }
    }
    if (search.value !== state.query) search.value = state.query;
    undo.disabled = !state.history.length;
    destinationButtons.forEach(button => { button.disabled = !selected || selected.owner === button.dataset.move; });
    demo.querySelector('#demo-selected-name').textContent = selected?.title ?? 'No window selected';
    status.textContent = state.message;
    status.parentElement.classList.toggle('is-success', state.message.startsWith('Moved') || state.message.startsWith('Move undone'));
  }
  demo.addEventListener('click', event => {
    const row = event.target.closest('[data-window]');
    if (row) dispatch({ type: 'select', id: row.dataset.window }, true);
    const move = event.target.closest('[data-move]');
    if (move) dispatch({ type: 'move', id: state.selectedId, owner: move.dataset.move });
  });
  search.addEventListener('input', () => dispatch({ type: 'search', query: search.value }));
  undo.addEventListener('click', () => dispatch({ type: 'undo' }));
  demo.querySelector('#reset-demo').addEventListener('click', () => dispatch({ type: 'reset' }));
  demo.addEventListener('keydown', event => {
    const editing = event.target === search;
    if (editing) {
      if (event.key === 'ArrowDown') {
        event.preventDefault();
        demo.querySelector(`[data-window="${state.selectedId}"]`)?.focus({ preventScroll: true });
      } else if (event.key === 'Escape') {
        event.preventDefault();
        dispatch({ type: 'search', query: '' });
      }
      return;
    }
    if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'z' && !event.shiftKey) {
      if (state.history.length) {
        event.preventDefault();
        dispatch({ type: 'undo' }, true);
      }
      return;
    }
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    if (['0', '1', '2'].includes(event.key)) {
      event.preventDefault();
      dispatch({ type: 'move', id: state.selectedId, owner: demoOwners[Number(event.key)] }, true);
    } else if (event.key === '/') {
      event.preventDefault();
      search.focus();
    } else if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      const rows = [...demo.querySelectorAll('[data-window]')];
      const index = rows.findIndex(row => row.dataset.window === state.selectedId);
      const next = rows[Math.max(0, Math.min(rows.length - 1, index + (event.key === 'ArrowDown' ? 1 : -1)))];
      if (next) {
        event.preventDefault();
        dispatch({ type: 'select', id: next.dataset.window }, true);
      }
    }
  });
  demo.addEventListener('dragstart', event => {
    const row = event.target.closest('[data-window]');
    if (!row || !event.dataTransfer) return;
    // Keep the dragged element mounted until the browser finishes its drag session.
    state = demoTransition(state, { type: 'select', id: row.dataset.window });
    demo.querySelectorAll('[data-window]').forEach(item => {
      item.classList.toggle('selected', item === row);
      item.setAttribute('aria-pressed', String(item === row));
    });
    event.dataTransfer.setData('text/x-cmdamn-window', row.dataset.window);
    event.dataTransfer.effectAllowed = 'move';
    row.classList.add('dragging');
  });
  demo.addEventListener('dragover', event => {
    const target = event.target.closest('[data-drop-target]');
    if (!target || !event.dataTransfer?.types.includes('text/x-cmdamn-window')) return;
    event.preventDefault();
    event.dataTransfer.dropEffect = 'move';
    demo.querySelectorAll('.drop-active').forEach(item => item.classList.remove('drop-active'));
    target.classList.add('drop-active');
  });
  demo.addEventListener('dragleave', event => {
    const target = event.target.closest('[data-drop-target]');
    if (target && !target.contains(event.relatedTarget)) target.classList.remove('drop-active');
  });
  demo.addEventListener('drop', event => {
    const target = event.target.closest('[data-drop-target]');
    const id = event.dataTransfer?.getData('text/x-cmdamn-window');
    if (!target || !id) return;
    event.preventDefault();
    demo.querySelectorAll('.drop-active').forEach(item => item.classList.remove('drop-active'));
    dispatch({ type: 'move', id, owner: target.dataset.dropTarget });
  });
  demo.addEventListener('dragend', () => {
    demo.querySelectorAll('.drop-active, .dragging').forEach(item => item.classList.remove('drop-active', 'dragging'));
    render();
  });
  render();
}
