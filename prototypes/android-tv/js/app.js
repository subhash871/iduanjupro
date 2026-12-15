/* 启动与遥控器按键分发：方向键移动焦点，Enter 确认，Esc / Backspace 逐级返回。
 * 页面可通过 onKey 优先接管按键（播放器、搜索键盘）。 */
const OK_KEYS = new Set(['Enter', 'NumpadEnter', 'Select']);
const BACK_KEYS = new Set(['Escape', 'Backspace', 'GoBack', 'BrowserBack']);

/** 移动焦点；从侧栏右移时回到内容区上次停留的位置。 */
const moveFocus = (direction) => {
  if (direction === 'right' && Rail.contains(Focus.current())) {
    Router.focusContent();
    return;
  }
  Focus.move(direction);
};

/** @param {KeyboardEvent} event */
const handleKeydown = (event) => {
  if (event.key === 'Tab') {
    event.preventDefault();
    return;
  }
  if (Overlay.dispatchKey(event) || Router.dispatchKey(event)) {
    event.preventDefault();
    return;
  }
  const direction = Focus.DIRECTIONS[event.key];
  if (direction) {
    event.preventDefault();
    moveFocus(direction);
  } else if (OK_KEYS.has(event.key)) {
    event.preventDefault();
    if (!event.repeat) Focus.activate();
  } else if (BACK_KEYS.has(event.key)) {
    event.preventDefault();
    if (!event.repeat) Router.back();
  }
};

/** 鼠标点击时同步焦点，方便在电脑上用鼠标辅助浏览。 */
const handlePointerFocus = (event) => {
  const target = event.target.closest('[data-focus]');
  if (target && Focus.inScope(target) && target !== Focus.current()) Focus.focus(target);
};

/** 合并后重绘当前页；播放中、弹层打开或焦点在侧栏时不打扰，下次进入页面自然生效。 */
const refreshAfterSync = () => {
  const isUndisturbed = !Overlay.topRoot() && Router.top()?.name !== 'player' && !Rail.contains(Focus.current());
  if (isUndisturbed) Router.refresh();
};

/** 原版自动多端同步：启动与切到后台时双向合并（需在 WebDAV 页开启）。 */
const runAutoSync = async () => {
  const result = await Sync.autoSyncIfNeeded();
  if (!result) return;
  Toast.show(result.isError ? `自动同步失败：${result.message}` : `已自动同步 · ${result.message}`);
  refreshAfterSync();
};

const startAutoSync = () => {
  const trigger = () => runAutoSync().catch((error) => console.warn(`自动同步异常：${error.message}`));
  trigger();
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) trigger();
  });
};

/** 挂载侧栏、弹层与提示，启动路由并开始监听遥控器按键。 */
const boot = () => {
  const stage = document.querySelector('.stage');
  const rail = Rail.build();
  stage.prepend(rail);
  Overlay.mount(stage);
  Toast.mount(stage);
  Router.start({ hostElement: stage.querySelector('.screens'), railElement: rail, initialTab: 'home' });
  document.addEventListener('keydown', handleKeydown);
  document.addEventListener('click', handlePointerFocus, true);
  startAutoSync();
};

document.addEventListener('DOMContentLoaded', boot);
