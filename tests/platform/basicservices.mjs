export class BusinessError extends Error {
  constructor(code, message) {
    super(message ?? `Business error ${code}`);
    this.code = code ?? 0;
  }
}

export const deviceInfo = { deviceType: 'phone' };
