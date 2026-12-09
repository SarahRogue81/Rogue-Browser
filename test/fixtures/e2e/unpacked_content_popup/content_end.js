(function () {
  window.__rogueContentEnd = true;
  let banner = document.getElementById('rogue-e2e-banner');
  if (!banner && document.body) {
    banner = document.createElement('div');
    banner.id = 'rogue-e2e-banner';
    document.body.appendChild(banner);
  }
  if (banner) {
    banner.dataset.extensionId = chrome.runtime.id || '';
  }
})();
