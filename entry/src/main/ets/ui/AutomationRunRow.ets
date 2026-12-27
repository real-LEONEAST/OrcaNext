import { CopyTextButton } from './ChatMarkdown';
import { actionFocus } from './Chrome';
import { CompactStatusRow } from './primitives/CompactStatusRow';
import { automationDisclosureKey, automationTime } from './models/AutomationMessage';
import { TranscriptMessage } from './models/ChatTranscript';
import { DisclosureState } from './models/DetailState';
import { DataRow } from './models/KeyedDataSource';
import { localized } from './models/Localized';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS, SPACING } from './theme/Theme';
import { CHAT_META, CHAT_ROW, TABULAR_NUMS_FEATURE, lineHeightFp } from './theme/Typography';

@Component
export struct AutomationRunRow {
  @ObjectLink row: DataRow<TranscriptMessage>;
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop conversation: string = '';
  @BuilderParam foldedActivity: () => void;
  @State private expanded: boolean = false;
  @State private full: boolean = false;
  @State private wide: boolean = false;

  private disclosureKey(): string {
    return automationDisclosureKey(this.conversation, this.row.value.automation!.runId);
  }

  aboutToAppear(): void {
    this.expanded = this.disclosures.isExpanded(this.disclosureKey());
  }

  private toggle(): void {
    this.expanded = !this.expanded;
    this.full = false;
    this.disclosures.setExpanded(this.disclosureKey(), this.expanded);
  }

  private content(): string {
    const run = this.row.value.automation!;
    return this.full || !run.instructions ? run.text : run.instructions;
  }

  private timeLabel(): string {
    return automationTime(this.row.value.automation!.observedAt,
      localized($r('app.string.chat_auto_today')), localized($r('app.string.chat_auto_yesterday')));
  }

  private expandable(): boolean {
    return !!this.row.value.automation!.text || !!this.row.value.activities?.length || !!this.timeLabel();
  }

  private label(): string {
    return [this.row.value.automation!.name, localized($r('app.string.chat_auto_ran_scheduled')), this.timeLabel(),
      this.expandable() ? localized(this.expanded ? $r('app.string.chat_auto_collapse') :
        $r('app.string.chat_auto_expand')) : ''].filter(part => part).join(' · ');
  }

  @Builder
  header() {
    CompactStatusRow({
      iconGlyph: $r('app.media.ui_calendar_clock'), title: this.row.value.automation!.name.replace(/\s+/g, ' '),
      suffix: '· ' + localized(this.wide ? $r('app.string.chat_auto_ran_scheduled') :
        $r('app.string.chat_compact_scheduled_short')),
      interactive: this.expandable(), showChevron: this.expandable(), expanded: this.expanded, a11yLabel: this.label()
    })
  }

  @Builder
  details() {
    Column({ space: SPACING.xs }) {
      Text(this.row.value.automation!.name).fontWeight(FontWeight.Medium).fontSize(CHAT_META.fontSize)
        .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_ALL)
      if (this.timeLabel()) {
        Text(this.timeLabel()).fontSize(CHAT_META.fontSize).fontFeature(TABULAR_NUMS_FEATURE)
          .fontColor($r('app.color.orca_secondary'))
      }
      if (this.content()) {
        Scroll() {
          Text(this.content()).fontSize(CHAT_ROW.fontSize).lineHeight(lineHeightFp(CHAT_ROW))
            .width('100%').fontColor($r('app.color.orca_chat_ink')).wordBreak(WordBreak.BREAK_ALL)
            .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
        }.width('100%').constraintSize({ maxHeight: 248 }).align(Alignment.TopStart).scrollBar(BarState.Off)
          .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        Row() {
          CopyTextButton({ text: this.content(), label: this.full || !this.row.value.automation!.instructions ?
            localized($r('app.string.chat_copy_full')) : localized($r('app.string.chat_auto_copy')) })
          if (!this.full && this.row.value.automation!.instructions &&
            this.row.value.automation!.text !== this.row.value.automation!.instructions) {
            Button({ type: ButtonType.Normal }) {
              Text($r('app.string.chat_auto_view_full')).fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_accent'))
            }.backgroundColor(Color.Transparent).borderRadius(RADIUS.tile).padding(SPACING.xs)
              .focusBox(actionFocus()).onClick(() => { this.full = true; })
          }
        }
      }
      this.foldedActivity()
    }.width('100%').alignItems(HorizontalAlign.Start).padding(SPACING.md)
      .backgroundColor($r('app.color.orca_code_block_surface')).borderRadius(RADIUS.control)
  }

  build() {
    Column() {
      if (this.expandable()) {
        Button({ type: ButtonType.Normal }) {
          this.header()
        }.width('100%').padding({ left: SPACING.sm, right: SPACING.sm }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .hoverEffect(HoverEffect.Highlight).focusable(true).focusBox(actionFocus())
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .accessibilityText(this.label())
          .onClick(() => this.toggle())
        if (this.expanded) {
          this.details()
        }
      } else {
        Row() {
          this.header()
        }.width('100%').padding({ left: SPACING.sm, right: SPACING.sm })
      }
    }.width('100%').onSizeChange((_, size) => {
      const ui = this.getUIContext();
      this.wide = ui.px2fp(ui.vp2px(Number(size.width))) >= 360;
    })
  }
}
