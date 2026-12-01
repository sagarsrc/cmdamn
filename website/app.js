'use strict';

// Sample data only. This demo never reads or changes visitors' real windows.
const demoFixtures = [
  { id: 'project', title: 'Website project', app: 'VS Code', kind: 'code', icon: '</>', owner: 'work' },
  { id: 'research', title: 'AppKit documentation', app: 'Safari', kind: 'browser', icon: '↗', owner: 'work' },
  { id: 'terminal', title: 'Website — zsh', app: 'Terminal', kind: 'terminal', icon: '>_', owner: 'work' },
  { id: 'design', title: 'Release checklist', app: 'Notes', kind: 'notes', icon: '≡', owner: 'unassigned' },
  { id: 'personal', title: 'Weekend plans', app: 'Safari', kind: 'browser', icon: '↗', owner: 'personal' },
];
const demoOwners = ['unassigned', 'work', 'personal'];
const demoOwnerNames = { unassigned: 'Uncategorized', work: 'Work', personal: 'Personal' };
function initialDemoState() {
  return { windows: demoFixtures.map(window => ({ ...window })), selectedId: 'project', focusedId: 'research', activeOwner: 'work', view: 'switch', query: '', history: [], message: 'Choose a window, then open it.', movedId: null };
}
function demoMatches(window, query) {
  return `${window.title} ${window.app}`.toLowerCase().includes(query.trim().toLowerCase());
}
function switchMatches(state, query = state.query) {
  return state.windows.filter(window => demoMatches(window, query) && (query.trim() || window.owner === state.activeOwner));
}
function demoTransition(state, action) {
  if (action.type === 'reset') return { ...initialDemoState(), view: state.view, selectedId: state.view === 'organize' ? 'design' : 'project', message: state.view === 'switch' ? 'Choose a window, then open it.' : 'Select a window. Use a number or drag it to a workspace.' };
  if (action.type === 'view') {
    if (!['switch', 'organize'].includes(action.view)) return state;
    const selected = state.windows.find(window => window.id === state.selectedId);
    const selectedId = action.view === 'switch' && selected?.owner !== state.activeOwner
      ? state.windows.find(window => window.owner === state.activeOwner)?.id ?? null : action.view === 'organize' ? 'design' : state.selectedId;
    return { ...state, view: action.view, query: '', selectedId, movedId: null,
      message: action.view === 'switch' ? 'Choose a window, then open it.' : 'Select a window. Use a number or drag it to a workspace.' };
  }
  if (action.type === 'cycle') {
    const matches = switchMatches(state);
    if (!matches.length) return state;
    const index = matches.findIndex(window => window.id === state.selectedId);
    const next = matches[(index + (action.direction ?? 1) + matches.length) % matches.length];
    return { ...state, selectedId: next.id, message: `Selected “${next.title}”. Return opens it.` };
  }
  if (action.type === 'focus') {
    const window = state.windows.find(window => window.id === state.selectedId);
    if (!window) return state;
    return { ...state, focusedId: window.id, activeOwner: window.owner, query: '', movedId: null,
      message: `Now focused: ${window.title} in ${window.app}.` };
  }
  if (action.type === 'select') {
    return state.windows.some(window => window.id === action.id)
      ? { ...state, selectedId: action.id, movedId: null, message: state.view === 'switch' ? 'Return or Open window focuses this window.' : 'Press a workspace number, use a move button, or drag.' } : state;
  }
  if (action.type === 'search') {
    const matches = state.view === 'switch' ? switchMatches(state, action.query) : state.windows.filter(window => demoMatches(window, action.query));
    const selectedId = matches.some(window => window.id === state.selectedId) ? state.selectedId : (matches[0]?.id ?? null);
    return { ...state, query: action.query, selectedId, movedId: null,
      message: action.query.trim() ? `${matches.length} matching ${matches.length === 1 ? 'window' : 'windows'}.` : state.view === 'switch' ? 'Choose a window, then open it.' : 'Select a window. Press 1 or 2 to move it.' };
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
    if (focusSelected) demo.querySelector(`${state.view === 'switch' ? '#switch-list' : '#organize-view'} [data-window="${state.selectedId}"]`)?.focus({ preventScroll: true });
  }
  function render() {
    const selected = state.windows.find(window => window.id === state.selectedId);
    const switching = state.view === 'switch';
    demo.querySelector('#switch-view').hidden = !switching;
    demo.querySelector('#organize-view').hidden = switching;
    undo.hidden = switching;
    demo.querySelectorAll('[data-demo-view]').forEach(button => button.setAttribute('aria-pressed', String(button.dataset.demoView === state.view)));
    demo.querySelector('#demo-task').textContent = switching
      ? (state.focusedId === 'terminal' ? 'Terminal is focused. Try another window.' : 'Find Terminal, then open its window.')
      : (state.windows.find(window => window.id === 'design').owner === 'work' ? 'Release checklist is in Work. Undo the move or try another.' : 'Move Release checklist into Work.');
    demo.querySelector('#demo-guide-keys').innerHTML = switching ? '<kbd>↑</kbd><kbd>↓</kbd> select <kbd>Return</kbd> open' : '<kbd>1</kbd><kbd>2</kbd> move <kbd>cmd</kbd><kbd>Z</kbd> undo';
    renderSwitcher(selected);
    for (const owner of demoOwners) {
      const list = demo.querySelector(`#${owner}`);
      const windows = state.windows.filter(window => window.owner === owner && demoMatches(window, state.query));
      list.replaceChildren();
      demo.querySelector(`#${owner}-count`).textContent = state.query.trim()
        ? `${windows.length}/${state.windows.filter(window => window.owner === owner).length}`
        : String(windows.length);
      for (const window of windows) {
        const row = makeWindowRow(window, owner);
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
  function makeWindowRow(window, owner) {
    const row = document.createElement('button');
    row.type = 'button';
    row.className = 'demo-window';
    row.classList.toggle('selected', window.id === state.selectedId);
    row.classList.toggle('just-moved', window.id === state.movedId);
    row.dataset.window = window.id;
    row.draggable = state.view === 'organize';
    row.setAttribute('aria-pressed', String(window.id === state.selectedId));
    row.setAttribute('aria-label', `${window.title}, ${window.app}. In ${demoOwnerNames[owner]}.`);
    const icon = document.createElement('img');
    icon.className = 'demo-real-icon'; icon.src = `assets/apps/${window.kind}.png`; icon.alt = ''; icon.width = 38; icon.height = 38;
    const copy = document.createElement('span'); copy.className = 'demo-window-copy';
    const title = document.createElement('b'); title.textContent = window.title;
    const app = document.createElement('small'); app.textContent = window.app;
    copy.append(title, app); row.append(icon, copy);
    if (state.view === 'switch' && window.id === state.focusedId) {
      const current = document.createElement('span'); current.className = 'current-window'; current.textContent = 'Current'; row.append(current);
    }
    return row;
  }
  function renderSwitcher(selected) {
    const list = demo.querySelector('#switch-list'); list.replaceChildren();
    let outside = false;
    const matches = switchMatches(state).sort((a,b) => Number(b.owner === state.activeOwner) - Number(a.owner === state.activeOwner));
    for (const window of matches) {
      if (window.owner !== state.activeOwner && !outside) {
        const label = document.createElement('p'); label.className = 'outside-heading'; label.textContent = 'Other workspaces'; list.append(label); outside = true;
      }
      list.append(makeWindowRow(window, window.owner));
    }
    if (!matches.length) { const empty = document.createElement('p'); empty.className = 'demo-empty'; empty.textContent = 'No matching windows. Try an app name or title.'; list.append(empty); }
    demo.querySelector('#switch-context').textContent = `${demoOwnerNames[state.activeOwner]}: ${state.windows.filter(window => window.owner === state.activeOwner).length} windows`;
    demo.querySelector('#open-demo-window').disabled = !selected;
    demo.querySelector('#next-demo-window').disabled = !matches.length;
    const focused = state.windows.find(window => window.id === state.focusedId);
    demo.querySelector('#focused-app').textContent = focused.app;
    demo.querySelector('#focused-title').textContent = focused.title;
    demo.querySelector('#focused-detail').textContent = `${demoOwnerNames[focused.owner]} workspace`;
    demo.querySelector('#focused-icon').src = `assets/apps/${focused.kind}.png`;
    demo.querySelector('#focus-preview').classList.toggle('focus-confirmed', state.message.startsWith('Now focused'));
  }
  demo.querySelectorAll('[data-demo-view]').forEach(button => button.addEventListener('click', () => dispatch({type:'view',view:button.dataset.demoView})));
  demo.querySelector('#next-demo-window').addEventListener('click', () => dispatch({type:'cycle'}));
  demo.querySelector('#open-demo-window').addEventListener('click', () => dispatch({type:'focus'}));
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
    if (state.view === 'switch' && event.key === 'Enter' && (editing || event.target.closest('[data-window]'))) { event.preventDefault(); dispatch({type:'focus'}); return; }
    if (editing) {
      if (event.key === 'ArrowDown') {
        event.preventDefault();
        demo.querySelector(`${state.view === 'switch' ? '#switch-list' : '#organize-view'} [data-window="${state.selectedId}"]`)?.focus({ preventScroll: true });
      } else if (event.key === 'Escape') {
        event.preventDefault();
        dispatch({ type: 'search', query: '' });
      }
      return;
    }
    if (state.view === 'switch' && !editing && !event.metaKey && !event.ctrlKey && !event.altKey && ['ArrowDown','ArrowUp'].includes(event.key)) { event.preventDefault(); dispatch({type:'cycle',direction:event.key === 'ArrowDown' ? 1 : -1},true); return; }
    if (state.view === 'organize' && (event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'z' && !event.shiftKey) {
      if (state.history.length) {
        event.preventDefault();
        dispatch({ type: 'undo' }, true);
      }
      return;
    }
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    if (state.view === 'organize' && ['0', '1', '2'].includes(event.key)) {
      event.preventDefault();
      dispatch({ type: 'move', id: state.selectedId, owner: demoOwners[Number(event.key)] }, true);
    } else if (event.key === '/') {
      event.preventDefault();
      search.focus();
    } else if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      const rows = [...demo.querySelectorAll('#organize-view [data-window]')];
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
