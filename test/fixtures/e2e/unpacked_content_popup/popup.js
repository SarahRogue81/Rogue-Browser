(function () {
  const statusEl = document.getElementById('status');
  const saveBtn = document.getElementById('save-btn');
  const queryTabBtn = document.getElementById('query-tab-btn');

  const manifest = chrome.runtime.getManifest();
  if (statusEl) {
    statusEl.textContent = manifest.name + ' (' + chrome.runtime.id + ')';
  }

  async function saveSettings() {
    await chrome.storage.local.set({ highlightColor: '#1a73e8', count: 1 });
    const data = await chrome.storage.local.get(['highlightColor', 'count']);
    if (statusEl) {
      statusEl.textContent = 'Saved: ' + data.highlightColor + ' #' + data.count;
    }
  }

  function queryActiveTab() {
    chrome.tabs.query({ active: true, currentWindow: true }, function (tabs) {
      if (chrome.runtime.lastError || !tabs || tabs.length === 0) {
        if (statusEl) {
          statusEl.textContent = 'No active tab';
        }
        return;
      }
      chrome.tabs.sendMessage(tabs[0].id, { action: 'PING' }, function (resp) {
        if (chrome.runtime.lastError) {
          if (statusEl) {
            statusEl.textContent = 'Ping error: ' + chrome.runtime.lastError.message;
          }
          return;
        }
        if (statusEl) {
          statusEl.textContent = 'Tab ' + tabs[0].id + ' responded: ' + JSON.stringify(resp || {});
        }
      });
    });
  }

  if (saveBtn) {
    saveBtn.addEventListener('click', function () {
      saveSettings();
    });
  }
  if (queryTabBtn) {
    queryTabBtn.addEventListener('click', function () {
      queryActiveTab();
    });
  }
})();
