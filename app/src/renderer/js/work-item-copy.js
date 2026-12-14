import { el } from './dom.js';

/**
 * 複製 Work Item（仿 ADO 網頁標題旁的複製按鈕）：
 * 同時寫入 text/plain「Requirement 12345: 標題」與 text/html（「Requirement 12345」為連往 ADO 的連結），
 * 貼到支援 HTML 的應用程式（Teams、Outlook、Word…）時 ID 部分會變成連結。
 */

const FEEDBACK_MS = 1500;

function escapeHtml(s) {
  return String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

/** @param item Work Item row（id / type / title / webUrl） */
export async function copyWorkItem(item) {
  const label = `${item.type || 'Work Item'} ${item.id}`;
  const title = item.title || '';
  const text = `${label}: ${title}`;
  const linkHtml = item.webUrl ? `<a href="${escapeHtml(item.webUrl)}">${escapeHtml(label)}</a>` : escapeHtml(label);
  const html = `${linkHtml}: ${escapeHtml(title)}`;
  await navigator.clipboard.write([
    new ClipboardItem({
      'text/plain': new Blob([text], { type: 'text/plain' }),
      'text/html': new Blob([html], { type: 'text/html' }),
    }),
  ]);
}

/** 複製按鈕：點擊後短暫顯示 ✓（失敗顯示 ✕） */
export function copyWorkItemButton(item, cls = 'btn-copy') {
  const btn = el('button', cls, '⧉');
  btn.type = 'button';
  const baseTitle = '複製 Work Item（標題含連結）';
  btn.title = baseTitle;
  let timer = 0;
  btn.addEventListener('click', async (e) => {
    e.preventDefault();
    e.stopPropagation();
    let ok = true;
    try {
      await copyWorkItem(item);
    } catch {
      ok = false;
    }
    btn.textContent = ok ? '✓' : '✕';
    btn.title = ok ? '已複製' : '複製失敗';
    btn.classList.toggle('copied', ok);
    clearTimeout(timer);
    timer = setTimeout(() => {
      btn.textContent = '⧉';
      btn.title = baseTitle;
      btn.classList.remove('copied');
    }, FEEDBACK_MS);
  });
  return btn;
}
