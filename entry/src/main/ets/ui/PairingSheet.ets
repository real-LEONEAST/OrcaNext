import { actionFocus } from './Chrome';
import { common } from '@kit.AbilityKit';
import { BusinessError, deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { PAIRING_CODE_MAX } from '../protocol/PairingUri';
import { inspectPairingOffer, pairingAddress } from '../protocol/PairingOffer';
import { HostProfile, LocalStorageError } from '../storage/HostStores';
import { localized } from './models/Localized';
import { HandshakeError } from '../crypto/ClientHandshake';
import { RelayError } from '../transport/relay/RelayProtocol';
import { connectionLabel, friendlyError } from './models/Presentation';
import { ConnectionState } from '../session/HostSession';
import { PairingAttemptError } from '../session/PairingRecovery';
import { TransportType } from '../transport/Transport';
import { UiIcon } from './IconControls';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { WorkingSpinnerRing } from './primitives/StatusIndicator';
import { RADIUS } from './theme/Theme';
import { DETAIL_TITLE, FOOTNOTE, SECTION_HEADER, lineHeightFp } from './theme/Typography';

type PairingRead = '' | 'scan' | 'paste';
type PairingTone = '' | 'info' | 'danger';
type PairingScope = '' | 'scan' | 'input' | 'confirm';

@Component
export struct PairingSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('receiveSeed') seed: string = '';
  @Prop inline: boolean = false;
  @Prop replaceHostId: string = '';
  @Prop @Watch('focusManualCode') showInput: boolean = false;
  @Link pairing: boolean;
  @State private pairingLabel: string = '';
  onPaired: (host: HostProfile) => void = () => {};
  @State private code: string = '';
  @State private name: string = '';
  @State private endpoint: string = '';
  @State private hasRelay: boolean = false;
  @State private problem: string = '';
  @State private recovery: string = '';
  @State private problemScope: PairingScope = '';
  @State private problemTone: PairingTone = '';
  @State private canceling: boolean = false;
  @State private reading: PairingRead = '';
  @State private manualOpen: boolean = false;
  private readAttempt = 0;
  private focusTimer = -1;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    this.receiveSeed();
    if (this.showInput) {
      this.manualOpen = true;
    }
    if (!this.seed && this.inputVisible()) {
      this.focusPaste();
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.cancelRead();
    clearTimeout(this.focusTimer);
  }

  private receiveSeed(): void {
    if (this.seed && !this.pairing) {
      this.cancelRead();
      this.setCode(this.seed);
    }
  }

  private showProblem(message: string, tone: PairingTone, scope: PairingScope, recovery: string): void {
    this.problem = message;
    this.problemTone = tone;
    this.problemScope = scope;
    this.recovery = recovery;
  }

  private clearProblem(): void {
    this.problem = '';
    this.problemTone = '';
    this.problemScope = '';
    this.recovery = '';
  }

  private setCode(code: string): void {
    this.code = code;
    const result = inspectPairingOffer(code, Date.now(), true);
    const offer = result.offer;
    this.endpoint = offer ? pairingAddress(offer.endpoint) : '';
    this.hasRelay = !!offer?.relay;
    if (offer && this.replaceHostId &&
      this.service?.getHostSnapshot(this.replaceHostId)?.profile.publicKeyB64 !== offer.publicKeyB64) {
      this.showProblem(localized($r('app.string.pairing_other_host')), 'danger', 'confirm', 'replace');
    } else if (result.expired) {
      this.showProblem(localized($r('app.string.pairing_expired')), 'danger',
        this.endpoint ? 'confirm' : 'input', 'replace');
    } else if (!this.endpoint && code.trim()) {
      this.showProblem(localized($r('app.string.pairing_invalid')), 'danger', 'input', '');
    } else {
      this.clearProblem();
    }
  }

  private canScan(): boolean {
    return deviceInfo.deviceType !== '2in1' && canIUse('SystemCapability.Multimedia.Scan.ScanBarcode');
  }

  private inputVisible(): boolean {
    return this.showInput || this.manualOpen || !this.canScan() || this.recovery === 'paste' ||
      this.recovery === 'replace' || this.code.trim().length > 0;
  }

  private problemIn(scope: PairingScope): boolean {
    return !!this.problem && this.problemScope === scope;
  }

  private focusManualCode(): void {
    if (this.showInput) {
      this.manualOpen = true;
      this.focusPaste();
    }
  }

  private openManual(): void {
    this.manualOpen = true;
    if (this.recovery === 'scan') {
      this.clearProblem();
    }
    this.focusPaste();
  }

  private focusPaste(): void {
    clearTimeout(this.focusTimer);
    this.focusTimer = setTimeout(() => {
      if (this.visible && !this.endpoint && this.inputVisible() && !this.pairing && this.reading !== 'paste') {
        try {
          this.getUIContext().getFocusController().requestFocus('orcaPairCode');
        } catch {
          // The field remains available for manual focus.
        }
      }
    }, 100);
  }

  private codeFieldHeight(): number {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const scale = context.config.fontSizeScale;
      return Math.round(92 * Math.max(1, typeof scale === 'number' ? scale : 1));
    } catch {
      return 92;
    }
  }

  private async useNewCode(): Promise<void> {
    this.cancelRead();
    this.canceling = true;
    try {
      if (await this.service?.cancelPairing(this.code, this.replaceHostId) === false) {
        return;
      }
      this.setCode('');
      this.problem = '';
      this.problemTone = '';
      this.problemScope = '';
      this.recovery = '';
      this.focusPaste();
    } catch (error) {
      this.showProblem(friendlyError(error as Error, localized($r('app.string.pairing_cancel_failed'))),
        'danger', 'confirm', 'replace');
    } finally {
      this.canceling = false;
    }
  }

  private startRead(source: PairingRead): number {
    this.reading = source;
    this.clearProblem();
    return ++this.readAttempt;
  }

  private cancelRead(): void {
    this.readAttempt++;
    this.reading = '';
  }

  private currentRead(attempt: number): boolean {
    return this.visible && attempt === this.readAttempt;
  }

  private handlePaste(result: PasteButtonOnClickResult): void {
    if (this.pairing) {
      return;
    }
    if (result === PasteButtonOnClickResult.SUCCESS) {
      this.paste();
    } else {
      this.cancelRead();
      this.showProblem(localized($r('app.string.pairing_clipboard_failed')), 'info', 'input', 'paste');
      this.focusPaste();
    }
  }

  private async paste(): Promise<void> {
    // A scanner that never returns must not keep users from entering a code.
    const attempt = this.startRead('paste');
    try {
      // PasteButton grants temporary clipboard authorization on a successful tap.
      const data = await pasteboard.getSystemPasteboard().getData();
      if (this.currentRead(attempt)) {
        const text = data.getPrimaryText()?.trim() || data.getPrimaryUri()?.trim();
        if (text) {
          this.setCode(text);
        } else {
          this.showProblem(localized($r('app.string.pairing_no_code')), 'info', 'input', 'paste');
        }
      }
    } catch {
      if (this.currentRead(attempt)) {
        this.showProblem(localized($r('app.string.pairing_clipboard_failed')), 'info', 'input', 'paste');
      }
    } finally {
      if (this.currentRead(attempt)) {
        this.reading = '';
        if (this.recovery === 'paste') {
          this.focusPaste();
        }
      }
    }
  }

  private async scan(): Promise<void> {
    if (!this.canScan()) {
      this.showProblem(localized($r('app.string.pairing_scan_unsupported')), 'info', 'scan', 'paste');
      this.openManual();
      return;
    }
    const attempt = this.startRead('scan');
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const result = await scanBarcode.startScanForResult(context, { scanTypes: [scanCore.ScanType.QR_CODE] });
      if (this.currentRead(attempt)) {
        if (result.originalValue?.trim()) {
          this.setCode(result.originalValue);
        } else {
          this.showProblem(localized($r('app.string.pairing_scan_no_code')), 'info', 'scan', 'scan');
        }
      }
    } catch (error) {
      if (this.currentRead(attempt)) {
        const failure = error as BusinessError;
        if (failure.code === 1000500002) {
          this.showProblem(localized($r('app.string.pairing_scan_cancelled')), 'info', 'scan', 'scan');
        } else if (failure.code === 201 || /permission|denied/i.test(failure.message ?? '')) {
          this.showProblem(localized($r('app.string.pairing_camera_denied')), 'danger', 'scan', 'paste');
        } else {
          this.showProblem(localized($r('app.string.pairing_camera_failed')), 'danger', 'scan', 'scan');
        }
      }
    } finally {
      if (this.currentRead(attempt)) {
        this.reading = '';
        if (this.recovery === 'paste') {
          this.focusPaste();
        }
      }
    }
  }

  private async pair(): Promise<void> {
    if (!this.endpoint || this.pairing || this.canceling) {
      return;
    }
    this.cancelRead();
    this.pairingLabel = localized($r('app.string.pairing_in_progress'));
    this.pairing = true;
    this.clearProblem();
    try {
      const host = await this.service!.pair(this.code, this.name, (state, _error, transport) => {
        if (this.visible) {
          this.pairingLabel = state === ConnectionState.Connecting && transport === TransportType.RELAY ?
            connectionLabel(state, transport) : localized($r('app.string.pairing_in_progress'));
        }
      }, this.replaceHostId);
      if (!this.service?.isConnected(host)) {
        this.showProblem(localized($r('app.string.pairing_incomplete')), 'danger', 'confirm', 'retry');
        return;
      }
      if (this.visible) {
        this.code = '';
        this.clearProblem();
        this.onPaired(host);
      }
    } catch (error) {
      if (!this.canceling) {
        this.showProblem(friendlyError(error as Error, localized($r('app.string.pairing_incomplete'))), 'danger',
          'confirm', error instanceof PairingAttemptError ||
            (error instanceof LocalStorageError && error.needsPairing) ||
            (error instanceof RelayError && error.kind === 'invite_expired') ||
            (error instanceof HandshakeError && error.kind === 'auth') ? 'replace' : 'retry');
      }
    } finally {
      this.pairing = false;
    }
  }

  @Builder
  pasteButton() {
    PasteButton({ text: PasteDescription.PASTE })
      .height(44)
      .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => this.handlePaste(result))
  }

  @Builder
  problemNotice(scope: PairingScope) {
    if (this.problemIn(scope)) {
      Row({ space: 6 }) {
        if (this.problemTone !== 'info') {
          UiIcon({ glyph: $r('app.media.ui_x_circle'), iconSize: 16, tint: $r('app.color.orca_danger') })
        }
        Text(this.problem)
          .fontSize(FOOTNOTE.fontSize)
          .lineHeight(lineHeightFp(FOOTNOTE))
          .fontColor(this.problemTone === 'info' ? $r('app.color.orca_secondary') : $r('app.color.orca_danger'))
          .layoutWeight(1)
      }.width('100%').alignItems(VerticalAlign.Top)
        .accessibilityText(this.problem)
    }
  }

  @Builder
  sectionLabel(title: string) {
    Text(title)
      .fontSize(SECTION_HEADER.fontSize)
      .lineHeight(lineHeightFp(SECTION_HEADER))
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.orca_secondary'))
      .padding({ left: 4 })
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.replaceHostId) {
          Text($r('app.string.pairing_again_hint')).fontSize(FOOTNOTE.fontSize)
            .lineHeight(lineHeightFp(FOOTNOTE)).fontColor($r('app.color.orca_secondary')).width('100%')
        }
        if (this.inline) {
          Column({ space: 8 }) {
            Image($r('app.media.app_icon')).width(48).height(48).borderRadius(RADIUS.control)
              .accessibilityLevel('no')
            Text(this.endpoint ? localized($r('app.string.pairing_step_confirm')) :
            localized($r('app.string.pairing_connect_your_computer')))
              .fontSize(DETAIL_TITLE.fontSize).lineHeight(lineHeightFp(DETAIL_TITLE))
              .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).textAlign(TextAlign.Center)
            if (!this.endpoint) {
              Text(localized($r('app.string.pairing_hint_desktop')))
                .fontSize(FOOTNOTE.fontSize).lineHeight(lineHeightFp(FOOTNOTE))
                .fontColor($r('app.color.orca_secondary')).textAlign(TextAlign.Center)
            }
          }.width('100%').alignItems(HorizontalAlign.Center)
        }
        if (!this.endpoint) {
          Column({ space: 6 }) {
            this.sectionLabel(localized($r('app.string.pairing_step_get_code')))
            GroupedCard({ onSheet: !this.inline }) {
              Column({ space: 10 }) {
                if (!this.inline) {
                  Text(localized($r('app.string.pairing_hint_desktop')))
                    .fontSize(FOOTNOTE.fontSize).lineHeight(lineHeightFp(FOOTNOTE))
                    .fontColor($r('app.color.orca_secondary')).width('100%')
                }
                if (this.canScan()) {
                  Button({ type: ButtonType.Normal }) {
                    Row({ space: 8 }) {
                      UiIcon({ glyph: $r('app.media.ui_zap'), iconSize: 18,
                        tint: $r('app.color.orca_on_primary') })
                      Text(this.reading === 'scan' ? localized($r('app.string.pairing_wait_scan')) :
                      this.recovery === 'scan' || this.recovery === 'replace' ?
                        localized($r('app.string.pairing_rescan')) : localized($r('app.string.pairing_scan')))
                        .fontSize(16).fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_on_primary')).maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }.justifyContent(FlexAlign.Center)
                  }.width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
                    .backgroundColor($r('app.color.orca_primary'))
                    .enabled(!this.pairing && this.reading !== 'scan' && !this.canceling)
                    .onClick(() => this.scan())
                    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
                    .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
                  if (this.reading === 'scan' && !this.problemIn('scan')) {
                    Text(localized($r('app.string.pairing_wait_scan')))
                      .fontSize(FOOTNOTE.fontSize).lineHeight(lineHeightFp(FOOTNOTE))
                      .fontColor($r('app.color.orca_secondary')).width('100%')
                  }
                  this.problemNotice('scan')
                  if (this.problemIn('scan') && this.recovery === 'paste') {
                    Button({ type: ButtonType.Normal }) {
                      Row({ space: 8 }) {
                        UiIcon({ glyph: $r('app.media.ui_link'), iconSize: 18, tint: $r('app.color.orca_accent') })
                        Text(localized($r('app.string.pairing_manual_entry')))
                          .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_accent'))
                      }.justifyContent(FlexAlign.Center)
                    }.width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
                      .backgroundColor(Color.Transparent)
                      .onClick(() => this.openManual())
                      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                      .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
                  }
                } else {
                  Button({ type: ButtonType.Normal }) {
                    Row({ space: 8 }) {
                      UiIcon({ glyph: $r('app.media.ui_link'), iconSize: 18, tint: $r('app.color.orca_accent') })
                      Text(localized($r('app.string.pairing_manual_entry')))
                        .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_accent'))
                    }.justifyContent(FlexAlign.Center)
                  }.width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
                    .backgroundColor(Color.Transparent)
                    .onClick(() => this.openManual())
                    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                    .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
                  this.problemNotice('scan')
                }
              }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
          GroupedCard({ onSheet: !this.inline }) {
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                Text(this.inputVisible() ? localized($r('app.string.pairing_manual_entry')) :
                localized($r('app.string.pairing_code')))
                  .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                this.pasteButton()
              }.width('100%').alignItems(VerticalAlign.Center)
              if (!this.inputVisible()) {
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 8 }) {
                    UiIcon({ glyph: $r('app.media.ui_link'), iconSize: 18, tint: $r('app.color.orca_accent') })
                    Text(localized($r('app.string.pairing_manual_entry')))
                      .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_accent'))
                  }.justifyContent(FlexAlign.Center)
                }.width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
                  .backgroundColor(Color.Transparent)
                  .onClick(() => this.openManual())
                  .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                  .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
              }
              if (this.inputVisible()) {
                TextArea({ text: this.code, placeholder: localized($r('app.string.pairing_code_placeholder')) })
                  .barState(BarState.Off).id('orcaPairCode').accessibilityText($r('app.string.pairing_code')).fontSize(16)
                  .height(this.codeFieldHeight()).focusBox(actionFocus()).width('100%')
                  .maxLength(PAIRING_CODE_MAX + 1024).fontColor($r('app.color.orca_ink'))
                  .placeholderColor($r('app.color.orca_secondary'))
                  .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                  .backgroundColor($r('app.color.orca_raised')).enabled(!this.pairing)
                  .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
                  .borderRadius(RADIUS.control)
                  .onChange((value: string) => {
                    if (value !== this.code) {
                      this.cancelRead();
                      this.setCode(value);
                    }
                  })
              }
              if (this.reading === 'paste' && !this.problemIn('input')) {
                Text(localized($r('app.string.pairing_reading_code')))
                  .fontSize(FOOTNOTE.fontSize).lineHeight(lineHeightFp(FOOTNOTE))
                  .fontColor($r('app.color.orca_secondary')).width('100%')
              }
              this.problemNotice('input')
            }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
          }
        } else {
          Column({ space: 6 }) {
            this.sectionLabel(localized($r('app.string.pairing_step_confirm')))
            GroupedCard({ onSheet: !this.inline }) {
              Column() {
                Row({ space: 12 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    UiIcon({ glyph: $r('app.media.ui_monitor'), iconSize: 19, tint: $r('app.color.orca_accent') })
                  }.width(20).height(22).flexShrink(0)
                  Column({ space: 2 }) {
                    Text($r('app.string.pairing_address'))
                      .fontSize(FOOTNOTE.fontSize).lineHeight(lineHeightFp(FOOTNOTE))
                      .fontColor($r('app.color.orca_secondary')).width('100%')
                    Text(this.endpoint).fontSize(16).fontColor($r('app.color.orca_ink'))
                      .width('100%').wordBreak(WordBreak.BREAK_ALL)
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 })
                  .alignItems(VerticalAlign.Top)
                GroupedDivider({ insetStart: 16 })
                Row({ space: 12 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    UiIcon({ glyph: $r('app.media.ui_globe'), iconSize: 19, tint: $r('app.color.orca_muted') })
                  }.width(20).height(22).flexShrink(0)
                  Text(this.hasRelay ?
                    localized($r('app.string.pairing_capability_lan')) + ' · ' +
                      localized($r('app.string.pairing_relay_supported')) :
                    localized($r('app.string.pairing_capability_lan')))
                    .fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 })
                  .alignItems(VerticalAlign.Center)
                GroupedDivider({ insetStart: 16 })
                Column() {
                  TextInput({ text: this.name, placeholder: localized($r('app.string.pairing_name_placeholder')) })
                    .accessibilityText(localized($r('app.string.pairing_name_a11y')))
                    .constraintSize({ minHeight: 48 }).fontSize(16).maxLength(80)
                    .focusBox(actionFocus())
                    .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
                    .placeholderColor($r('app.color.orca_secondary')).padding({ left: 14, right: 14 })
                    .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
                    .borderRadius(RADIUS.control)
                    .enabled(!this.pairing).onChange((value: string) => this.name = value)
                }.width('100%').padding({ left: 16, right: 16, top: 10, bottom: 10 })
              }.width('100%')
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
          this.problemNotice('confirm')
          Column({ space: 8 }) {
            if (this.recovery === 'replace') {
              Button(localized($r('app.string.pairing_replace_code')), { type: ButtonType.Normal })
                .width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
                .backgroundColor($r('app.color.orca_primary')).fontColor($r('app.color.orca_on_primary'))
                .enabled(!this.canceling).onClick(() => this.useNewCode())
                .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
                .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
            } else {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) {
                  if (this.pairing) {
                    WorkingSpinnerRing({ ringSize: 16, strokeWidth: 2, paused: false })
                  }
                  Text(this.pairing ? this.pairingLabel : this.recovery === 'retry' ?
                  localized($r('app.string.pairing_retry')) : localized($r('app.string.pairing_pair_connect')))
                    .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_on_primary'))
                    .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.justifyContent(FlexAlign.Center)
              }.width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
                .backgroundColor($r('app.color.orca_primary'))
                .enabled(!this.pairing && !this.canceling).onClick(() => this.pair())
                .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
                .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
              Button(this.pairing ? localized($r('app.string.pairing_cancel')) :
              localized($r('app.string.pairing_change_code')), { type: ButtonType.Normal })
                .width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
                .fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
                .enabled(!this.canceling).onClick(() => this.useNewCode())
                .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
            }
          }.width('100%')
        }
      }
      .padding({ left: 16, right: 16, top: this.inline ? 20 : 12, bottom: 24 })
      .alignItems(this.inline ? HorizontalAlign.Center : HorizontalAlign.Start)
      .width('100%').constraintSize({ maxWidth: this.inline ? 420 : 480 })
    }
    .scrollBar(BarState.Off)
    .align(this.inline ? Alignment.Center : Alignment.Top)
    .width('100%').height('100%')
    .backgroundColor(this.inline ? $r('app.color.orca_grouped') : Color.Transparent)
  }
}
