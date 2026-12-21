const CACHE_NAME = "novahub-shell-v1";
const APP_SHELL = ["/offline.html", "/icons/novahub-icon.svg", "/manifest.webmanifest"];
self.addEventListener("install", event => {
 event.waitUntil(caches.open(CACHE_NAME).then(cache => cache.addAll(APP_SHELL)).then(() => self.skipWaiting()));
});
self.addEventListener("activate", event => {
 event.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(key => key !== CACHE_NAME).map(key => caches.delete(key)))).then(() => self.clients.claim()));
});
self.addEventListener("fetch", event => {
 const request = event.request;
 const url = new URL(request.url);
 if (request.method !== "GET" || url.origin !== self.location.origin) return;
 if (request.mode === "navigate") {
  event.respondWith(fetch(request).catch(() => caches.match("/offline.html")));
  return;
 }
 if (url.pathname.startsWith("/icons/") || url.pathname === "/manifest.webmanifest") {
  event.respondWith(caches.match(request).then(cached => cached || fetch(request)));
 }
});