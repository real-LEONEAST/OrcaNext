import { actionFocus } from './Chrome';
import { IconButton, UiIcon } from './IconControls';
import { localized } from './models/Localized';
import {
  DrawerWebTab,
  drawerTabSubtitle,
  drawerTabTitle,
  normalizeNewTabUrl
} from './models/DrawerTabs';
import { GroupedCard } from './primitives/GroupedCard';
import {
  PANEL_MS,
  PRESS_OPACITY,
  REDUCED_EFFECTS_STORAGE_KEY,
  motionAnimateParam,
  resolvePressScale
} from './theme/Motion';
import { RADIUS } from './theme/Theme';
import {
  META,
  ROW_TITLE,
  SECTION_HEADER,
  lineHeightFp
} from './theme/Typography';

@Component
export struct BotDrawerTabsSection {
  @Prop tabs: DrawerWebTab[] = [];
  @Prop activePageId: string = '';
  @Prop canClose: boolean = false;
  @Prop loading: boolean = false;
  @Prop notice: string = '';
  @Prop closingPage: string = '';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  onOpenTab: (tab: DrawerWebTab) => void = () => {};
  onCloseTab: (tab: DrawerWebTab) => void = () => {};

  private isActive(tab: DrawerWebTab): boolean {
    return !!this.activePageId && tab.browserPageId === this.activePageId;
  }

  private tabKey(tab: DrawerWebTab): string {
    return tab.browserPageId + ':' + (tab.title ?? '') + ':' + (tab.url ?? '') + ':' + (this.isActive(tab) ? '1' : '0');
  }

  private tabA11y(tab: DrawerWebTab): string {
    const subtitle = drawerTabSubtitle(tab);
    return drawerTabTitle(tab) + (subtitle ? '，' + subtitle : '') +
      (this.isActive(tab) ? '，当前标签页' : '');
  }

  build() {
    Column({ space: 2 }) {
      if (this.notice) {
        Text(this.notice).width('100%').fontSize(12).lineHeight('17fp')
          .fontColor($r('app.color.orca_danger')).padding({ left: 10, right: 10, top: 4, bottom: 4 })
      }
      if (this.loading && !this.tabs.length) {
        Text('正在读取网页标签…').width('100%').fontSize(META.fontSize).lineHeight(lineHeightFp(META))
          .fontColor($r('app.color.orca_muted')).padding({ left: 10, right: 10, top: 6, bottom: 6 })
      }
      ForEach(this.tabs, (tab: DrawerWebTab) => {
        Row({ space: 2 }) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 10 }) {
              UiIcon({
                glyph: $r('app.media.ui_globe'),
                iconSize: 18,
                tint: this.isActive(tab) ? $r('app.color.orca_ink') : $r('app.color.orca_secondary')
              })
              Column({ space: 2 }) {
                Text(drawerTabTitle(tab))
                  .fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
                  .fontWeight(this.isActive(tab) ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor($r('app.color.orca_ink'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                if (drawerTabSubtitle(tab)) {
                  Text(drawerTabSubtitle(tab))
                    .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                    .fontColor($r('app.color.orca_muted'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                }
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            }.width('100%').alignItems(VerticalAlign.Center)
          }.layoutWeight(1).constraintSize({ minHeight: 48 }).padding({ left: 10, right: 4, top: 4, bottom: 4 })
            .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .accessibilityText(this.tabA11y(tab))
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => this.onOpenTab(tab))
          if (this.canClose) {
            IconButton({
              glyph: $r('app.media.ui_x'),
              label: localized($r('app.string.action_close')),
              available: this.closingPage !== tab.browserPageId,
              action: () => this.onCloseTab(tab)
            })
          }
        }.width('100%').constraintSize({ minHeight: 50 }).borderRadius(RADIUS.control).clip(true)
          .backgroundColor(this.isActive(tab) ? $r('app.color.orca_raised') : Color.Transparent)
          .alignItems(VerticalAlign.Center)
      }, (tab: DrawerWebTab) => this.tabKey(tab))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct BotDrawerTabsFab {
  @Prop visible: boolean = false;
  @Prop creating: boolean = false;
  onCreateTab: (url: string) => void = () => {};
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  @State private open: boolean = false;
  @State private input: string = '';
  @State private error: string = '';

  private submit(): void {
    if (this.creating) {
      return;
    }
    const address = normalizeNewTabUrl(this.input);
    if (!address) {
      this.error = '请输入有效的 http/https 网址（已拦截不安全的协议）';
      return;
    }
    this.error = '';
    this.onCreateTab(address);
  }

  private closePanel(): void {
    this.open = false;
    this.error = '';
  }

  @Builder
  newTabPanel() {
    Column() {
      GroupedCard({ contentPadding: 12 }) {
        Column({ space: 8 }) {
          Text('新标签页').width('100%').fontSize(SECTION_HEADER.fontSize)
            .lineHeight(lineHeightFp(SECTION_HEADER)).fontWeight(SECTION_HEADER.fontWeight)
            .fontColor($r('app.color.orca_ink'))
          TextInput({ text: this.input, placeholder: localized($r('app.string.web_address_placeholder')) })
            .width('100%').height(44).type(InputType.URL).maxLength(8192)
            .enterKeyType(EnterKeyType.Go).enabled(!this.creating)
            .accessibilityText('新标签页网址')
            .onChange((value: string) => {
              this.input = value;
              this.error = '';
            })
            .onSubmit(() => this.submit())
          if (this.error) {
            Text(this.error).width('100%').fontSize(12).lineHeight('17fp')
              .fontColor($r('app.color.orca_danger')).maxLines(2)
          }
          Row({ space: 8 }) {
            Button(localized($r('app.string.action_cancel')), { type: ButtonType.Normal })
              .layoutWeight(1).height(40).enabled(!this.creating)
              .fontSize(14).fontColor($r('app.color.orca_ink'))
              .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
              .focusBox(actionFocus()).onClick(() => this.closePanel())
            Button(this.creating ? '正在打开…' : '打开', { type: ButtonType.Normal })
              .layoutWeight(1).height(40).enabled(!this.creating && !!this.input.trim())
              .fontSize(14).fontColor($r('app.color.orca_on_primary'))
              .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_primary'))
              .focusBox(actionFocus(true)).onClick(() => this.submit())
          }.width('100%')
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
    }.width('100%').padding({ left: 12, right: 12, bottom: 12 })
      .transition(this.reducedEffects ? TransitionEffect.IDENTITY :
        TransitionEffect.OPACITY.animation(motionAnimateParam(PANEL_MS, false, Curve.EaseOut)))
  }

  @Builder
  newTabPill() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.plus')).fontSize(16).fontColor([$r('app.color.orca_on_primary')])
        Text('新标签页').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_on_primary'))
      }.alignItems(VerticalAlign.Center)
    }.constraintSize({ minHeight: 46 }).padding({ left: 18, right: 18 })
      .borderRadius(RADIUS.pill)
      .backgroundColor(this.theme === 'dark' ? $r('app.color.orca_primary') : $r('app.color.orca_ink'))
      .accessibilityText('新标签页')
      .focusBox(actionFocus(true)).hoverEffect(HoverEffect.Auto)
      .stateStyles({
        pressed: {
          .opacity(PRESS_OPACITY)
          .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
        },
        normal: { .opacity(1).scale({ x: 1, y: 1 }) }
      })
      .transition(this.reducedEffects ? TransitionEffect.IDENTITY :
        TransitionEffect.OPACITY.animation(motionAnimateParam(PANEL_MS, false, Curve.EaseOut)))
      .onClick(() => {
        this.open = true;
        this.error = '';
      })
  }

  build() {
    if (this.visible) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        if (this.open) {
          this.newTabPanel()
        } else {
          this.newTabPill()
        }
      }.width('100%').padding({ right: 12, bottom: 12 })
    }
  }
}
