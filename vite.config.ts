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
          // SECURITY: private or staff-scoped API responses must never enter
          // shared Cache Storage. Customer products opt into the public cache
          // with ?public=1; staff product/variant/image calls stay NetworkOnly.
          // The admin schema endpoint is also NetworkOnly even when PR #19 is
          // integrated later.
          {
            urlPattern: ({ url }) =>
              (url.pathname === '/api/products' &&
                (url.searchParams.get('public') !== '1' ||
                  url.searchParams.has('variants') ||
                  url.searchParams.has('images'))) ||
              [
                '/api/orders',
                '/api/driver-orders',
                '/api/stats',
                '/api/staff',
                '/api/inventory',
                '/api/tables',
                '/api/upload',
                '/api/push',
              ].includes(url.pathname) ||
              (url.pathname === '/api/settings' && url.searchParams.get('schema') === '1'),
            handler: 'NetworkOnly',
          },
          // Public customer menu data — only the explicit public product
          // response is cached; manager responses include stock and stay online-only.
          {
            urlPattern: ({ url }) =>
              url.pathname.startsWith('/api/categories') ||
              (url.pathname === '/api/products' &&
                url.searchParams.get('public') === '1' &&
                !url.searchParams.has('variants') &&
                !url.searchParams.has('images')),
            handler: 'StaleWhileRevalidate',
            options: {
              cacheName: 'triangle-menu-data',
              expiration: { maxEntries: 50, maxAgeSeconds: 60 * 60 * 24 * 7 },
            },
          },
          // Restaurant settings (name/logo/currency) — public fields only.
          // The private schema endpoint above is explicitly excluded.
          {
            urlPattern: ({ url }) =>
              url.pathname === '/api/settings' && url.searchParams.get('schema') !== '1',
            handler: 'StaleWhileRevalidate',
            options: {
              cacheName: 'triangle-settings',
              expiration: { maxEntries: 5, maxAgeSeconds: 60 * 60 * 24 * 7 },
            },
          },
          // Product photos and remote image hosts (e.g. Supabase storage) are
          // cached after first use, not downloaded during initial PWA install.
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
