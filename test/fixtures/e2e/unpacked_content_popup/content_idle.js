(function () {
  window.__rogueContentIdle = true;
  chrome.storage.local.get(['highlightColor'], function (result) {
    if (chrome.runtime.lastError) {
      return;
    }
    const banner = document.getElementById('rogue-e2e-banner');
    if (banner && result && result.highlightColor) {
      banner.style.borderColor = result.highlightColor;
    }
    chrome.runtime.sendMessage({
      type: 'CONTENT_READY',
      url: window.location.href
    });
  });
})();
