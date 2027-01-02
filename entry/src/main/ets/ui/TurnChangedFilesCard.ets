import { DiffText } from './ChatMarkdown';
import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import type { TurnFileChange } from './models/ChatTranscript';
import { localized, localizedArgs } from './models/Localized';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS, SPACING } from './theme/Theme';
import {
  CHAT_META, CHAT_ROW, META, TABULAR_NUMS_FEATURE, lineHeightFp
} from './theme/Typography';

const MAX_COLLAPSED_FILES = 5;

function totalLines(files: TurnFileChange[], added: boolean): number {
  let sum = 0;
  for (let i = 0; i < files.length; i++) {
    sum += added ? files[i].additions : files[i].deletions;
  }
  return sum;
}

@Component
export struct TurnChangedFilesCard {
  @Require @Prop files: TurnFileChange[] = [];
  @Prop canOpenDiff: boolean = false;
  onDiff: (path: string) => void = () => {};
  @State private expanded: boolean = true;
  @State private showAll: boolean = false;
  @State private wideLayout: boolean = false;
  @State private sheetOpen: boolean = false;
  @State private selectedFile?: TurnFileChange = undefined;
  private pendingDiffPath: string = '';

  private headerLabel(): string {
    return this.files.length === 1
      ? localized($r('app.string.chat_turn_file_changed_one'))
      : localizedArgs($r('app.string.chat_turn_files_changed'), this.files.length);
  }

  private totalAdditions(): number {
    return totalLines(this.files, true);
  }

  private totalDeletions(): number {
    return totalLines(this.files, false);
  }

  private visibleFiles(): TurnFileChange[] {
    if (this.showAll || this.files.length <= MAX_COLLAPSED_FILES) {
      return this.files;
    }
    return this.files.slice(0, MAX_COLLAPSED_FILES);
  }

  private hiddenCount(): number {
    return Math.max(0, this.files.length - MAX_COLLAPSED_FILES);
  }

  private toggleMoreLabel(): string {
    if (this.showAll) {
      return localized($r('app.string.chat_collapse'));
    }
    const hidden = this.hiddenCount();
    return hidden === 1
      ? localized($r('app.string.chat_turn_show_more_file_one'))
      : localizedArgs($r('app.string.chat_turn_show_more_files'), hidden);
  }

  private sheetTitle(): string {
    return this.selectedFile?.fileName.trim() || localized($r('app.string.chat_files_changed'));
  }

  private openFileDiff(file: TurnFileChange): void {
    this.selectedFile = file;
    this.pendingDiffPath = '';
    this.sheetOpen = true;
  }

  private openWorkspaceDiff(): void {
    const target = this.selectedFile?.path ?? '';
    if (!this.sheetOpen || !this.canOpenDiff || !target) {
      return;
    }
    this.pendingDiffPath = target;
    this.sheetOpen = false;
  }

  private onSheetClosed(): void {
    const target = this.pendingDiffPath;
    this.pendingDiffPath = '';
    if (target && this.canOpenDiff) {
      this.onDiff(target);
    }
  }

  @Builder
  diffSheet() {
    Column({ space: 0 }) {
      if (this.selectedFile) {
        Row({ space: SPACING.sm }) {
          Text(this.selectedFile.path)
            .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            .wordBreak(WordBreak.BREAK_ALL)
            .layoutWeight(1).constraintSize({ minWidth: 0 })
          Row({ space: 6 }) {
            Text('+' + this.selectedFile.additions.toString())
              .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
              .fontFeature(TABULAR_NUMS_FEATURE)
              .fontColor($r('app.color.orca_status_done'))
            Text('-' + this.selectedFile.deletions.toString())
              .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
              .fontFeature(TABULAR_NUMS_FEATURE)
              .fontColor($r('app.color.orca_status_failed'))
          }.flexShrink(0)
        }.width('100%')
          .padding({ left: SPACING.lg, right: SPACING.lg, top: SPACING.xs, bottom: SPACING.sm })
          .alignItems(VerticalAlign.Center)

        if (this.selectedFile.truncated) {
          Text(localized($r('app.string.chat_turn_diff_truncated')))
            .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
            .fontColor($r('app.color.orca_muted'))
            .width('100%')
            .padding({ left: SPACING.lg, right: SPACING.lg, bottom: SPACING.xs })
        }

        Scroll() {
          Column() {
            if (this.selectedFile.patch.trim()) {
              DiffText({ text: this.selectedFile.patch })
            } else {
              Text(localized($r('app.string.chat_no_details')))
                .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
                .fontColor($r('app.color.orca_muted'))
                .padding(SPACING.md)
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
            .backgroundColor($r('app.color.orca_code_block_surface'))
            .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
            .borderRadius(RADIUS.control)
            .clip(true)
        }.layoutWeight(1).width('100%').align(Alignment.Top)
          .scrollBar(BarState.Off)
          .padding({ left: SPACING.lg, right: SPACING.lg, bottom: SPACING.md })

        if (this.canOpenDiff && this.selectedFile.path) {
          Row() {
            Button(localized($r('app.string.chat_view_changes')), { type: ButtonType.Normal })
              .width('100%').height(44)
              .borderRadius(RADIUS.control)
              .backgroundColor($r('app.color.orca_soft_accent'))
              .fontSize(CHAT_ROW.fontSize)
              .fontColor($r('app.color.orca_accent'))
              .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .onClick(() => this.openWorkspaceDiff())
          }.width('100%')
            .padding({ left: SPACING.lg, right: SPACING.lg, bottom: SPACING.lg })
        }
      }
    }.width('100%').height('100%')
  }

  @Builder
  fileRow(file: TurnFileChange) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: SPACING.sm }) {
        UiIcon({ glyph: $r('app.media.ui_file_text'), iconSize: 16, tint: $r('app.color.orca_muted') })
        if (this.wideLayout) {
          Row({ space: 6 }) {
            Text(file.fileName)
              .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_ink'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .flexShrink(0).constraintSize({ maxWidth: '62%' })
            if (file.dirPath) {
              Text(file.dirPath)
                .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
                .fontColor($r('app.color.orca_muted'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .ellipsisMode(EllipsisMode.START)
                .layoutWeight(1).constraintSize({ minWidth: 0 })
            }
          }.layoutWeight(1).constraintSize({ minWidth: 0 }).alignItems(VerticalAlign.Center)
        } else {
          Column({ space: 1 }) {
            Text(file.fileName)
              .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_ink'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            if (file.dirPath) {
              Text(file.dirPath)
                .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                .fontColor($r('app.color.orca_muted'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .ellipsisMode(EllipsisMode.START)
                .width('100%')
            }
          }.layoutWeight(1).constraintSize({ minWidth: 0 }).alignItems(HorizontalAlign.Start)
        }
        Row({ space: 6 }) {
          Text('+' + file.additions.toString())
            .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
            .fontFeature(TABULAR_NUMS_FEATURE)
            .fontColor($r('app.color.orca_status_done'))
          Text('-' + file.deletions.toString())
            .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
            .fontFeature(TABULAR_NUMS_FEATURE)
            .fontColor($r('app.color.orca_status_failed'))
          UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 14, tint: $r('app.color.orca_muted') })
        }.flexShrink(0).alignItems(VerticalAlign.Center)
      }.width('100%').alignItems(VerticalAlign.Center)
    }.width('100%').constraintSize({ minHeight: this.wideLayout ? 40 : 48 })
      .padding({ left: SPACING.md, right: SPACING.sm, top: 6, bottom: 6 })
      .backgroundColor(Color.Transparent)
      .borderRadius(RADIUS.tile)
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .accessibilityText(file.path + '，+' + file.additions.toString() + ' -' + file.deletions.toString())
      .onClick(() => this.openFileDiff(file))
  }

  build() {
    Column({ space: 0 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          Text(this.headerLabel())
            .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_secondary'))
          Text('+' + this.totalAdditions().toString())
            .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
            .fontFeature(TABULAR_NUMS_FEATURE)
            .fontColor($r('app.color.orca_status_done'))
          Text('-' + this.totalDeletions().toString())
            .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
            .fontFeature(TABULAR_NUMS_FEATURE)
            .fontColor($r('app.color.orca_status_failed'))
          Blank()
          UiIcon({
            glyph: this.expanded ? $r('app.media.ui_chevron_down') : $r('app.media.ui_chevron_right'),
            iconSize: 14, tint: $r('app.color.orca_muted')
          })
        }.width('100%').alignItems(VerticalAlign.Center)
      }.width('100%').constraintSize({ minHeight: 38 })
        .padding({ left: SPACING.md, right: SPACING.md, top: 8, bottom: this.expanded ? 4 : 8 })
        .backgroundColor(Color.Transparent)
        .borderRadius(RADIUS.control)
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(this.headerLabel() + '，+' + this.totalAdditions().toString() +
          ' -' + this.totalDeletions().toString() +
          (this.expanded ? ' · ' + localized($r('app.string.chat_collapse')) :
            ' · ' + localized($r('app.string.chat_expand'))))
        .onClick(() => { this.expanded = !this.expanded; })

      if (this.expanded) {
        Column({ space: 0 }) {
          ForEach(this.visibleFiles(), (file: TurnFileChange) => {
            this.fileRow(file)
          }, (file: TurnFileChange) => JSON.stringify([file.path, file.additions, file.deletions]))
          if (this.hiddenCount() > 0) {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 4 }) {
                Text(this.toggleMoreLabel())
                  .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                  .fontColor($r('app.color.orca_accent'))
                Column() {
                  UiIcon({ glyph: $r('app.media.ui_chevron_down'), iconSize: 13, tint: $r('app.color.orca_accent') })
                }.rotate({ angle: this.showAll ? 180 : 0 })
              }.width('100%').justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
            }.width('100%').constraintSize({ minHeight: 36 })
              .padding({ left: SPACING.md, right: SPACING.md, top: 6, bottom: 6 })
              .backgroundColor(Color.Transparent)
              .borderRadius(RADIUS.tile)
              .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .accessibilityText(this.toggleMoreLabel())
              .onClick(() => { this.showAll = !this.showAll; })
          }
        }.width('100%').padding({ bottom: SPACING.xs })
      }
    }
    .width('100%').constraintSize({ maxWidth: 780 })
    .margin({ top: 10 })
    .backgroundColor($r('app.color.orca_panel'))
    .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
    .borderRadius(RADIUS.control)
    .clip(true)
    .onSizeChange((_before, after) => {
      const next = Number(after.width) >= 480;
      if (next !== this.wideLayout) {
        this.wideLayout = next;
      }
    })
    .bindSheet($$this.sheetOpen, this.diffSheet(), {
      title: { title: this.sheetTitle() },
      preferType: SheetType.BOTTOM,
      height: SheetSize.MEDIUM,
      showClose: true,
      onDisappear: () => this.onSheetClosed()
    })
  }
}
