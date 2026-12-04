import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { PAIRING_CODE_MAX } from '../protocol/PairingUri';
import { HostProfile } from '../storage/HostStores';
import { ACCENT, BACKGROUND, DANGER, INK, MUTED, PANEL, SOFT_ACCENT } from './Chrome';
import { friendlyError } from './models/Presentation';

@Component
export struct PairingSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('receiveSeed') seed: string = '';
  @Link pairing: boolean;
  onPaired: (host: HostProfile) => void = () => {};
  @State private code: string = '';
  @State private name: string = '';
  @State private endpoint: string = '';
  @State private problem: string = '';
  @State private reading: boolean = false;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    this.receiveSeed();
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  private receiveSeed(): void {
    if (this.seed && !this.pairing) {
      this.setCode(this.seed);
    }
  }

  private setCode(code: string): void {
    this.code = code;
    this.endpoint = this.service!.parsePairing(code)?.endpoint ?? '';
    this.problem = !this.endpoint && code.trim() ? '配对码无效或已过期，请重新获取。' : '';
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
        }
      }
    } catch {
      if (this.visible) {
        this.problem = '无法读取剪贴板，可以长按输入框手动粘贴。';
      }
    } finally {
      this.reading = false;
    }
  }

  private async scan(): Promise<void> {
    this.reading = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const result = await scanBarcode.startScanForResult(context, { scanTypes: [scanCore.ScanType.QR_CODE] });
      if (this.visible) {
        this.setCode(result.originalValue ?? '');
        if (!this.code) {
          this.problem = '没有识别到配对码，重试扫码或粘贴配对码。';
        }
      }
    } catch {
      if (this.visible) {
        this.problem = '扫码未完成或设备不支持扫码，可以粘贴配对码。';
      }
    } finally {
      this.reading = false;
    }
  }

  private async pair(): Promise<void> {
    if (!this.endpoint || this.pairing || this.reading) {
      return;
    }
    this.pairing = true;
    this.problem = '';
    try {
      const host = await this.service!.pair(this.code, this.name);
      if (this.visible) {
        this.code = '';
        this.onPaired(host);
      }
    } catch (error) {
      this.problem = friendlyError(error as Error, '配对没有完成，请检查电脑和手机之间的局域网连接后重试。');
    } finally {
      this.pairing = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        Text('添加电脑').fontSize(26).fontWeight(FontWeight.Bold).fontColor(INK)
        Text('打开桌面 Orca 的移动端配对页面。扫描二维码，或粘贴配对码。')
          .fontSize(14).fontColor(MUTED).lineHeight(22)
        Row({ space: 12 }) {
          Button('扫一扫').height(44).backgroundColor(SOFT_ACCENT).fontColor(ACCENT)
            .enabled(!this.pairing && !this.reading)
            .onClick(() => this.scan())
          PasteButton({ text: PasteDescription.PASTE })
            .height(44)
            .accessibilityDescription('从剪贴板粘贴配对码')
            .enabled(!this.pairing && !this.reading)
            .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
              if (result === PasteButtonOnClickResult.SUCCESS) {
                this.paste();
              } else {
                this.problem = '无法读取剪贴板，可以长按输入框手动粘贴。';
              }
            })
        }
        TextArea({ text: this.code, placeholder: '在此输入或粘贴配对码' })
          .accessibilityText('配对码').fontSize(14).height(102)
          .maxLength(PAIRING_CODE_MAX + 1024).keyboardAppearance(KeyboardAppearance.NONE_IMMERSIVE)
          .backgroundColor(PANEL).enabled(!this.pairing && !this.reading)
          .onChange((value: string) => this.setCode(value))
        if (this.endpoint) {
          Column({ space: 5 }) {
            Text('电脑地址').fontSize(13).fontColor(ACCENT)
            Text(this.endpoint).fontSize(15).fontColor(INK)
              .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .padding(12).width('100%').alignItems(HorizontalAlign.Start)
          .borderRadius(12).backgroundColor(SOFT_ACCENT)
        }
        TextInput({ text: this.name, placeholder: '备注名（可选）' })
          .accessibilityText('电脑备注名').height(48).fontSize(15).maxLength(80)
          .backgroundColor(PANEL)
          .enabled(!this.pairing).onChange((value: string) => this.name = value)
        if (this.problem) {
          Text(this.problem).fontSize(14).fontColor(DANGER).lineHeight(22)
        }
        Button(this.pairing ? '正在配对…' : '配对并连接')
          .width('100%').height(48).backgroundColor(ACCENT)
          .enabled(Boolean(this.endpoint) && !this.pairing && !this.reading)
          .onClick(() => this.pair())
      }
      .padding({ left: 20, right: 20, top: 12, bottom: 24 })
      .alignItems(HorizontalAlign.Start).width('100%')
    }
    .align(Alignment.TopStart).width('100%').height('100%').backgroundColor(BACKGROUND)
  }
}
