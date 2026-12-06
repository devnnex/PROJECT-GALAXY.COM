import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

const buildId = Date.now().toString(36);

export default defineConfig(({ command }) => ({
  plugins: [react(), {
    name: 'galaxy-build-version',
    transformIndexHtml(html) { return html.replaceAll('__GALAXY_LAUNCH_VERSION__', buildId); },
    generateBundle() { this.emitFile({ type: 'asset', fileName: 'version.json', source: JSON.stringify({ version: buildId }) }); },
  }],
  define: { __GALAXY_BUILD_ID__: JSON.stringify(buildId) },
  // Relative paths work on GitHub Pages and when the repository is served locally.
  base: command === 'build' ? './' : '/',
  // Limit database test workers and avoid collecting the nested backup checkout.
  test: { include: ['tests/**/*.test.{js,jsx,ts,tsx}'], maxWorkers: 2 },
  build: {
    target: ['es2020', 'safari14'],
    cssTarget: 'safari14',
    minify: 'oxc',
    sourcemap: false,
    rollupOptions: { input: 'app.html' },
  },
}));
