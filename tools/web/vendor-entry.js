// Everything the renderer needs from npm, exposed on one global. Kept apart from the renderer's own bundle so
// the committed renderer.js stays readable and only changes when src/ does.
import MarkdownIt from 'markdown-it';
import footnote from 'markdown-it-footnote';
import taskLists from 'markdown-it-task-lists';
import frontMatter from 'markdown-it-front-matter';
import katexPlugin from '@vscode/markdown-it-katex';
import alerts from 'markdown-it-github-alerts';
import hljs from 'highlight.js';

window.FolioVendor = {
  MarkdownIt,
  footnote,
  taskLists,
  frontMatter,
  katex: katexPlugin.default || katexPlugin,
  alerts,
  hljs
};
