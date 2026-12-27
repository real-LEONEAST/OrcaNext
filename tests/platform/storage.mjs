const stores = new Map();
const secrets = new Map();
const Tag = { ALIAS: 1, SECRET: 2, RETURN_TYPE: 3, CONFLICT_RESOLUTION: 4 };
const alias = query => Buffer.from(query.get(Tag.ALIAS)).toString('utf8');
const missing = () => Object.assign(new Error('No asset'), { code: 24000002 });

export const preferences = {
  async getPreferences(_context, name) {
    const values = stores.get(name) ?? new Map();
    stores.set(name, values);
    return {
      async has(key) { return values.has(key); },
      async get(key, fallback) { return values.has(key) ? values.get(key) : fallback; },
      async put(key, value) { values.set(key, value); },
      async flush() {}
    };
  },
  getPreferencesSync(_context, options) {
    const values = stores.get(options?.name) ?? new Map();
    stores.set(options?.name, values);
    return {
      getSync(key, fallback) { return values.has(key) ? values.get(key) : fallback; },
      putSync(key, value) { values.set(key, value); },
      flush() { return Promise.resolve(); }
    };
  }
};

export function resetPreferences() {
  stores.clear();
}

export const asset = {
  Tag, ErrorCode: { NOT_FOUND: 24000002 }, ReturnType: { ALL: 0 }, ConflictResolution: { OVERWRITE: 0 },
  async add(attributes) {
    const key = alias(attributes);
    const secret = attributes.get(Tag.SECRET);
    if ((secrets.has(key) && attributes.get(Tag.CONFLICT_RESOLUTION) !== 0) || secret.length < 1 || secret.length > 1024) {
      throw new Error('Invalid asset');
    }
    secrets.set(key, secret.slice());
  },
  async query(query) {
    const secret = secrets.get(alias(query));
    if (!secret) throw missing();
    return [new Map([[Tag.SECRET, secret.slice()]])];
  },
  async remove(query) {
    if (!secrets.delete(alias(query))) throw missing();
  }
};
