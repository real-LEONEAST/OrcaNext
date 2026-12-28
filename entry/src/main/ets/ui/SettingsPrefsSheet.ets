import { i18n } from '@kit.LocalizationKit';
import { localized } from './models/Localized';
import {
  DEFAULT_SETTINGS_PREFS,
  SettingsKeys,
  SettingsPrefs,
  SettingsPrefsGroup,
  TERMINAL_FONT_SIZES
} from './models/SettingsPrefs';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { SegmentedControl, SegmentOption } from './primitives/SegmentedControl';
import { REDUCED_EFFECTS_STORAGE_KEY, SEGMENT_MS, motionAnimateParam } from './theme/Motion';
import { SCREEN_INSET } from './theme/Theme';
import { ThemeStore } from './theme/ThemeStore';
import { MONO_FONT_FAMILY, ROW_SUBTITLE, ROW_TITLE, lineHeightFp } from './theme/Typography';

export function settingsPrefsTitle(group: SettingsPrefsGroup): string {
  switch (group) {
    case 'terminal': return localized($r('app.string.session_tab_terminal'));
    case 'chat': return localized($r('app.string.bot_tab_chat'));
    default: return i18n.System.getAppPreferredLanguage().startsWith('en') ? 'Browser' : '浏览器';
  }
}

@Component
export struct SettingsPrefsSheet {
  @Require @Prop group: SettingsPrefsGroup = 'terminal';
  @Require store?: ThemeStore = undefined;
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  @StorageProp(SettingsKeys.terminalFontSize) private fontSize: number = DEFAULT_SETTINGS_PREFS.terminalFontSize;
  @StorageProp(SettingsKeys.terminalInputMode) private inputMode: string = DEFAULT_SETTINGS_PREFS.terminalInputMode;
  @StorageProp(SettingsKeys.terminalSendEnter) private sendEnter: boolean = DEFAULT_SETTINGS_PREFS.terminalSendEnter;
  @StorageProp(SettingsKeys.terminalKeepScreenOn) private keepScreenOn: boolean = DEFAULT_SETTINGS_PREFS.terminalKeepScreenOn;
  @StorageProp(SettingsKeys.chatWrapCode) private wrapCode: boolean = DEFAULT_SETTINGS_PREFS.chatWrapCode;
  @StorageProp(SettingsKeys.chatSuggestions) private suggestions: boolean = DEFAULT_SETTINGS_PREFS.chatSuggestions;
  @StorageProp(SettingsKeys.chatEnterAction) private enterAction: string = DEFAULT_SETTINGS_PREFS.chatEnterAction;
  @StorageProp(SettingsKeys.chatAutoFollow) private autoFollow: boolean = DEFAULT_SETTINGS_PREFS.chatAutoFollow;
  @StorageProp(SettingsKeys.chatShowElapsed) private showElapsed: boolean = DEFAULT_SETTINGS_PREFS.chatShowElapsed;
  @StorageProp(SettingsKeys.browserConnection) private connection: string = DEFAULT_SETTINGS_PREFS.browserConnection;
  @StorageProp(SettingsKeys.browserAddressDetails) private addressDetails: boolean = DEFAULT_SETTINGS_PREFS.browserAddressDetails;
  @StorageProp(SettingsKeys.browserConfirmExternal) private confirmExternal: boolean = DEFAULT_SETTINGS_PREFS.browserConfirmExternal;
  @State private saveFailed: boolean = false;
  private english: boolean = i18n.System.getAppPreferredLanguage().startsWith('en');

  private async save(change: Partial<SettingsPrefs>): Promise<void> {
    if (!this.store) {
      this.saveFailed = true;
      return;
    }
    try {
      await this.store.setSettingsPrefs(change);
      this.saveFailed = false;
    } catch {
      this.saveFailed = true;
    }
  }

  private fontOptions(): SegmentOption[] {
    return TERMINAL_FONT_SIZES.map((size: number): SegmentOption => {
      return { value: size.toString(), label: size.toString() };
    });
  }

  private inputOptions(): SegmentOption[] {
    return [
      { value: 'line', label: this.english ? 'Send line' : '整行发送' },
      { value: 'direct', label: this.english ? 'Direct keys' : '按键直输' }
    ];
  }

  private enterOptions(): SegmentOption[] {
    return [
      { value: 'send', label: this.english ? 'Send' : '回车发送' },
      { value: 'newline', label: this.english ? 'New line' : '换行' }
    ];
  }

  private connectionOptions(): SegmentOption[] {
    return [
      { value: 'auto', label: this.english ? 'Auto' : '自动' },
      { value: 'lan', label: this.english ? 'LAN' : '局域网' },
      { value: 'relay', label: this.english ? 'Relay' : '中转' }
    ];
  }

  @Builder
  title(label: string) {
    Text(label).fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
      .fontColor($r('app.color.orca_ink'))
  }

  @Builder
  switchRow(label: string, checked: () => boolean, action: (enabled: boolean) => void) {
    Row({ space: 12 }) {
      Text(label).fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
        .fontColor($r('app.color.orca_ink')).layoutWeight(1).accessibilityLevel('no')
      Toggle({ type: ToggleType.Switch, isOn: checked() })
        .accessibilityText(label).onChange(action)
    }.width('100%').constraintSize({ minHeight: 52 })
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
  }

  @Builder
  terminal() {
    GroupedCard({ onSheet: true, contentPadding: 16 }) {
      Column({ space: 10 }) {
        this.title(this.english ? 'Default font size' : '默认字体大小')
        SegmentedControl({ options: this.fontOptions(), selected: this.fontSize.toString(), onSheet: true,
          onChange: (value: string) => this.save({ terminalFontSize: Number(value) }) })
        Text('~/orca $ git status').fontFamily(MONO_FONT_FAMILY).fontSize(this.fontSize)
          .fontColor($r('app.color.orca_secondary')).accessibilityLevel('no')
          .animation(motionAnimateParam(SEGMENT_MS, this.reducedEffects))
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    GroupedCard({ onSheet: true }) {
      Column({ space: 10 }) {
        this.title(this.english ? 'Default input mode' : '默认输入模式')
        SegmentedControl({ options: this.inputOptions(), selected: this.inputMode, onSheet: true,
          onChange: (value: string) => this.save({ terminalInputMode: value === 'direct' ? 'direct' : 'line' }) })
      }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
      GroupedDivider()
      this.switchRow(this.english ? 'Append Enter when sending a line' : '整行发送时附加回车',
        () => this.sendEnter, (enabled: boolean) => this.save({ terminalSendEnter: enabled }))
    }
    GroupedCard({ onSheet: true }) {
      this.switchRow(this.english ? 'Keep screen on' : '保持屏幕常亮',
        () => this.keepScreenOn, (enabled: boolean) => this.save({ terminalKeepScreenOn: enabled }))
    }
  }

  @Builder
  chat() {
    GroupedCard({ onSheet: true, contentPadding: 16 }) {
      Column({ space: 10 }) {
        this.title(this.english ? 'Enter key' : '回车键行为')
        SegmentedControl({ options: this.enterOptions(), selected: this.enterAction, onSheet: true,
          onChange: (value: string) => this.save({ chatEnterAction: value === 'newline' ? 'newline' : 'send' }) })
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    GroupedCard({ onSheet: true }) {
      this.switchRow(this.english ? 'Codex prompt suggestions' : 'Codex 输入预测',
        () => this.suggestions, (enabled: boolean) => this.save({ chatSuggestions: enabled }))
      GroupedDivider()
      this.switchRow(this.english ? 'Wrap Markdown code blocks' : 'Markdown 代码块自动换行',
        () => this.wrapCode, (enabled: boolean) => this.save({ chatWrapCode: enabled }))
      GroupedDivider()
      this.switchRow(this.english ? 'Follow streaming replies' : '流式回复时自动跟随到底部',
        () => this.autoFollow, (enabled: boolean) => this.save({ chatAutoFollow: enabled }))
      GroupedDivider()
      this.switchRow(this.english ? 'Show elapsed time inline' : '显示行内耗时摘要',
        () => this.showElapsed, (enabled: boolean) => this.save({ chatShowElapsed: enabled }))
    }
  }

  @Builder
  browser() {
    GroupedCard({ onSheet: true, contentPadding: 16 }) {
      Column({ space: 10 }) {
        this.title(this.english ? 'Default connection' : '默认连接策略')
        SegmentedControl({ options: this.connectionOptions(), selected: this.connection, onSheet: true,
          onChange: (value: string) => this.save({
            browserConnection: value === 'lan' || value === 'relay' ? value : 'auto'
          }) })
        Text(this.english ? 'Auto tries LAN first. This setting does not change the current host connection.' :
          '自动模式优先使用局域网。此偏好不会切换当前主机的连接。')
          .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
          .fontColor($r('app.color.orca_secondary'))
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    GroupedCard({ onSheet: true }) {
      this.switchRow(this.english ? 'Show address bar details' : '显示地址栏详情',
        () => this.addressDetails, (enabled: boolean) => this.save({ browserAddressDetails: enabled }))
      GroupedDivider()
      this.switchRow(this.english ? 'Confirm before opening external links' : '在外部浏览器打开链接前确认',
        () => this.confirmExternal, (enabled: boolean) => this.save({ browserConfirmExternal: enabled }))
    }
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.saveFailed) {
          Text(this.english ? 'Could not save preferences. Try again.' : '偏好未保存，请重试。')
            .fontSize(ROW_SUBTITLE.fontSize).fontColor($r('app.color.orca_danger'))
        }
        if (this.group === 'terminal') {
          this.terminal()
        } else if (this.group === 'chat') {
          this.chat()
        } else {
          this.browser()
        }
      }.width('100%').constraintSize({ maxWidth: 640 })
        .padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: 20 })
    }.width('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}
