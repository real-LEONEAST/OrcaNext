import type { OrcaClientService } from '../app/OrcaClientService';
import type { DesktopBot } from '../rpc/RuntimeRpc';
import { BotAvatar } from './BotAvatar';
import { UiIcon } from './IconControls';
import { groupFaces, StripFace } from './models/HomeBotStrip';

@Component
export struct BotGroupFaces {
  @Prop hostId: string = '';
  @Prop members: DesktopBot[] = [];
  @Prop faceSize: number = 40;
  service?: OrcaClientService;

  private scaled(value: number): number {
    return value * this.faceSize / 54;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (!this.members.length) {
        Stack() {
          UiIcon({ glyph: $r('app.media.ui_users_round'), iconSize: this.faceSize * 0.53, tint: $r('app.color.orca_secondary') })
        }.width(this.faceSize).height(this.faceSize).borderRadius(this.faceSize / 2).backgroundColor($r('app.color.orca_raised'))
      }
      ForEach(groupFaces(this.members), (face: StripFace) => {
        Stack() {
          if (face.bot) {
            BotAvatar({ bot: face.bot, hostId: this.hostId, circular: true,
              avatarSize: this.scaled(face.size), service: this.service })
          } else {
            Text('+' + face.extra).fontWeight(FontWeight.Medium).maxLines(1)
              .fontSize(this.scaled(face.extra > 9 ? 12 : 15)).fontColor($r('app.color.orca_secondary'))
              .textAlign(TextAlign.Center).width(this.scaled(face.size)).height(this.scaled(face.size))
              .borderRadius(this.scaled(face.size / 2)).backgroundColor($r('app.color.orca_raised'))
          }
        }.width(this.scaled(face.size + 2 * face.outline)).height(this.scaled(face.size + 2 * face.outline))
          .borderRadius(this.scaled(face.size / 2 + face.outline)).backgroundColor($r('app.color.orca_grouped'))
          .position({ x: this.scaled(face.x - face.outline), y: this.scaled(face.y - face.outline) })
      }, (face: StripFace, index: number) => JSON.stringify([this.hostId, this.members.length, index, this.faceSize, face.extra,
        face.bot?.id, face.bot?.name, face.bot?.avatar, face.bot?.avatarColor, face.bot?.avatarOutfit]))
    }.width(this.faceSize).height(this.faceSize).accessibilityLevel('no-hide-descendants')
  }
}
