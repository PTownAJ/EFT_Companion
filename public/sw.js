// Offline support. The app's own files are fetched fresh from the website whenever there's a connection
// (so updates pushed to GitHub show up on the next open) and kept in a cache for when there isn't.
// Item pictures, map images and the map library come from other sites and are left to the browser.
const CACHE = 'tarkov-tracker-v1';
const CORE = ['./', 'index.html', 'data.json', 'story.json', 'fingerprints.json', 'teaching.json', 'photos.json', 'manifest.webmanifest', 'icons/icon-192.png', 'icons/icon-512.png'];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(CACHE).then(c => c.addAll(CORE)).then(() => self.skipWaiting()));
});

self.addEventListener('activate', e => {
  e.waitUntil(caches.keys()
    .then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k))))
    .then(() => self.clients.claim()));
});

self.addEventListener('fetch', e => {
  const url = new URL(e.request.url);
  if (e.request.method !== 'GET' || url.origin !== self.location.origin) return;
  // network first, fall back to the cached copy when offline
  e.respondWith(
    fetch(e.request, {cache: 'no-cache'})
      .then(res => {
        if (res.ok) { const copy = res.clone(); caches.open(CACHE).then(c => c.put(e.request, copy)); }
        return res;
      })
      .catch(() => caches.match(e.request).then(hit => hit || caches.match('index.html')))
  );
});
