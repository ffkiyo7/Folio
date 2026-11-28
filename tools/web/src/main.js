// Folio's renderer. Swift calls window.Folio.* with the file's text (PageCall in
// Folio/Reader/PageProtocol.swift); outline, links, copy requests and context-menu details go back over the
// "folio" message handler (bridge.js). Built into Folio/Web/renderer.js by tools/web/build.mjs.
import { post } from './bridge.js';
import { render, append } from './render.js';
import { search, pick, reveal, clearSearch } from './search.js';
import { scrollToHeading } from './outline.js';
import { setAccent, setStyle } from './style.js';
import { selectionMarkdown, paintSelection } from './selection.js';
import { listen, setKeys, scrollToOffset } from './input.js';
import { renderDiff, scrollTop } from './diff.js';
import { setAnnotations, annotateSelection, scrollToAnnotation, watchAnnotation } from './annotations.js';
import { setAutoCopy, documentRich } from './copy.js';
import { setComments, setReviewMode, setActiveComment, commentSelection, scrollToComment } from './comments.js';

listen();
paintSelection();

// Everything Swift may call. Keep in step with PageCall and the queries in WebBridge.
window.Folio = {
  render, //                 (payload)        replace the document
  renderDiff, //             (payload)        show a diff instead (timeline, compare)
  scrollTop, //              (y)              follow the other pane of a comparison
  scrollToOffset, //         (y)              the window's scroll bar was dragged
  append, //                 (text)           new bytes at the end of a log
  search, //                 (query)          -> {count, items}: matches in the document
  pick, //                   (index)          scroll to a match and mark it
  reveal, //                 ({line, query})  mark the hit of a folder search on a source line
  clearSearch, //            ()               forget the matches, remove the mark
  scrollToHeading, //        (id, smooth)     an element id, or ":h<n>" for the n-th heading
  setAccent, //              (hex)
  setStyle, //               ({font, size, width, opacity})
  setAnnotations, //         ({items, numbers}) highlights to place now and after every render
  annotateSelection, //      (color, withNote) -> bool  the selection as an annotation (posts "annotate")
  scrollToAnnotation, //     (id)
  watchAnnotation, //        (id or null)     posts "annotationLeft" once the picked passage scrolls out of view
  setComments, //           ({items, userAvatar, active}) the file's threads: marks and avatar clusters
  setReviewMode, //          (on)             show/hide review mode highlights, avatar clusters & selection bubble
  setActiveComment, //       (id or null)     emphasize the active thread's highlight and avatar cluster
  commentSelection, //       () -> bool       the selection as a new comment (posts "comment")
  scrollToComment, //        (id)
  setKeys, //                ({down, up, next, prev, top, bottom})  reading keys, one or two characters each
  setAutoCopy, //            (on)             copy mouse selections at once
  setStale: (on) => document.body.classList.toggle('stale', !!on), // the file is gone: dim the last content
  selectionMarkdown, //      () -> string     the selection's Markdown source
  documentRich //             () -> {html, text}  the whole document for 拷贝全文为富文本
};

post({ type: 'ready' });
