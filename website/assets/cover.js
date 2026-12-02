const album = document.querySelector('[data-pickly-album]');
if (album) {
  const reel = album.querySelector('.pickly-reel');
  const prints = [...reel.querySelectorAll('.pickly-print')];
  const search = album.querySelector('input[type="search"]');
  const arrows = album.querySelector('.pickly-arrows');
  const [previous, next] = arrows.querySelectorAll('button');
  const result = album.querySelector('.pickly-result');
  const empty = album.querySelector('.pickly-empty');

  const filters = album.querySelector('.pickly-filters');
  const groups = [...filters.querySelectorAll('details')];
  const reset = album.querySelector('.pickly-reset');
  const translate = (text, language) => window.appSiteLanguage?.translate(text, language) ?? text;
  const filterLabels = [];
  const allLabels = {rating: '모든 별점', people: '모든 사람', place: '모든 장소'};
  let photoCount = prints.length;

  function updateCopy() {
    const english = document.documentElement.lang === 'en';
    for (const { text, label } of filterLabels) label.data = translate(text);
    result.textContent = english ? `${photoCount} ${photoCount === 1 ? 'photo' : 'photos'}` : `사진 ${photoCount}장`;
  }

  // Match the app's minimum rating and single choice per category.
  for (const group of groups) {
    const key = group.dataset.filter;
    const options = [['', allLabels[key]]];
    if (key === 'rating') {
      options.push(['0', '별점 없음']);
      for (let rating = 1; rating <= 5; rating++) options.push([String(rating), `${rating}점 이상`]);
    } else {
      const values = [...new Set(prints.flatMap(print => print.dataset[key].split('|')).filter(Boolean))];
      values.sort((a, b) => a.localeCompare(b, 'ko'));
      for (const value of values) options.push([value, value]);
    }
    const menu = group.querySelector('.pickly-options');
    for (const [value, text] of options) {
      const option = document.createElement('label');
      const radio = document.createElement('input');
      radio.type = 'radio';
      radio.name = key;
      radio.value = value;
      radio.checked = value === '';
      const label = document.createTextNode('');
      filterLabels.push({ text, label });
      option.append(radio, label);
      menu.append(option);
    }
  }

  function updateArrows() {
    previous.disabled = reel.scrollLeft <= 2;
    next.disabled = reel.scrollWidth - reel.clientWidth - reel.scrollLeft <= 2;
  }

  function searchAlbum() {
    const normalize = value => value.normalize().toLowerCase();
    const term = normalize(search.value.trim());
    const selected = {};
    for (const group of groups) {
      const value = group.querySelector('input:checked').value;
      selected[group.dataset.filter] = value;
      group.classList.toggle('is-filtered', value !== '');
    }
    const visible = prints.filter(print => {
      const {rating, people, place, search: keywords} = print.dataset;
      const companions = people.split('|');
      const title = print.querySelector('.pickly-print-name').textContent;
      const metadata = [place, ...companions];
      const searchable = [title, keywords, ...metadata, ...metadata.map(value => translate(value, 'en'))];
      const ratingMatches = selected.rating === '0' ? rating === '0' : Number(rating) >= Number(selected.rating);
      const matches = ratingMatches
        && (!selected.place || selected.place === place)
        && (!selected.people || companions.includes(selected.people))
        && searchable.some(value => normalize(value).includes(term));
      print.hidden = !matches;
      return !print.hidden;
    });
    reel.hidden = !visible.length;
    empty.hidden = visible.length > 0;
    photoCount = visible.length;
    updateCopy();
    arrows.hidden = visible.length < 2;
    reset.hidden = !search.value && !Object.values(selected).some(Boolean);
    reel.scrollLeft = 0;
    updateArrows();
  }

  filters.hidden = false;
  search.closest('label').hidden = false;
  filters.addEventListener('change', searchAlbum);
  reset.addEventListener('click', () => {
    for (const all of filters.querySelectorAll('input[value=""]')) all.checked = true;
    search.value = '';
    searchAlbum();
    filters.querySelector('summary').focus();
  });
  function closeFiltersOutside(event) {
    for (const group of groups) {
      if (group.open && !group.contains(event.target)) group.open = false;
    }
  }
  document.addEventListener('click', closeFiltersOutside);
  document.addEventListener('focusin', closeFiltersOutside);
  document.addEventListener('keydown', event => {
    if (event.key !== 'Escape') return;
    const group = filters.querySelector('details[open]');
    if (group) {
      group.open = false;
      group.querySelector('summary').focus();
      event.preventDefault();
    }
  });
  search.addEventListener('input', searchAlbum);
  for (const arrow of [previous, next]) {
    arrow.addEventListener('click', () => {
      const start = reel.getBoundingClientRect().left;
      const offsets = prints.filter(print => !print.hidden)
        .map(print => print.getBoundingClientRect().left - start);
      const distance = arrow === next
        ? offsets.find(offset => offset > 2)
        : offsets.slice().reverse().find(offset => offset < -2);
      const smooth = !matchMedia('(prefers-reduced-motion: reduce)').matches;
      reel.scrollBy({left: distance ?? 0, behavior: smooth ? 'smooth' : 'instant'});
    });
  }
  reel.addEventListener('scroll', updateArrows, {passive: true});
  new ResizeObserver(updateArrows).observe(reel);
  document.addEventListener('app-site-language-change', updateCopy);
  searchAlbum();
}
