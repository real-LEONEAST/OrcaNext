export class BusinessError extends Error {
  constructor(code, message) {
    super(message ?? `Business error ${code}`);
    this.code = code ?? 0;
  }
}

export const deviceInfo = { deviceType: 'phone' };

// ArkTS annotations are compile-time only. Node's TS loader retains the imports.
export const SuppressWarningsType = { SYSCAP: 'syscap' };
export const SuppressWarnings = () => () => {};
