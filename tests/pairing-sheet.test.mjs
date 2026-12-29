import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const index = read('entry/src/main/ets/pages/Index.ets');
const home = read('entry/src/main/ets/ui/HomePage.ets');
const pairing = read('entry/src/main/ets/ui/PairingSheet.ets');

function block(source, start, end) {
  const from = source.indexOf(start);
  assert.notEqual(from, -1, 'missing block start: ' + start);
  const to = end ? source.indexOf(end, from + start.length) : -1;
  return source.slice(from, to === -1 ? source.length : to);
}

test('pairing sheet adapts between bottom MEDIUM detents and a centered PC dialog with one system title', () => {
  assert.match(index, /private pairingLargePreferred\(\): boolean \{[\s\S]*?keyboardVisible[\s\S]*?height < 480[\s\S]*?fontSizeScale/);
  assert.match(index, /pairingLargePreferred\(\) \? \[SheetSize\.LARGE, SheetSize\.MEDIUM\] :\s+\[SheetSize\.MEDIUM, SheetSize\.LARGE\]/);
  assert.match(index, /pairingPreferType\(\): SheetType \{\s+return this\.pairingBottom\(\) \? SheetType\.BOTTOM : SheetType\.CENTER;/);
  assert.match(index, /pairingSheetDetents\(\)[\s\S]*?return this\.pairingBottom\(\) \? this\.pairingDetents\(\) : undefined;/);
  assert.match(index, /available - 32\), 480\)/);
  assert.match(index, /Math\.max\(320, Math\.min\(560, screen - 64\)\)/);
  const sheet = block(index, '.bindSheet($$this.sheetOpen, this.pairingContent()', 'onDisappear: () =>');
  assert.match(sheet, /title: \{ title: localized\(\$r\('app\.string\.home_pair_computer'\)\) \}/);
  assert.match(sheet, /showClose: true/);
  assert.match(sheet, /preferType: this\.pairingPreferType\(\)/);
  assert.match(sheet, /detents: this\.pairingSheetDetents\(\)/);
  assert.match(sheet, /height: this\.pairingSheetSize\(\)/);
  assert.match(sheet, /width: this\.pairingSheetWidthOption\(\)/);
  assert.match(sheet, /blurStyle: surfaceSheetBlurStyle\(\)/);
  assert.match(sheet, /if \(!this\.pairing\) \{\s+action\.dismiss\(\);/);
  assert.doesNotMatch(index.slice(index.lastIndexOf('  build() {')), /this\.compact\(\)|keyboardVisible/);
});

test('sheet content is transparent over sheet groups while inline follows the home grouped background', () => {
  assert.match(pairing, /backgroundColor\(this\.inline \? \$r\('app\.color\.orca_grouped'\) : Color\.Transparent\)/);
  assert.match(pairing, /\.padding\(\{ left: 16, right: 16, top: this\.inline \? 20 : 12, bottom: 24 \}\)/);
  assert.match(pairing, /constraintSize\(\{ maxWidth: this\.inline \? 420 : 480 \}\)/);
  assert.equal((pairing.match(/GroupedCard\(\{ onSheet: !this\.inline \}\)/g) ?? []).length, 3);
  assert.equal((pairing.match(/GroupedDivider\(\{ insetStart: 16 \}\)/g) ?? []).length, 2);
  assert.doesNotMatch(pairing, /pairing_add_computer|pairing_confirm\b/);
  const inlineHeader = block(pairing, 'if (this.inline) {\n          Column', '        }\n        if (!this.endpoint) {');
  assert.match(inlineHeader, /Image\(\$r\('app\.media\.app_icon'\)\)\.width\(48\)\.height\(48\)\.borderRadius\(RADIUS\.control\)/);
  assert.match(inlineHeader, /pairing_connect_your_computer/);
  assert.match(inlineHeader, /pairing_hint_desktop/);
});

test('scan action prevents duplicate taps and layers cancel, permission and manual fallback messages', () => {
  const scanButton = block(pairing, 'this.canScan()', 'if (this.reading === \'scan\'');
  assert.match(scanButton, /Button\(\{ type: ButtonType\.Normal \}\)/);
  assert.match(scanButton, /constraintSize\(\{ minHeight: 48 \}\)\.borderRadius\(RADIUS\.control\)/);
  assert.match(scanButton, /enabled\(!this\.pairing && this\.reading !== 'scan' && !this\.canceling\)/);
  assert.match(pairing, /failure\.code === 1000500002[\s\S]*?pairing_scan_cancelled'\)\), 'info', 'scan', 'scan'\)/);
  assert.match(pairing, /failure\.code === 201[\s\S]*?pairing_camera_denied'\)\), 'danger', 'scan', 'paste'\)/);
  const permission = block(pairing, "this.problemIn('scan') && this.recovery === 'paste'", '} else {');
  assert.match(permission, /pairing_manual_entry/);
  assert.match(permission, /openManual\(\)/);
  assert.match(pairing, /this\.problemTone === 'info' \? \$r\('app\.color\.orca_secondary'\) : \$r\('app\.color\.orca_danger'\)/);
});

test('manual entry expands by default without scan support and keeps PasteButton temporary authorization', () => {
  assert.match(pairing, /return this\.showInput \|\| this\.manualOpen \|\| !this\.canScan\(\) \|\| this\.recovery === 'paste' \|\|/);
  assert.match(pairing, /if \(!this\.canScan\(\)\) \{[\s\S]*?pairing_manual_entry/);
  assert.match(pairing, /private handlePaste\(result: PasteButtonOnClickResult\): void \{[\s\S]*?if \(result === PasteButtonOnClickResult\.SUCCESS\) \{\s+this\.paste\(\);/);
  assert.doesNotMatch(block(pairing, 'private handlePaste', 'private async paste'), /getSystemPasteboard/);
  assert.match(block(pairing, 'private async paste', 'private async scan'), /pasteboard\.getSystemPasteboard\(\)\.getData\(\)/);
  const header = block(pairing, "Row({ space: 8 }) {\n                Text(this.inputVisible()", 'if (!this.inputVisible())');
  assert.match(header, /pairing_manual_entry/);
  assert.match(header, /this\.pasteButton\(\)/);
  const area = block(pairing, 'TextArea({ text: this.code', 'if (this.reading === \'paste\'');
  assert.match(area, /\.height\(this\.codeFieldHeight\(\)\)/);
  assert.match(pairing, /private codeFieldHeight\(\): number \{[\s\S]*?return Math\.round\(92 \* Math\.max\(1, typeof scale === 'number' \? scale : 1\)\);/);
  assert.match(area, /\.border\(\{ width: 0\.5, color: \$r\('app\.color\.orca_border_subtle'\) \}\)[\s\S]*?\.borderRadius\(RADIUS\.control\)/);
  assert.match(area, /\.padding\(\{ left: 14, right: 14, top: 10, bottom: 10 \}\)/);
  assert.doesNotMatch(area, /\.defaultFocus\(/);
  assert.match(pairing, /if \(!this\.inputVisible\(\)\) \{[\s\S]*?this\.openManual\(\)/);
});

test('confirm card shows only the validated host and gives layered recovery for expired and transient errors', () => {
  assert.match(pairing, /this\.endpoint = offer \? pairingAddress\(offer\.endpoint\) : '';/);
  const confirm = block(pairing, 'this.sectionLabel(localized($r(\'app.string.pairing_step_confirm\')))', 'this.problemNotice(\'confirm\')');
  assert.match(confirm, /Text\(this\.endpoint\)/);
  assert.match(confirm, /pairing_capability_lan/);
  assert.match(confirm, /pairing_relay_supported/);
  assert.doesNotMatch(confirm, /this\.code/);
  const note = block(confirm, 'TextInput({ text: this.name', '}.width(\'100%\')');
  assert.match(note, /\.constraintSize\(\{ minHeight: 48 \}\)\.fontSize\(16\)\.maxLength\(80\)/);
  assert.match(note, /\.border\(\{ width: 0\.5, color: \$r\('app\.color\.orca_border_subtle'\) \}\)[\s\S]*?\.borderRadius\(RADIUS\.control\)/);
  assert.match(pairing, /if \(result\.expired\) \{[\s\S]*?'replace'\);/);
  assert.match(pairing, /error instanceof PairingAttemptError \|\|[\s\S]*?error\.kind === 'invite_expired'[\s\S]*?error\.kind === 'auth'\) \? 'replace' : 'retry'/);
  assert.match(pairing, /pairing_replace_code/);
  assert.match(pairing, /pairing_retry/);
});

test('bottom actions are full-width normal buttons with loading progress while cancel stays available', () => {
  const actions = block(pairing, "Column({ space: 8 }) {\n            if (this.recovery === 'replace')", '}.width(\'100%\')\n        }\n      }');
  assert.match(actions, /Button\(localized\(\$r\('app\.string\.pairing_replace_code'\)\), \{ type: ButtonType\.Normal \}\)/);
  assert.match(actions, /Button\(this\.pairing \? localized\(\$r\('app\.string\.pairing_cancel'\)\) :/);
  assert.equal((actions.match(/ButtonType\.Normal/g) ?? []).length, 3);
  assert.equal((actions.match(/minHeight: 48 \}\)\.borderRadius\(RADIUS\.control\)/g) ?? []).length, 3);
  assert.match(actions, /WorkingSpinnerRing\(\{ ringSize: 16, strokeWidth: 2, paused: false \}\)/);
  assert.match(actions, /\.enabled\(!this\.pairing && !this\.canceling\)\.onClick\(\(\) => this\.pair\(\)\)/);
  assert.match(actions, /\.enabled\(!this\.canceling\)\.onClick\(\(\) => this\.useNewCode\(\)\)/);
  assert.match(pairing, /private async pair\(\): Promise<void> \{\s+if \(!this\.endpoint \|\| this\.pairing \|\| this\.canceling\) \{\s+return;/);
});

test('only an authenticated live result clears the code, closes pairing, shows a toast and opens the workspace', async () => {
  const methods = block(pairing, '  private async pair():', '  @Builder') +
    block(index, '  private pairedHost(host: HostProfile)', '  private pairingLargePreferred');
  const js = ts.transpileModule('class Page {\n' + methods + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const Page = Function('localized', 'localizedArgs', '$r', js + '\nreturn Page;')(key => key, (_, name) => name, key => key);
  const actions = [];
  const host = { hostId: 'target', name: 'desktop' };
  let live = false;
  const service = { isConnected: value => value === host && live,
    async pair(_input, _name, _listener, replaceId) { assert.equal(replaceId, host.hostId); return host; } };
  const page = Object.assign(new Page(), {
    code: 'offer', endpoint: 'desktop', visible: true, sheetOpen: true, replaceHostId: host.hostId,
    service, client: service, cancelRead() {}, clearProblem() {}, showProblem() { actions.push('problem'); },
    onPaired(value) { this.pairedHost(value); }, openHost(value) { actions.push(value.hostId); },
    getUIContext: () => ({ getPromptAction: () => ({ showToast: toast => actions.push(toast.message) }) })
  });
  await page.pair();
  page.pairedHost(host);
  assert.equal(page.code, 'offer');
  assert.equal(page.sheetOpen, true);
  assert.deepEqual(actions, ['problem']);
  live = true;
  await page.pair();
  assert.equal(page.code, '');
  assert.equal(page.sheetOpen, false);
  assert.deepEqual(actions, ['problem', 'desktop', 'target']);
});

test('successful pairing closes once, toasts the target host, and inline keeps a single bottom inset', () => {
  const paired = block(index, 'private pairedHost(host: HostProfile)', 'private pairingLargePreferred');
  assert.match(paired, /this\.sheetOpen = false;/);
  assert.match(paired, /localizedArgs\(\$r\('app\.string\.pairing_connected_toast'\), host\.name\)/);
  assert.match(paired, /this\.openHost\(host\);/);
  const host = block(index, 'private openHost(host: HostProfile)', 'private pairedHost');
  assert.doesNotMatch(host, /showToast/);
  assert.match(index, /onPaired: \(host: HostProfile\) => \{\s+this\.pairedHost\(host\);\s+\}/);
  assert.match(home, /onPaired: \(host: HostProfile\) => void = \(\) => \{\};/);
  const inline = block(home, "if (this.showFirstPairing) {\n        Column()", '} else {');
  assert.match(inline, /onPaired: \(host: HostProfile\) => \{\s+this\.showFirstPairing = false;\s+this\.onPaired\(host\);/);
  assert.match(inline, /\.padding\(\{ bottom: withGestureBottom\(this\.bottomInset, this\.gestureBottom, this\.keyboardVisible\) \}\)/);
  assert.equal((inline.match(/this\.gestureBottom/g) ?? []).length, 1);
  assert.doesNotMatch(block(inline, 'PairingSheet({', '}).layoutWeight'), /gestureBottom|bottomSafeArea|bottomInset/);
  assert.equal((inline.match(/this\.bottomInset/g) ?? []).length, 1);
  assert.match(inline, /pairing_back_hosts/);
});
