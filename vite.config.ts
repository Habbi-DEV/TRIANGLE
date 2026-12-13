import { defineConfig, loadEnv } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'
import { VitePWA } from 'vite-plugin-pwa'

// https://vite.dev/config/
export default defineConfig(async ({ mode }) => {
  const plugins = [
    react(),
    tailwindcss(),
    VitePWA({
      // 'prompt': a new build waits in the background until the user taps
      // "Mettre à jour" in <UpdatePrompt /> (src/components/UpdatePrompt.tsx),
      // which also does the registration — hence injectRegister: false.
      registerType: 'prompt',
      injectRegister: false,
      includeAssets: [
        'icons/favicon-16.png',
        'icons/favicon-32.png',
        'icons/apple-touch-icon.png',
        'icons/icon-192.png',
        'icons/icon-512.png',
        'icons/icon-192-maskable.png',
        'icons/icon-512-maskable.png',
        'favicon.svg',
      ],
      manifest: {
        name: 'TRIANGLE',
        short_name: 'TRIANGLE',
        description: 'TRIANGLE — commande en ligne, e-menu et suivi de commande',
        start_url: '/?source=pwa',
        scope: '/',
        display: 'standalone',
        orientation: 'portrait',
        background_color: '#ffffff',
        theme_color: '#f97316',
        lang: 'fr',
        icons: [
          { src: 'icons/icon-192.png', sizes: '192x192', type: 'image/png', purpose: 'any' },
          { src: 'icons/icon-512.png', sizes: '512x512', type: 'image/png', purpose: 'any' },
          { src: 'icons/icon-192-maskable.png', sizes: '192x192', type: 'image/png', purpose: 'maskable' },
          { src: 'icons/icon-512-maskable.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' },
        ],
      },
      workbox: {
        // Pulls public/push-sw.js's push/notificationclick listeners into
        // the SW this plugin generates — generateSW (used here, via
        // runtimeCaching below) doesn't support hand-writing the whole
        // file, but does support bolting on extra scripts this way.
        importScripts: ['push-sw.js'],
        // Precache the app shell and small vector/font assets. Product and
        // hero images are intentionally excluded here: the CacheFirst image
        // runtime rule below stores them as customers view them, avoiding a
        // large first-install download while preserving repeat/offline access.
        globPatterns: ['**/*.{js,css,html,svg,woff2}'],
        navigateFallback: '/index.html',
        runtimeCaching: [
          // Menu data (categories/products/promotions) — full offline support:
          // show the last cached version immediately, refresh in the
          // background whenever a connection is available.
          {
            urlPattern: ({ url }) =>
              url.pathname.startsWith('/api/categories') || url.pathname.startsWith('/api/products'),
            handler: 'StaleWhileRevalidate',
            options: {
              cacheName: 'triangle-menu-data',
              expiration: { maxEntries: 50, maxAgeSeconds: 60 * 60 * 24 * 7 },
            },
          },
          // Restaurant settings (name/logo/currency) — same treatment, it's
          // what drives the header branding on first paint.
          {
            urlPattern: ({ url }) => url.pathname.startsWith('/api/settings'),
            handler: 'StaleWhileRevalidate',
            options: {
              cacheName: 'triangle-settings',
              expiration: { maxEntries: 5, maxAgeSeconds: 60 * 60 * 24 * 7 },
            },
          },
          // SECURITY FIX: sensitive APIs (orders/driver-orders/stats/staff) are
          // NetworkOnly — never cached. Caching PII in Cache Storage keeps it
          // readable by any XSS for 24h, shared across users on one device,
          // and not purged on logout. Public menu/settings stay cached.
          // Product photos and any remote image host (e.g. Supabase storage)
          // — cache-first, they rarely change once uploaded.
          {
            urlPattern: ({ request, url }) =>
              request.destination === 'image' || url.pathname.startsWith('/images/'),
            handler: 'CacheFirst',
            options: {
              cacheName: 'triangle-images',
              expiration: { maxEntries: 150, maxAgeSeconds: 60 * 60 * 24 * 30 },
            },
          },
        ],
      },
      devOptions: {
        // Lets `npm run dev` register a service worker too, so offline
        // behavior can be tested without a full build.
        enabled: true,
        type: 'module',
      },
    }),
  ];
  try {
    // @ts-ignore
    const m = await import('./.vite-source-tags.js');
    plugins.push(m.sourceTags());
  } catch {}

  const env = loadEnv(mode, process.cwd(), ['VITE_', 'NEXT_PUBLIC_']);
  const processEnvDefines: Record<string, string> = {};
  for (const [key, value] of Object.entries(env)) {
    processEnvDefines[`process.env.${key}`] = JSON.stringify(value);
  }

  return {
    plugins,
    envPrefix: ['VITE_', 'NEXT_PUBLIC_'],
    define: processEnvDefines,
  };
})
