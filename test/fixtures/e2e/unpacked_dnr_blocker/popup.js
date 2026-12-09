(function () {
  const statusEl = document.getElementById('status');
  const manifest = chrome.runtime.getManifest();
  const rulesets = (manifest.declarative_net_request && manifest.declarative_net_request.rule_resources) || [];
  if (statusEl) {
    statusEl.textContent = manifest.name + ' v' + manifest.version + ' (' + rulesets.length + ' ruleset)';
  }
})();
