import {
  AgentQuestion, canAnswerQuestions, initialQuestionAnswers, PromptOption, questionFields, QuestionAnswer
} from '../rpc/AgentControl';
import { ChatItem } from '../rpc/RuntimeRpc';
import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { localized } from './models/Localized';
import { t } from './models/Localizer';
import { DISABLED_OPACITY, PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import {
  BUTTON, BUTTON_COMPACT, MESSAGE_INPUT, META, ROW_SUBTITLE, ROW_TITLE_MEDIUM, SECTION_PROMINENT, lineHeightFp
} from './theme/Typography';

@Component
struct PromptText {
  initialText: string = '';
  @Prop placeholder: string = '';
  @Prop editable: boolean = false;
  onInput: (value: string) => void = () => {};

  build() {
    TextArea({ text: this.initialText, placeholder: this.placeholder })
      .barState(BarState.Off).constraintSize({ minHeight: 48, maxHeight: 136 }).width('100%').accessibilityText(localized($r('app.string.prompt_input_answer')))
      .fontSize(MESSAGE_INPUT.fontSize).lineHeight(lineHeightFp(MESSAGE_INPUT))
      .fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_answer_row'))
      .borderRadius(RADIUS.control)
      .enabled(this.editable).focusBox(actionFocus()).onChange((value, preview) => {
        if (!preview?.value) {
          this.onInput(value);
        }
      })
  }
}

@Component
export struct ChatPromptCard {
  @Require item?: ChatItem = undefined;
  @Prop canRespond: boolean = false;
  @Prop promptIndex: number = 0;
  @Prop total: number = 0;
  onDecision: (item: ChatItem, option: string) => void = () => {};
  onAnswer: (item: ChatItem, answers: QuestionAnswer[]) => void = () => {};
  @State private answers: QuestionAnswer[] = [];
  @State private expanded: boolean = false;

  aboutToAppear(): void {
    const body = this.item?.body;
    if (body && body.kind === 'question') {
      this.answers = initialQuestionAnswers(body);
    }
  }

  private answer(question: AgentQuestion): QuestionAnswer {
    return this.answers.find(item => item.questionId === question.id) ??
      { questionId: question.id, optionIds: [] };
  }

  private setAnswer(answer: QuestionAnswer): void {
    this.answers = [...this.answers.filter(item => item.questionId !== answer.questionId), answer];
  }

  private select(question: AgentQuestion, id: string): void {
    const prior = this.answer(question);
    const selected = prior.optionIds.includes(id);
    this.setAnswer({
      questionId: question.id,
      optionIds: selected ? prior.optionIds.filter(value => value !== id) :
        question.multiSelect ? [...prior.optionIds, id] : [id],
      other: question.multiSelect ? prior.other : undefined
    });
  }

  private type(question: AgentQuestion, text?: string): void {
    this.setAnswer({ questionId: question.id, optionIds: question.multiSelect ? this.answer(question).optionIds : [],
      other: text });
  }

  private orderedAnswers(): QuestionAnswer[] {
    return questionFields(this.item!.body).map(question => this.answer(question));
  }

  private isDestructive(option: PromptOption): boolean {
    const intent = (option.intent ?? '').toLowerCase();
    return intent.startsWith('reject') || intent === 'deny' || intent === 'cancel';
  }

  private isPrimaryOption(options: PromptOption[], index: number): boolean {
    const option = options[index];
    if (!option || this.isDestructive(option)) {
      return false;
    }
    const firstSafe = options.findIndex(item => !this.isDestructive(item));
    return index === firstSafe;
  }

  private canSideBySide(options: PromptOption[]): boolean {
    return options.length === 2 && options.every(option => !option.description && !option.preview);
  }

  private headerLabel(): string {
    return this.item?.body.kind === 'approval' ? localized($r('app.string.bg_approval_suffix')) :
      localized($r('app.string.bg_question_suffix'));
  }

  private countLabel(): string {
    const body = this.item?.body;
    if (!body) {
      return '';
    }
    if (body.kind === 'approval') {
      return t('chat_ui_prompt_options', '选项') + ' ' + (body.options?.length ?? 0).toString();
    }
    return t('chat_ui_prompt_questions', '问题') + ' ' + questionFields(body).length.toString();
  }

  private hasMore(): boolean {
    const body = this.item?.body;
    if (!body) {
      return false;
    }
    if (body.kind === 'approval') {
      return (body.options ?? []).length > 4;
    }
    if (body.kind === 'question') {
      return questionFields(body).length > 1 || (questionFields(body)[0]?.options.length ?? 0) > 4;
    }
    return false;
  }

  private visibleOptions(options: PromptOption[]): PromptOption[] {
    return options.length > 4 && !this.expanded ? options.slice(0, 4) : options;
  }

  private visibleQuestions(): AgentQuestion[] {
    const questions = questionFields(this.item!.body);
    if (questions.length <= 1) {
      return questions;
    }
    return this.expanded ? questions : questions.slice(0, 1);
  }

  private visibleQuestionOptions(question: AgentQuestion): PromptOption[] {
    if (question.options.length <= 4) {
      return question.options;
    }
    return questionFields(this.item!.body).length <= 1 && !this.expanded ?
      question.options.slice(0, 4) : question.options;
  }

  @Builder
  detail(value?: string) {
    if (value) {
      Text(value)
        .fontSize(ROW_SUBTITLE.fontSize)
        .lineHeight(lineHeightFp(ROW_SUBTITLE))
        .fontColor($r('app.color.orca_secondary'))
        .width('100%')
        .copyOption(CopyOptions.LocalDevice)
    }
  }

  @Builder
  foldToggle() {
    if (this.hasMore()) {
      Button(this.expanded ? localized($r('app.string.chat_collapse')) : localized($r('app.string.chat_expand')),
        { type: ButtonType.Normal })
        .constraintSize({ minHeight: 44 }).padding({ left: 10, right: 10 })
        .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .fontSize(BUTTON_COMPACT.fontSize).fontColor($r('app.color.orca_accent'))
        .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => this.expanded = !this.expanded)
    }
  }

  @Builder
  approvalOptionButton(option: PromptOption, primary: boolean, destructive: boolean, split: boolean) {
    Button({ type: ButtonType.Normal }) {
      if (split) {
        Text(option.label)
          .fontSize(BUTTON_COMPACT.fontSize)
          .lineHeight(lineHeightFp(BUTTON_COMPACT))
          .fontWeight(primary || destructive ? 600 : 500)
          .fontColor(primary ? $r('app.color.orca_on_create_action') :
            destructive ? $r('app.color.orca_answer_destructive') : $r('app.color.orca_ink'))
          .maxLines(2)
          .textAlign(TextAlign.Center)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      } else {
        Column({ space: 4 }) {
          Text(option.label)
            .fontSize(BUTTON_COMPACT.fontSize)
            .lineHeight(lineHeightFp(BUTTON_COMPACT))
            .fontWeight(primary || destructive ? 600 : 500)
            .fontColor(primary ? $r('app.color.orca_on_create_action') :
              destructive ? $r('app.color.orca_answer_destructive') : $r('app.color.orca_ink'))
            .maxLines(3)
            .width('100%')
            .textAlign(TextAlign.Start)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          this.detail(option.description)
          this.detail(option.preview)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
    }
    .constraintSize({ minHeight: 44 })
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .borderRadius(RADIUS.control)
    .backgroundColor(primary ? $r('app.color.orca_create_action') : $r('app.color.orca_answer_row'))
    .focusBox(actionFocus(primary))
    .hoverEffect(HoverEffect.Highlight)
    .enabled(this.canRespond)
    .opacity(this.canRespond ? 1 : DISABLED_OPACITY)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    .onClick(() => this.onDecision(this.item!, option.id))
  }

  @Builder
  approval() {
    Text(this.item!.body.title || this.item!.body.toolName || localized($r('app.string.prompt_permission')))
      .fontSize(SECTION_PROMINENT.fontSize)
      .lineHeight(lineHeightFp(SECTION_PROMINENT))
      .fontWeight(SECTION_PROMINENT.fontWeight)
      .fontColor($r('app.color.orca_ink'))
    this.detail(this.item!.body.description)
    if (typeof this.item!.body.detail === 'string') {
      this.detail(this.item!.body.detail as string)
    }
    this.detail(this.item!.body.blockedPath)
    this.detail(this.item!.body.decisionReason)
    if (this.item!.body.subject?.kind === 'plan') {
      this.detail(this.item!.body.subject?.text)
    }
    if (this.item!.body.subject && this.item!.body.subject?.kind !== 'plan') {
      this.detail(this.item!.body.subject?.url)
      Text($r('app.string.prompt_handle_on_desktop'))
        .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE)).fontColor($r('app.color.orca_muted'))
    } else if (this.canSideBySide(this.item!.body.options ?? [])) {
      Row({ space: 8 }) {
        ForEach(this.item!.body.options ?? [], (option: PromptOption, index: number) => {
          Column() {
            this.approvalOptionButton(
              option,
              this.isPrimaryOption(this.item!.body.options ?? [], index),
              this.isDestructive(option),
              true
            )
          }.layoutWeight(1)
        }, (option: PromptOption) => option.id)
      }.width('100%')
    } else {
      Column({ space: 8 }) {
        ForEach(this.visibleOptions(this.item!.body.options ?? []), (option: PromptOption, index: number) => {
          Column({ space: 4 }) {
            this.approvalOptionButton(
              option,
              this.isPrimaryOption(this.item!.body.options ?? [], index),
              this.isDestructive(option),
              false
            )
          }.width('100%').alignItems(HorizontalAlign.Start)
        }, (option: PromptOption) => option.id)
        this.foldToggle()
      }.width('100%')
    }
  }

  @Builder
  question(question: AgentQuestion, index: number, count: number) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        if (question.header) {
          Text(question.header)
            .fontSize(META.fontSize).lineHeight(lineHeightFp(META)).fontColor($r('app.color.orca_muted'))
            .layoutWeight(1)
        } else {
          Blank()
        }
        if (count > 1) {
          Text((index + 1).toString() + ' / ' + count.toString())
            .fontSize(META.fontSize).lineHeight(lineHeightFp(META)).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%').alignItems(VerticalAlign.Center)
      Text(question.question)
        .fontSize(ROW_TITLE_MEDIUM.fontSize)
        .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
        .fontWeight(ROW_TITLE_MEDIUM.fontWeight)
        .fontColor($r('app.color.orca_ink'))
        .width('100%')
      if (question.multiSelect || question.skippable) {
        Text(question.multiSelect ? (question.skippable ? localized($r('app.string.prompt_multi_skip')) :
          localized($r('app.string.prompt_multi'))) : localized($r('app.string.prompt_skippable')))
          .fontSize(META.fontSize).lineHeight(lineHeightFp(META)).fontColor($r('app.color.orca_muted'))
      }
      ForEach(this.visibleQuestionOptions(question), (option: PromptOption) => {
        Button({ type: ButtonType.Normal }) {
          Column({ space: 4 }) {
            Row({ space: 8 }) {
              Text(option.label)
                .fontSize(BUTTON_COMPACT.fontSize)
                .lineHeight(lineHeightFp(BUTTON_COMPACT))
                .fontWeight(this.answer(question).optionIds.includes(option.id) ? 600 : 500)
                .fontColor(this.answer(question).optionIds.includes(option.id) ?
                  $r('app.color.orca_on_create_action') : $r('app.color.orca_ink'))
                .layoutWeight(1)
              if (this.answer(question).optionIds.includes(option.id)) {
                UiIcon({ glyph: $r('app.media.ui_check'), iconSize: 16, tint: $r('app.color.orca_on_create_action') })
              }
            }.width('100%').alignItems(VerticalAlign.Center)
            this.detail(option.description)
            this.detail(option.preview)
          }.width('100%').alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .constraintSize({ minHeight: 44 })
        .padding({ left: 14, right: 14, top: 10, bottom: 10 })
        .borderRadius(RADIUS.control)
        .backgroundColor(this.answer(question).optionIds.includes(option.id) ?
          $r('app.color.orca_create_action') : $r('app.color.orca_answer_row'))
        .accessibilityText(option.label + (this.answer(question).optionIds.includes(option.id) ? ' · ' + localized($r('app.string.prompt_selected')) : ''))
        .enabled(this.canRespond)
        .opacity(this.canRespond ? 1 : DISABLED_OPACITY)
        .focusBox(actionFocus())
        .hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
        .onClick(() => this.select(question, option.id))
      }, (option: PromptOption) => option.id)
      if (question.freeTextQuestionId) {
        if (this.answer(question).other !== undefined || !question.options.length) {
          PromptText({ initialText: this.answer(question).other ?? '', editable: this.canRespond,
            placeholder: question.freeTextInput?.placeholder || localized($r('app.string.prompt_input_answer')),
            onInput: value => this.type(question, value) })
          if (question.options.length) {
            Button(localized($r('app.string.prompt_cancel_custom')), { type: ButtonType.Normal })
              .height(44).padding({ left: 12, right: 12 }).borderRadius(RADIUS.control)
              .fontSize(BUTTON_COMPACT.fontSize)
              .fontColor($r('app.color.orca_secondary')).backgroundColor(Color.Transparent)
              .focusBox(actionFocus()).enabled(this.canRespond).onClick(() => this.type(question))
          }
        } else {
          Button(localized($r('app.string.prompt_custom')), { type: ButtonType.Normal })
            .constraintSize({ minHeight: 44 }).width('100%').borderRadius(RADIUS.control)
            .fontSize(BUTTON_COMPACT.fontSize)
            .fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_answer_row'))
            .enabled(this.canRespond).focusBox(actionFocus())
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
            .onClick(() => this.type(question, question.freeTextInput?.initialValue ?? ''))
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text(this.headerLabel()).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
          .fontColor($r('app.color.orca_secondary')).layoutWeight(1)
        if (this.total > 1) {
          Text((this.promptIndex > 0 ? this.promptIndex : 1).toString() + ' / ' + this.total.toString())
            .fontSize(META.fontSize).lineHeight(lineHeightFp(META)).fontColor($r('app.color.orca_muted'))
        }
        Text(this.countLabel()).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
          .fontColor($r('app.color.orca_muted'))
      }.width('100%').alignItems(VerticalAlign.Center)
      if (this.item?.body.kind === 'approval') {
        this.approval()
      } else if (this.item?.body.kind === 'question') {
        ForEach(this.visibleQuestions(), (question: AgentQuestion, index: number) => {
          this.question(question, index, questionFields(this.item!.body).length)
        }, (question: AgentQuestion) => question.id)
        if (questionFields(this.item!.body).length > 1) {
          this.foldToggle()
        }
        Button(localized($r('app.string.bot_submit_answer')), { type: ButtonType.Normal })
          .width('100%').constraintSize({ minHeight: 46 }).borderRadius(RADIUS.control)
          .fontSize(BUTTON.fontSize).fontWeight(BUTTON.fontWeight)
          .backgroundColor($r('app.color.orca_create_action'))
          .fontColor($r('app.color.orca_on_create_action'))
          .focusBox(actionFocus(true))
          .enabled(this.canRespond && canAnswerQuestions(questionFields(this.item!.body), this.orderedAnswers()))
          .opacity(this.canRespond && canAnswerQuestions(questionFields(this.item!.body), this.orderedAnswers()) ? 1 : DISABLED_OPACITY)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
          .onClick(() => this.onAnswer(this.item!, this.orderedAnswers()))
      }
    }
    .width('100%')
    .padding(16)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.orca_answer_surface'))
    .border({ width: 1, color: $r('app.color.orca_answer_border') })
    .borderRadius(RADIUS.surface)
  }
}
