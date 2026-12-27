import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import {
  AboutLinkAttempt, buildOpenLinkOptions, isUserCancelled
} from '../entry/src/main/ets/ui/models/AboutLinks.ets';
import {
  APP_AUTHOR_URL, APP_QINGQI_STORE, APP_STORE, APP_UPSTREAM_REPO
} from '../entry/src/main/ets/ui/models/AppRelease.ets';

const read = path => readFileSync(new URL('../entry/src/main/ets/' + path + '.ets', import.meta.url), 'utf8')
  .replaceAll('\r', '');
const $r = key => key.split('.').at(-1);
const localized = key => key;

function component(source, names, dependencies = {}) {
  const methods = names.map(name => {
    const result = source.match(new RegExp('^  (?:private )?(?:async )?' + name + '\\([^]*?^  }', 'm'));
    assert.ok(result, name);
    return result[0];
  });
  const code = ts.transpileModule('class Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  return Function(...Object.keys(dependencies), code + '\nreturn new Page();')(...Object.values(dependencies));
}

function hostFixture(overrides = {}) {
  const calls = { canOpen: [], deep: [], web: [], errors: 0 };
  let active = true;
  const host = {
    canOpenLink(link) { calls.canOpen.push(link); return true; },
    openDeepLink: async (link, options) => { calls.deep.push({ link, options }); },
    openWeb: async uri => { calls.web.push(uri); },
    sdkApiVersion: 26,
    isActive: () => active,
    reportFailure: () => { calls.errors++; },
    ...overrides
  };
  return { host, calls, setActive: value => { active = value; } };
}

test('deep-link success opens the store once and never opens the web fallback', async () => {
  const { host, calls } = hostFixture();
  await new AboutLinkAttempt(host, APP_QINGQI_STORE, APP_STORE).run();
  assert.deepEqual(calls.canOpen, [APP_QINGQI_STORE]);
  assert.equal(calls.deep.length, 1);
  assert.equal(calls.deep[0].link, APP_QINGQI_STORE);
  assert.equal(calls.deep[0].options.appLinkingOnly, false);
  assert.equal(calls.deep[0].options.hideFailureTipDialog, true);
  assert.equal(typeof calls.deep[0].options.completionHandler.onFailure, 'function');
  assert.deepEqual(calls.web, []);
  assert.equal(calls.errors, 0);
});

test('canOpenLink false or query errors (401/17700055/17700056) go straight to the web fallback once', async () => {
  for (const query of [
    () => false,
    () => { const error = new Error('denied'); error.code = 401; throw error; },
    () => { const error = new Error('invalid'); error.code = 17700055; throw error; },
    () => { const error = new Error('undeclared'); error.code = 17700056; throw error; }
  ]) {
    const { host, calls } = hostFixture({ canOpenLink: query });
    await new AboutLinkAttempt(host, APP_QINGQI_STORE, APP_STORE).run();
    assert.equal(calls.deep.length, 0);
    assert.deepEqual(calls.web, [APP_STORE]);
    assert.equal(calls.errors, 0);
  }
});

test('openLink promise rejection for 17700001, 16000001 and 16000019 falls back once without reporting', async () => {
  for (const code of [17700001, 16000001, 16000019]) {
    const { host, calls } = hostFixture({
      openDeepLink: async () => { const error = new Error('launch failed'); error.code = code; throw error; }
    });
    await new AboutLinkAttempt(host, APP_QINGQI_STORE, APP_STORE).run();
    assert.deepEqual(calls.web, [APP_STORE]);
    assert.equal(calls.errors, 0);
  }
});

test('synchronous openLink exceptions also fall back once', async () => {
  const { host, calls } = hostFixture({
    openDeepLink: () => { throw new Error('sync failure'); }
  });
  await new AboutLinkAttempt(host, APP_QINGQI_STORE, APP_STORE).run();
  assert.deepEqual(calls.web, [APP_STORE]);
  assert.equal(calls.errors, 0);
});

test('delayed duplicate failure notifications open the web fallback only once', async () => {
  let handler;
  const { host, calls } = hostFixture({
    openDeepLink: async (link, options) => { handler = options.completionHandler; }
  });
  await new AboutLinkAttempt(host, APP_QINGQI_STORE, APP_STORE).run();
  assert.ok(handler);
  handler.onFailure( 'Failed to call startAbility: target not found');
  handler.onFailure( 'Failed to call startAbility: no matching ability');
  await Promise.resolve();
  assert.deepEqual(calls.web, [APP_STORE]);
  assert.equal(calls.errors, 0);
});

test('both hops failing reports the business error exactly once', async () => {
  let handler;
  const { host, calls } = hostFixture({
    openDeepLink: async (link, options) => { handler = options.completionHandler; },
    openWeb: async uri => { calls.web.push(uri); throw new Error('no browser'); }
  });
  await new AboutLinkAttempt(host, APP_QINGQI_STORE, APP_STORE).run();
  handler.onFailure( 'Failed to call startAbility: target not found');
  handler.onFailure( 'Failed to call startAbility: target not found');
  await Promise.resolve();
  assert.equal(calls.web.length, 1);
  assert.equal(calls.errors, 1);
});

test('web fallback rejection after a direct canOpenLink=false reports once', async () => {
  const { host, calls } = hostFixture({
    canOpenLink: () => false,
    openWeb: async uri => { calls.web.push(uri); throw new Error('no browser'); }
  });
  await new AboutLinkAttempt(host, APP_QINGQI_STORE, APP_STORE).run();
  assert.equal(calls.web.length, 1);
  assert.equal(calls.errors, 1);
});

test('user cancellation or refusal is respected and never falls back', async () => {
  for (const message of [
    'User refused redirection',
    'User closed the implicit startup picker',
    'User closed the app clone picker'
  ]) {
    assert.equal(isUserCancelled(message), true);
    let handler;
    const { host, calls } = hostFixture({
      openDeepLink: async (link, options) => { handler = options.completionHandler; }
    });
    await new AboutLinkAttempt(host, APP_QINGQI_STORE, APP_STORE).run();
    handler.onFailure( message);
    handler.onFailure( 'Failed to call startAbility: late duplicate');
    await Promise.resolve();
    assert.deepEqual(calls.web, []);
    assert.equal(calls.errors, 0);
  }
});

test('API 13 through 20 receive only appLinkingOnly and never API 21 options', async () => {
  for (const version of [13, 15, 20]) {
    const { host, calls } = hostFixture({ sdkApiVersion: version });
    await new AboutLinkAttempt(host, APP_QINGQI_STORE, APP_STORE).run();
    assert.deepEqual(calls.deep[0].options, { appLinkingOnly: false });
    assert.equal('hideFailureTipDialog' in calls.deep[0].options, false);
    assert.equal('completionHandler' in calls.deep[0].options, false);
  }
  const options = buildOpenLinkOptions(13, { onSuccess() {}, onFailure() {} });
  assert.deepEqual(Object.keys(options), ['appLinkingOnly']);
  const modern = buildOpenLinkOptions(21, { onSuccess() {}, onFailure() {} });
  assert.equal(modern.hideFailureTipDialog, true);
  assert.equal(typeof modern.completionHandler.onFailure, 'function');
});

test('late callbacks and rejected launches after teardown or token expiry are ignored', async () => {
  let handler;
  let rejectLaunch;
  const { host, calls, setActive } = hostFixture({
    openDeepLink: (link, options) => {
      handler = options.completionHandler;
      return new Promise((resolve, reject) => { rejectLaunch = reject; });
    }
  });
  const pending = new AboutLinkAttempt(host, APP_QINGQI_STORE, APP_STORE).run();
  await Promise.resolve();
  setActive(false);
  rejectLaunch(new Error('launch failed'));
  await pending;
  handler.onFailure( 'Failed to call startAbility: late');
  await Promise.resolve();
  assert.deepEqual(calls.web, []);
  assert.equal(calls.errors, 0);

  const stale = hostFixture();
  stale.host.isActive = () => false;
  await new AboutLinkAttempt(stale.host, APP_QINGQI_STORE, APP_STORE).run();
  assert.equal(stale.calls.canOpen.length, 0);
  assert.equal(stale.calls.web.length, 0);
  assert.equal(stale.calls.errors, 0);
});

function aboutPage(overrides = {}, canOpen = true) {
  const calls = { canOpen: [], deep: [], web: [], errors: 0 };
  let context = {
    async openLink(link, options) { calls.deep.push({ link, options }); },
    async startAbility(want) { calls.web.push(want); }
  };
  const bundleManager = {
    canOpenLink: link => { calls.canOpen.push(link); return canOpen; }
  };
  const deviceInfo = { sdkApiVersion: 26 };
  const pasteboard = {
    MIMETYPE_TEXT_PLAIN: 'text/plain',
    createData: (mime, data) => ({ mime, data }),
    getSystemPasteboard: () => ({ async setData() {} })
  };
  const deps = {
    AboutLinkAttempt, bundleManager, deviceInfo,
    pasteboard, localized, $r, APP_QINGQI_STORE, APP_STORE, APP_AUTHOR_URL, APP_UPSTREAM_REPO
  };
  const page = component(read('ui/AboutSettings'), ['openQingqi', 'aboutToDisappear', 'copy'], deps);
  Object.assign(page, {
    version: '0.4.1', generation: 0, linkGeneration: 0, linkBusy: false, feedback: '',
    getUIContext: () => ({ getHostContext: () => context }),
    ...overrides
  });
  return { page, calls, setContext: value => { context = value; } };
}

test('rapid double tap on qingqi opens only once until the first attempt settles', async () => {
  const { page, calls } = aboutPage();
  const launch = Promise.withResolvers();
  page.getUIContext = () => ({ getHostContext: () => ({
    openLink: (link, options) => { calls.deep.push({ link, options }); return launch.promise; },
    startAbility: async want => { calls.web.push(want); }
  }) });
  const first = page.openQingqi();
  const second = page.openQingqi();
  assert.equal(page.linkBusy, true);
  assert.equal(calls.deep.length, 1);
  launch.resolve();
  await Promise.all([first, second]);
  assert.equal(page.linkBusy, false);
  assert.equal(page.feedback, '');
});

test('leaving the page ignores a late rejected launch and clears pending state', async () => {
  const { page, calls } = aboutPage();
  const launch = Promise.withResolvers();
  page.getUIContext = () => ({ getHostContext: () => ({
    openLink: (link, options) => { calls.deep.push({ link, options }); return launch.promise; },
    startAbility: async want => { calls.web.push(want); }
  }) });
  const pending = page.openQingqi();
  page.aboutToDisappear();
  launch.reject(new Error('launch failed'));
  await pending;
  assert.deepEqual(calls.web, []);
  assert.equal(page.feedback, '');
  assert.equal(page.linkBusy, false);
});

test('both qingqi and web failing shows about_open_failed once, while copy never navigates', async () => {
  const { page, calls } = aboutPage({}, false);
  page.getUIContext = () => ({ getHostContext: () => ({
    openLink: async () => {},
    startAbility: async want => { calls.web.push(want); throw new Error('no browser'); }
  }) });
  await page.openQingqi();
  const notes = read('ui/AboutSettings');
  assert.match(notes, /canOpenLink: \(link: string\): boolean => bundleManager\.canOpenLink\(link\)/);
  assert.deepEqual(calls.canOpen, [APP_QINGQI_STORE]);
  assert.equal(calls.deep.length, 0);
  assert.equal(calls.web.length, 1);
  assert.equal(calls.web[0].uri, APP_STORE);
  assert.equal(page.feedback, 'about_open_failed');

  let copied = '';
  const pageCopy = component(read('ui/AboutSettings'), ['copy'], {
    pasteboard: {
      MIMETYPE_TEXT_PLAIN: 'text/plain',
      createData: (mime, data) => ({ mime, data }),
      getSystemPasteboard: () => ({ async setData(value) { copied = value.data; } })
    },
    localized, $r
  });
  Object.assign(pageCopy, { generation: 0, feedback: '' });
  await pageCopy.copy(APP_STORE);
  assert.equal(copied, APP_STORE);
  assert.equal(pageCopy.feedback, 'md_copied');
});

test('about row wiring keeps copy separate from open and points to the fixed URLs', () => {
  const source = read('ui/AboutSettings');
  assert.equal(APP_AUTHOR_URL, 'https://github.com/real-LEONEAST');
  assert.equal(APP_UPSTREAM_REPO, 'https://github.com/stablyai/orca');
  assert.equal(APP_QINGQI_STORE, 'qingqi-installer://app/690?preview=0');
  assert.equal(APP_STORE, 'https://www.sydxky.cn/detail.php?id=1432');
  assert.match(source, /this\.authorRow\(\)/);
  assert.match(source, /accessibilityDescription\(\$r\('app\.string\.about_author_github_hint'\)\)/);
  assert.match(source, /\.copyOption\(CopyOptions\.LocalDevice\)/);
  assert.match(source, /this\.link\(\$r\('app\.string\.about_upstream_repo'\), APP_UPSTREAM_REPO\)/);
  assert.match(source, /this\.qingqiLink\(\)/);
  assert.match(source, /this\.link\(\$r\('app\.string\.about_store_web'\), APP_STORE, \$r\('app\.string\.about_store_web_hint'\)\)/);
  assert.match(source, /this\.action\(\$r\('app\.string\.about_go_store'\), APP_STORE\)/);
  const qingqiBuilder = source.slice(source.indexOf('  qingqiLink() {'), source.indexOf('  @Builder\n  link('));
  assert.doesNotMatch(qingqiBuilder, /qingqi-installer|APP_QINGQI_STORE/);
  const linkBuilder = source.slice(source.indexOf('  link(label'), source.indexOf('  @Builder\n  action('));
  assert.match(linkBuilder, /onClick\(\(\) => this\.copy\(url\)\)/);
  assert.match(linkBuilder, /onClick\(\(\) => this\.open\(url\)\)/);
});
