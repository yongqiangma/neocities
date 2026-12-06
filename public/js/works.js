document.addEventListener('DOMContentLoaded', () => {
  document.querySelectorAll('form[data-confirm]').forEach(form => {
    form.addEventListener('submit', event => {
      if (!window.confirm(form.dataset.confirm)) event.preventDefault();
    });
  });
  document.querySelectorAll('[data-copy-url]').forEach(button => {
    button.addEventListener('click', async () => {
      const url = new URL(button.dataset.copyUrl, location.origin).href;
      try {
        await navigator.clipboard.writeText(url);
        button.textContent = '链接已复制';
      } catch (_) {
        window.prompt('复制作品链接（访问仍受权限限制）', url);
      }
    });
  });
  document.querySelectorAll('[data-work-upload]').forEach(form => {
    const folder = form.querySelector('[data-folder-upload]');
    const input = form.querySelector('input[name="files[]"]');
    folder.addEventListener('change', () => { input.required = folder.files.length === 0; });
    form.addEventListener('submit', async event => {
      if (!folder.files.length) return;
      event.preventDefault();
      const data = new FormData();
      data.append('csrf_token', form.querySelector('[name="csrf_token"]').value);
      Array.from(folder.files).forEach(file => {
        data.append('files[]', file, file.name);
        data.append('paths[]', file.webkitRelativePath.split('/').slice(1).join('/'));
      });
      const status = form.querySelector('[data-upload-status]');
      const button = form.querySelector('button[type="submit"]');
      button.disabled = true;
      status.textContent = '正在上传，请稍候…';
      try {
        const response = await fetch(form.action, {method: 'POST', body: data, credentials: 'same-origin'});
        if (!response.ok) throw new Error(`上传失败 (${response.status})`);
        location.assign(response.url);
      } catch (error) {
        status.textContent = error.message;
        button.disabled = false;
      }
    });
  });
});
