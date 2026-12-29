import { common, Want } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { ArtifactsRpc } from '../rpc/ArtifactsRpc';
import { formatRelativeTime } from '../rpc/BotRpc';
import { ConnectionState } from '../session/HostSession';
import { withGestureBottom } from './models/Batch1Polish';
import { t } from './models/Localizer';
import { MarkdownText } from './ChatMarkdown';
import { LoadingSkeleton, Notice, PageTitle, actionFocus } from './Chrome';
import { FloatingSearchBar } from './FloatingSearchBar';
import { IconButton, UiIcon } from './IconControls';
import {
  ArtifactEntry,
  artifactKind,
  artifactKindLabel,
  artifactOpenMode,
  artifactSubtitle,
  errorMessageOf,
  filterArtifacts,
  safeHttpUrl
} from './models/Batch3Routes';
import { DIVIDER_INSET_ICON, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { localized } from './models/Localized';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { DETAIL_TITLE, META, ROW_SUBTITLE, ROW_TITLE_MEDIUM, TABULAR_NUMS_FEATURE, lineHeightFp } from './theme/Typography';

@Component
export struct ArtifactsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('hostChanged') hostId: string = '';
  @Prop root: boolean = false;
  @Prop wide: boolean = false;
  @Prop bottomInset: number = 0;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  onBack: () => void = () => {};
  @State private online: boolean = false;
  @State private loading: boolean = false;
  @State private refreshing: boolean = false;
  @State private problem: string = '';
  @State private notice: string = '';
  @State private hint: string = '';
  @State private artifacts: ArtifactEntry[] = [];
  @State private nextCursor: string = '';
  @State private query: string = '';
  @State private selected?: ArtifactEntry = undefined;
  @State private detailLink: string = '';
  @State private detailLoading: boolean = false;
  @State private linkExpanded: boolean = false;
  private visible = false;
  private revision = 0;
  private epoch = 0;
  private stopWatching?: () => void;

  aboutToAppear(): void {
    this.visible = true;
    this.stopWatching = this.service!.observeHosts(() => this.syncHost());
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.revision++;
    this.stopWatching?.();
  }

  private hostChanged(): void {
    this.revision++;
    this.epoch = 0;
    this.loading = false;
    this.refreshing = false;
    this.artifacts = [];
    this.selected = undefined;
    this.detailLink = '';
    this.linkExpanded = false;
    this.problem = '';
    this.notice = '';
    this.hint = '';
    this.query = '';
    this.nextCursor = '';
    this.syncHost();
  }

  private syncHost(): void {
    if (!this.visible) {
      return;
    }
    const host = this.service!.getHostSnapshot(this.hostId);
    this.online = host?.state === ConnectionState.Connected;
    if (!this.online) {
      this.epoch = 0;
      this.revision++;
      this.loading = false;
    } else if (host && host.connectionEpoch !== this.epoch) {
      this.epoch = host.connectionEpoch;
      this.load(false);
    }
  }

  private rpc(): ArtifactsRpc {
    return this.service!.rpcFor(this.hostId).artifacts;
  }

  private async load(more: boolean): Promise<void> {
    if (!this.online || this.loading) {
      return;
    }
    const revision = ++this.revision;
    const current = (): boolean => this.visible && this.online && revision === this.revision;
    this.loading = true;
    this.hint = '';
    if (!more) {
      this.problem = '';
      this.notice = '';
      this.refreshing = true;
    }
    try {
      const rpc = this.rpc();
      if (!more) {
        const availability = await rpc.availability();
        if (!current()) {
          return;
        }
        if (availability.status !== 'available') {
          this.artifacts = [];
          this.nextCursor = '';
          if (availability.status === 'error') {
            this.problem = availability.message || '暂时无法读取产物状态';
          } else {
            this.notice = availability.message || '当前主机未开启产物分享';
          }
          return;
        }
      }
      const page = await rpc.list(more ? this.nextCursor : undefined);
      if (!current()) {
        return;
      }
      if (page.status === 'ok') {
        if (page.message) {
          this.hint = '部分产物读取失败：' + page.message;
        }
        const previous = more ? this.artifacts : [];
        const appended = page.artifacts.filter((row: ArtifactEntry) =>
          !previous.some((old: ArtifactEntry) => old.slug === row.slug));
        this.artifacts = previous.concat(appended);
        this.nextCursor = page.nextCursor;
        if (this.selected) {
          const match = this.artifacts.find((row: ArtifactEntry) => row.slug === this.selected!.slug);
          if (match) {
            this.selected = match;
          }
        }
      } else {
        this.artifacts = more ? this.artifacts : [];
        this.nextCursor = '';
        if (page.status === 'error') {
          this.problem = page.message || '暂时无法读取产物';
        } else {
          this.notice = page.message || '当前主机未开启产物分享';
        }
      }
    } catch (error) {
      if (current()) {
        this.problem = errorMessageOf(error as Error, '暂时无法读取产物');
      }
    } finally {
      if (current()) {
        this.loading = false;
      }
      if (current() && !more) {
        this.refreshing = false;
      }
    }
  }

  private openDetail(row: ArtifactEntry): void {
    this.selected = row;
    this.detailLink = row.shareUrl;
    this.linkExpanded = false;
    this.hint = '';
    this.loadDetailLink(row);
  }

  private async loadDetailLink(row: ArtifactEntry): Promise<void> {
    if (!row.sourceKey || !this.online) {
      return;
    }
    const revision = ++this.revision;
    this.detailLoading = true;
    try {
      const link = await this.rpc().publishedLink(row.sourceKey);
      if (this.visible && revision === this.revision && this.selected?.slug === row.slug) {
        if (link) {
          this.detailLink = link;
        }
      }
    } catch (error) {
      if (this.visible && revision === this.revision && this.selected?.slug === row.slug) {
        this.hint = errorMessageOf(error as Error, '暂时无法读取分享链接');
      }
    } finally {
      if (this.visible && revision === this.revision && this.selected?.slug === row.slug) {
        this.detailLoading = false;
      }
    }
  }

  private closeDetail(): void {
    this.selected = undefined;
    this.detailLink = '';
    this.detailLoading = false;
    this.linkExpanded = false;
    this.hint = '';
  }

  private async copyLink(url: string): Promise<void> {
    const safe = safeHttpUrl(url);
    if (!safe) {
      this.hint = '暂无可复制的链接';
      return;
    }
    try {
      await pasteboard.getSystemPasteboard().setData(
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, safe));
      this.hint = '已复制链接';
    } catch (error) {
      this.hint = '复制链接失败';
    }
  }

  private openExternal(url: string): void {
    const safe = safeHttpUrl(url);
    if (!safe) {
      this.hint = '链接无效，无法打开';
      return;
    }
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const want: Want = { action: 'ohos.want.action.viewData', uri: safe };
      context.startAbility(want).catch((error: BusinessError) => {
        this.hint = '无法打开系统浏览器';
      });
    } catch (error) {
      this.hint = '无法打开系统浏览器';
    }
  }

  private filtered(): ArtifactEntry[] {
    return filterArtifacts(this.artifacts, this.query);
  }

  private primaryLink(row: ArtifactEntry): string {
    const detail = safeHttpUrl(this.detailLink);
    return detail ? detail : safeHttpUrl(row.shareUrl);
  }

  private secondaryLink(row: ArtifactEntry): string {
    const primary = this.primaryLink(row);
    const shared = safeHttpUrl(row.shareUrl);
    return primary && shared && shared !== primary ? shared : '';
  }

  private linkHost(url: string): string {
    const match = /^https?:\/\/([^\/?#]+)/i.exec(url);
    return match ? match[1] : '';
  }

  private fillUrlLabel(key: string, fallback: string, value: string): string {
    return t(key, fallback).replace('%s', value);
  }

  private selectedKind(): string {
    if (!this.selected) {
      return '文件';
    }
    return artifactKindLabel(artifactKind(this.selected.sourceContentType, this.selected.originalFileName));
  }

  private markdownContent(): string {
    const row = this.selected;
    if (!row) {
      return '';
    }
    if (artifactOpenMode(artifactKind(row.sourceContentType, row.originalFileName)) !== 'markdown') {
      return '';
    }
    return row.content;
  }

  private bottomPadding(): number {
    return withGestureBottom(this.wide ? 16 : 74 + Math.max(0, this.bottomInset),
      this.gestureBottom, this.keyboardVisible);
  }

  @Builder
  searchBar() {
    FloatingSearchBar({
      query: this.query,
      placeholder: '搜索产物名称或文件',
      searchA11y: '搜索产物',
      showFilter: false,
      showAdd: false,
      bottomInset: this.wide ? 0 : this.bottomInset,
      gestureBottom: this.gestureBottom,
      keyboardVisible: this.keyboardVisible,
      onQueryChange: (value: string) => {
        this.query = value;
      },
      onSubmit: () => {}
    })
  }

  @Builder
  artifactRow(row: ArtifactEntry) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          UiIcon({ glyph: artifactKind(row.sourceContentType, row.originalFileName) === 'markdown' ?
            $r('app.media.ui_file_text') : $r('app.media.ui_layers'), iconSize: 19,
            tint: $r('app.color.orca_muted') })
        }.width(20).height(24).flexShrink(0)
        Column({ space: 3 }) {
          Row({ space: 8 }) {
            Text(row.title)
              .fontSize(ROW_TITLE_MEDIUM.fontSize)
              .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_ink'))
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (row.updatedAt > 0) {
              Text(formatRelativeTime(row.updatedAt))
                .fontSize(META.fontSize)
                .fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor($r('app.color.orca_muted'))
                .flexShrink(0)
            }
          }.width('100%')
          Text(artifactSubtitle(row))
            .fontSize(ROW_SUBTITLE.fontSize)
            .lineHeight(lineHeightFp(ROW_SUBTITLE))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }.width('100%')
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .borderRadius(RADIUS.control)
    .backgroundColor(Color.Transparent)
    .focusBox(actionFocus())
    .hoverEffect(HoverEffect.Highlight)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
    .accessibilityText(row.title)
    .onClick(() => this.openDetail(row))
  }

  @Builder
  actions(link: string) {
    GroupedCard({ contentPadding: 0 }) {
      Column() {
        Row({ space: 8 }) {
          Text(t('page_ui_original_link', '原始链接'))
            .fontSize(ROW_SUBTITLE.fontSize)
            .fontColor($r('app.color.orca_secondary'))
            .maxLines(1)
          Text(this.linkHost(link))
            .fontSize(META.fontSize)
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }.width('100%').padding({ left: 14, right: 14, top: 10, bottom: 4 })
        Row({ space: 8 }) {
          Button(t('page_ui_copy_link', '复制链接'), { type: ButtonType.Normal })
            .height(44)
            .borderRadius(RADIUS.control)
            .fontSize(14)
            .fontColor($r('app.color.orca_accent'))
            .backgroundColor(Color.Transparent)
            .focusBox(actionFocus())
            .onClick(() => this.copyLink(link))
          Button(t('page_ui_open_original_link', '在浏览器打开原始链接'), { type: ButtonType.Normal })
            .height(44)
            .borderRadius(RADIUS.control)
            .fontSize(14)
            .fontColor($r('app.color.orca_accent'))
            .backgroundColor(Color.Transparent)
            .focusBox(actionFocus())
            .onClick(() => this.openExternal(link))
        }.width('100%').padding({ left: 6, right: 6, bottom: 4 })
      }.width('100%')
    }
  }

  @Builder
  detailView(row: ArtifactEntry) {
    Column() {
      Row() {
        PageTitle({ title: row.title, onBack: () => this.closeDetail() }).layoutWeight(1)
        if (this.primaryLink(row)) {
          IconButton({
            glyph: $r('app.media.ui_link'),
            label: t('page_ui_copy_link', '复制链接'),
            action: () => this.copyLink(this.primaryLink(row))
          })
          IconButton({
            glyph: $r('app.media.ui_external_link'),
            label: t('page_ui_open_in_browser', '在浏览器打开'),
            action: () => this.openExternal(this.primaryLink(row))
          })
        }
      }.width('100%').padding({ right: 4 })
      Scroll() {
        Column({ space: 12 }) {
          if (this.hint) {
            Notice({ title: this.hint })
          }
          if (this.problem) {
            Notice({
              title: this.problem,
              action: localized($r('app.string.action_retry')),
              onAction: () => this.load(false)
            })
          }
          GroupedCard({ contentPadding: 14 }) {
            Column({ space: 8 }) {
              Text(row.title)
                .fontSize(DETAIL_TITLE.fontSize)
                .lineHeight(lineHeightFp(DETAIL_TITLE))
                .fontWeight(DETAIL_TITLE.fontWeight)
                .fontColor($r('app.color.orca_ink'))
                .width('100%')
              Text([this.selectedKind(), row.originalFileName].filter((part: string) => !!part).join(' · '))
                .fontSize(ROW_SUBTITLE.fontSize)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
              if (this.linkHost(this.primaryLink(row))) {
                Text(this.linkHost(this.primaryLink(row)))
                  .fontSize(ROW_SUBTITLE.fontSize)
                  .fontColor($r('app.color.orca_secondary'))
                  .width('100%')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              if (row.updatedAt > 0) {
                Text(this.fillUrlLabel('page_ui_updated_at', '更新于 %s', formatRelativeTime(row.updatedAt)))
                  .fontSize(META.fontSize)
                  .fontColor($r('app.color.orca_muted'))
                  .width('100%')
              }
              if (row.expiresAt > 0) {
                Text(this.fillUrlLabel('page_ui_expires_at', '有效期至 %s', new Date(row.expiresAt).toLocaleDateString()))
                  .fontSize(META.fontSize)
                  .fontColor($r('app.color.orca_muted'))
                  .width('100%')
              }
            }.width('100%').alignItems(HorizontalAlign.Start)
          }
          if (this.markdownContent()) {
            GroupedCard({ contentPadding: 14 }) {
              Column() {
                MarkdownText({ source: this.markdownContent(), isDocumentPreview: true })
              }.width('100%')
            }
          } else if (artifactOpenMode(artifactKind(row.sourceContentType, row.originalFileName)) === 'link') {
            GroupedCard({ contentPadding: 14 }) {
              Column({ space: 8 }) {
                if (artifactKind(row.sourceContentType, row.originalFileName) === 'html') {
                  Text(t('page_ui_html_readonly', 'HTML 产物仅以只读链接展示，不在应用内执行脚本。'))
                    .fontSize(ROW_SUBTITLE.fontSize)
                    .fontColor($r('app.color.orca_muted'))
                    .width('100%')
                }
                if (this.detailLoading) {
                  Text(t('page_ui_reading_share_link', '正在读取分享链接…'))
                    .fontSize(ROW_SUBTITLE.fontSize)
                    .fontColor($r('app.color.orca_muted'))
                    .width('100%')
                } else if (this.primaryLink(row)) {
                  Text(this.primaryLink(row))
                    .fontSize(13)
                    .fontColor($r('app.color.orca_accent'))
                    .copyOption(CopyOptions.LocalDevice)
                    .maxLines(this.linkExpanded ? 12 : 2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Button(this.linkExpanded ? t('page_ui_collapse_url', '收起链接') :
                    t('page_ui_expand_url', '展开完整链接'), { type: ButtonType.Normal })
                    .height(44)
                    .padding({ left: 0, right: 8 })
                    .borderRadius(RADIUS.control)
                    .fontSize(14)
                    .fontColor($r('app.color.orca_accent'))
                    .backgroundColor(Color.Transparent)
                    .focusBox(actionFocus())
                    .onClick(() => this.linkExpanded = !this.linkExpanded)
                } else {
                  Text(t('page_ui_no_share_link', '暂无公开分享链接'))
                    .fontSize(13)
                    .fontColor($r('app.color.orca_muted'))
                    .width('100%')
                }
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
          } else if (!row.content) {
            Notice({ title: t('page_ui_no_markdown_preview',
              '该产物未包含可预览的 Markdown 正文，可通过分享链接查看。') })
          }
          if (this.secondaryLink(row)) {
            this.actions(this.secondaryLink(row))
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 640 })
        .padding({ left: 16, right: 16, bottom: this.bottomPadding() })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
  }

  @Builder
  listView() {
    Column() {
      Row() {
        PageTitle({ title: localized($r('app.string.nav_artifacts')), showBack: !this.root, onBack: this.onBack }).layoutWeight(1)
        IconButton({
          glyph: $r('app.media.ui_refresh_cw'),
          label: '刷新产物',
          available: this.online && !this.refreshing,
          action: () => {
            this.load(false);
          }
        })
      }.width('100%').padding({ right: 4 })
      if (this.wide) {
        this.searchBar()
      }
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          if (this.problem) {
            Notice({
              title: this.problem,
              action: localized($r('app.string.action_retry')),
              onAction: () => this.load(false)
            })
          } else if (!this.online) {
            Notice({ title: '电脑未连接，连接后可浏览产物' })
          } else if (this.notice) {
            Notice({ title: this.notice })
          } else if (this.hint) {
            Notice({ title: this.hint })
          }
          if (this.loading && !this.artifacts.length) {
            LoadingSkeleton({ label: '正在读取产物', rows: [0, 1, 2] })
          } else if (this.online && !this.problem && !this.notice) {
            Scroll() {
              Column({ space: 10 }) {
                if (this.filtered().length) {
                  GroupedCard() {
                    ForEach(this.filtered(), (row: ArtifactEntry, index: number) => {
                      if (index > 0) {
                        GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
                      }
                      this.artifactRow(row)
                    }, (row: ArtifactEntry) => row.slug)
                  }
                  if (this.nextCursor && !this.query.trim()) {
                    Button(localized($r('app.string.tasks_repo_load_more')), { type: ButtonType.Normal })
                      .height(40)
                      .borderRadius(RADIUS.control)
                      .fontColor($r('app.color.orca_accent'))
                      .backgroundColor(Color.Transparent)
                      .enabled(!this.loading)
                      .focusBox(actionFocus())
                      .onClick(() => this.load(true))
                  }
                } else if (!this.loading) {
                  Notice({ title: this.query.trim() ? '没有匹配的产物' : '暂无产物' })
                }
              }
              .width('100%')
              .constraintSize({ maxWidth: 640 })
              .padding({ left: 16, right: 16, top: 4, bottom: this.bottomPadding() })
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .layoutWeight(1)
            .align(Alignment.Top)
            .scrollBar(BarState.Off)
          }
        }.width('100%').layoutWeight(1)
        if (!this.wide) {
          this.searchBar()
        }
      }.width('100%').layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
  }

  build() {
    if (this.selected) {
      this.detailView(this.selected)
    } else {
      this.listView()
    }
  }
}
