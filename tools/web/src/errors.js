// Loaded before everything else: reports script errors to the app (printed in debug builds).
addEventListener('error', (e) => {
  try { webkit.messageHandlers.folio.postMessage({ type: 'error', message: String(e.message), where: (e.filename || '') + ':' + e.lineno }); } catch (_) {}
});
