// Turns the Wrapped cards into a tap-through story. Without JavaScript they stay a scrolling list.
const WRAPPED_CARD_MS = 7000;

$(document).ready(setUpShare);

$(document).ready(function() {
  const deck = document.querySelector('#wrapped .wrapped-deck');
  const cards = deck ? Array.from(deck.querySelectorAll('.wrapped-card')) : [];
  if (cards.length < 2) return;
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  let current = 0;
  let timer = null;
  let paused = false;
  let swallowClick = false;

  const progress = buildProgress(cards);
  const segments = Array.from(progress.children);
  const toggle = buildToggle(deck);

  function enterStory() {
    deck.classList.add('wrapped-story');
    deck.setAttribute('tabindex', '0');
    deck.prepend(progress);
    toggle.textContent = 'Show all as a list';
    show(current);
  }

  function leaveStory() {
    clearTimeout(timer);
    deck.classList.remove('wrapped-story');
    deck.removeAttribute('tabindex');
    progress.remove();
    cards.forEach(function(card) { card.classList.remove('active'); });
    toggle.textContent = 'Play as a story';
  }

  function inStory() { return deck.classList.contains('wrapped-story'); }

  function show(index) {
    current = Math.max(0, Math.min(index, cards.length - 1));
    cards.forEach(function(card, i) { card.classList.toggle('active', i === current); });
    segments.forEach(function(segment, i) {
      segment.classList.toggle('done', i < current);
      segment.classList.toggle('playing', i === current && autoplays());
      segment.classList.toggle('current', i === current);
    });
    countUp(cards[current], reducedMotion);
    schedule();
  }

  function autoplays() { return !reducedMotion && current < cards.length - 1; }

  function schedule() {
    clearTimeout(timer);
    if (!autoplays() || paused) return;
    timer = setTimeout(function() { show(current + 1); }, WRAPPED_CARD_MS);
  }

  function setPaused(value) {
    paused = value;
    deck.classList.toggle('wrapped-paused', paused);
    if (paused) {
      clearTimeout(timer);
    } else {
      // restart the current card's bar, since its timer restarts too
      const bar = segments[current];
      bar.classList.remove('playing');
      void bar.offsetWidth; // eslint-disable-line no-void
      bar.classList.toggle('playing', autoplays());
      schedule();
    }
  }

  deck.addEventListener('click', function(event) {
    if (swallowClick) { swallowClick = false; return; }
    if (!inStory() || event.target.closest('a, button')) return;
    const box = deck.getBoundingClientRect();
    show(event.clientX - box.left < box.width / 3 ? current - 1 : current + 1);
  });

  const keys = {
    'ArrowRight': function() { show(current + 1); },
    ' ': function() { show(current + 1); },
    'ArrowLeft': function() { show(current - 1); },
    'p': function() { setPaused(!paused); },
  };
  deck.addEventListener('keydown', function(event) {
    if (!inStory() || !keys[event.key]) return;
    keys[event.key]();
    event.preventDefault();
  });

  // press and hold to pause, as in other story viewers
  let holdTimer = null;
  deck.addEventListener('pointerdown', function() {
    if (!inStory()) return;
    holdTimer = setTimeout(function() { setPaused(true); holdTimer = 'held'; }, 250);
  });
  ['pointerup', 'pointercancel', 'pointerleave'].forEach(function(type) {
    deck.addEventListener(type, function() {
      if (holdTimer === 'held') {
        setPaused(false);
        // the click that ends a hold is not a tap
        swallowClick = type === 'pointerup';
      } else {
        clearTimeout(holdTimer);
      }
      holdTimer = null;
    });
  });

  document.addEventListener('visibilitychange', function() {
    if (inStory()) setPaused(document.hidden);
  });

  toggle.addEventListener('click', function() {
    if (inStory()) { leaveStory(); } else { enterStory(); deck.focus(); }
  });

  enterStory();
  deck.focus({ preventScroll: true });
});

// switches between the story and a plain list of every card
function buildToggle(deck) {
  const toggle = document.createElement('button');
  toggle.type = 'button';
  toggle.className = 'wrapped-toggle';
  deck.before(toggle);
  return toggle;
}

// a bar of one segment per card, filled as the story plays
function buildProgress(cards) {
  const progress = document.createElement('div');
  progress.className = 'wrapped-progress';
  cards.forEach(function() {
    const segment = document.createElement('div');
    segment.className = 'wrapped-segment';
    segment.appendChild(document.createElement('div'));
    progress.appendChild(segment);
  });
  return progress;
}

function countUp(card, reducedMotion) {
  card.querySelectorAll('[data-count]').forEach(function(el) {
    const target = parseInt(el.dataset.count, 10);
    if (reducedMotion || el.dataset.counted || !(target > 0)) return;
    el.dataset.counted = 'true';
    const start = performance.now();
    const length = 1400;
    function frame(now) {
      const t = Math.min((now - start) / length, 1);
      const eased = 1 - Math.pow(1 - t, 3);
      el.textContent = Math.round(target * eased).toLocaleString();
      if (t < 1) requestAnimationFrame(frame);
    }
    requestAnimationFrame(frame);
  });
}

function setUpShare() {
  document.querySelectorAll('#wrapped .wrapped-share').forEach(function(button) {
    button.addEventListener('click', function() {
      const url = button.dataset.url;
      const done = function() { button.textContent = 'Link copied!'; };
      if (navigator.share && window.matchMedia('(pointer: coarse)').matches) {
        navigator.share({ title: document.title, url: url }).catch(function() { /* the sheet was dismissed */ });
      } else if (navigator.clipboard) {
        navigator.clipboard.writeText(url).then(done, function() { window.prompt('Copy this link:', url); });
      } else {
        window.prompt('Copy this link:', url);
      }
    });
  });
}
