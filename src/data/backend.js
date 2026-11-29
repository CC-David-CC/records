/** Local adapters for record bases, preferences, and journals. */

export function isQuota(err) {
  const code = String(err?.code || err?.error?.code || '');
  return code === 'storage_limit_reached' || err?.status === 413;
}

/** In-memory files, for tests. */
export function memoryBackend() {
  const files = new Map();
  let clock = 1_000_000;
  const calls = [];
  return {
    kind: 'memory',
    files,
    calls,
    async read(path) {
      calls.push(['read', path]);
      const f = files.get(path);
      if (!f) return null;
      return { text: typeof f.data === 'string' ? f.data : await f.data.text(), modified: f.modified, size: f.size };
    },
    async readBlob(path) {
      const f = files.get(path);
      if (!f) return null;
      return f.data instanceof Blob ? f.data : new Blob([f.data]);
    },
    async write(path, data) {
      calls.push(['write', path]);
      clock += 1000;
      const size = typeof data === 'string' ? data.length : data.size;
      files.set(path, { data, modified: clock, size });
      return { modified: clock, size };
    },
    async stat(path) {
      const f = files.get(path);
      return f ? { modified: f.modified, size: f.size } : null;
    },
    async remove(path) {
      calls.push(['remove', path]);
      files.delete(path);
      for (const k of [...files.keys()]) if (k.startsWith(`${path}/`)) files.delete(k);
    },
    async copy(from, to) {
      const f = files.get(from);
      if (f) files.set(to, { ...f });
    },
  };
}

/** IndexedDB files, for the ?local development mode. */
export async function indexedDbBackend(name = 'records-local') {
  const db = await openDb(name, 'files');
  const tx = (mode, fn) =>
    new Promise((resolve, reject) => {
      const t = db.transaction('files', mode);
      const req = fn(t.objectStore('files'));
      t.oncomplete = () => resolve(req?.result);
      t.onerror = () => reject(t.error);
    });
  return {
    kind: 'local',
    async read(path) {
      const f = await tx('readonly', (s) => s.get(path));
      if (!f) return null;
      const text = typeof f.data === 'string' ? f.data : await new Blob([f.data]).text();
      return { text, modified: f.modified, size: f.size };
    },
    async readBlob(path) {
      const f = await tx('readonly', (s) => s.get(path));
      if (!f) return null;
      return new Blob([f.data], { type: f.type || '' });
    },
    async write(path, data) {
      const stored = typeof data === 'string' ? data : await data.arrayBuffer();
      const modified = Date.now();
      const size = typeof data === 'string' ? data.length : data.size;
      await tx('readwrite', (s) => s.put({ data: stored, modified, size, type: data.type || '' }, path));
      return { modified, size };
    },
    async stat(path) {
      const f = await tx('readonly', (s) => s.get(path));
      return f ? { modified: f.modified, size: f.size } : null;
    },
    async remove(path) {
      const keys = await tx('readonly', (s) => s.getAllKeys());
      await tx('readwrite', (s) => {
        let last = null;
        for (const k of keys) if (k === path || String(k).startsWith(`${path}/`)) last = s.delete(k);
        return last;
      });
    },
    async copy(from, to) {
      const f = await tx('readonly', (s) => s.get(from));
      if (f) await tx('readwrite', (s) => s.put(f, to));
    },
  };
}

export function openDb(name, store) {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open(name, 1);
    req.onupgradeneeded = () => req.result.createObjectStore(store);
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

/* ------------------------------------------------------------------- kv */

export function localKv(prefix = 'records-local:') {
  return {
    async get(key) {
      try {
        const v = localStorage.getItem(prefix + key);
        return v === null ? null : JSON.parse(v);
      } catch {
        return null;
      }
    },
    async set(key, value) {
      try {
        localStorage.setItem(prefix + key, JSON.stringify(value));
      } catch {
        /* storage full or blocked */
      }
      return true;
    },
  };
}

export function memoryKv() {
  const data = new Map();
  return {
    data,
    async get(key) {
      return data.has(key) ? structuredClone(data.get(key)) : null;
    },
    async set(key, value) {
      data.set(key, structuredClone(value));
      return true;
    },
  };
}
