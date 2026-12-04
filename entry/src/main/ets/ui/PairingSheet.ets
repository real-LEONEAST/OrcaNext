import { actionFocus } from './Chrome';
import { common } from '@kit.AbilityKit';
import { BusinessError, deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { PAIRING_CODE_MAX } from '../protocol/PairingUri';
import { inspectPairingOffer, pairingAddress } from '../protocol/PairingOffer';
import { HostProfile } from '../storage/HostStores';
import { HandshakeError } from '../crypto/ClientHandshake';
import { RelayError } from '../transport/relay/RelayProtocol';
import { friendlyError } from './models/Presentation';
import { CARD_PADDING, CARD_RADIUS, CHIP_RADIUS } from './theme/Theme';

@Component
export struct PairingSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('receiveSeed') seed: string = '';
  @Prop startScan: boolean = false;
  @Link pairing: boolean;
  onPaired: (host: HostProfile) => void = () => {};
  @State private code: string = '';
  @State private name: string = '';
  @State private endpoint: string = '';
  @State private hasRelay: boolean = false;
  @State private problem: string = '';
  @State private recovery: string = '';
  @State private reading: boolean = false;
  private focusTimer = -1;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    this.receiveSeed();
    if (this.startScan) {
      this.scan();
    } else if (!this.seed) {
      this.focusPaste();
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
    clearTimeout(this.focusTimer);
  }

  private receiveSeed(): void {
    if (this.seed && !this.pairing) {
      this.setCode(this.seed);
    }
  }

  private setCode(code: string): void {
    this.code = code;
    const result = inspectPairingOffer(code);
    const offer = result.offer;
    this.endpoint = offer ? pairingAddress(offer.endpoint) : '';
    this.hasRelay = !!offer?.relay;
    this.problem = result.expired ? '中转邀请码已过期，请从电脑获取新配对码。' :
      !this.endpoint && code.trim() ? '配对码无效，请重新扫码或粘贴完整的配对码。' : '';
    this.recovery = this.problem ? 'replace' : '';
  }

  private canScan(): boolean {
    return deviceInfo.deviceType !== '2in1' && canIUse('SystemCapability.Multimedia.Scan.ScanBarcode');
  }

  private focusPaste(): void {
    clearTimeout(this.focusTimer);
    this.focusTimer = setTimeout(() => {
      if (this.visible && !this.endpoint && !this.pairing && !this.reading) {
        try {
          this.getUIContext().getFocusController().requestFocus('orcaPairCode');
        } catch {
          // The input can be focused manually if the sheet is still opening.
        }
      }
    }, 100);
  }

  private useNewCode(): void {
    this.setCode('');
    this.focusPaste();
  }

  private async paste(): Promise<void> {
    this.reading = true;
    try {
      // PasteButton grants temporary clipboard authorization on a successful tap.
      const data = await pasteboard.getSystemPasteboard().getData();
      if (this.visible) {
        const text = data.getPrimaryText() || data.getPrimaryUri();
        if (text?.trim()) {
          this.setCode(text.trim());
        } else {
          this.problem = '剪贴板里没有配对码，请先复制。';
          this.recovery = 'paste';
        }
      }
    } catch {
      if (this.visible) {
        this.problem = '无法读取剪贴板，可以长按输入框手动粘贴。';
        this.recovery = 'paste';
      }
    } finally {
      this.reading = false;
      if (this.recovery === 'paste') {
        this.focusPaste();
      }
    }
  }

  private async scan(): Promise<void> {
    if (!this.canScan()) {
      this.problem = '此设备不支持扫码，可以粘贴配对码。';
      this.recovery = 'paste';
      this.focusPaste();
      return;
    }
    this.reading = true;
    this.problem = '';
    this.recovery = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const result = await scanBarcode.startScanForResult(context, { scanTypes: [scanCore.ScanType.QR_CODE] });
      if (this.visible) {
        if (result.originalValue?.trim()) {
          this.setCode(result.originalValue);
        } else {
          this.problem = '没有识别到配对码，重试扫码或粘贴配对码。';
          this.recovery = 'scan';
        }
      }
    } catch (error) {
      if (this.visible) {
        const failure = error as BusinessError;
        if (failure.code === 1000500002) {
          this.problem = '已取消扫码，可重新扫码或粘贴配对码。';
          this.recovery = 'scan';
        } else if (failure.code === 201 || /permission|denied/i.test(failure.message ?? '')) {
          this.problem = '相机权限未开启。可在系统设置中打开权限，也可直接粘贴配对码。';
          this.recovery = 'paste';
        } else {
          this.problem = '相机暂时无法扫码，可重试或改用粘贴。';
          this.recovery = 'scan';
        }
      }
    } finally {
      this.reading = false;
      if (this.recovery) {
        this.focusPaste();
      }
    }
  }

  private async pair(): Promise<void> {
    if (!this.endpoint || this.pairing || this.reading) {
      return;
    }
    this.pairing = true;
    this.problem = '';
    this.recovery = '';
    try {
      const host = await this.service!.pair(this.code, this.name);
      if (this.visible) {
        this.code = '';
        this.onPaired(host);
      }
    } catch (error) {
      this.problem = friendlyError(error as Error, '配对未完成，请重试。');
      this.recovery = (error instanceof RelayError && error.kind === 'invite_expired') ||
        (error instanceof HandshakeError && error.kind === 'auth') ? 'replace' : 'retry';
    } finally {
      this.pairing = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        Text(this.endpoint ? '确认配对' : '添加电脑').fontSize(22).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_ink'))
        if (!this.endpoint) {
          Text('在电脑的 Orca 设置中打开移动端配对。').fontSize(14).fontColor($r('app.color.orca_muted'))
          if (this.canScan()) {
            Button(this.recovery === 'scan' || this.recovery === 'replace' ? '重新扫码' : '扫码配对')
              .constraintSize({ minHeight: 48 }).width('100%').borderRadius(CHIP_RADIUS)
              .backgroundColor($r('app.color.orca_primary')).fontColor($r('app.color.orca_on_primary'))
              .enabled(!this.pairing && !this.reading).onClick(() => this.scan())
              .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
              .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          }
          Row({ space: 8 }) {
            Text('配对码').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            Blank()
            PasteButton({ text: PasteDescription.PASTE })
              .height(44)
              .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                if (this.pairing || this.reading) {
                  return;
                }
                if (result === PasteButtonOnClickResult.SUCCESS) {
                  this.paste();
                } else {
                  this.problem = '无法读取剪贴板，可以长按输入框手动粘贴。';
                  this.recovery = 'paste';
                  this.focusPaste();
                }
              })
          }.width('100%')
          TextArea({ text: this.code, placeholder: '在此输入或粘贴配对码' })
            .id('orcaPairCode').accessibilityText('配对码').fontSize(14).height(90).focusBox(actionFocus())
            .defaultFocus(!this.startScan || !this.canScan())
            .maxLength(PAIRING_CODE_MAX + 1024).fontColor($r('app.color.orca_ink'))
            .placeholderColor($r('app.color.orca_weak')).borderRadius(CHIP_RADIUS)
            .backgroundColor($r('app.color.orca_panel')).enabled(!this.pairing && !this.reading)
            .onChange((value: string) => this.setCode(value))
        } else {
          Column({ space: 5 }) {
            Text('电脑地址').fontSize(13).fontColor($r('app.color.orca_accent'))
            Text(this.endpoint).fontSize(15).fontColor($r('app.color.orca_ink'))
              .width('100%').wordBreak(WordBreak.BREAK_ALL)
            Text(this.hasRelay ? '支持官方中转' : '仅支持局域网').fontSize(13)
              .fontColor($r('app.color.orca_muted'))
            TextInput({ text: this.name, placeholder: '备注名（可选）' })
              .accessibilityText('电脑备注名').constraintSize({ minHeight: 46 }).fontSize(15).maxLength(80)
              .focusBox(actionFocus())
              .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
              .placeholderColor($r('app.color.orca_weak')).borderRadius(CHIP_RADIUS)
              .enabled(!this.pairing).onChange((value: string) => this.name = value)
          }
          .padding(CARD_PADDING).width('100%').alignItems(HorizontalAlign.Start)
          .borderRadius(CARD_RADIUS).backgroundColor($r('app.color.orca_panel'))
          .border({ width: 1, color: $r('app.color.orca_outline') })
        }
        if (this.problem) {
          Text(this.problem).fontSize(14).fontColor($r('app.color.orca_danger'))
        }
        if (this.endpoint) {
          if (this.recovery !== 'replace') {
            Button(this.pairing ? '正在配对…' : this.recovery === 'retry' ? '重试配对' : '配对并连接')
              .width('100%').constraintSize({ minHeight: 48 }).backgroundColor($r('app.color.orca_primary'))
              .fontColor($r('app.color.orca_on_primary')).enabled(!this.pairing && !this.reading)
              .onClick(() => this.pair())
              .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
              .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          }
          Button('更换配对码', { type: ButtonType.Normal }).constraintSize({ minHeight: 48 })
            .width('100%').fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
            .enabled(!this.pairing && !this.reading).onClick(() => this.useNewCode())
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        }
      }
      .padding({ left: 20, right: 20, top: 12, bottom: 24 })
      .alignItems(HorizontalAlign.Start).width('100%').constraintSize({ maxWidth: 560 })
    }
    .align(Alignment.Top).width('100%').height('100%').backgroundColor($r('app.color.orca_background'))
  }
}
