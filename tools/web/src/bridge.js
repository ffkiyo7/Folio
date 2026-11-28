// The page's side of the bridge. Swift calls window.Folio.* (main.js); the page answers over the "folio"
// message handler. Every message has a `type`, decoded by PageMessage in Folio/Reader/PageProtocol.swift:
//
//   ready                         the renderer is loaded, once
//   outline   items: [{id, level, text}]
//   heading   id: string | null   the current heading changed
//   anchor    line, delta         the reading position, after scrolling settles
//   link      href, newWindow     a link was clicked
//   copy      text                a code block's copy button
//   context   href, rawHref, text what a context menu is about to be opened on
//   scroll    top                 a comparison pane scrolled (diff.js)
//   metrics   top, height, view   scroll offset, page height and window height, for the window's scroll bar
//   annotate  quote, prefix, suffix, line, color, withNote   a new annotation (annotations.js)
//   annotations found: [id], missing: [id]                   where the annotations were placed
//   annotationClicked id
//   annotationLeft    id          the picked annotation's passage scrolled out of view (watchAnnotation)
//   copySelection                 the annotation bar's 拷贝, or a mouse selection with 自动拷贝 on
//   comment   line, quote, x, y, w, h   a new comment on the selection (comments.js); the rect is the selection's
//   commentClicked id             a comment's bubble or underline
//   commentsPlaced missing: [id]  threads whose quote isn't in their block any more
//   error     message, where      a script error (errors.js)

export const V = window.FolioVendor;

export const post = (msg) => {
  try { window.webkit.messageHandlers.folio.postMessage(msg); } catch (e) { /* not hosted by Folio */ }
};

export const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
