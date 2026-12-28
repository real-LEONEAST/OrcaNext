import { BotFactsToolsRpc, BotMemoryDocument, classifyBotFactsError } from '../rpc/BotFactsToolsRpc';
import { BOTS_MOBILE } from '../rpc/BotRpc';
import { Notice, LoadingSkeleton, actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import {
  BotMemoryFact, BotMemorySnapshot, FactWriteProblem, analyzeBotMemory, botMemoryErrorText,
  canAddFact, canSaveFactEdit, countFactMatches, shortFactPreview, verifyFactWrite, writeBlockText
} from './models/BotMemoryFacts';
import { localized } from './models/Localized';
import { t } from './models/Localizer';
import { RADIUS } from './theme/Theme';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import {
  BODY, CHAT_META, META, NAV_SUBTITLE, NAV_TITLE, ROW_TITLE, TABULAR_NUMS_FEATURE, lineHeightFp
} from './theme/Typography';

@Component
export struct BotMemoryFactsPane {
  @Require @Prop rpc: BotFactsToolsRpc;
  @Prop @Watch('onTargetChanged') hostId: string = '';
  @Prop @Watch('onTargetChanged') botId: string = '';
  @Prop botName: string = '';
  @Prop @Watch('onTargetChanged') epoch: number = 0;
  @Prop @Watch('onlineChanged') online: boolean = false;
  @Prop locked: boolean = false;
  @Prop @Watch('revisionChanged') revision: number = 0;
  @Prop @Watch('onTargetChanged') folderWorkspaceId: string = '';
  @Prop capabilities: string[] = [];
  @Require active: () => boolean = () => false;
  onBack: () => void = () => {};
  beginWrite: () => boolean = () => false;
  endWrite: (changed: boolean) => void = () => {};

  @State private loading: boolean = false;
  @State private loaded: boolean = false;
  @State private problem: string = '';
  @State private hint: string = '';
  @State private content: string = '';
  @State private truncated: boolean = false;
  @State private missing: boolean = false;
  @State private facts: BotMemoryFact[] = [];
  @State private lineCount: number = 0;
  @State private progress: number = 0;
  @State private adding: string = '';
  @State private writing: boolean = false;
  @State private editOpen: boolean = false;
  @State private editDraft: string = '';
  @State private editOriginal: string = '';
  @State private editDate: string = '';
  @State private editSource: string = '';
  @State private editTargetRaw: string = '';
  @State private editTargetIndex: number = -1;
  @State private editTargetNormalized: string = '';
  @State private editSnapshot: string = '';
  @State private editSnapshotTruncated: boolean = false;
  @State private editSnapshotMissing: boolean = false;

  private visible = false;
  private seq = 0;
  private lastTarget = '';

  aboutToAppear(): void {
    this.visible = true;
    this.lastTarget = this.targetKey();
    if (this.online) {
      this.load(true);
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.writing = false;
    this.seq++;
    this.adding = '';
    this.editDraft = '';
    this.editOriginal = '';
    this.editTargetRaw = '';
    this.editOpen = false;
  }

  private targetKey(): string {
    return this.hostId + '|' + this.botId + '|' + this.epoch.toString() + '|' + this.folderWorkspaceId;
  }

  private onTargetChanged(): void {
    if (!this.visible) {
      return;
    }
    const key = this.targetKey();
    if (key !== this.lastTarget) {
      this.lastTarget = key;
      this.resetLocal();
    }
    if (this.online) {
      this.load(true);
    }
  }

  private onlineChanged(): void {
    if (!this.visible) {
      return;
    }
    if (!this.online) {
      this.seq++;
      this.loading = false;
      return;
    }
    this.load(true);
  }

  private revisionChanged(): void {
    if (!this.visible || !this.online || !this.active()) {
      return;
    }
    this.load(false);
  }

  private resetLocal(): void {
    this.seq++;
    this.loading = false;
    this.loaded = false;
    this.problem = '';
    this.hint = '';
    this.content = '';
    this.truncated = false;
    this.missing = false;
    this.facts = [];
    this.lineCount = 0;
    this.progress = 0;
    this.adding = '';
    this.writing = false;
    this.editOpen = false;
    this.editDraft = '';
    this.editOriginal = '';
    this.editDate = '';
    this.editSource = '';
    this.editTargetRaw = '';
    this.editTargetIndex = -1;
    this.editTargetNormalized = '';
    this.editSnapshot = '';
    this.editSnapshotTruncated = false;
    this.editSnapshotMissing = false;
  }

  private applyDocument(doc: BotMemoryDocument): void {
    this.content = doc.content;
    this.truncated = doc.truncated === true;
    this.missing = doc.missing === true;
    const analysis = analyzeBotMemory(doc.content, this.truncated);
    this.facts = analysis.facts;
    this.lineCount = analysis.lineCount;
    this.progress = analysis.progress;
    this.loaded = true;
  }

  private isCurrent(hostId: string, botId: string, epoch: number, folder: string): boolean {
    return this.visible && this.online && this.active() && this.hostId === hostId && this.botId === botId &&
      this.epoch === epoch && this.folderWorkspaceId === folder;
  }

  private async load(clear: boolean): Promise<void> {
    if (!this.visible || !this.online || !this.active()) {
      return;
    }
    const folder = this.folderWorkspaceId;
    const hostId = this.hostId;
    const botId = this.botId;
    const epoch = this.epoch;
    if (!folder.trim()) {
      this.facts = [];
      this.content = '';
      this.loaded = false;
      this.loading = false;
      this.problem = t('bot_memory_fact_no_folder', '该 Bot 未配置工作文件夹。');
      return;
    }
    const seq = ++this.seq;
    const current = (): boolean => this.visible && this.seq === seq && this.isCurrent(hostId, botId, epoch, folder);
    this.loading = true;
    if (clear) {
      this.problem = '';
    }
    try {
      const doc = await this.rpc.readFacts(folder);
      if (!current()) {
        return;
      }
      this.applyDocument(doc);
      if (clear) {
        this.problem = '';
        this.hint = '';
      }
    } catch (error) {
      if (current()) {
        this.problem = botMemoryErrorText(error as Error, true);
        if (clear) {
          this.facts = [];
          this.content = '';
          this.truncated = false;
          this.missing = false;
          this.lineCount = 0;
          this.progress = 0;
          this.loaded = false;
        }
      }
    } finally {
      if (current()) {
        this.loading = false;
      }
    }
  }

  private canWriteNow(): boolean {
    return this.visible && this.online && this.active() && this.capabilities.includes(BOTS_MOBILE) &&
      !this.locked && !this.truncated && !this.writing &&
      !this.loading && this.loaded;
  }

  private addEnabled(): boolean {
    return this.canWriteNow() && canAddFact(this.adding);
  }

  private editSaveEnabled(): boolean {
    return this.canWriteNow() && canSaveFactEdit(this.editOriginal, this.editDraft);
  }

  private actionsEnabled(): boolean {
    return this.canWriteNow();
  }

  private blockedHint(): void {
    if (!this.online) {
      this.hint = t('bot_memory_fact_offline', '等待连接电脑。');
    } else if (this.truncated) {
      this.hint = t('bot_memory_fact_truncated', '文件过大，仅显示部分内容；已禁止编辑与忘记。');
    } else if (this.locked) {
      this.hint = t('bot_memory_fact_busy', '正在处理上一项操作，请稍候。');
    } else if (this.writing) {
      this.hint = t('bot_memory_fact_busy', '正在处理上一项操作，请稍候。');
    } else if (!this.loaded || this.loading) {
      this.hint = t('bot_memory_fact_wait_loading', '请等待当前记忆读取完成。');
    }
  }

  private unknownOutcome(error: Error): boolean {
    const kind = classifyBotFactsError(error);
    return kind === 'disconnected' || kind === 'timeout';
  }

  private async saveAdd(): Promise<void> {
    if (!this.addEnabled()) {
      this.blockedHint();
      return;
    }
    const hostId = this.hostId;
    const botId = this.botId;
    const epoch = this.epoch;
    const folder = this.folderWorkspaceId;
    const text = this.adding.trim();
    if (!this.beginWrite()) {
      this.hint = t('bot_memory_fact_busy', '正在处理上一项操作，请稍候。');
      return;
    }
    this.writing = true;
    let changed = false;
    try {
      const freshDoc = await this.rpc.readFacts(folder);
      if (!this.isCurrent(hostId, botId, epoch, folder)) {
        return;
      }
      if (freshDoc.truncated === true) {
        this.applyDocument(freshDoc);
        this.problem = writeBlockText('truncated');
        return;
      }
      const reply = await this.rpc.addFact(botId, text);
      changed = true;
      if (this.isCurrent(hostId, botId, epoch, folder)) {
        this.adding = '';
        this.problem = '';
        this.hint = reply.alreadyInMemory ?
          t('bot_memory_fact_exists', '这条事实已存在，未重复添加。') :
          t('bot_memory_fact_added', '已添加。');
      }
    } catch (error) {
      const failure = error as Error;
      const unknown = this.unknownOutcome(failure);
      changed = changed || unknown;
      if (this.isCurrent(hostId, botId, epoch, folder)) {
        this.problem = botMemoryErrorText(failure);
      }
    } finally {
      if (this.isCurrent(hostId, botId, epoch, folder)) this.writing = false;
      this.endWrite(changed);
    }
  }

  private startEdit(fact: BotMemoryFact): void {
    if (!this.actionsEnabled()) {
      this.blockedHint();
      return;
    }
    const matches = countFactMatches(this.facts, fact);
    if (matches > 1) {
      this.problem = writeBlockText('ambiguous');
      return;
    }
    if (matches === 0) {
      this.problem = writeBlockText('missing');
      return;
    }
    this.editTargetRaw = fact.rawLine;
    this.editTargetIndex = fact.lineIndex;
    this.editTargetNormalized = fact.normalized;
    this.editOriginal = fact.text;
    this.editDate = fact.date;
    this.editSource = fact.source;
    this.editDraft = fact.text;
    this.editSnapshot = this.content;
    this.editSnapshotTruncated = this.truncated;
    this.editSnapshotMissing = this.missing;
    this.editOpen = true;
    this.problem = '';
    this.hint = '';
  }

  private cancelEdit(): void {
    if (this.writing) {
      return;
    }
    this.editOpen = false;
    this.editDraft = '';
    this.editOriginal = '';
    this.editTargetRaw = '';
    this.editTargetIndex = -1;
    this.editTargetNormalized = '';
    this.editSnapshot = '';
  }

  private editTarget(): BotMemoryFact {
    const target: BotMemoryFact = {
      rawLine: this.editTargetRaw,
      lineIndex: this.editTargetIndex,
      date: this.editDate,
      text: this.editOriginal,
      source: this.editSource,
      normalized: this.editTargetNormalized
    };
    return target;
  }

  private async saveEdit(): Promise<void> {
    if (!this.editSaveEnabled()) {
      this.blockedHint();
      return;
    }
    const hostId = this.hostId;
    const botId = this.botId;
    const epoch = this.epoch;
    const folder = this.folderWorkspaceId;
    const target = this.editTarget();
    const before: BotMemorySnapshot = {
      content: this.editSnapshot,
      truncated: this.editSnapshotTruncated,
      missing: this.editSnapshotMissing
    };
    const nextText = this.editDraft.trim();
    if (!this.beginWrite()) {
      this.hint = t('bot_memory_fact_busy', '正在处理上一项操作，请稍候。');
      return;
    }
    this.writing = true;
    let changed = false;
    let reload = false;
    try {
      const freshDoc = await this.rpc.readFacts(folder);
      if (!this.isCurrent(hostId, botId, epoch, folder)) {
        return;
      }
      const fresh: BotMemorySnapshot = {
        content: freshDoc.content,
        truncated: freshDoc.truncated === true,
        missing: freshDoc.missing === true
      };
      const check: FactWriteProblem = verifyFactWrite(before, target, fresh);
      if (check !== 'ok') {
        this.applyDocument(freshDoc);
        this.problem = writeBlockText(check);
        return;
      }
      await this.rpc.editFact(botId, this.editOriginal, nextText);
      changed = true;
      if (this.isCurrent(hostId, botId, epoch, folder)) {
        this.editOpen = false;
        this.editDraft = '';
        this.editOriginal = '';
        this.editTargetRaw = '';
        this.editTargetIndex = -1;
        this.editTargetNormalized = '';
        this.editSnapshot = '';
        this.problem = '';
        this.hint = t('bot_memory_fact_saved', '已保存。');
      }
    } catch (error) {
      const failure = error as Error;
      const unknown = this.unknownOutcome(failure);
      changed = changed || unknown;
      if (this.isCurrent(hostId, botId, epoch, folder)) {
        this.problem = botMemoryErrorText(failure);
        if (classifyBotFactsError(failure) === 'conflict') {
          reload = true;
        }
      }
    } finally {
      if (this.isCurrent(hostId, botId, epoch, folder)) this.writing = false;
      this.endWrite(changed);
      if (reload && this.isCurrent(hostId, botId, epoch, folder)) {
        await this.load(false);
      }
    }
  }

  private askForget(fact: BotMemoryFact): void {
    if (!this.actionsEnabled()) {
      this.blockedHint();
      return;
    }
    const matches = countFactMatches(this.facts, fact);
    if (matches > 1) {
      this.problem = writeBlockText('ambiguous');
      return;
    }
    if (matches === 0) {
      this.problem = writeBlockText('missing');
      return;
    }
    const before: BotMemorySnapshot = {
      content: this.content,
      truncated: this.truncated,
      missing: this.missing
    };
    const hostId = this.hostId;
    const botId = this.botId;
    const epoch = this.epoch;
    const folder = this.folderWorkspaceId;
    const message = t('bot_memory_fact_forget_bot', 'Bot：') + this.botName + '\n' +
      t('bot_memory_fact_forget_preview', '内容预览：') + shortFactPreview(fact.text, 24) + '\n' +
      t('bot_memory_fact_forget_matches', '等价匹配：') + matches.toString() + '\n' +
      t('bot_memory_fact_forget_note', '从当前记忆移除，历史与其他文件可能仍保留。');
    this.getUIContext().showAlertDialog({
      title: t('bot_memory_fact_forget_title', '忘记这条记忆？'),
      message,
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: {
        value: t('bot_memory_fact_forget_action', '忘记'),
        fontColor: $r('app.color.orca_danger'),
        action: () => { this.runForget(fact, before, hostId, botId, epoch, folder); }
      }
    });
  }

  private async runForget(target: BotMemoryFact, before: BotMemorySnapshot, hostId: string, botId: string,
    epoch: number, folder: string): Promise<void> {
    if (!this.isCurrent(hostId, botId, epoch, folder) || this.writing || !this.online || this.locked || this.truncated) {
      return;
    }
    if (!this.beginWrite()) {
      this.hint = t('bot_memory_fact_busy', '正在处理上一项操作，请稍候。');
      return;
    }
    this.writing = true;
    let changed = false;
    let reload = false;
    try {
      const freshDoc = await this.rpc.readFacts(folder);
      if (!this.isCurrent(hostId, botId, epoch, folder)) {
        return;
      }
      const fresh: BotMemorySnapshot = {
        content: freshDoc.content,
        truncated: freshDoc.truncated === true,
        missing: freshDoc.missing === true
      };
      const check: FactWriteProblem = verifyFactWrite(before, target, fresh);
      if (check !== 'ok') {
        this.applyDocument(freshDoc);
        this.problem = writeBlockText(check);
        return;
      }
      const reply = await this.rpc.forgetFact(botId, target.rawLine);
      reload = !reply.forgot;
      if (this.isCurrent(hostId, botId, epoch, folder)) {
        if (reply.forgot) {
          changed = true;
          this.problem = '';
          this.hint = t('bot_memory_fact_forgotten', '已从当前记忆移除。');
        } else {
          this.problem = '';
          this.hint = t('bot_memory_fact_forget_unchanged', '未更改，这条事实可能已被移除。');
        }
      } else if (reply.forgot) {
        changed = true;
      }
    } catch (error) {
      const failure = error as Error;
      const unknown = this.unknownOutcome(failure);
      changed = changed || unknown;
      if (this.isCurrent(hostId, botId, epoch, folder)) {
        this.problem = botMemoryErrorText(failure);
        if (classifyBotFactsError(failure) === 'conflict') {
          reload = true;
        }
      }
    } finally {
      if (this.isCurrent(hostId, botId, epoch, folder)) this.writing = false;
      this.endWrite(changed);
      if (reload && this.isCurrent(hostId, botId, epoch, folder)) {
        await this.load(false);
      }
    }
  }

  private actionHeight(): number {
    return 48;
  }

  private factMenu(fact: BotMemoryFact): MenuElement[] {
    return [
      { value: t('bot_memory_fact_edit', '编辑'), action: () => { this.startEdit(fact); } },
      { value: t('bot_memory_fact_forget', '忘记'), action: () => { this.askForget(fact); } }
    ];
  }

  @Builder
  header() {
    Row({ space: 8 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(16).fontColor([$r('app.color.orca_accent')])
          Text(localized($r('app.string.action_back'))).fontSize(15).fontColor($r('app.color.orca_accent'))
        }
      }
      .height(this.actionHeight()).padding({ left: 8, right: 10 }).borderRadius(RADIUS.tile).backgroundColor(Color.Transparent)
      .enabled(!this.locked && !this.writing).focusBox(actionFocus()).onClick(() => this.onBack())
      Column({ space: 1 }) {
        Text(t('bot_memory_fact_title', '当前事实')).fontSize(NAV_TITLE.fontSize)
          .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        Text(this.botName).fontSize(NAV_SUBTITLE.fontSize).fontColor($r('app.color.orca_secondary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1).constraintSize({ minWidth: 0 }).alignItems(HorizontalAlign.Start)
    }
    .width('100%').padding({ left: 8, right: 12, top: 4, bottom: 4 }).alignItems(VerticalAlign.Center)
  }

  @Builder
  progressCard() {
    GroupedCard() {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Text(t('bot_memory_fact_lines', '事实文件行数')).fontSize(META.fontSize)
            .fontColor($r('app.color.orca_secondary'))
          Blank()
          Text(this.lineCount.toString() + ' / 200').fontSize(META.fontSize)
            .fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_muted'))
        }
        .width('100%')
        Progress({ value: this.progress, total: 100, type: ProgressType.Linear }).width('100%').height(4)
      }
      .width('100%').padding(14).alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  addCard() {
    GroupedCard() {
      Column({ space: 8 }) {
        Text(t('bot_memory_fact_add_title', '快速新增')).fontSize(CHAT_META.fontSize)
          .fontColor($r('app.color.orca_secondary')).width('100%')
        Row({ space: 8 }) {
          TextInput({ text: this.adding, placeholder: t('bot_memory_fact_add_placeholder', '输入一条长期事实') })
            .height(this.actionHeight()).layoutWeight(1).enabled(this.canWriteNow())
            .onChange((value: string) => { this.adding = value; })
          Button(t('bot_memory_fact_save', '保存'), { type: ButtonType.Normal })
            .constraintSize({ minHeight: this.actionHeight() }).padding({ left: 16, right: 16 })
            .borderRadius(RADIUS.control).fontSize(15).fontWeight(FontWeight.Medium).enabled(this.addEnabled())
            .opacity(this.addEnabled() ? 1 : 0.4)
            .backgroundColor($r('app.color.orca_create_action')).fontColor($r('app.color.orca_on_create_action'))
            .focusBox(actionFocus(true)).hoverEffect(HoverEffect.Highlight)
            .onClick(() => { this.saveAdd(); })
        }
        .width('100%').alignItems(VerticalAlign.Center)
      }
      .width('100%').padding(14).alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  editCard() {
    GroupedCard() {
      Column({ space: 8 }) {
        Text(t('bot_memory_fact_edit_title', '编辑这条记忆')).fontSize(ROW_TITLE.fontSize)
          .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).width('100%')
        Text(t('bot_memory_fact_edit_old', '旧正文：') + this.editOriginal).fontSize(CHAT_META.fontSize)
          .fontColor($r('app.color.orca_secondary')).wordBreak(WordBreak.BREAK_WORD).width('100%')
        if (this.editDate || this.editSource) {
          Text(this.editMeta()).fontSize(META.fontSize).fontColor($r('app.color.orca_muted')).width('100%')
        }
        TextArea({ text: this.editDraft, placeholder: t('bot_memory_fact_edit_placeholder', '输入新的正文') })
          .barState(BarState.Off).height(120).width('100%').maxLength(20000).enabled(!this.writing)
          .onChange((value: string) => { this.editDraft = value; })
        if (this.editDraft.trim().length === 0) {
          Text(t('bot_memory_fact_blank_hint', '正文不能为空白。')).fontSize(META.fontSize)
            .fontColor($r('app.color.orca_warning')).width('100%')
        }
        Row({ space: 8 }) {
          Blank()
          Button(localized($r('app.string.action_cancel')), { type: ButtonType.Normal })
            .constraintSize({ minHeight: this.actionHeight() }).padding({ left: 12, right: 12 })
            .borderRadius(RADIUS.control).fontSize(15).enabled(!this.writing)
            .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight).onClick(() => { this.cancelEdit(); })
          Button(t('bot_memory_fact_edit_save', '保存修改'), { type: ButtonType.Normal })
            .constraintSize({ minHeight: this.actionHeight() }).padding({ left: 16, right: 16 })
            .borderRadius(RADIUS.control).fontSize(15).fontWeight(FontWeight.Medium).enabled(this.editSaveEnabled())
            .opacity(this.editSaveEnabled() ? 1 : 0.4)
            .backgroundColor($r('app.color.orca_create_action')).fontColor($r('app.color.orca_on_create_action'))
            .focusBox(actionFocus(true)).hoverEffect(HoverEffect.Highlight).onClick(() => { this.saveEdit(); })
        }
        .width('100%').alignItems(VerticalAlign.Center)
      }
      .width('100%').padding(14).alignItems(HorizontalAlign.Start)
    }
  }

  private editMeta(): string {
    const parts: string[] = [];
    if (this.editDate) {
      parts.push(this.editDate);
    }
    if (this.editSource) {
      parts.push(this.editSource);
    }
    return parts.join(' · ');
  }

  @Builder
  factRow(fact: BotMemoryFact) {
    Column({ space: 6 }) {
      Text(fact.text).fontSize(BODY.fontSize).lineHeight(lineHeightFp(BODY))
        .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_WORD).width('100%')
        .textAlign(TextAlign.Start)
      if (fact.date || fact.source) {
        Row({ space: 8 }) {
          if (fact.date) {
            Text(fact.date).fontSize(META.fontSize).fontFeature(TABULAR_NUMS_FEATURE)
              .fontColor($r('app.color.orca_muted'))
          }
          if (fact.source) {
            Text(fact.source).fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          }
        }
        .width('100%').alignItems(VerticalAlign.Center)
      }
      Row() {
        Blank()
        Button({ type: ButtonType.Normal }) {
          UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 18, tint: $r('app.color.orca_muted') })
        }
        .width(44).height(44).padding(0).borderRadius(RADIUS.tile)
        .backgroundColor(Color.Transparent)
        .enabled(this.actionsEnabled()).opacity(this.actionsEnabled() ? 1 : 0.4)
        .accessibilityText(localized($r('app.string.chat_more_actions')) + ' · ' + shortFactPreview(fact.text, 24))
        .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .bindMenu(this.factMenu(fact))
      }
      .width('100%').alignItems(VerticalAlign.Center)
    }
    .width('100%').padding({ left: 14, right: 8, top: 12, bottom: 6 })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      this.header()
      Scroll() {
        Column({ space: 10 }) {
          if (!this.online) {
            Text(t('bot_memory_fact_offline', '等待连接电脑。')).fontSize(CHAT_META.fontSize)
              .fontColor($r('app.color.orca_warning')).width('100%').padding({ left: 4, right: 4 })
          }
          if (!this.capabilities.includes(BOTS_MOBILE)) {
            Text(t('bot_mgmt_upgrade', '此功能需要更新电脑端 Orca。')).fontSize(CHAT_META.fontSize)
              .fontColor($r('app.color.orca_warning')).width('100%').padding({ left: 4, right: 4 })
          }
          if (this.truncated) {
            Text(t('bot_memory_fact_truncated', '文件过大，仅显示部分内容；已禁止编辑与忘记。'))
              .fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_warning'))
              .width('100%').padding({ left: 4, right: 4 })
          }
          if (this.locked && this.online && !this.truncated) {
            Text(t('bot_memory_fact_busy', '正在处理上一项操作，请稍候。')).fontSize(CHAT_META.fontSize)
              .fontColor($r('app.color.orca_muted')).width('100%').padding({ left: 4, right: 4 })
          }
          if (this.problem) {
            Notice({
              title: this.problem,
              action: this.online ? localized($r('app.string.action_retry')) : '',
              onAction: () => { this.load(true); }
            })
          }
          if (this.hint) {
            Text(this.hint).fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_secondary'))
              .wordBreak(WordBreak.BREAK_WORD).width('100%').padding({ left: 4, right: 4 })
              .accessibilityText(this.hint)
          }
          if (this.loading && !this.loaded) {
            LoadingSkeleton({ label: localized($r('app.string.loading')), rows: [0, 1, 2] })
          } else if (this.loaded) {
            this.progressCard()
            if (this.editOpen) {
              this.editCard()
            } else {
              this.addCard()
            }
            if (this.facts.length) {
              GroupedCard() {
                ForEach(this.facts, (fact: BotMemoryFact, index: number) => {
                  if (index > 0) {
                    GroupedDivider({ insetStart: 14 })
                  }
                  this.factRow(fact)
                }, (fact: BotMemoryFact) => fact.lineIndex.toString() + ':' + fact.rawLine)
              }
            } else if (!this.loading) {
              Notice({
                title: (this.missing || this.content.trim().length === 0) ?
                  t('bot_memory_fact_empty', '还没有记录任何事实。') :
                  t('bot_memory_fact_none', '文件中没有可显示的事实行。')
              })
            }
          }
        }
        .width('100%').padding({ left: 12, right: 12, top: 4, bottom: 24 })
        .alignItems(HorizontalAlign.Start)
      }
      .scrollBar(BarState.Off)
      .width('100%').layoutWeight(1).align(Alignment.Top)
    }
    .width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
  }
}
