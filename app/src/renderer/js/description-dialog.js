import { api, cleanError } from './api.js';
import { $, el } from './dom.js';
import { createConfirmDialog } from './confirm-dialog.js';
import { copyWorkItemButton } from './work-item-copy.js';

/**
 * Work Item 內容 dialog：
 * 點擊 Work Item id 時在 app 內顯示主要敘述與最新 3 筆留言；Ctrl（macOS 為 ⌘）+ 點擊才用瀏覽器開啟。
 * 主要敘述依類型而定：Bug 為 Repro Steps，其他（Task、Requirement…）為 Description。
 */
let instance = null;

const COMMENT_COUNT = 3;

/** 各類型的主要敘述欄位（未列出的類型用 Description） */
const BODY_FIELD = {
  Bug: { key: 'reproSteps', label: 'Repro Steps' },
};
const DEFAULT_BODY_FIELD = { key: 'description', label: 'Description' };

/** ISO 時間 → 本地時間 yyyy/MM/dd HH:mm */
function formatDate(iso) {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return iso || '';
  return d.toLocaleString('zh-TW', { hour12: false, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' });
}

function createDescriptionDialog() {
  const dialog = $('desc-dialog');
  const headingEl = $('ds-heading');
  const titleEl = $('ds-title');
  const metaEl = $('ds-meta');
  const bodyEl = $('ds-body');
  const commentsEl = $('ds-comments');
  const countEl = $('ds-comments-count');
  const remindBtn = $('ds-remind');
  const confirmDialog = createConfirmDialog();
  let url = '';
  let copyBtn = null;
  let current = null; // 目前顯示的 Work Item
  let seq = 0; // 每次開啟遞增；舊請求晚回來時不覆蓋目前的內容

  function setCommentsMessage(text, cls = 'muted') {
    countEl.textContent = '';
    commentsEl.replaceChildren(el('p', cls, text));
  }

  async function loadComments(id) {
    const mine = ++seq;
    setCommentsMessage('載入中…');
    try {
      const { totalCount, comments } = await api.fetchComments(Number(id), COMMENT_COUNT);
      if (mine !== seq) return;
      if (!comments.length) {
        setCommentsMessage('（沒有留言）');
        return;
      }
      countEl.textContent = `（共 ${totalCount} 則）`;
      commentsEl.replaceChildren(...comments.map((c) => {
        const box = el('div', 'ds-comment');
        box.append(
          el('p', 'muted', `${c.createdBy || '—'} · ${formatDate(c.createdDate)}`),
          el('div', 'ds-comment-text', c.text || ''),
        );
        return box;
      }));
    } catch (err) {
      if (mine === seq) setCommentsMessage(`無法取得留言：${cleanError(err)}`, 'status error');
    }
  }

  $('ds-close').addEventListener('click', () => dialog.close());
  $('ds-ok').addEventListener('click', () => dialog.close());
  $('ds-open').addEventListener('click', () => {
    if (url) api.openExternal(url);
  });

  remindBtn.addEventListener('click', async () => {
    const item = current;
    if (!item) return;
    const ok = await confirmDialog.open({
      title: '提醒 Commit',
      req: item,
      message: `要在 #${item.id} 留言提醒 ${item.assignedTo} 附上對應的 commit 嗎？`,
      okLabel: '留言提醒',
    });
    if (!ok || current !== item) return;
    remindBtn.disabled = true;
    try {
      await api.remindCommit(Number(item.id));
      if (current === item) loadComments(item.id);
    } catch (err) {
      await confirmDialog.alert('提醒 Commit 失敗', cleanError(err));
    } finally {
      if (current === item) remindBtn.disabled = !item.assignedTo;
    }
  });

  /** @param item Work Item row（id / type / title / state / assignedTo / assignedToEmail / description / reproSteps / webUrl） */
  function open(item) {
    current = item;
    url = item.webUrl || '';
    titleEl.textContent = `${item.type || ''} #${item.id} ${item.title || ''}`.trim();
    const btn = copyWorkItemButton(item);
    if (copyBtn) copyBtn.replaceWith(btn);
    else titleEl.after(btn);
    copyBtn = btn;
    metaEl.textContent = `狀態：${item.state || '—'} · 指派：${item.assignedTo || '—'}`;
    const field = BODY_FIELD[item.type] || DEFAULT_BODY_FIELD;
    const body = item[field.key];
    headingEl.textContent = field.label;
    bodyEl.textContent = body || `（沒有 ${field.label}）`;
    bodyEl.classList.toggle('muted', !body);
    $('ds-open').disabled = !url;
    remindBtn.disabled = !item.assignedTo;
    remindBtn.title = item.assignedTo ? `留言 @${item.assignedTo}，提醒附上對應的 commit` : '沒有指派對象';
    dialog.showModal();
    bodyEl.scrollTop = 0;
    loadComments(item.id);
  }

  return { open };
}

/** Work Item id 連結：點擊顯示內容 dialog（Description / Bug 的 Repro Steps），Ctrl + 點擊在瀏覽器開啟 */
export function workItemLink(text, item, cls = 'link') {
  const a = el('a', cls, text);
  a.href = '#';
  a.title = `點擊顯示 ${(BODY_FIELD[item.type] || DEFAULT_BODY_FIELD).label}；Ctrl + 點擊在瀏覽器開啟`;
  a.addEventListener('click', (e) => {
    e.preventDefault();
    e.stopPropagation();
    if (e.ctrlKey || e.metaKey) {
      api.openExternal(item.webUrl);
      return;
    }
    instance ||= createDescriptionDialog();
    instance.open(item);
  });
  return a;
}
