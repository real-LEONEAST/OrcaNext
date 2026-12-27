import { readFileSync, existsSync } from 'node:fs';
import { registerHooks } from 'node:module';
import ts from 'typescript';

// ArkUI provides this decorator at runtime on the device.
globalThis.Observed = target => target;
// The device answers syscap queries; tests flip this before opening a feature.
globalThis.canIUse = () => true;

const shims = new Map([
  ['@kit.PerformanceAnalysisKit', 'hilog'],
  ['@kit.ArkTS', 'arkts'],
  ['@kit.ArkData', 'storage'],
  ['@kit.AssetStoreKit', 'storage'],
  ['@kit.NetworkKit', 'websocket'],
  ['@kit.CryptoArchitectureKit', 'crypto'],
  ['@kit.CoreFileKit', 'file'],
  ['@kit.AbilityKit', 'ability'],
  ['@kit.NotificationKit', 'notification'],
  ['@kit.BasicServicesKit', 'basicservices'],
  ['@kit.UserAuthenticationKit', 'userauth'],
  ['@kit.LocalizationKit', 'localization']
]);

// Transpile the same .ets files that go into the HAP. Only the platform APIs are replaced.
registerHooks({
  resolve(specifier, context, next) {
    const shim = shims.get(specifier);
    if (shim) {
      return { url: new URL('./platform/' + shim + '.mjs', import.meta.url).href, shortCircuit: true };
    }
    if (specifier.startsWith('.') && context.parentURL?.startsWith('file:') &&
      (context.parentURL.endsWith('.ets') || specifier.endsWith('.ets') || specifier.endsWith('.ts'))) {
      for (const suffix of ['', '.ets', '.js', '.ts']) {
        const candidate = new URL(specifier + suffix, context.parentURL);
        if (/\.(?:ets|js|ts)$/.test(candidate.pathname) && existsSync(candidate)) {
          return { url: candidate.href, format: 'module', shortCircuit: true };
        }
      }
    }
    return next(specifier, context);
  },
  load(url, context, next) {
    if (url.endsWith('.ets') || url.endsWith('.ts')) {
      const source = readFileSync(new URL(url), 'utf8');
      const result = ts.transpileModule(source, {
        fileName: 'source.ts',
        compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 }
      });
      return { format: 'module', source: result.outputText, shortCircuit: true };
    }
    return next(url, context);
  }
});
