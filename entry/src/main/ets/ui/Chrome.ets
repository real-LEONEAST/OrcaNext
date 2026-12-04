import { ConnectionState } from '../session/HostSession';
import { TransportType } from '../transport/Transport';
import { connectionLabel, transportLabel } from './models/Presentation';

export const BACKGROUND = '#F1F5F9';
export const INK = '#10263F';
export const MUTED = '#4D6478';
export const ACCENT = '#006B63';
export const SOFT_ACCENT = '#DFF2ED';
export const PANEL = '#FFFFFF';
export const DANGER = '#A12835';
export const OUTLINE = '#D9E4EA';

@Component
export struct ConnectionBadge {
  @Prop state: ConnectionState = ConnectionState.Idle;
  @Prop transport?: TransportType = undefined;

  build() {
    Row({ space: 6 }) {
      Circle().width(7).height(7).fill(
        this.state === ConnectionState.Connected ? ACCENT :
          this.state === ConnectionState.Failed ? DANGER :
            this.state === ConnectionState.Idle ? MUTED : '#93621B')
      Text(this.state === ConnectionState.Connected && this.transport
        ? connectionLabel(this.state) + ' · ' + transportLabel(this.transport) : connectionLabel(this.state))
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(INK)
    }
    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
    .borderRadius(16)
    .backgroundColor(this.state === ConnectionState.Connected ? SOFT_ACCENT : '#E6EDF3')
  }
}

@Component
export struct PageTitle {
  @Prop title: string = '';
  onBack: () => void = () => {};

  build() {
    Row({ space: 12 }) {
      Button('‹ 返回', { type: ButtonType.Normal })
        .fontColor(ACCENT)
        .backgroundColor(SOFT_ACCENT)
        .borderRadius(12)
        .height(42)
        .onClick(() => this.onBack())
      Text(this.title)
        .fontSize(23)
        .fontWeight(FontWeight.Bold)
        .fontColor(INK)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
  }
}

@Component
export struct Notice {
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop action: string = '';
  onAction: () => void = () => {};

  build() {
    Column({ space: 10 }) {
      Text(this.title).fontSize(17).fontWeight(FontWeight.Bold).fontColor(INK)
      if (this.detail) {
        Text(this.detail).fontSize(14).fontColor(MUTED).lineHeight(22)
      }
      if (this.action) {
        Button(this.action)
          .backgroundColor(SOFT_ACCENT).fontColor(ACCENT)
          .onClick(() => this.onAction())
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding(18)
    .width('100%')
    .borderRadius(18)
    .backgroundColor(PANEL)
  }
}
