import {readFileSync} from 'node:fs';
import { defineConfig } from 'vite';

export default defineConfig({
  base: './',
  plugins: [{
    name:'records-document-exchange',
    generateBundle() {
      this.emitFile({type:'asset',fileName:'document-exchange.mjs',
        source:readFileSync(new URL('./webos/document-exchange.mjs',import.meta.url))});
    },
  }],
  build: {
    target: 'es2022',
    cssTarget: 'safari15',
  },
  server: {
    port: 5261,
    strictPort: true,
  },
  test: {
    environment: 'jsdom',
    include: ['tests/**/*.test.js'],
    setupFiles: ['tests/setup.js'],
  },
});
