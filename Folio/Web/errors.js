// Generated from tools/web/src by tools/web/build.mjs; edit the sources there.
(() => {
  // src/errors.js
  addEventListener("error", (e) => {
    try {
      webkit.messageHandlers.folio.postMessage({ type: "error", message: String(e.message), where: (e.filename || "") + ":" + e.lineno });
    } catch (_) {
    }
  });
})();
