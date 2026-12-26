import { actionFocus } from './Chrome';
import { common } from '@kit.AbilityKit';
import { BusinessError, deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { PAIRING_CODE_MAX } from '../protocol/PairingUri';
import { inspectPairingOffer, pairingAddress } from '../protocol/PairingOffer';
import { HostProfile } from '../storage/HostStores';
import { localized } from './models/Localized';
import { HandshakeError } from '../crypto/ClientHandshake';
import { RelayError } from '../transport/relay/RelayProtocol';
import { connectionLabel, friendlyError } from './models/Presentation';
import { ConnectionState } from '../session/HostSession';
import { PairingAttemptError } from '../session/PairingRecovery';
import { TransportType } from '../transport/Transport';
import { CARD_PADDING, CARD_RADIUS, CHIP_RADIUS, RADIUS } from './theme/Theme';

type PairingRead = '' | 'scan' | 'paste';

@Component
export struct PairingSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('receiveSeed') seed: string = '';
  @Prop inline: boolean = false;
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
  @State private canceling: boolean = false;
  @State private reading: PairingRead = '';
  private readAttempt = 0;
  private focusTimer = -1;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    this.receiveSeed();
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

  private setCode(code: string): void {
    this.code = code;
    const result = inspectPairingOffer(code, Date.now(), true);
    const offer = result.offer;
    this.endpoint = offer ? pairingAddress(offer.endpoint) : '';
    this.hasRelay = !!offer?.relay;
    this.problem = result.expired ? localized($r('app.string.pairing_expired')) :
      !this.endpoint && code.trim() ? localized($r('app.string.pairing_invalid')) : '';
    this.recovery = result.expired ? 'retry' : this.problem ? 'replace' : '';
  }

  private canScan(): boolean {
    return deviceInfo.deviceType !== '2in1' && canIUse('SystemCapability.Multimedia.Scan.ScanBarcode');
  }

  private inputVisible(): boolean {
    return !this.inline || this.showInput || this.recovery === 'paste' || this.recovery === 'replace';
  }

  private focusManualCode(): void {
    if (this.showInput) {
      this.focusPaste();
    }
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

  private async useNewCode(): Promise<void> {
    this.cancelRead();
    this.canceling = true;
    try {
      if (await this.service?.cancelPairing(this.code) === false) {
        return;
      }
      this.setCode('');
      this.focusPaste();
    } catch (error) {
      this.problem = friendlyError(error as Error, localized($r('app.string.pairing_cancel_failed')));
    } finally {
      this.canceling = false;
    }
  }

  private startRead(source: PairingRead): number {
    this.reading = source;
    this.problem = '';
    this.recovery = '';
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
      this.problem = localized($r('app.string.pairing_clipboard_failed'));
      this.recovery = 'paste';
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
          this.problem = localized($r('app.string.pairing_no_code'));
          this.recovery = 'paste';
        }
      }
    } catch {
      if (this.currentRead(attempt)) {
        this.problem = localized($r('app.string.pairing_clipboard_failed'));
        this.recovery = 'paste';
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
      this.problem = localized($r('app.string.pairing_scan_unsupported'));
      this.recovery = 'paste';
      this.focusPaste();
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
          this.problem = localized($r('app.string.pairing_scan_no_code'));
          this.recovery = 'scan';
        }
      }
    } catch (error) {
      if (this.currentRead(attempt)) {
        const failure = error as BusinessError;
        if (failure.code === 1000500002) {
          this.problem = localized($r('app.string.pairing_scan_cancelled'));
          this.recovery = 'scan';
        } else if (failure.code === 201 || /permission|denied/i.test(failure.message ?? '')) {
          this.problem = localized($r('app.string.pairing_camera_denied'));
          this.recovery = 'paste';
        } else {
          this.problem = localized($r('app.string.pairing_camera_failed'));
          this.recovery = 'scan';
        }
      }
    } finally {
      if (this.currentRead(attempt)) {
        this.reading = '';
        if (this.recovery) {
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
    this.problem = '';
    this.recovery = '';
    try {
      const host = await this.service!.pair(this.code, this.name, (state, _error, transport) => {
        if (this.visible) {
          this.pairingLabel = state === ConnectionState.Connecting && transport === TransportType.RELAY ?
            connectionLabel(state, transport) : localized($r('app.string.pairing_in_progress'));
        }
      });
      if (this.visible) {
        this.code = '';
        this.onPaired(host);
      }
    } catch (error) {
      if (!this.canceling) {
        this.problem = friendlyError(error as Error, localized($r('app.string.pairing_incomplete')));
        this.recovery = error instanceof PairingAttemptError ||
          (error instanceof RelayError && error.kind === 'invite_expired') ||
          (error instanceof HandshakeError && error.kind === 'auth') ? 'replace' : 'retry';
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

  build() {
    Scroll() {
      Column({ space: this.inline ? 12 : 16 }) {
        if (this.inline && !this.endpoint) {
          Image($r('app.media.app_icon')).width(56).height(56).borderRadius(14).accessibilityLevel('no')
        }
        Text(this.endpoint ? localized($r('app.string.pairing_confirm')) :
        this.inline ? localized($r('app.string.pairing_connect_your_computer')) :
          localized($r('app.string.pairing_add_computer')))
          .fontSize(this.inline && !this.endpoint ? 18 : 22).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_ink'))
        if (this.problem) {
          Text(this.problem).fontSize(14).fontColor($r('app.color.orca_danger'))
            .textAlign(this.inline ? TextAlign.Center : TextAlign.Start)
        } else if (this.reading) {
          Text(this.reading === 'scan' ? localized($r('app.string.pairing_wait_scan')) :
          localized($r('app.string.pairing_reading_code')))
            .fontSize(14).fontColor($r('app.color.orca_muted'))
        }
        if (!this.endpoint) {
          Text(this.inline ? localized($r('app.string.pairing_hint_inline')) :
            localized($r('app.string.pairing_hint')))
            .fontSize(14).fontColor($r('app.color.orca_muted')).textAlign(this.inline ? TextAlign.Center : TextAlign.Start)
            .constraintSize({ maxWidth: this.inline ? 280 : 560 })
          if (this.canScan()) {
            Button(this.reading === 'scan' || this.recovery === 'scan' || this.recovery === 'replace' ? localized($r('app.string.pairing_rescan')) : localized($r('app.string.pairing_scan')))
              .constraintSize({ minHeight: 48 }).width(this.inline ? undefined : '100%').borderRadius(CHIP_RADIUS)
              .backgroundColor($r('app.color.orca_primary')).fontColor($r('app.color.orca_on_primary'))
              .enabled(!this.pairing).onClick(() => this.scan())
              .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
              .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          }
          if (this.inline) {
            this.pasteButton()
          } else {
            Row({ space: 8 }) {
              Text($r('app.string.pairing_code')).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
              Blank()
              this.pasteButton()
            }.width('100%')
          }
          if (this.inputVisible()) {
            TextArea({ text: this.code, placeholder: localized($r('app.string.pairing_code_placeholder')) })
              .id('orcaPairCode').accessibilityText($r('app.string.pairing_code')).fontSize(14).height(90).focusBox(actionFocus())
              .defaultFocus(!this.inline).width('100%')
              .maxLength(PAIRING_CODE_MAX + 1024).fontColor($r('app.color.orca_ink'))
              .placeholderColor($r('app.color.orca_weak')).padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .backgroundColor($r('app.color.orca_raised')).enabled(!this.pairing)
              .border({ width: 0.5, color: $r('app.color.orca_border_subtle') }).borderRadius(CHIP_RADIUS)
              .onChange((value: string) => {
                if (value !== this.code) {
                  this.cancelRead();
                  this.setCode(value);
                }
              })
          }
        } else {
          Column({ space: 5 }) {
            Text($r('app.string.pairing_address')).fontSize(13).fontColor($r('app.color.orca_accent'))
            Text(this.endpoint).fontSize(15).fontColor($r('app.color.orca_ink'))
              .width('100%').wordBreak(WordBreak.BREAK_ALL)
            Text(this.hasRelay ? localized($r('app.string.pairing_relay_supported')) :
            localized($r('app.string.pairing_lan_only'))).fontSize(13)
              .fontColor($r('app.color.orca_muted'))
            TextInput({ text: this.name, placeholder: localized($r('app.string.pairing_name_placeholder')) })
              .accessibilityText(localized($r('app.string.pairing_name_a11y'))).constraintSize({ minHeight: 46 }).fontSize(15).maxLength(80)
              .focusBox(actionFocus())
              .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
              .placeholderColor($r('app.color.orca_weak')).padding({ left: 14, right: 14 })
              .border({ width: 0.5, color: $r('app.color.orca_border_subtle') }).borderRadius(CHIP_RADIUS)
              .enabled(!this.pairing).onChange((value: string) => this.name = value)
          }
          .padding(CARD_PADDING).width('100%').alignItems(HorizontalAlign.Start)
          .backgroundColor($r('app.color.orca_panel'))
          .border({ width: 1, color: $r('app.color.orca_outline') })
          .borderRadius(CARD_RADIUS)
        }
        if (this.endpoint) {
          if (this.recovery !== 'replace') {
            Button(this.pairing ? this.pairingLabel : this.recovery === 'retry' ? localized($r('app.string.pairing_retry')) :
        localized($r('app.string.pairing_pair_connect')))
              .width('100%').constraintSize({ minHeight: 48 }).backgroundColor($r('app.color.orca_primary'))
              .fontColor($r('app.color.orca_on_primary')).enabled(!this.pairing && !this.canceling)
              .onClick(() => this.pair())
              .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
              .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          }
          Button(this.pairing ? localized($r('app.string.pairing_cancel')) : localized($r('app.string.pairing_change_code')), { type: ButtonType.Normal }).constraintSize({ minHeight: 48 })
            .width('100%').borderRadius(RADIUS.control).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
            .enabled(!this.canceling).onClick(() => this.useNewCode())
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        }
      }
      .padding(this.inline ? 24 : { left: 20, right: 20, top: 12, bottom: 24 })
      .alignItems(this.inline ? HorizontalAlign.Center : HorizontalAlign.Start)
      .width('100%').constraintSize({ maxWidth: this.inline ? 420 : 560 })
    }
    .align(this.inline ? Alignment.Center : Alignment.Top)
    .width('100%').height('100%').backgroundColor($r('app.color.orca_background'))
  }
}
