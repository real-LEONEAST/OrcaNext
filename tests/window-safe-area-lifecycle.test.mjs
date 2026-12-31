import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import * as layout from '../entry/src/main/ets/ui/theme/WindowLayout.ets';

// Exercise the actual lifecycle methods without loading the ability's unrelated services.
function load(path, modules) {
  const source = readFileSync(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8');
  const { outputText } = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }
  });
  const exports = {};
  Function('exports', 'require', 'AppStorage', 'LocalStorage', outputText)(
    exports, name => modules[name], new Map(), Map);
  return exports;
}

const core = ['avoidAreaChange', 'windowSizeChange', 'windowStatusChange'];
const title = 'windowTitleButtonRectChange';
const fold = 'foldDisplayModeChange';

function fixture({ desktop = false, foldable = false, failOn = [], failOff = [] } = {}) {
  const registered = new Map();
  const attached = [];
  const detached = [];
  const warnings = [];
  const events = {
    on(name, callback) {
      if (failOn.includes(name)) throw Object.assign(new Error('unsupported'), { code: 801 });
      attached.push(name);
      registered.set(name, callback);
    },
    off(name, callback) {
      detached.push([name, callback]);
      if (failOff.includes(name)) throw Object.assign(new Error('off failed'), { code: 401 });
      if (main.destroyed && name !== fold) {
        throw Object.assign(new Error('This window state is abnormal.[window][off]msg: Window is nullptr.'),
          { code: 1300002 });
      }
    }
  };
  const main = {
    ...events,
    getUIContext: () => ({ setKeyboardAvoidMode() {}, px2vp: value => value }),
    getWindowProperties: () => ({ windowRect: { width: 800, height: 600 } }),
    getWindowStatus: () => layout.WINDOW_STATUS_FLOATING,
    getWindowAvoidArea: () => undefined,
    getWindowDecorHeight: () => 40,
    getWindowDecorVisible: () => true,
    getDecorButtonStyle: () => ({}),
    setWindowTitleMoveEnabled() {}, setDecorButtonStyle() {}, setWindowDecorVisible() {}, setWindowDecorHeight() {},
    getTitleButtonRect: () => ({ right: 0, top: 0, width: 120, height: 40 })
  };
  const modules = {
    './WindowLayout': layout,
    '@kit.AbilityKit': { UIAbility: class {}, ConfigurationConstant: { ColorMode: {} } },
    '@kit.BasicServicesKit': { deviceInfo: { deviceType: desktop ? 'pc' : 'phone', sdkApiVersion: 24 } },
    '@kit.PerformanceAnalysisKit': { hilog: { info() {}, debug() {}, warn: (...args) => warnings.push(args) } },
    '@kit.ArkUI': {
      KeyboardAvoidMode: { RESIZE: 1 },
      window: { AvoidAreaType: { TYPE_SYSTEM: 0, TYPE_CUTOUT: 1, TYPE_NAVIGATION_INDICATOR: 2, TYPE_KEYBOARD: 3 },
        WindowStatusType: { UNDEFINED: 0 } },
      display: { ...events, isFoldable: () => foldable, getFoldStatus: () => 0 }
    }
  };
  const { WindowSafeArea } = load('ui/theme/WindowSafeArea.ets', modules);
  const { default: Ability } = load('entryability/EntryAbility.ets', modules);
  const storage = { setOrCreate() {} };
  const area = new WindowSafeArea(main, storage);
  const ability = new Ability();
  ability.safeArea = area;
  function checkDetached(names) {
    assert.deepEqual(attached, names);
    assert.deepEqual(detached, names.map(name => [name, registered.get(name)]));
    assert.equal(area.context, undefined);
    assert.equal(area.bound, false);
  }
  return { area, ability, main, checkDetached, warnings, registered };
}

test('stage teardown detaches before native destruction and invalidates pending layout callbacks', () => {
  const { area, ability, main, checkDetached } = fixture();
  area.start(false);
  const generation = ability.stageGeneration;
  ability.onWindowStageWillDestroy({});
  assert.notEqual(ability.stageGeneration, generation);
  checkDetached(core);
  main.destroyed = true;
  ability.onWindowStageDestroy();
  checkDetached(core);
});

test('late stage destruction with window.off error 1300002 still removes display listener and completes cleanup', () => {
  const { area, ability, main, checkDetached, registered } = fixture({ foldable: true });
  area.start(false);
  main.destroyed = true;
  ability.onWindowStageDestroy();
  assert.equal(ability.safeArea, undefined);
  area.stop();
  checkDetached([...core, fold]);
  let reads = 0;
  main.getWindowProperties = () => { reads++; };
  registered.get('windowSizeChange')({});
  registered.get(fold)(0);
  assert.equal(reads, 0);
});

test('only successful subscriptions are detached after partial registration and duplicate start/stop', () => {
  const { area, checkDetached } = fixture({ desktop: true, foldable: true, failOn: [core[1], title] });
  area.stop();
  area.start(false);
  area.start(false);
  area.stop();
  area.stop();
  checkDetached([core[0], core[2], fold]);
});

test('a missing window context leaves no subscriptions and allows a later start', () => {
  const { area, main, checkDetached } = fixture();
  const getContext = main.getUIContext;
  main.getUIContext = () => { throw Object.assign(new Error('window gone'), { code: 1300002 }); };
  area.start(false);
  area.stop();
  checkDetached([]);
  main.getUIContext = getContext;
  area.start(false);
  area.stop();
  checkDetached(core);
});

test('independent off failures on size, title and fold are diagnosed and never retried', () => {
  const failOff = [core[1], title, fold];
  const { area, checkDetached, warnings } = fixture({ desktop: true, foldable: true, failOff });
  area.start(false);
  area.stop();
  area.stop();
  checkDetached([...core, title, fold]);
  for (const name of failOff) {
    assert.ok(warnings.some(args => args.join(' ').includes(name) && args.join(' ').includes('401')), name);
  }
});
