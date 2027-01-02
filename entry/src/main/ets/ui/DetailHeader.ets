import { OrcaClientService } from '../app/OrcaClientService';
import { DesktopBot } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { TransportType } from '../transport/Transport';
import { BotAvatar } from './BotAvatar';
import { ActionIcon, actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { detailSubtitleText } from './models/Batch1Polish';
import { localized } from './models/Localized';
import { ChromeSurface } from './models/TopBarChrome';
import { connectionLabel } from './models/Presentation';
import { UnreadDotBadge } from './primitives/StatusIndicator';
import { DISABLED_OPACITY, PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY, resolvePressScale } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { NAV_SUBTITLE, NAV_TITLE, TABULAR_NUMS_FEATURE, lineHeightFp } from './theme/Typography';

export interface HeaderQuickAction {
  label: string;
  glyph?: Resource;
  badgeText?: string;
  badgeCount?: number;
  enabled?: boolean;
  action: () => void;
}

@Component
export struct DetailHeader {
  @Prop title: string = '';
  @Prop hostName: string = '';
  @Prop state: ConnectionState = ConnectionState.Idle;
  @Prop status: string = '';
  @Prop transport?: TransportType = undefined;
  @Prop tabState: string = '';
  @Prop readOnly: boolean = false;
  @Prop showBack: boolean = true;
  @Prop showBottomBorder: boolean = false;
  @Prop surface: ChromeSurface = 'orca_grouped';
  @Prop infoTitle: string = '';
  @Prop branch: string = '';
  @Prop path: string = '';
  @Prop actions: MenuElement[] = [];
  @Prop avatarBot?: DesktopBot = undefined;
  @Prop avatarHostId: string = '';
  avatarService?: OrcaClientService = undefined;
  @Prop quickActions: HeaderQuickAction[] = [];
  // With a tab button, the preceding slot holds either the Bot action or the workspace menu.
  @Prop tabAction?: HeaderQuickAction = undefined;
  @Prop newTabAction?: HeaderQuickAction = undefined;
  onBack: () => void = () => {};
  onRefresh: () => void = () => {};
  @State private infoOpen: boolean = false;
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;

  private subtitleText(): string {
    return detailSubtitleText(this.hostName, this.status, connectionLabel(this.state));
  }

  private surfaceColor(): Resource {
    if (this.surface === 'orca_chat_canvas') {
      return $r('app.color.orca_chat_canvas');
    }
    if (this.surface === 'orca_background') {
      return $r('app.color.orca_background');
    }
    return $r('app.color.orca_grouped');
  }

  private moreActions(): MenuElement[] {
    return this.actions.concat([{ value: localized($r('app.string.detail_workspace_info')), action: () => this.infoOpen = true }]);
  }

  @Builder
  titleTextBlock(alignStart: boolean) {
    Column({ space: 1 }) {
      Text(this.title)
        .fontSize(NAV_TITLE.fontSize)
        .lineHeight(lineHeightFp(NAV_TITLE))
        .fontWeight(NAV_TITLE.fontWeight)
        .fontColor($r('app.color.orca_ink'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(alignStart ? TextAlign.Start : TextAlign.Center)
      if (this.subtitleText()) {
        Text(this.subtitleText())
          .fontSize(NAV_SUBTITLE.fontSize)
          .lineHeight(lineHeightFp(NAV_SUBTITLE))
          .fontColor($r('app.color.orca_secondary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(alignStart ? TextAlign.Start : TextAlign.Center)
      }
    }.constraintSize({ minWidth: 0 })
      .alignItems(alignStart ? HorizontalAlign.Start : HorizontalAlign.Center)
  }

  @Builder
  titleContent() {
    if (this.avatarBot && this.avatarHostId) {
      Row({ space: 8 }) {
        BotAvatar({ bot: this.avatarBot, hostId: this.avatarHostId, avatarSize: 28, service: this.avatarService })
        Column() {
          this.titleTextBlock(true)
        }.constraintSize({ minWidth: 0, maxWidth: '82%' }).flexShrink(1)
      }
      .layoutWeight(1)
      .constraintSize({ minWidth: 0 })
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .padding({ left: 4, right: 4 })
    } else {
      Row() {
        Column() {
          this.titleTextBlock(false)
        }.width('100%').constraintSize({ minWidth: 0 })
      }
      .layoutWeight(1)
      .constraintSize({ minWidth: 0 })
      .justifyContent(FlexAlign.Center)
      .padding({ left: 6, right: 6 })
    }
  }

  @Builder
  quickActionButton(item: HeaderQuickAction) {
    Button({ type: ButtonType.Normal }) {
      if (item.badgeText !== undefined && item.badgeText !== '') {
        Stack({ alignContent: Alignment.Center }) {
          Text(item.badgeText)
            .fontSize(item.badgeText === '99+' ? 10 : 11)
            .letterSpacing(item.badgeText === '99+' ? -0.3 : 0)
            .minFontScale(1).maxFontScale(1)
            .fontWeight(FontWeight.Bold)
            .fontFeature(TABULAR_NUMS_FEATURE)
            .fontColor($r('app.color.orca_ink'))
            .maxLines(1)
        }.constraintSize({ minWidth: 22 }).height(22).padding({ left: 3, right: 3 })
          .border({ width: 2, color: $r('app.color.orca_ink') })
          .borderRadius(5)
      } else if (item.glyph) {
        Stack({ alignContent: Alignment.TopEnd }) {
          UiIcon({ glyph: item.glyph, iconSize: 20, tint: $r('app.color.orca_ink') })
          if ((item.badgeCount ?? 0) > 0) {
            UnreadDotBadge({ tone: 'question', dotSize: 8 })
              .translate({ x: 3, y: -3 })
          }
        }
      }
    }.width(44).height(44).padding(0).borderRadius(10).backgroundColor(Color.Transparent).flexShrink(0)
      .enabled(item.enabled !== false).opacity(item.enabled === false ? DISABLED_OPACITY : 1)
      .accessibilityText(item.label).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .stateStyles({
        pressed: {
          .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
          .opacity(PRESS_OPACITY)
        },
        normal: { .scale({ x: 1, y: 1 }).opacity(1) }
      })
      .onClick(() => item.action())
  }

  @Builder
  newTabButton() {
    Button({ type: ButtonType.Normal }) {
      UiIcon({ glyph: this.newTabAction?.glyph ?? $r('app.media.ui_plus'), iconSize: 20, tint: $r('app.color.orca_ink') })
    }.width(44).height(44).padding(0).borderRadius(10).backgroundColor(Color.Transparent).flexShrink(0)
      .enabled(this.newTabAction?.enabled !== false).opacity(this.newTabAction?.enabled === false ? DISABLED_OPACITY : 1)
      .accessibilityText(this.newTabAction?.label ?? '').focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .stateStyles({
        pressed: {
          .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
          .opacity(PRESS_OPACITY)
        },
        normal: { .scale({ x: 1, y: 1 }).opacity(1) }
      })
      .onClick(() => { const action = this.newTabAction?.action; if (action) { action(); } })
  }

  @Builder
  tabCountButton() {
    Button({ type: ButtonType.Normal }) {
      if (this.tabAction?.badgeText !== undefined && this.tabAction?.badgeText !== '') {
        Stack({ alignContent: Alignment.Center }) {
          Text(this.tabAction?.badgeText ?? '')
            .fontSize(this.tabAction?.badgeText === '99+' ? 10 : 11)
            .letterSpacing(this.tabAction?.badgeText === '99+' ? -0.3 : 0)
            .minFontScale(1).maxFontScale(1)
            .fontWeight(FontWeight.Bold)
            .fontFeature(TABULAR_NUMS_FEATURE)
            .fontColor($r('app.color.orca_ink'))
            .maxLines(1)
        }.constraintSize({ minWidth: 22 }).height(22).padding({ left: 3, right: 3 })
          .border({ width: 2, color: $r('app.color.orca_ink') })
          .borderRadius(5)
      } else if (this.tabAction && this.tabAction.glyph) {
        Stack({ alignContent: Alignment.TopEnd }) {
          UiIcon({ glyph: this.tabAction.glyph, iconSize: 20, tint: $r('app.color.orca_ink') })
          if ((this.tabAction.badgeCount ?? 0) > 0) {
            UnreadDotBadge({ tone: 'question', dotSize: 8 })
              .translate({ x: 3, y: -3 })
          }
        }
      }
    }.width(44).height(44).padding(0).borderRadius(10).backgroundColor(Color.Transparent).flexShrink(0)
      .enabled(this.tabAction?.enabled !== false).opacity(this.tabAction?.enabled === false ? DISABLED_OPACITY : 1)
      .accessibilityText(this.tabAction?.label ?? '').focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .stateStyles({
        pressed: {
          .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
          .opacity(PRESS_OPACITY)
        },
        normal: { .scale({ x: 1, y: 1 }).opacity(1) }
      })
      .onClick(() => { const action = this.tabAction?.action; if (action) { action(); } })
  }

  @Builder
  workspaceInfo() {
    Column({ space: 10 }) {
      Text(this.infoTitle).fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_ink')).width('100%')
      if (this.branch) {
        Text(this.branch).fontSize(13).fontColor($r('app.color.orca_secondary')).width('100%')
      }
      if (this.path) {
        Text(this.path).fontSize(13).fontColor($r('app.color.orca_ink')).fontFamily('monospace')
          .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice).width('100%')
      }
      Text(connectionLabel(this.state, this.transport)).fontSize(12).fontColor($r('app.color.orca_muted'))
      Button(this.state === ConnectionState.Connected ? localized($r('app.string.detail_refresh_session')) :
      localized($r('app.string.action_reconnect')), { type: ButtonType.Normal })
        .height(36).borderRadius(RADIUS.control).fontSize(13).onClick(() => {
          this.infoOpen = false;
          this.onRefresh();
        })
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
    }.width(272).padding(16).alignItems(HorizontalAlign.Start)
  }

  build() {
    Row() {
      if (this.showBack) {
        ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: localized($r('app.string.action_back')), action: this.onBack })
      } else {
        Blank().width(44)
      }
      this.titleContent()
      if (this.readOnly) {
        Text($r('app.string.detail_read_only'))
          .fontSize(12)
          .fontColor($r('app.color.orca_muted'))
          .margin({ right: 6 })
      }
      if (this.tabAction && this.quickActions.length) {
        Row({ space: 2 }) {
          ForEach(this.quickActions.slice(0, 1), (item: HeaderQuickAction, index: number) => {
            this.quickActionButton(item)
          }, (item: HeaderQuickAction, index: number) =>
            index.toString() + ':' + item.label + ':' + (item.badgeText ?? '') + ':' + (item.badgeCount ?? 0))
        }.flexShrink(0)
      } else if (this.quickActions.length) {
        Row({ space: 2 }) {
          ForEach(this.quickActions.slice(0, 2), (item: HeaderQuickAction, index: number) => {
            this.quickActionButton(item)
          }, (item: HeaderQuickAction, index: number) =>
            index.toString() + ':' + item.label + ':' + (item.badgeText ?? '') + ':' + (item.badgeCount ?? 0))
        }.flexShrink(0)
      }
      if (!this.tabAction || !this.quickActions.length) {
        if (this.actions.length) {
          Button({ type: ButtonType.Normal }) {
            UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 20, tint: $r('app.color.orca_ink') })
          }.width(44).height(44).padding(0).borderRadius(22).backgroundColor(Color.Transparent)
            .accessibilityText(localized($r('app.string.detail_more_actions')))
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .bindMenu(this.moreActions())
        } else if (this.infoTitle) {
          Button({ type: ButtonType.Normal }) {
            UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 20, tint: $r('app.color.orca_ink') })
          }.width(44).height(44).padding(0).borderRadius(22).backgroundColor(Color.Transparent)
            .accessibilityText(localized($r('app.string.detail_workspace_info')))
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => this.infoOpen = !this.infoOpen)
        } else if (!this.readOnly && !this.quickActions.length && !this.tabAction) {
          Blank().width(44)
        }
      }
      if (this.newTabAction) {
        this.newTabButton()
      }
      if (this.tabAction) {
        this.tabCountButton()
      }
    }
    .width('100%')
    .height(54)
    .padding({ left: 4, right: 4 })
    .backgroundColor(this.surfaceColor())
    .border(this.showBottomBorder ? { width: { bottom: 0.5 }, color: $r('app.color.orca_border_subtle') } : { width: 0 })
    .bindPopup(this.infoOpen, {
      builder: this.workspaceInfo(), placement: Placement.BottomRight,
      onStateChange: event => this.infoOpen = event.isVisible
    })
  }
}
