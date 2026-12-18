import {
  AgentQuestion, canAnswerQuestions, initialQuestionAnswers, PromptOption, questionFields, QuestionAnswer
} from '../rpc/AgentControl';
import { ChatItem } from '../rpc/RuntimeRpc';
import { actionFocus } from './Chrome';
import { localized } from './models/Localized';

@Component
struct PromptText {
  initialText: string = '';
  @Prop placeholder: string = '';
  @Prop editable: boolean = false;
  onInput: (value: string) => void = () => {};

  build() {
    TextArea({ text: this.initialText, placeholder: this.placeholder })
      .constraintSize({ minHeight: 48, maxHeight: 136 }).width('100%').accessibilityText(localized($r('app.string.prompt_input_answer')))
      .fontSize(15).fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_raised'))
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
  onDecision: (item: ChatItem, option: string) => void = () => {};
  onAnswer: (item: ChatItem, answers: QuestionAnswer[]) => void = () => {};
  @State private answers: QuestionAnswer[] = [];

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

  @Builder
  detail(value?: string) {
    if (value) {
      Text(value).fontSize(14).fontColor($r('app.color.orca_ink')).width('100%').copyOption(CopyOptions.LocalDevice)
    }
  }

  @Builder
  approval() {
    Text(this.item!.body.title || this.item!.body.toolName || localized($r('app.string.prompt_permission'))).fontSize(17)
      .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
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
      Text($r('app.string.prompt_handle_on_desktop')).fontSize(14).fontColor($r('app.color.orca_muted'))
    } else {
      ForEach(this.item!.body.options ?? [], (option: PromptOption) => {
        Column({ space: 5 }) {
          Button(option.label, { type: ButtonType.Normal }).constraintSize({ minHeight: 44 }).width('100%')
            .fontColor(option.intent?.startsWith('reject') ?
              $r('app.color.orca_danger') : $r('app.color.orca_accent'))
            .backgroundColor($r('app.color.orca_soft_accent')).focusBox(actionFocus())
            .enabled(this.canRespond).onClick(() => this.onDecision(this.item!, option.id))
          this.detail(option.description)
          this.detail(option.preview)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }, (option: PromptOption) => option.id)
    }
  }

  @Builder
  question(question: AgentQuestion) {
    Column({ space: 8 }) {
      if (question.header) {
        Text(question.header).fontSize(13).fontColor($r('app.color.orca_muted'))
      }
      Text(question.question).fontSize(16).fontColor($r('app.color.orca_ink')).width('100%')
      if (question.multiSelect || question.skippable) {
        Text(question.multiSelect ? (question.skippable ? localized($r('app.string.prompt_multi_skip')) :
          localized($r('app.string.prompt_multi'))) : localized($r('app.string.prompt_skippable')))
          .fontSize(12).fontColor($r('app.color.orca_muted'))
      }
      ForEach(question.options, (option: PromptOption) => {
        Column({ space: 3 }) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 8 }) {
              Text(option.label).fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1)
              if (this.answer(question).optionIds.includes(option.id)) {
                SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18)
                  .fontColor([$r('app.color.orca_accent')]).accessibilityLevel('no')
              }
            }.width('100%')
          }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .backgroundColor(this.answer(question).optionIds.includes(option.id) ?
              $r('app.color.orca_list_selected') : $r('app.color.orca_raised'))
            .accessibilityText(option.label + (this.answer(question).optionIds.includes(option.id) ? ' · ' + localized($r('app.string.prompt_selected')) : ''))
            .enabled(this.canRespond).focusBox(actionFocus()).onClick(() => this.select(question, option.id))
          this.detail(option.description)
          this.detail(option.preview)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }, (option: PromptOption) => option.id)
      if (question.freeTextQuestionId) {
        if (this.answer(question).other !== undefined || !question.options.length) {
          PromptText({ initialText: this.answer(question).other ?? '', editable: this.canRespond,
            placeholder: question.freeTextInput?.placeholder || localized($r('app.string.prompt_input_answer')),
            onInput: value => this.type(question, value) })
          if (question.options.length) {
            Button(localized($r('app.string.prompt_cancel_custom')), { type: ButtonType.Normal }).height(44)
              .fontColor($r('app.color.orca_muted')).backgroundColor(Color.Transparent)
              .enabled(this.canRespond).onClick(() => this.type(question))
          }
        } else {
          Button(localized($r('app.string.prompt_custom')), { type: ButtonType.Normal }).height(44)
            .fontColor($r('app.color.orca_accent')).backgroundColor($r('app.color.orca_soft_accent'))
            .enabled(this.canRespond).focusBox(actionFocus())
            .onClick(() => this.type(question, question.freeTextInput?.initialValue ?? ''))
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 12 }) {
      if (this.item?.body.kind === 'approval') {
        this.approval()
      } else if (this.item?.body.kind === 'question') {
        ForEach(questionFields(this.item!.body), (question: AgentQuestion) => {
          this.question(question)
        }, (question: AgentQuestion) => question.id)
        Button(localized($r('app.string.bot_submit_answer'))).width('100%').height(48).backgroundColor($r('app.color.orca_primary'))
          .fontColor($r('app.color.orca_on_primary')).focusBox(actionFocus(true))
          .enabled(this.canRespond && canAnswerQuestions(questionFields(this.item!.body), this.orderedAnswers()))
          .onClick(() => this.onAnswer(this.item!, this.orderedAnswers()))
      }
    }.width('100%').padding(14).borderRadius(16).alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.orca_panel'))
  }
}
