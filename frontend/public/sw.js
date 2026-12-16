/* Takt service worker — Web Push + notification click */
self.addEventListener("push", (event) => {
  let data = { title: "Takt", body: "", url: "/app/projects", tag: "takt" };
  try {
    if (event.data) data = { ...data, ...event.data.json() };
  } catch (_) {
    /* ignore */
  }
  event.waitUntil(
    self.registration.showNotification(data.title || "Takt", {
      body: data.body || "",
      tag: data.tag || "takt",
      data: { url: data.url || "/app/projects" },
      icon: "/favicon.svg",
      badge: "/favicon.svg",
    })
  );
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const url = (event.notification.data && event.notification.data.url) || "/app/projects";
  event.waitUntil(
    clients.matchAll({ type: "window", includeUncontrolled: true }).then(async (list) => {
      for (const client of list) {
        if ("focus" in client) {
          try {
            const target = await client.navigate(url);
            if (target) return await target.focus();
          } catch (_) {
            // The window may have closed while the user clicked.
          }
        }
      }
      if (clients.openWindow) return clients.openWindow(url);
    })
  );
});
