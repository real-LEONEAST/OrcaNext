import { bundleManager, common, CompletionHandler, OpenLinkOptions, Want } from '@kit.AbilityKit';
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { AboutLinkAttempt, LinkCompletionCallbacks, LinkHost, LinkOpenOptions } from './models/AboutLinks';
import {
  APP_AUTHOR_NAME, APP_AUTHOR_URL, APP_QINGQI_STORE, APP_RELEASES, APP_REPOSITORY, APP_STORE,
  APP_UPSTREAM_REPO, AppRelease, LATEST_RELEASE_API, parseRelease
} from './models/AppRelease';
import { localized, localizedArgs } from './models/Localized';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS, SCREEN_INSET } from './theme/Theme';
import { META, ROW_TITLE, ROW_SUBTITLE, lineHeightFp } from './theme/Typography';

@Component
export struct AboutSettings {
  @Prop version: string = '';
  @Prop onSheet: boolean = true;
  @State private checking: boolean = false;
  @State private release?: AppRelease = undefined;
  @State private problem: string = '';
  @State private feedback: string = '';
  private generation: number = 0;
  private linkGeneration: number = 0;
  private linkBusy: boolean = false;
  private request?: http.HttpRequest;

  aboutToDisappear(): void {
    this.generation++;
    this.linkGeneration++;
    this.linkBusy = false;
    this.request?.destroy();
    this.request = undefined;
  }

  private async check(): Promise<void> {
    if (this.checking || !this.version) return;
    const token = ++this.generation;
    this.checking = true;
    this.release = undefined;
    this.problem = '';
    this.feedback = '';
    try {
      const request = http.createHttp();
      this.request = request;
      const response = await request.request(LATEST_RELEASE_API, {
        method: http.RequestMethod.GET,
        header: { 'User-Agent': 'OrcaNext-HarmonyOS', 'Accept': 'application/vnd.github+json' },
        usingCache: false, expectDataType: http.HttpDataType.STRING,
        connectTimeout: 6000, readTimeout: 10000, maxLimit: 524288, maxRedirects: 0
      });
      if (token !== this.generation) return;
      if (response.responseCode === 403 || response.responseCode === 429) {
        this.problem = localized($r('app.string.about_rate_limit'));
        return;
      }
      const result = response.responseCode === 200 && typeof response.result === 'string' ?
        parseRelease(this.version, response.result) : undefined;
      if (result) {
        this.release = result;
      } else {
        this.problem = localized($r('app.string.about_check_failed'));
      }
    } catch {
      if (token === this.generation) this.problem = localized($r('app.string.about_check_failed'));
    } finally {
      if (token === this.generation) {
        this.checking = false;
        this.request?.destroy();
        this.request = undefined;
      }
    }
  }

  private async open(url: string): Promise<void> {
    const token = this.generation;
    this.feedback = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const want: Want = { action: 'ohos.want.action.viewData', uri: url };
      await context.startAbility(want);
    } catch {
      if (token === this.generation) this.feedback = localized($r('app.string.about_open_failed'));
    }
  }

  private async openQingqi(): Promise<void> {
    if (this.linkBusy) return;
    const token = ++this.linkGeneration;
    this.linkBusy = true;
    this.feedback = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const host: LinkHost = {
        canOpenLink: (link: string): boolean => bundleManager.canOpenLink(link),
        openDeepLink: async (link: string, options: LinkOpenOptions): Promise<void> => {
          const real: OpenLinkOptions = { appLinkingOnly: options.appLinkingOnly };
          if (options.hideFailureTipDialog !== undefined) {
            real.hideFailureTipDialog = options.hideFailureTipDialog;
          }
          const callbacks: LinkCompletionCallbacks | undefined = options.completionHandler;
          if (callbacks) {
            const handler: CompletionHandler = {
              onRequestSuccess: (elementName: bundleManager.ElementName, message: string): void => {
                callbacks.onSuccess();
              },
              onRequestFailure: (elementName: bundleManager.ElementName, message: string): void => {
                callbacks.onFailure(message);
              }
            };
            real.completionHandler = handler;
          }
          await context.openLink(link, real);
        },
        openWeb: async (uri: string): Promise<void> => {
          const want: Want = { action: 'ohos.want.action.viewData', uri };
          await context.startAbility(want);
        },
        sdkApiVersion: deviceInfo.sdkApiVersion,
        isActive: (): boolean => token === this.linkGeneration,
        reportFailure: (): void => {
          if (token === this.linkGeneration) this.feedback = localized($r('app.string.about_open_failed'));
        }
      };
      await new AboutLinkAttempt(host, APP_QINGQI_STORE, APP_STORE).run();
    } catch {
      if (token === this.linkGeneration) this.feedback = localized($r('app.string.about_open_failed'));
    } finally {
      if (token === this.linkGeneration) this.linkBusy = false;
    }
  }

  private async copy(url: string): Promise<void> {
    const token = this.generation;
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, url));
      if (token === this.generation) this.feedback = localized($r('app.string.md_copied'));
    } catch {
      if (token === this.generation) this.feedback = localized($r('app.string.md_clipboard_failed'));
    }
  }

  @Builder
  authorRow() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text($r('app.string.about_author')).fontSize(ROW_TITLE.fontSize).fontColor($r('app.color.orca_ink'))
        Text(APP_AUTHOR_NAME).layoutWeight(1).textAlign(TextAlign.End).fontSize(ROW_TITLE.fontSize)
          .fontColor($r('app.color.orca_secondary')).copyOption(CopyOptions.LocalDevice)
        UiIcon({ glyph: $r('app.media.ui_external_link'), iconSize: 14, tint: $r('app.color.orca_secondary') })
      }.width('100%').alignItems(VerticalAlign.Center)
    }.width('100%').constraintSize({ minHeight: 52 }).padding({ left: 16, right: 16 })
      .backgroundColor(Color.Transparent).borderRadius(RADIUS.control).clip(true)
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .accessibilityText(localized($r('app.string.about_author')) + ' ' + APP_AUTHOR_NAME)
      .accessibilityDescription($r('app.string.about_author_github_hint'))
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .onClick(() => this.open(APP_AUTHOR_URL))
  }

  @Builder
  qingqiLink() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text($r('app.string.about_qingqi_store')).fontSize(ROW_TITLE.fontSize).fontColor($r('app.color.orca_ink'))
            UiIcon({ glyph: $r('app.media.ui_external_link'), iconSize: 14, tint: $r('app.color.orca_secondary') })
          }
          Text($r('app.string.about_qingqi_fallback_hint')).fontSize(ROW_SUBTITLE.fontSize)
            .lineHeight(lineHeightFp(ROW_SUBTITLE)).fontColor($r('app.color.orca_secondary')).width('100%')
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').alignItems(VerticalAlign.Center)
    }.width('100%').padding({ top: 12, bottom: 12, left: 16, right: 16 })
      .backgroundColor(Color.Transparent).borderRadius(RADIUS.control).clip(true)
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .accessibilityText(localized($r('app.string.about_qingqi_store')) + ' ' +
        localized($r('app.string.about_qingqi_fallback_hint')))
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .onClick(() => this.openQingqi())
  }

  @Builder
  link(label: Resource, url: string, hint?: Resource) {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text(label).fontSize(ROW_TITLE.fontSize).fontColor($r('app.color.orca_ink'))
            UiIcon({ glyph: $r('app.media.ui_external_link'), iconSize: 14, tint: $r('app.color.orca_secondary') })
          }
          Text(url).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
            .fontColor($r('app.color.orca_accent')).wordBreak(WordBreak.BREAK_ALL).width('100%')
          if (hint) {
            Text(hint).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
              .fontColor($r('app.color.orca_secondary')).width('100%')
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).padding({ top: 12, bottom: 12, left: 16, right: 4 })
        .backgroundColor(Color.Transparent).borderRadius(RADIUS.control).clip(true)
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus()).onClick(() => this.open(url))
      Button($r('app.string.md_copy'), { type: ButtonType.Normal })
        .height(44).padding({ left: 8, right: 8 }).fontSize(ROW_SUBTITLE.fontSize)
        .fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
        .borderRadius(RADIUS.tile).clip(true).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .accessibilityText(localized($r('app.string.md_copy')) + ' ' + localized(label))
        .onClick(() => this.copy(url))
    }.width('100%').padding({ right: 8 }).alignItems(VerticalAlign.Center)
  }

  @Builder
  action(label: Resource, url: string) {
    Button(label, { type: ButtonType.Normal }).width('100%').constraintSize({ minHeight: 44 })
      .fontSize(ROW_TITLE.fontSize).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
      .borderRadius(RADIUS.control).clip(true).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .onClick(() => this.open(url))
  }

  build() {
    Column({ space: 16 }) {
      Column({ space: 6 }) {
        Text('OrcaNext').fontSize(21).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        Text($r('app.string.settings_tagline')).fontSize(14).fontColor($r('app.color.orca_secondary'))
        Text(localizedArgs($r('app.string.settings_version'), this.version)).fontSize(14)
          .fontColor($r('app.color.orca_secondary'))
      }.width('100%').alignItems(HorizontalAlign.Start)
      GroupedCard({ onSheet: this.onSheet }) {
        this.authorRow()
        GroupedDivider({ insetStart: 16 })
        this.link($r('app.string.about_repository'), APP_REPOSITORY)
        GroupedDivider({ insetStart: 16 })
        this.link($r('app.string.about_upstream_repo'), APP_UPSTREAM_REPO)
        GroupedDivider({ insetStart: 16 })
        this.qingqiLink()
        GroupedDivider({ insetStart: 16 })
        this.link($r('app.string.about_store_web'), APP_STORE, $r('app.string.about_store_web_hint'))
      }
      if (this.feedback) {
        Text(this.feedback).fontSize(ROW_SUBTITLE.fontSize).fontColor($r('app.color.orca_secondary'))
      }
      GroupedCard({ onSheet: this.onSheet }) {
        Button(this.checking ? $r('app.string.about_checking') :
          (this.problem ? $r('app.string.action_retry') : $r('app.string.about_check')), { type: ButtonType.Normal })
          .width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control).clip(true)
          .fontSize(ROW_TITLE.fontSize).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
          .enabled(!this.checking && !!this.version).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .onClick(() => this.check())
        if (this.release || this.problem) {
          GroupedDivider({ insetStart: 16 })
          Column({ space: 8 }) {
            Text(this.problem || (this.release?.newer ?
              localizedArgs($r('app.string.about_available'), this.release.tag) : localized($r('app.string.about_latest'))))
              .fontSize(ROW_TITLE.fontSize).fontColor($r('app.color.orca_ink'))
            if (this.release?.newer && this.release.summary) {
              Text(this.release.summary).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
                .fontColor($r('app.color.orca_secondary')).wordBreak(WordBreak.BREAK_WORD)
            }
          }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
          if (this.release?.newer) {
            this.action($r('app.string.about_download'), this.release.url)
            this.action($r('app.string.about_go_store'), APP_STORE)
          } else if (this.problem) {
            this.action($r('app.string.about_releases'), APP_RELEASES)
          }
        }
      }
      Text($r('app.string.settings_license')).fontSize(14).fontColor($r('app.color.orca_muted'))
    }.width('100%').alignItems(HorizontalAlign.Start)
      .padding({ top: 12, left: SCREEN_INSET, right: SCREEN_INSET, bottom: 24 })
  }
}
