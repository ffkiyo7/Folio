// Logs follow their end while the reader is at the bottom; scrolling up pauses following.
import { followBtn, S } from './state.js';

export const atBottom = () => window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 8;

export const scrollToBottom = () => {
  window.scrollTo(0, document.documentElement.scrollHeight);
  if (S.view) S.view.draw();
};

export const setFollowing = (on) => {
  S.following = on;
  followBtn.hidden = S.kind !== 'log';
  followBtn.classList.toggle('on', on);
  followBtn.setAttribute('aria-pressed', on ? 'true' : 'false');
};
